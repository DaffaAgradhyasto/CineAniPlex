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

class _ChannelConn {
  _ChannelConn(this.channel);
  final String channel;
  WebSocketChannel? socket;
  StreamSubscription<dynamic>? sub;
  Timer? ping;
  Timer? retry;
  bool disposed = false;
  int attempts = 0;
}

/// Ultra-Hemat multi-provider realtime hub for CineAniPlex.
///
/// Priority:
/// 1. **Ably Realtime** (`wss://realtime.ably.io`, 6M msgs/mo FREE FOREVER, **0 Cloudflare DO usage!**)
///    - Exactly **ONE multiplexed WebSocket** for all active channels (`user:<uid>`, `presence:global`,
///      active `room:<id>`, active `lounge:<id>`).
///    - Short-lived scoped token fetched once per hour from `/api/realtime/ably-token`.
///    - Native protocol heartbeats (`heartbeats=true`), zero redundant app ping timers.
///    - Immediate channel detach on leave + throttled typing/speaking frames (anti-boros!).
/// 2. **Automatic Fallback**: `PartyHubDO` WebSocket (`/api/realtime/ws`) across `ServerRouter.ordered`
///    when Ably is not configured or temporarily unreachable.
class RealtimeHub {
  static final events = StreamController<RealtimeEvent>.broadcast();
  static final onlineIds = ValueNotifier<Set<String>>(const {});
  static final connected = ValueNotifier<bool>(false);
  static final activeEngine = ValueNotifier<String>('idle');

  // Shared state
  static String? _uid;
  static String? _token;
  static bool _started = false;
  static final _wantedChannels = <String>{};

  // Ably multiplexed state
  static WebSocketChannel? _ablyWs;
  static StreamSubscription<dynamic>? _ablySub;
  static Timer? _ablyRetry;
  static final _ablyAttached = <String>{};
  static final _ablyReady = <String>{};
  static final _ablyQueue = <String, List<Map<String, dynamic>>>{};
  static String? _ablyToken;
  static String _ablyPrefix = 'cine:';
  static int _ablyTokenExpMs = 0;
  static int _ablyAttempts = 0;
  static int _ablyMsgSerial = 0;
  static bool _ablyDisabledUntilReset = false;
  static DateTime? _ablyRetryAfter;

  // Anti-boros throttle timestamps
  static int _lastSpeakingSentMs = 0;
  static bool? _lastSpeakingVal;
  static int _lastTypingSentMs = 0;

  // Fallback DO per-channel connections
  static final _conns = <String, _ChannelConn>{};

  static bool get _usingAbly => _ablyWs != null;

  static bool _inBackground = false;
  static AppLifecycleListener? _lifecycle;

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

  static void _syncAuth() {
    final u = Account.user.value;
    final token = Account.pb.authStore.token;
    final uid = u != null && token.isNotEmpty ? u.id : null;
    if (uid == _uid && token == _token) return;
    _uid = uid;
    _token = token;
    _ablyToken = null;
    _ablyTokenExpMs = 0;
    _ablyDisabledUntilReset = false;
    _ablyRetryAfter = null;
    closeAll();
    if (uid != null && token.isNotEmpty) {
      _wantedChannels.add('user:$uid');
      _wantedChannels.add('presence:global');
      unawaited(_connectPrimary());
    }
  }

  static String _toAblyCh(String ch) => ch.startsWith(_ablyPrefix) ? ch : '$_ablyPrefix$ch';

  static String _fromAblyCh(String ablyCh) =>
      ablyCh.startsWith(_ablyPrefix) ? ablyCh.substring(_ablyPrefix.length) : ablyCh;

  static Future<void> _connectPrimary() async {
    final uid = _uid;
    final token = _token;
    if (uid == null || token == null || token.isEmpty) return;

    final retryAfter = _ablyRetryAfter;
    final canTryAbly = !_ablyDisabledUntilReset && (retryAfter == null || DateTime.now().isAfter(retryAfter));
    if (canTryAbly) {
      final ok = await _connectAbly();
      if (ok) return;
    }
    _activateFallbackAll();
  }

