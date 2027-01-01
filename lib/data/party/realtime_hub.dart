import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../account/account.dart';
import '../net.dart';
import '../server_router.dart';

@immutable
class RealtimeEvent {
  const RealtimeEvent({
    required this.channel,
    required this.event,
    required this.payload,
    required this.ts,
  });

  final String channel;
  final String event;
  final Map<String, dynamic> payload;
  final int ts;
}

/// Ultra-Extreme-Hemat Multi-Provider Realtime & JSON Delta Hub (`v1.6.1`).
///
/// Strict quota protection (isolated from `binaural-music-server`):
/// 1. **Messages, DMs, Lounges, Friends & Multi-Profile Sync**: **0 Ably messages!**
///    Delivered via ETag-cached `GET /api/config/delta.json?ch=<ch>&v=<ver>`
///    (`304 Not Modified` = 0 body bytes, 0 DB reads when unchanged!).
/// 2. **Ably Realtime (`cineaniplex:sig:room:*`)**: opens **ONLY** while inside an active
///    voice/watch Party Room, strictly for `voice:signal` (WebRTC SDP/ICE) and `watch:sync`.
///    When not in a room (or in background): **0 Ably sockets, 0 presence fan-out!**
class RealtimeHub {
  static final events = StreamController<RealtimeEvent>.broadcast();
  static final onlineIds = ValueNotifier<Set<String>>(const {});
  static final connected = ValueNotifier<bool>(false);
  static final activeEngine = ValueNotifier<String>('json-delta');
  /// Increments every time the doorbell WebSocket connects/reconnects so all stores catch up instantly.
  static final reconnectTick = ValueNotifier<int>(0);

  /// Only these ultra-rare signaling/doorbell events may ever touch Ably Realtime.
  static const _ablyAllowedEvents = {
    'voice:signal',
    'voice:peer_joined',
    'voice:peer_left',
    'watch:sync',
    'sync:bell',
    'room:bell',
    'lobby:bell',
    'lounge:bell',
  };

  static String? _uid;
  static String? _token;
  static bool _started = false;
  static bool _inBackground = false;
  static AppLifecycleListener? _lifecycle;

  // Active channels + ETag JSON delta cursors (fallback only when doorbell WS is offline!)
  static final _wantedChannels = <String>{};
  static final _channelVer = <String, int>{};
  static final _channelEtag = <String, String>{};
  static final _deltaInFlight = <String>{};
  static Timer? _fallbackTimer;
  static int _fallbackBackoffMs = 15000;

  // Doorbell + Signaling-only Ably state (`cineaniplex:sig:u:<hash16>` + active `room:*`)
  static WebSocketChannel? _ablyWs;
  static StreamSubscription<dynamic>? _ablySub;
  static Timer? _ablyRetry;
  static final _ablyAttached = <String>{};
  static final _ablyReady = <String>{};
  static final _ablyQueue = <String, List<Map<String, dynamic>>>{};
  static String? _ablyToken;
  static String _ablyPrefix = 'cineaniplex:sig:';
  static String? _ablyUserChannel; // Opaque `u:<16hex>` channel for this user only
  static int _ablyTokenExpMs = 0;
  static int _ablyAttempts = 0;
  static int _ablyMsgSerial = 0;
  static bool _ablyDisabled = false;
  static DateTime? _ablyRetryAfter;

  static bool get _usingAbly => _ablyWs != null;

  static bool get _hasActiveRoom => _wantedChannels.any((c) => c.startsWith('room:'));

  static void start() {
    if (_started) return;
    _started = true;
    _lifecycle ??= AppLifecycleListener(
      onPause: () => setBackground(true),
      onHide: () => setBackground(true),
      onResume: () => setBackground(false),
      onShow: () => setBackground(false),
    );
    Account.user.addListener(_syncAuth);
    _syncAuth();
  }

