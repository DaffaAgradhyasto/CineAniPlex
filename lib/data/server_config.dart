// CineAniPlex server configuration — single public domain (cineaniplex.my.id)
// with automatic multi-provider failover (zero Cloudflare-only lock-in).

/// Primary public account/API server (no trailing slash).
const primaryAccountServer = 'https://www.cineaniplex.my.id';

/// Automatic failover servers tried when primary returns HTTP 429 (Error 1027), 5xx, or times out.
const accountServers = <String>[
  primaryAccountServer,
  'https://cineaniplex.netlify.app',
];

/// Active account server URL — always shows `cineaniplex.my.id` to users while transparently
/// failing over to backup infrastructure if Cloudflare rate-limits or goes down.
String get accountServer => ServerRouter.active;

/// Signed update manifest URLs, checked in order (100% free unlimited GitHub/jsDelivr CDN first).
const updateListAddresses = <String>[
  'https://cdn.jsdelivr.net/gh/DaffaAgradhyasto/CineAniPlex@main/public/latest.json',
  'https://raw.githubusercontent.com/DaffaAgradhyasto/CineAniPlex/main/public/latest.json',
  'https://www.cineaniplex.my.id/latest.json',
];

/// Lightweight automatic failover router with cooldown so requests never hammer a rate-limited host.
abstract final class ServerRouter {
  static const _cooldown = Duration(minutes: 5);
  static DateTime? _primaryDownUntil;
  static String _lastActive = primaryAccountServer;
  static final listeners = <void Function(String)>[];

  static String get active {
    final downUntil = _primaryDownUntil;
    if (downUntil != null && DateTime.now().isBefore(downUntil) && accountServers.length > 1) {
      return accountServers[1];
    }
    return primaryAccountServer;
  }

  static List<String> get ordered {
    final first = active;
    return [first, for (final s in accountServers) if (s != first) s];
  }

  static void reportFailure(String url, {int? statusCode}) {
    final isRetryable = statusCode == null || statusCode == 429 || statusCode == 502 || statusCode == 503 || statusCode == 504;
    if (!isRetryable) return;
    if (url.startsWith(primaryAccountServer)) {
      _primaryDownUntil = DateTime.now().add(_cooldown);
      _notify();
    }
  }

  static void reportSuccess(String url) {
    if (url.startsWith(primaryAccountServer) && _primaryDownUntil != null) {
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
