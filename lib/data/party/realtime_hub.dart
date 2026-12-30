import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../account/account.dart';
import '../net.dart';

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

/// Zero-delay WebSocket client backed by Cloudflare Durable Objects (`PartyHubDO`)
/// at `wss://www.cineaniplex.my.id/api/realtime/ws`.
///
/// Channels:
/// - `user:<userId>`     (DMs, typing, replies, friends, AccountSync)
/// - `presence:global`   (real-time online presence directory)
/// - `room:<roomId>`     (room chat, member updates, Watch Party sync, WebRTC signaling)
/// - `lounge:<loungeId>` (lounge chat, edits, moderation, member updates)
class RealtimeHub {
  static final events = StreamController<RealtimeEvent>.broadcast();
  static final onlineIds = ValueNotifier<Set<String>>(const {});
  static final connected = ValueNotifier<bool>(false);

  static final _conns = <String, _ChannelConn>{};
  static String? _uid;
  static String? _token;
  static bool _started = false;

  static Uri _wsUri(String channel, String token) {
    final base = Uri.parse(accountServer);
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    final name = Account.user.value?.name ?? Account.user.value?.username ?? 'User';
    return Uri(
      scheme: scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '/api/realtime/ws',
      queryParameters: {
        'channel': channel,
        'token': token,
        'name': name,
      },
    );
  }

  static void start() {
    if (_started) return;
    _started = true;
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
    closeAll();
    if (uid != null && token.isNotEmpty) {
      ensure('user:$uid');
      ensure('presence:global');
    }
  }

  static void ensure(String channel) {
    final token = _token;
    if (token == null || token.isEmpty || channel.isEmpty) return;
    final existing = _conns[channel];
    if (existing != null && !existing.disposed) return;
    final conn = _ChannelConn(channel);
    _conns[channel] = conn;
    unawaited(_connect(conn));
  }

  static void leave(String channel) {
    final conn = _conns.remove(channel);
    if (conn == null) return;
    _disposeConn(conn);
  }

  static void closeAll() {
    for (final conn in _conns.values) {
      _disposeConn(conn);
    }
    _conns.clear();
    onlineIds.value = const {};
    connected.value = false;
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

  static bool isChannelOpen(String channel) {
    final c = _conns[channel];
    return c != null && !c.disposed && c.socket != null;
  }

  /// Sends a low-latency JSON frame directly through the DO WebSocket relay.
  static bool send(String channel, String event, Map<String, dynamic> payload, {String? to}) {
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

  static Future<void> _connect(_ChannelConn conn) async {
    final token = _token;
    if (conn.disposed || token == null || token.isEmpty) return;
    final uri = _wsUri(conn.channel, token);
    try {
      final ws = kIsWeb
          ? await () async {
              final ch = WebSocketChannel.connect(uri);
              await ch.ready.timeout(const Duration(seconds: 12));
              return ch;
            }()
          : await withResilientHttp(() async {
              final ch = WebSocketChannel.connect(uri);
              await ch.ready.timeout(const Duration(seconds: 12));
              return ch;
            });
      if (conn.disposed) {
        try {
          await ws.sink.close();
        } catch (_) {}
        return;
      }
      conn.socket = ws;
      conn.attempts = 0;
      connected.value = true;

      conn.ping?.cancel();
      conn.ping = Timer.periodic(const Duration(seconds: 25), (_) {
        if (conn.disposed || conn.socket != ws) return;
        try {
          ws.sink.add('ping');
        } catch (_) {}
      });

      conn.sub = ws.stream.listen(
        (raw) => _handleRaw(conn.channel, raw),
        onError: (_) => _scheduleReconnect(conn),
        onDone: () => _scheduleReconnect(conn),
        cancelOnError: false,
      );
    } catch (_) {
      _scheduleReconnect(conn);
    }
  }

  static void _handleRaw(String channel, dynamic raw) {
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
          if (list is List) {
            onlineIds.value = {for (final x in list) '$x'};
          }
        } else if (ev == 'presence:join') {
          final uid = '${payload['userId'] ?? ''}';
          if (uid.isNotEmpty) {
            onlineIds.value = {...onlineIds.value, uid};
          }
        } else if (ev == 'presence:leave') {
          final uid = '${payload['userId'] ?? ''}';
          if (uid.isNotEmpty && onlineIds.value.contains(uid)) {
            onlineIds.value = {...onlineIds.value}..remove(uid);
          }
        }
      }

      events.add(RealtimeEvent(channel: channel, event: ev, payload: payload, ts: ts));
    } catch (_) {
      // Ignore malformed frame
    }
  }

  static void _scheduleReconnect(_ChannelConn conn) {
    if (conn.disposed) return;
    conn.ping?.cancel();
    conn.sub?.cancel().catchError((Object _) {});
    conn.socket = null;
    if (!_conns.values.any((c) => c.socket != null)) {
      connected.value = false;
    }
    conn.retry?.cancel();
    final delayMs = (600 * (1 << conn.attempts.clamp(0, 4))).clamp(600, 10000);
    conn.attempts++;
    conn.retry = Timer(Duration(milliseconds: delayMs), () => unawaited(_connect(conn)));
  }

  static Stream<RealtimeEvent> on(String channel) =>
      events.stream.where((e) => e.channel == channel);
}