  /// Pauses all timers & closes Ably doorbell socket immediately while app is backgrounded.
  static void setBackground(bool background) {
    if (_inBackground == background) return;
    _inBackground = background;
    if (background) {
      _stopDeltaTimers();
      if (!_hasActiveRoom) _closeAbly();
    } else if (_uid != null) {
      unawaited(_connectAblyIfNeeded());
      final uid = _uid!;
      unawaited(_pollDelta('user:$uid'));
      for (final ch in List.of(_wantedChannels)) {
        if (ch.startsWith('room:') || ch.startsWith('lounge:')) {
          unawaited(_pollDelta(ch));
        }
      }
    }
  }

  static void _syncAuth() {
    final u = Account.user.value;
    final token = Account.pb.authStore.token;
    final uid = u != null && token.isNotEmpty ? u.id : null;
    if (uid == _uid && token == _token) return;
    _uid = uid;
    _token = token;
    _ablyToken = null;
    _ablyUserChannel = null;
    _ablyTokenExpMs = 0;
    _ablyDisabled = false;
    _ablyRetryAfter = null;
    closeAll();
    if (uid != null && token.isNotEmpty) {
      _wantedChannels.add('user:$uid');
      activeEngine.value = 'doorbell+json-delta';
      connected.value = true;
      if (!_inBackground) {
        unawaited(_connectAblyIfNeeded());
      }
    }
  }

  /// Adaptive zero-waste fallback: runs ONLY when Ably doorbell WS is unavailable!
  static void _scheduleFallbackPolling() {
    _stopDeltaTimers();
    if (_inBackground || _uid == null || _usingAbly) return;
    _fallbackTimer = Timer(Duration(milliseconds: _fallbackBackoffMs), () {
      if (_inBackground || _uid == null || _usingAbly) return;
      for (final ch in List.of(_wantedChannels)) {
        unawaited(_pollDelta(ch));
      }
      _fallbackBackoffMs = (_fallbackBackoffMs * 2).clamp(15000, 120000);
      _scheduleFallbackPolling();
    });
  }

