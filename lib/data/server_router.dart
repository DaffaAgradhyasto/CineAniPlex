// Permanent, tracked multi-provider automatic failover router for CineAniPlex.
// Kept separate from `server_config.dart` so CI secret injection never overwrites it.

const _primaryAccountServer = 'https://www.cineaniplex.my.id';
const _defaultAccountServers = <String>[
  _primaryAccountServer,
  'https://cineaniplex.netlify.app',
];

abstract final class ServerRouter {
  static const _cooldown = Duration(minutes: 5);
  static DateTime? _primaryDownUntil;
  static String _lastActive = _primaryAccountServer;
  static final listeners = <void Function(String)>[];

  static bool isPrimary(String url) => url.startsWith(_primaryAccountServer);

  static String get active {
    final downUntil = _primaryDownUntil;
    if (downUntil != null && DateTime.now().isBefore(downUntil) && _defaultAccountServers.length > 1) {
      return _defaultAccountServers[1];
    }
    return _primaryAccountServer;
  }

  static List<String> get ordered {
    final first = active;
    return [first, for (final s in _defaultAccountServers) if (s != first) s];
  }

  static void reportFailure(String url, {int? statusCode}) {
    final isRetryable = statusCode == null || statusCode == 429 || statusCode == 502 || statusCode == 503 || statusCode == 504;
    if (!isRetryable) return;
    if (url.startsWith(_primaryAccountServer)) {
      _primaryDownUntil = DateTime.now().add(_cooldown);
      _notify();
    }
  }

  static void reportSuccess(String url) {
    if (url.startsWith(_primaryAccountServer) && _primaryDownUntil != null) {
      _primaryDownUntil = null;
      _notify();
    }
  }

  static Future<T> runWithFailover<T>(
    Future<T> Function(String baseUrl) action, {
    int? Function(T result)? statusOf,
  }) async {
    final servers = ordered;
    Object? lastErr;
    for (var i = 0; i < servers.length; i++) {
      final base = servers[i];
      try {
        final res = await action(base);
        final code = statusOf?.call(res);
        if (code != null && (code == 429 || code == 502 || code == 503 || code == 504)) {
          reportFailure(base, statusCode: code);
          if (i < servers.length - 1) continue;
        } else if (code == null || (code >= 200 && code < 500)) {
          reportSuccess(base);
        }
        return res;
      } catch (e) {
        lastErr = e;
        reportFailure(base);
        if (i == servers.length - 1) rethrow;
      }
    }
    throw lastErr ?? StateError('No account server reachable');
  }

  static void _notify() {
    final cur = active;
    if (cur == _lastActive) return;
    _lastActive = cur;
    for (final fn in List.of(listeners)) {
      try {
        fn(cur);
      } catch (_) {}
    }
  }
}