  static Future<String?> _fetchAblyToken() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_ablyToken != null && now < _ablyTokenExpMs - 120000) {
      return _ablyToken;
    }
    final authToken = _token;
    if (authToken == null || authToken.isEmpty) return null;

    final client = resilientClient();
    try {
      for (final base in ServerRouter.ordered) {
        try {
          final uri = Uri.parse('$base/api/realtime/ably-token');
          final res = await client
              .get(uri, headers: {'Authorization': 'Bearer $authToken'})
              .timeout(const Duration(seconds: 8));
          if (res.statusCode == 503 || res.statusCode == 404) {
            final body = res.body;
            if (body.contains('ably_not_configured')) {
              _ablyDisabledUntilReset = true;
              _ablyRetryAfter = DateTime.now().add(const Duration(minutes: 15));
              return null;
            }
            ServerRouter.reportFailure(base, statusCode: res.statusCode);
            continue;
          }
          if (res.statusCode == 429 || res.statusCode >= 500) {
            ServerRouter.reportFailure(base, statusCode: res.statusCode);
            continue;
          }
          if (res.statusCode != 200) return null;
          ServerRouter.reportSuccess(base);
          final j = jsonDecode(res.body);
          if (j is Map<String, dynamic> && j['ok'] == true && j['token'] is String) {
            _ablyToken = j['token'] as String;
            _ablyPrefix = (j['prefix'] as String?) ?? 'cine:';
            _ablyTokenExpMs = (j['expiresAt'] as num?)?.toInt() ?? (now + 3600000);
            return _ablyToken;
          }
          return null;
        } catch (_) {
          ServerRouter.reportFailure(base);
        }
      }
      return null;
    } finally {
      client.close();
    }
  }

  static Future<bool> _connectAbly() async {
    if (_ablyWs != null) return true;
    final token = await _fetchAblyToken();
    if (token == null || token.isEmpty || _uid == null) return false;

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
      if (_uid == null) {
        try {
          await ws.sink.close();
        } catch (_) {}
        return false;
      }
      _closeFallbackAll();
      _ablyWs = ws;
      _ablyAttempts = 0;
      _ablyAttached.clear();
      _ablyReady.clear();
      connected.value = true;
      activeEngine.value = 'ably';

      _ablySub = ws.stream.listen(
        _handleAblyFrame,
        onError: (_) => _scheduleAblyReconnect(),
        onDone: () => _scheduleAblyReconnect(),
        cancelOnError: false,
      );
      return true;
    } catch (_) {
      _ablyRetryAfter = DateTime.now().add(const Duration(seconds: 30));
      return false;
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
        // Native Ably protocol heartbeat echo
        _ablySend({'action': 0});
        return;
      }

      if (action == 4) {
        // CONNECTED — attach all wanted channels on this single socket
        for (final ch in _wantedChannels) {
          _ablyAttach(ch);
        }
        return;
      }

      if (action == 9) {
        // ERROR (e.g. token expired): clear token & reconnect cleanly
        final err = msg['error'];
        final code = err is Map ? (err['code'] as num?)?.toInt() ?? 0 : 0;
        if (code >= 40140 && code <= 40149) {
          _ablyToken = null;
          _ablyTokenExpMs = 0;
        }
        return;
      }

      if (action == 11 && msg['channel'] is String) {
        // ATTACHED
        final ablyCh = msg['channel'] as String;
        _ablyReady.add(ablyCh);
        final ch = _fromAblyCh(ablyCh);

        // Announce presence ONCE on attach (no repeated heartbeat pings!)
        if (ch == 'presence:global' && _uid != null) {
          _ablySend({
            'action': 14,
            'channel': ablyCh,
            'presence': [
              {
                'action': 2,
                'clientId': _uid,
                'data': jsonEncode({'id': _uid, 'name': Account.user.value?.name ?? 'User'}),
              }
            ],
          });
        }

        final queued = _ablyQueue.remove(ablyCh);
        if (queued != null && queued.isNotEmpty) {
          for (final envelope in queued) {
            _ablySend({
              'action': 15,
              'channel': ablyCh,
              'msgSerial': _ablyMsgSerial++,
              'messages': [
                {'name': envelope['event'] ?? 'event', 'data': jsonEncode(envelope)}
              ],
            });
          }
        }
        return;
      }

      if (action == 14 && msg['channel'] is String && msg['presence'] is List) {
        final ch = _fromAblyCh(msg['channel'] as String);
        if (ch == 'presence:global') {
          final next = {...onlineIds.value};
          for (final p in (msg['presence'] as List)) {
            if (p is! Map) continue;
            final cid = '${p['clientId'] ?? ''}';
            if (cid.isEmpty || cid == 'cineaniplex-server') continue;
            final pAct = (p['action'] as num?)?.toInt() ?? 0;
            if (pAct == 1 || pAct == 2 || pAct == 4) {
              next.add(cid);
            } else if (pAct == 3) {
              next.remove(cid);
            }
          }
          onlineIds.value = next;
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
          if (ev.isEmpty || ev == 'pong') continue;
          final payload = j['payload'] is Map
              ? Map<String, dynamic>.from(j['payload'] as Map)
              : <String, dynamic>{};
          final ts = (j['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
          events.add(RealtimeEvent(channel: ch, event: ev, payload: payload, ts: ts));
        }
      }
    } catch (_) {
      // Ignore malformed frame
    }
  }

  static void _scheduleAblyReconnect() {
    _ablySub?.cancel().catchError((Object _) {});
    _ablySub = null;
    try {
      _ablyWs?.sink.close();
    } catch (_) {}
    _ablyWs = null;
    _ablyAttached.clear();
    _ablyReady.clear();
    if (_conns.isEmpty) {
      connected.value = false;
      activeEngine.value = 'idle';
    }
    if (_uid == null) return;
    _ablyRetry?.cancel();
    final delayMs = (800 * (1 << _ablyAttempts.clamp(0, 4))).clamp(800, 15000);
    _ablyAttempts++;
    if (_ablyAttempts >= 3) {
      _ablyRetryAfter = DateTime.now().add(const Duration(minutes: 2));
      _activateFallbackAll();
      return;
    }
    _ablyRetry = Timer(Duration(milliseconds: delayMs), () => unawaited(_connectPrimary()));
  }

  /// Super-hemat lifecycle hook: detaches idle `presence:global` while app is backgrounded
  /// and re-attaches instantaneously when foregrounded (cuts idle Ably quota massively!).
  static void setBackground(bool background) {
    if (_inBackground == background) return;
    _inBackground = background;
    if (!_usingAbly) return;
    if (background) {
      _ablyDetach('presence:global');
    } else if (_uid != null) {
      _wantedChannels.add('presence:global');
      _ablyAttach('presence:global');
    }
  }

  static void ensure(String channel) {
    final token = _token;
    if (token == null || token.isEmpty || channel.isEmpty) return;
    _wantedChannels.add(channel);
    if (_usingAbly) {
      _ablyAttach(channel);
      return;
    }
    _ensureFallback(channel);
  }

  static void leave(String channel) {
    _wantedChannels.remove(channel);
    if (_usingAbly) {
      _ablyDetach(channel);
    }
    final conn = _conns.remove(channel);
    if (conn != null) _disposeConn(conn);
  }

  static void closeAll() {
    _wantedChannels.clear();
    _ablyRetry?.cancel();
    _ablySub?.cancel().catchError((Object _) {});
    _ablySub = null;
    try {
      _ablyWs?.sink.close();
    } catch (_) {}
    _ablyWs = null;
    _ablyAttached.clear();
    _ablyReady.clear();
    _ablyQueue.clear();
    _closeFallbackAll();
    onlineIds.value = const {};
    connected.value = false;
    activeEngine.value = 'idle';
  }

  static bool isChannelOpen(String channel) {
    if (_usingAbly) {
      return _ablyReady.contains(_toAblyCh(channel));
    }
    final c = _conns[channel];
    return c != null && !c.disposed && c.socket != null;
  }

  /// Sends a low-latency, anti-boros throttled realtime frame directly over Ably (or fallback DO).
  static bool send(String channel, String event, Map<String, dynamic> payload, {String? to}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    // Anti-boros throttling for ephemeral high-frequency signals
    if (event == 'voice:speaking') {
      final speaking = payload['speaking'] == true;
      if (_lastSpeakingVal == speaking && now - _lastSpeakingSentMs < 1500) return true;
      if (now - _lastSpeakingSentMs < 350) return true;
      _lastSpeakingVal = speaking;
      _lastSpeakingSentMs = now;
    } else if (event == 'dm:typing') {
      if (now - _lastTypingSentMs < 2500) return true;
      _lastTypingSentMs = now;
    }

    if (_usingAbly) {
      final ablyCh = _toAblyCh(channel);
      final envelope = <String, dynamic>{
        'event': event,
        'payload': {
          ...payload,
          if (event == 'voice:signal' || event == 'voice:speaking' || event == 'watch:sync' || event == 'dm:typing')
            'from': _uid,
          if (event == 'voice:speaking') 'userId': _uid,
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
        if (q.length < 20) q.add(envelope);
        _ablyAttach(channel);
      }
      return true;
    }

    final conn = _conns[channel];
    final sock = conn?.socket;
    if (conn == null || conn.disposed || sock == null) return false;
    try {
      sock.sink.add(jsonEncode({
        'event': event,
        'payload': payload,
        if (to != null) 'to': to,
      }));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Fallback PartyHubDO WebSocket ───────────────────────────────────────────

  static void _activateFallbackAll() {
    for (final ch in _wantedChannels) {
      _ensureFallback(ch);
    }
  }

  static void _closeFallbackAll() {
    for (final conn in _conns.values) {
      _disposeConn(conn);
    }
    _conns.clear();
  }

  static void _ensureFallback(String channel) {
    final token = _token;
    if (token == null || token.isEmpty || channel.isEmpty) return;
    final existing = _conns[channel];
    if (existing != null && !existing.disposed) return;
    final conn = _ChannelConn(channel);
    _conns[channel] = conn;
    unawaited(_connectFallback(conn));
  }

  static Uri _fallbackWsUri(String baseUrl, String channel, String token) {
    final base = Uri.parse(baseUrl);
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    final name = Account.user.value?.name ?? Account.user.value?.username ?? 'User';
    return Uri(
      scheme: scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '/api/realtime/ws',
      queryParameters: {'channel': channel, 'token': token, 'name': name},
    );
  }

  static void _disposeConn(_ChannelConn conn) {
    conn.disposed = true;
    conn.ping?.cancel();
    conn.retry?.cancel();
    conn.sub?.cancel().catchError((Object _) {});
    try {
      conn.socket?.sink.close();
    } catch (_) {}
    conn.socket = null;
  }

  static Future<void> _connectFallback(_ChannelConn conn) async {
    final token = _token;
    if (conn.disposed || _usingAbly || token == null || token.isEmpty) return;
    final base = ServerRouter.active;
    final uri = _fallbackWsUri(base, conn.channel, token);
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
      if (conn.disposed || _usingAbly) {
        try {
          await ws.sink.close();
        } catch (_) {}
        return;
      }
      ServerRouter.reportSuccess(base);
      conn.socket = ws;
      conn.attempts = 0;
      connected.value = true;
      activeEngine.value = 'do';

      conn.ping?.cancel();
      conn.ping = Timer.periodic(const Duration(seconds: 30), (_) {
        if (conn.disposed || conn.socket != ws) return;
        try {
          ws.sink.add('ping');
        } catch (_) {}
      });

      conn.sub = ws.stream.listen(
        (raw) => _handleRawFallback(conn.channel, raw),
        onError: (_) => _scheduleReconnectFallback(conn),
        onDone: () => _scheduleReconnectFallback(conn),
        cancelOnError: false,
      );
    } catch (_) {
      ServerRouter.reportFailure(base);
      _scheduleReconnectFallback(conn);
    }
  }

  static void _handleRawFallback(String channel, dynamic raw) {
    try {
      final text = raw is String ? raw : utf8.decode(raw as List<int>);
      final j = jsonDecode(text);
      if (j is! Map<String, dynamic>) return;
      final ev = j['event'] as String? ?? '';
      if (ev.isEmpty || ev == 'pong') return;
      final payload = j['payload'] is Map
          ? Map<String, dynamic>.from(j['payload'] as Map)
          : <String, dynamic>{};
      final ts = (j['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;

      if (channel == 'presence:global') {
        if (ev == 'ws:ready') {
          final list = payload['online'];
          if (list is List) onlineIds.value = {for (final x in list) '$x'};
        } else if (ev == 'presence:join') {
          final uid = '${payload['userId'] ?? ''}';
          if (uid.isNotEmpty) onlineIds.value = {...onlineIds.value, uid};
        } else if (ev == 'presence:leave') {
          final uid = '${payload['userId'] ?? ''}';
          if (uid.isNotEmpty && onlineIds.value.contains(uid)) {
            onlineIds.value = {...onlineIds.value}..remove(uid);
          }
        }
      }
      events.add(RealtimeEvent(channel: channel, event: ev, payload: payload, ts: ts));
    } catch (_) {}
  }

  static void _scheduleReconnectFallback(_ChannelConn conn) {
    if (conn.disposed || _usingAbly) return;
    conn.ping?.cancel();
    conn.sub?.cancel().catchError((Object _) {});
    conn.socket = null;
    if (!_conns.values.any((c) => c.socket != null)) {
      connected.value = false;
      activeEngine.value = 'idle';
    }
    conn.retry?.cancel();
    final delayMs = (1200 * (1 << conn.attempts.clamp(0, 4))).clamp(1200, 20000);
    conn.attempts++;
    conn.retry = Timer(Duration(milliseconds: delayMs), () => unawaited(_connectFallback(conn)));
  }

  static Stream<RealtimeEvent> on(String channel) =>
      events.stream.where((e) => e.channel == channel);
}