  static void _stopDeltaTimers() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
  }

  static Future<void> _pollDelta(String channel) async {
    final authToken = _token;
    if (authToken == null || authToken.isEmpty || _deltaInFlight.contains(channel)) return;
    _deltaInFlight.add(channel);
    final client = resilientClient();
    try {
      final ver = _channelVer[channel] ?? 0;
      final etag = _channelEtag[channel];
      final res = await ServerRouter.runWithFailover(
        (base) => client
            .get(
              Uri.parse('$base/api/config/delta.json?ch=${Uri.encodeQueryComponent(channel)}&v=$ver'),
              headers: {
                'Authorization': 'Bearer $authToken',
                if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
              },
            )
            .timeout(const Duration(seconds: 6)),
        statusOf: (r) => r.statusCode,
      );
      if (res.statusCode == 304) {
        connected.value = true;
        return; // 0 bytes, 0 DB reads, 0 Ably messages!
      }
      if (res.statusCode != 200) return;
      connected.value = true;
      final newEtag = res.headers['etag'];
      if (newEtag != null && newEtag.isNotEmpty) _channelEtag[channel] = newEtag;
      final j = jsonDecode(res.body);
      if (j is! Map<String, dynamic>) return;
      final serverVer = (j['v'] as num?)?.toInt() ?? ver;
      if (serverVer > ver) _channelVer[channel] = serverVer;
      final list = j['events'];
      if (list is List) {
        for (final item in list) {
          if (item is! Map) continue;
          final ev = '${item['ev'] ?? ''}';
          if (ev.isEmpty) continue;
          final payload = item['p'] is Map
              ? Map<String, dynamic>.from(item['p'] as Map)
              : <String, dynamic>{};
          final ts = (item['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
          events.add(RealtimeEvent(channel: channel, event: ev, payload: payload, ts: ts));
        }
      }
    } catch (_) {
      // Silent retry on next cycle
    } finally {
      _deltaInFlight.remove(channel);
      client.close();
    }
  }

  static bool get ablyLive => _ablyWs != null;

  static void ensure(String channel) {
    final token = _token;
    if (token == null || token.isEmpty || channel.isEmpty) return;
    // Presence channel intentionally ignored to save 100% of fan-out quota!
    if (channel == 'presence:global') return;
    final isNew = _wantedChannels.add(channel);
    if (isNew && !_inBackground) {
      unawaited(_pollDelta(channel));
    }
    // Open signaling-only Ably socket for active Party Rooms or open Lounges!
    if (channel.startsWith('room:') || channel.startsWith('lounge:')) {
      unawaited(_connectAblyIfNeeded(attachChannel: channel));
    }
  }

  static void leave(String channel) {
    _wantedChannels.remove(channel);
    _channelVer.remove(channel);
    _channelEtag.remove(channel);
    if (channel.startsWith('room:') || channel.startsWith('lounge:')) {
      _ablyDetach(channel);
    }
  }

  static void closeAll() {
    _stopDeltaTimers();
    _wantedChannels.clear();
    _channelVer.clear();
    _channelEtag.clear();
    _closeAbly();
    onlineIds.value = const {};
    connected.value = false;
    activeEngine.value = 'idle';
  }

  static bool isChannelOpen(String channel) {
    if (channel == 'presence:global') return false;
    if (channel.startsWith('room:') && _usingAbly && _ablyReady.contains(_toAblyCh(channel))) {
      return true;
    }
    return _wantedChannels.contains(channel) && connected.value;
  }

  /// Sends a frame: ONLY `voice:signal` and `watch:sync` ever touch Ably Realtime!
  /// Typing/speaking/chat messages never burn Ably quota.
  static bool send(String channel, String event, Map<String, dynamic> payload, {String? to}) {
    if (!_ablyAllowedEvents.contains(event) || !channel.startsWith('room:')) {
      return false; // Zero Ably quota wasted on chat, typing, speaking, or presence!
    }
    if (!_usingAbly) {
      unawaited(_connectAblyIfNeeded(attachChannel: channel));
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final ablyCh = _toAblyCh(channel);
    final envelope = <String, dynamic>{
      'event': event,
      'payload': {
        ...payload,
        'from': _uid,
        if (event == 'watch:sync') 'by': _uid,
      },
      'ts': now,
      'excludeUserId': _uid,
      if (to != null && to.isNotEmpty) 'targetUserId': to,
    };
    if (_ablyReady.contains(ablyCh)) {
      _ablySend({
        'action': 15,
        'channel': ablyCh,
        'msgSerial': _ablyMsgSerial++,
        'messages': [
          {'name': event, 'data': jsonEncode(envelope)}
        ],
      });
    } else {
      final q = _ablyQueue.putIfAbsent(ablyCh, () => []);
      if (q.length < 15) q.add(envelope);
      _ablyAttach(channel);
    }
    return true;
  }

  // ── Signaling-Only Ably Realtime (`cineaniplex:sig:room:*`) ─────────────────

  static String _toAblyCh(String ch) => ch.startsWith(_ablyPrefix) ? ch : '$_ablyPrefix$ch';

  static String _fromAblyCh(String ablyCh) =>
      ablyCh.startsWith(_ablyPrefix) ? ablyCh.substring(_ablyPrefix.length) : ablyCh;

  static Future<String?> _fetchAblyToken() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_ablyToken != null && now < _ablyTokenExpMs - 120000) return _ablyToken;
    final authToken = _token;
    if (authToken == null || authToken.isEmpty) return null;

    final client = resilientClient();
    try {
      final res = await ServerRouter.runWithFailover(
        (base) => client
            .get(Uri.parse('$base/api/realtime/ably-token'), headers: {'Authorization': 'Bearer $authToken'})
            .timeout(const Duration(seconds: 8)),
        statusOf: (r) => r.statusCode,
      );
      if (res.statusCode == 503 && res.body.contains('ably_not_configured')) {
        _ablyDisabled = true;
        _ablyRetryAfter = DateTime.now().add(const Duration(minutes: 15));
        return null;
      }
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body);
      if (j is Map<String, dynamic> && j['ok'] == true && j['token'] is String) {
        _ablyToken = j['token'] as String;
        _ablyPrefix = (j['prefix'] as String?) ?? 'cineaniplex:sig:';
        _ablyUserChannel = j['userChannel'] as String?;
        _ablyTokenExpMs = (j['expiresAt'] as num?)?.toInt() ?? (now + 3600000);
        return _ablyToken;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static Future<void> _connectAblyIfNeeded({String? attachChannel}) async {
    if (_inBackground || _uid == null) return;
    if (_ablyWs != null) {
      if (attachChannel != null) _ablyAttach(attachChannel);
      return;
    }
    final retryAfter = _ablyRetryAfter;
    if (_ablyDisabled && (retryAfter == null || DateTime.now().isBefore(retryAfter))) {
      _scheduleFallbackPolling();
      return;
    }
    _ablyDisabled = false;

    final token = await _fetchAblyToken();
    if (token == null || token.isEmpty || _inBackground || _uid == null) {
      _scheduleFallbackPolling();
      return;
    }

    final uri = Uri.parse(
      'wss://realtime.ably.io/?access_token=${Uri.encodeQueryComponent(token)}&v=3&format=json&heartbeats=true',
    );
    try {
      final WebSocketChannel ws;
      if (kIsWeb) {
        final ch = WebSocketChannel.connect(uri);
        await ch.ready.timeout(const Duration(seconds: 12));
        ws = ch;
      } else {
        ws = await withResilientHttp(() async {
          final ch = WebSocketChannel.connect(uri);
          await ch.ready.timeout(const Duration(seconds: 12));
          return ch;
        });
      }
      if (_inBackground || _uid == null) {
        try {
          await ws.sink.close();
        } catch (_) {}
        return;
      }
      _ablyWs = ws;
      _ablyAttempts = 0;
      _fallbackBackoffMs = 15000;
      _stopDeltaTimers(); // ZERO idle polling while doorbell WS is alive!
      _ablyAttached.clear();
      _ablyReady.clear();
      activeEngine.value = 'doorbell+ably-sig';
      _ablySub = ws.stream.listen(
        _handleAblyFrame,
        onError: (_) => _scheduleAblyRetry(),
        onDone: () => _scheduleAblyRetry(),
        cancelOnError: false,
      );
    } catch (_) {
      _ablyRetryAfter = DateTime.now().add(const Duration(seconds: 25));
      _scheduleFallbackPolling();
    }
  }

  static void _ablySend(Map<String, dynamic> frame) {
    final ws = _ablyWs;
    if (ws == null) return;
    try {
      ws.sink.add(jsonEncode(frame));
    } catch (_) {}
  }

  static void _ablyAttach(String channel) {
    if (!channel.startsWith('room:') && !channel.startsWith('lounge:') && channel != 'lobby') return;
    final ablyCh = _toAblyCh(channel);
    if (_ablyAttached.add(ablyCh)) {
      _ablySend({'action': 10, 'channel': ablyCh});
    }
  }

  static void _ablyDetach(String channel) {
    final ablyCh = _toAblyCh(channel);
    _ablyReady.remove(ablyCh);
    _ablyQueue.remove(ablyCh);
    if (_ablyAttached.remove(ablyCh)) {
      _ablySend({'action': 12, 'channel': ablyCh});
    }
  }

  static void _handleAblyFrame(dynamic raw) {
    try {
      final text = raw is String ? raw : utf8.decode(raw as List<int>);
      final msg = jsonDecode(text);
      if (msg is! Map<String, dynamic>) return;
      final action = (msg['action'] as num?)?.toInt() ?? -1;

      if (action == 0) {
        _ablySend({'action': 0});
        return;
      }
      if (action == 4) {
        final userCh = _ablyUserChannel;
        if (userCh != null && userCh.isNotEmpty) {
          final fullUserCh = _toAblyCh(userCh);
          if (_ablyAttached.add(fullUserCh)) {
            _ablySend({'action': 10, 'channel': fullUserCh});
          }
        }
        // Always subscribe to public room lobby doorbell (read-only, ultra-tiny <=40B frames!)
        _ablyAttach('lobby');
        for (final ch in _wantedChannels) {
          if (ch.startsWith('room:') || ch.startsWith('lounge:')) _ablyAttach(ch);
        }
        reconnectTick.value = reconnectTick.value + 1;
        return;
      }
      if (action == 9) {
        final err = msg['error'];
        final code = err is Map ? (err['code'] as num?)?.toInt() ?? 0 : 0;
        if (code >= 40140 && code <= 40149) {
          _ablyToken = null;
          _ablyTokenExpMs = 0;
        }
        return;
      }
      if (action == 11 && msg['channel'] is String) {
        final ablyCh = msg['channel'] as String;
        _ablyReady.add(ablyCh);
        final queued = _ablyQueue.remove(ablyCh);
        if (queued != null && queued.isNotEmpty) {
          for (final envelope in queued) {
            _ablySend({
              'action': 15,
              'channel': ablyCh,
              'msgSerial': _ablyMsgSerial++,
              'messages': [
                {'name': envelope['event'] ?? 'voice:signal', 'data': jsonEncode(envelope)}
              ],
            });
          }
        }
        return;
      }
      if (action == 15 && msg['channel'] is String && msg['messages'] is List) {
        final ch = _fromAblyCh(msg['channel'] as String);
        for (final m in (msg['messages'] as List)) {
          if (m is! Map) continue;
          final rawData = m['data'];
          final env = rawData is String ? jsonDecode(rawData) : rawData;
          if (env is! Map) continue;
          final j = Map<String, dynamic>.from(env);
          final excludeUid = '${j['excludeUserId'] ?? ''}';
          final targetUid = '${j['targetUserId'] ?? ''}';
          if (excludeUid.isNotEmpty && excludeUid == _uid) continue;
          if (targetUid.isNotEmpty && targetUid != '*' && targetUid != _uid) continue;
          final ev = (j['event'] as String?) ?? '${m['name'] ?? ''}';
          if (!_ablyAllowedEvents.contains(ev)) continue;
          final payload = j['payload'] is Map
              ? Map<String, dynamic>.from(j['payload'] as Map)
              : <String, dynamic>{};
          final ts = (j['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
          if (ev == 'sync:bell' && _uid != null) {
            events.add(RealtimeEvent(channel: 'user:${_uid!}', event: ev, payload: payload, ts: ts));
            continue;
          }
          if (ev == 'lobby:bell') {
            events.add(RealtimeEvent(channel: 'lobby', event: ev, payload: payload, ts: ts));
            continue;
          }
          if (ev == 'lounge:bell') {
            events.add(RealtimeEvent(channel: ch, event: ev, payload: payload, ts: ts));
            continue;
          }
          if (ev == 'room:bell') {
            events.add(RealtimeEvent(channel: ch, event: ev, payload: payload, ts: ts));
            unawaited(_pollDelta(ch));
            continue;
          }
          events.add(RealtimeEvent(channel: ch, event: ev, payload: payload, ts: ts));
        }
      }
    } catch (_) {}
  }

  static void _closeAbly() {
    _ablyRetry?.cancel();
    _ablyRetry = null;
    _ablySub?.cancel().catchError((Object _) {});
    _ablySub = null;
    try {
      _ablyWs?.sink.close();
    } catch (_) {}
    _ablyWs = null;
    _ablyAttached.clear();
    _ablyReady.clear();
    _ablyQueue.clear();
    if (_uid != null) activeEngine.value = 'json-delta';
  }

  static void _scheduleAblyRetry() {
    _closeAbly();
    if (_inBackground || _uid == null) return;
    _scheduleFallbackPolling();
    final delayMs = (1000 * (1 << _ablyAttempts.clamp(0, 4))).clamp(1000, 16000);
    _ablyAttempts++;
    if (_ablyAttempts >= 4) {
      _ablyRetryAfter = DateTime.now().add(const Duration(minutes: 2));
      return;
    }
    _ablyRetry = Timer(Duration(milliseconds: delayMs), () => unawaited(_connectAblyIfNeeded()));
  }

  static Stream<RealtimeEvent> on(String channel) =>
      events.stream.where((e) => e.channel == channel);
}
