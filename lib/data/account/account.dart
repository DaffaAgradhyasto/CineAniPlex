import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../app_settings.dart';
import '../net.dart';
import '../server_config.dart';
import '../server_router.dart';
import 'roles.dart';

// The account server's address is this build's own and is not in the repository:
// see server_config.example.dart.
export '../server_config.dart' show accountServer;

class AccountUser {
  const AccountUser({
    required this.id,
    required this.email,
    required this.username,
    required this.name,
    required this.verified,
    this.bio = '',
    this.bannerUrl = '',
    this.private = false,
    this.dmsOff = false,
    this.hideActivity = false,
    this.onlineListHidden = false,
    this.statusMode = 'online',
    this.customStatus = '',
    this.termsAt,
    this.created,
    this.partyBanned = false,
    this.primaryRole = 'member',
    this.roles = const [],
    this.premiumUntil = 0,
    this.ageOverrideDays = 0,
    this.permissions = const {},
  });
  final String id;
  final String email;
  final String username;
  final String name;
  final bool verified;

  // Party profile
  final String bio;
  final String bannerUrl;
  final bool private; // nobody else can add me; only friends see bio, banner, status line and activity
  final bool dmsOff; // nobody can message (otherwise friends can)
  final bool hideActivity; // don't show what I'm watching
  final bool onlineListHidden; // left out of Party's online list (private or not)
  final String statusMode; // online, idle, dnd, invisible
  final String customStatus;
  final DateTime? termsAt; // Party rules accepted
  final DateTime? created;
  final bool partyBanned; // removed from Party by an admin

  // 110-Role RBAC & Developer Control
  final String primaryRole;
  final List<String> roles;
  final int premiumUntil;
  final int ageOverrideDays;
  final Map<String, dynamic> permissions;

  bool get isDeveloper =>
      permissions['all_access'] == true ||
      primaryRole == 'developer' ||
      CineRoles.isDeveloperIdentity(email, username);

  bool can(String perm) => isDeveloper || permissions[perm] == true;

  bool get canBypassPartyAge => can('bypass_party_age');
  bool get canManageUsers => can('manage_users') || can('manage_roles');
  bool get canManageUpdates => can('manage_updates');
  bool get hasPremium => isDeveloper || can('premium_features') || premiumUntil > DateTime.now().millisecondsSinceEpoch;
  RoleDef? get primaryRoleDef => CineRoles.byId(primaryRole);
}

/// Sign-up, sign-in and sign-out. The session is kept on the device; the profile (display
/// name, avatar) follows the account.
class Account {
  static late final PocketBase pb;
  static final user = ValueNotifier<AccountUser?>(null);
  static final deviceBanned = ValueNotifier<bool>(false);
  static final deviceMuted = ValueNotifier<bool>(false);
  static Timer? _heartbeatTimer;
  static Timer? _refreshTimer;
  static Future<bool>? _refreshInFlight;
  static const _key = 'cineaniplex.auth';
  static const _deviceIdKey = 'device.install_id';
  static const _deepLink = MethodChannel('cineaniplex/deep_link');
  static bool _deepLinkBound = false;
  static bool _pulling = false;
  static Timer? _pushTimer;

  static Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    pb = PocketBase(
      accountServer,
      // gets through even where the local DNS won't answer for the server's name,
      // and never leaks a Cloudflare-signed JWT 401 from a failover host.
      httpClientFactory: () => _CineAuthClient(resilientClient()),
      authStore: AsyncAuthStore(
        save: (data) => prefs.setString(_key, data),
        initial: prefs.getString(_key),
        clear: () => prefs.remove(_key),
      ),
    );
    _fromStore();
    pb.authStore.onChange.listen((_) => _fromStore());
    ServerRouter.listeners.add((url) => pb.baseURL = url);
    for (final s in [AppSettings.displayName, AppSettings.avatarUrl, AppSettings.avatarLabel]) {
      s.addListener(_schedulePush);
    }
    // Refresh the saved session on primary only; never wipe login on failover/offline/403/404.
    if (pb.authStore.isValid) {
      unawaited(_silentRefresh(clearOnPrimary401: false));
    }
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(hours: 6), (_) {
      if (pb.authStore.token.isNotEmpty && _jwtExpiresWithin(pb.authStore.token, const Duration(days: 10))) {
        unawaited(_silentRefresh(clearOnPrimary401: false));
      }
    });
    _bindDeepLinks();
  }

  static bool _jwtExpiresWithin(String token, Duration window) {
    final parts = token.split('.');
    if (parts.length != 3) return false;
    try {
      final norm = base64Url.normalize(parts[1]);
      final payload = json.decode(utf8.decode(base64Url.decode(norm)));
      if (payload is! Map || payload['exp'] is! num) return false;
      final expMs = (payload['exp'] as num).toInt() * 1000;
      return expMs - DateTime.now().millisecondsSinceEpoch <= window.inMilliseconds;
    } catch (_) {
      return false;
    }
  }

  /// Single-flight silent JWT refresh pinned to [primaryAccountServer].
  /// Returns true if a valid token is now stored.
  static Future<bool> _silentRefresh({bool clearOnPrimary401 = false}) {
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    final token = pb.authStore.token;
    if (token.isEmpty) return Future.value(false);
    final f = () async {
      final client = resilientClient();
      try {
        final res = await client
            .post(
              Uri.parse('$primaryAccountServer/api/collections/users/auth-refresh'),
              headers: {
                'Authorization': token,
                'Content-Type': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) {
          final j = json.decode(res.body) as Map<String, dynamic>;
          final nextTok = j['token'] as String?;
          final rec = j['record'];
          if (nextTok != null && nextTok.isNotEmpty && rec is Map) {
            pb.authStore.save(nextTok, RecordModel.fromJson(Map<String, dynamic>.from(rec)));
            ServerRouter.reportSuccess(primaryAccountServer);
            return true;
          }
          return false;
        }
        if (res.statusCode == 401 && clearOnPrimary401) {
          pb.authStore.clear();
          return false;
        }
        if (res.statusCode == 429 || res.statusCode >= 500) {
          ServerRouter.reportFailure(primaryAccountServer, statusCode: res.statusCode);
        }
        return false;
      } catch (_) {
        return false;
      } finally {
        client.close();
        _refreshInFlight = null;
      }
    }();
    _refreshInFlight = f;
    return f;
  }

  /// Listens for `cineaniplex://auth?code=...` deep links returned from Google OAuth on mobile.
  static void _bindDeepLinks() {
    if (_deepLinkBound || kIsWeb) return;
    _deepLinkBound = true;
    _deepLink.setMethodCallHandler((call) async {
      if (call.method == 'onLink' && call.arguments is String) {
        await _handleAuthDeepLink(call.arguments as String);
      }
    });
    unawaited(
      _deepLink.invokeMethod<String>('getInitialLink').then((link) {
        if (link != null && link.isNotEmpty) unawaited(_handleAuthDeepLink(link));
      }).catchError((Object _) {}),
    );
  }

  static Future<void> _handleAuthDeepLink(String raw) async {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme.toLowerCase() != 'cineaniplex') return;
    if (uri.host.toLowerCase() == 'auth') {
      final code = uri.queryParameters['code'] ?? '';
      if (code.isNotEmpty) {
        await exchangeGoogleCode(code);
      }
    }
  }

  /// Exchanges a short-lived Google OAuth handoff code from the Worker for a JWT + user record.
  static Future<bool> exchangeGoogleCode(String code) async {
    final client = resilientClient();
    try {
      final res = await ServerRouter.runWithFailover(
        (base) => client
            .post(
              Uri.parse('$base/api/auth/google/exchange'),
              headers: {'Content-Type': 'application/json'},
              body: json.encode({'code': code}),
            )
            .timeout(const Duration(seconds: 15)),
        statusOf: (r) => r.statusCode,
      );
      if (res.statusCode != 200) return false;
      final j = json.decode(res.body) as Map<String, dynamic>;
      final token = j['token'] as String?;
      final rec = j['record'];
      if (token == null || token.isEmpty || rec is! Map) return false;
      pb.authStore.save(token, RecordModel.fromJson(Map<String, dynamic>.from(rec)));
      _fromStore();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// Polls a TV QR Google OAuth session until signed in.
  static Future<bool> pollGoogleTv(String session) async {
    final client = resilientClient();
    try {
      final res = await ServerRouter.runWithFailover(
        (base) => client
            .get(Uri.parse('$base/api/auth/google/poll?session=${Uri.encodeComponent(session)}'))
            .timeout(const Duration(seconds: 10)),
        statusOf: (r) => r.statusCode,
      );
      if (res.statusCode != 200) return false;
      final j = json.decode(res.body) as Map<String, dynamic>;
      if (j['status'] != 'done') return false;
      final token = j['token'] as String?;
      final rec = j['record'];
      if (token == null || token.isEmpty || rec is! Map) return false;
      pb.authStore.save(token, RecordModel.fromJson(Map<String, dynamic>.from(rec)));
      _fromStore();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// Takes up the session saved now (another profile's is in place): signed in as it, or
  /// signed out when it has none.
  static Future<void> reload() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null || raw.isEmpty) {
      if (pb.authStore.isValid || pb.authStore.token.isNotEmpty) pb.authStore.clear();
      _fromStore();
      return;
    }
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final r = j['record'] ?? j['model'];
      pb.authStore.save('${j['token'] ?? ''}', r is Map ? RecordModel.fromJson(Map<String, dynamic>.from(r)) : null);
    } catch (_) {
      pb.authStore.clear();
    }
    _fromStore();
  }

  static bool get signedIn => user.value != null;

  static void _fromStore() {
    final r = pb.authStore.isValid ? pb.authStore.record : null;
    if (r == null) {
      user.value = null;
      return;
    }
    final rawRoles = r.data['roles'];
    final rawPerms = r.data['permissions'];
    user.value = AccountUser(
      id: r.id,
      email: r.getStringValue('email'),
      username: r.getStringValue('username'),
      name: r.getStringValue('name'),
      verified: r.getBoolValue('verified'),
      bio: r.getStringValue('bio'),
      bannerUrl: r.getStringValue('bannerUrl'),
      private: r.getStringValue('visibility') == 'private',
      dmsOff: r.getStringValue('dmPolicy') == 'nobody',
      hideActivity: r.getBoolValue('hideActivity'),
      onlineListHidden: r.getStringValue('onlineList') == 'hide',
      statusMode: r.getStringValue('statusMode').isEmpty ? 'online' : r.getStringValue('statusMode'),
      customStatus: r.getStringValue('customStatus'),
      termsAt: DateTime.tryParse(r.getStringValue('termsAt')),
      created: DateTime.tryParse(r.getStringValue('created')),
      partyBanned: r.getBoolValue('partyBanned'),
      primaryRole: r.getStringValue('primaryRole').isEmpty ? 'member' : r.getStringValue('primaryRole'),
      roles: rawRoles is List ? rawRoles.map((e) => '$e').toList() : const [],
      premiumUntil: r.getIntValue('premiumUntil'),
      ageOverrideDays: r.getIntValue('ageOverrideDays'),
      permissions: rawPerms is Map ? Map<String, dynamic>.from(rawPerms) : const {},
    );
    // the account's profile is the one shown in the app
    _pulling = true;
    final name = r.getStringValue('name');
    final avatar = r.getStringValue('avatarUrl');
    final label = r.getStringValue('avatarLabel');
    if (name.isNotEmpty) AppSettings.displayName.set(name);
    if (avatar.isNotEmpty) {
      AppSettings.avatarUrl.set(avatar);
      AppSettings.avatarLabel.set(label.isEmpty ? null : label);
    }
    _pulling = false;
  }

  /// Profile edits made in the app go up to the account.
  static void _schedulePush() {
    if (_pulling || !signedIn) return;
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(milliseconds: 600), () async {
      final u = user.value;
      if (u == null) return;
      try {
        final r = await pb.collection('users').update(u.id, body: {
          'name': AppSettings.displayName.value,
          'avatarUrl': AppSettings.avatarUrl.value ?? '',
          'avatarLabel': AppSettings.avatarLabel.value ?? '',
        });
        pb.authStore.save(pb.authStore.token, r);
      } catch (_) {}
    });
  }

  static Future<void> signIn(String identity, String password) =>
      pb.collection('users').authWithPassword(identity.trim().toLowerCase(), password);

  /// Creates the account with the profile already set up on this device, then signs in.
  static Future<void> register({required String email, required String username, required String name, required String password}) async {
    final local = AppSettings.displayName.value;
    await pb.collection('users').create(body: {
      'email': email.trim().toLowerCase(),
      'username': username.trim().toLowerCase(),
      'name': name.trim().isNotEmpty ? name.trim() : (local == 'Guest' ? username.trim() : local),
      'password': password,
      'passwordConfirm': password,
      'emailVisibility': false,
      'avatarUrl': AppSettings.avatarUrl.value ?? '',
      'avatarLabel': AppSettings.avatarLabel.value ?? '',
    });
    await signIn(email, password);
  }

  /// Saves Party profile fields (bio, bannerUrl, visibility, dmPolicy, hideActivity, onlineList, statusMode,
  /// customStatus, avatarUrl) on the account. Throws when the server refuses, e.g. a bad image link.
  static Future<void> updateProfile(Map<String, dynamic> body) async {
    final u = user.value;
    if (u == null) return;
    final r = await pb.collection('users').update(u.id, body: body);
    pb.authStore.save(pb.authStore.token, r);
  }

  /// Fetches the account again (after the server changed something on it).
  static Future<void> refresh() async {
    if (pb.authStore.isValid) await pb.collection('users').authRefresh();
  }

  /// Forgot password, step 1: emails a 6-digit code if the email or username has an account.
  static Future<void> requestPasswordReset(String identity) =>
      pb.send('/api/cineaniplex/reset/request', method: 'POST', body: {'login': identity.trim().toLowerCase()});

  /// Step 2: sets the new password with the emailed code, then signs in with it.
  static Future<void> resetPassword(String identity, String code, String password) async {
    await pb.send('/api/cineaniplex/reset/confirm', method: 'POST', body: {'login': identity.trim().toLowerCase(), 'code': code.trim(), 'password': password});
    await signIn(identity, password);
  }

  /// Changes the password (other devices get signed out), then signs in again here.
  static Future<void> changePassword(String current, String next) async {
    final u = user.value;
    if (u == null) return;
    await pb.collection('users').update(u.id, body: {'oldPassword': current, 'password': next, 'passwordConfirm': next});
    await signIn(u.email, next);
  }

  /// Deletes the account for good once the password checks out. Leaves any party room first (a
  /// room's owner can't be deleted while it's theirs; it passes to the next member, or closes).
  /// Friends, messages, synced data and the party profile go with the account on the server.
  /// Null once it's gone; otherwise why not.
  static Future<String?> deleteAccount(String password) async {
    final u = user.value;
    if (u == null) return null;
    try {
      await pb.collection('users').authWithPassword(u.email.isNotEmpty ? u.email : u.username, password);
    } catch (e) {
      return e is ClientException && e.statusCode == 400 ? "That password isn't right." : describe(e);
    }
    try {
      await pb.send('/api/cineaniplex/rooms/leave', method: 'POST');
    } catch (_) {}
    try {
      await pb.collection('users').delete(u.id);
    } catch (e) {
      return describe(e);
    }
    signOut();
    return null;
  }

  /// Back to a guest profile on this device.
  static void signOut() {
    pb.authStore.clear();
    _pulling = true;
    AppSettings.displayName.set('Guest');
    AppSettings.avatarUrl.set(null);
    AppSettings.avatarLabel.set(null);
    _pulling = false;
  }

  /// Null when the username can be taken; otherwise why not ("taken", "reserved", "invalid").
  static Future<String?> usernameProblem(String name) async {
    final n = name.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(n)) return 'invalid';
    final client = resilientClient();
    try {
      final r = await client.get(Uri.parse('$accountServer/api/cineaniplex/username/${Uri.encodeComponent(n)}')).timeout(const Duration(seconds: 15));
      final j = json.decode(r.body) as Map<String, dynamic>;
      return j['available'] == true ? null : (j['reason'] as String? ?? 'taken');
    } catch (_) {
      return 'unknown'; // can't check right now; the server still refuses duplicates on sign-up
    } finally {
      client.close();
    }
  }

  /// A plain-language message for a failed request.
  static String describe(Object e, {bool signingIn = false}) {
    if (e is! ClientException) return 'Something went wrong. Try again.';
    if (e.statusCode == 0) return "Can't reach the server. Check your connection.";
    if (e.statusCode == 429) return 'Too many attempts. Wait a minute and try again.';
    final data = (e.response['data'] as Map?) ?? const {};
    String? code(String field) => ((data[field] as Map?)?['code']) as String?;
    switch (code('username')) {
      case 'validation_not_unique':
        return 'That username is taken.';
      case 'validation_reserved':
        return "That username isn't available.";
      case null:
        break;
      default:
        return 'Usernames are 3–20 characters: letters, numbers, _ and .';
    }
    switch (code('email')) {
      case 'validation_not_unique':
        return 'An account already uses that email.';
      case null:
        break;
      default:
        return 'Enter a valid email address.';
    }
    if (code('oldPassword') != null) return 'Your current password is wrong.';
    if (code('password') != null) return 'Passwords need at least 8 characters.';
    if (signingIn && e.statusCode == 400) return 'Wrong email, username or password.';
    if (e.statusCode == 401 && signedIn) {
      return tr('Session reconnecting. Please try again.');
    }
    final msg = e.response['message'];
    return msg is String && msg.isNotEmpty ? msg : 'Something went wrong. Try again.';
  }

  /// Registers this client with the Super Developer Admin Portal (/api/device/heartbeat)
  /// so online devices, bans, and mutes are enforced live across every platform.
  static Future<void> startHeartbeat() async {
    _heartbeatTimer?.cancel();
    await _sendHeartbeat();
    _heartbeatTimer = Timer.periodic(const Duration(minutes: 15), (_) => unawaited(_sendHeartbeat()));
  }

  static Future<void> _sendHeartbeat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var deviceId = prefs.getString(_deviceIdKey) ?? '';
      if (deviceId.isEmpty) {
        deviceId = 'dev_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
        await prefs.setString(_deviceIdKey, deviceId);
      }
      final label = user.value?.username.isNotEmpty == true ? '@${user.value!.username}' : AppSettings.displayName.value;
      final client = resilientClient();
      final base = accountServer;
      try {
        final res = await client
            .post(
              Uri.parse('$base/api/device/heartbeat'),
              headers: {'Content-Type': 'application/json'},
              body: json.encode({
                'deviceId': deviceId,
                'label': label,
                'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
                'appVersion': '1.7.1',
              }),
            )
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 429 || res.statusCode >= 500) {
          ServerRouter.reportFailure(base, statusCode: res.statusCode);
        } else if (res.statusCode == 200) {
          ServerRouter.reportSuccess(base);
          final j = json.decode(res.body) as Map<String, dynamic>;
          deviceBanned.value = j['banned'] == true;
          deviceMuted.value = j['muted'] == true;
        }
      } finally {
        client.close();
      }
    } catch (_) {}
  }
}

/// Keeps authenticated PocketBase calls rock-solid across failover:
/// - Never lets a failover server without the matching JWT secret return a bogus "Sign in first." 401
///   (immediately retries on [primaryAccountServer]).
/// - Never drops a logged-in user on a transient 401: attempts one silent refresh and retries once.
class _CineAuthClient extends http.BaseClient {
  _CineAuthClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final hasAuth = request.headers.keys.any((k) => k.toLowerCase() == 'authorization' && (request.headers[k]?.isNotEmpty ?? false));
    final path = request.url.path;
    final isAuthEndpoint = path.contains('/auth-refresh') || path.contains('/auth-with-password') || path.contains('/api/auth/');
    final canRetry = request is http.Request;
    final savedBody = canRetry ? request.bodyBytes : null;
    final savedHeaders = Map<String, String>.from(request.headers);

    final res = await _inner.send(request);
    if (res.statusCode != 401 || !hasAuth || isAuthEndpoint || !canRetry) {
      return res;
    }

    // Drain original 401 response body before retrying.
    await res.stream.drain<void>().catchError((Object _) {});

    // 1. If we hit a failover host whose JWT secret may differ from primary, retry on primary first.
    final origBase = '${request.url.scheme}://${request.url.authority}';
    if (!ServerRouter.isPrimary(origBase)) {
      final primaryUri = Uri.parse(primaryAccountServer).replace(
        path: request.url.path,
        query: request.url.hasQuery ? request.url.query : null,
      );
      final retryReq = http.Request(request.method, primaryUri)
        ..headers.addAll(savedHeaders)
        ..bodyBytes = savedBody!;
      final retryRes = await _inner.send(retryReq);
      if (retryRes.statusCode != 401 && retryRes.statusCode < 500) {
        ServerRouter.reportSuccess(primaryAccountServer);
        return retryRes;
      }
      if (retryRes.statusCode != 401) return retryRes;
      await retryRes.stream.drain<void>().catchError((Object _) {});
    }

    // 2. Try one single-flight silent token refresh on primary, then replay once.
    final refreshed = await Account._silentRefresh(clearOnPrimary401: false);
    final freshToken = Account.pb.authStore.token;
    if (refreshed && freshToken.isNotEmpty) {
      final replayUri = Uri.parse(primaryAccountServer).replace(
        path: request.url.path,
        query: request.url.hasQuery ? request.url.query : null,
      );
      final replayReq = http.Request(request.method, replayUri)
        ..headers.addAll(savedHeaders)
        ..headers['Authorization'] = freshToken
        ..bodyBytes = savedBody!;
      return _inner.send(replayReq);
    }

    // Replay original once on primary so caller gets accurate response instead of stale failover 401.
    final finalUri = Uri.parse(primaryAccountServer).replace(
      path: request.url.path,
      query: request.url.hasQuery ? request.url.query : null,
    );
    final finalReq = http.Request(request.method, finalUri)
      ..headers.addAll(savedHeaders)
      ..bodyBytes = savedBody!;
    return _inner.send(finalReq);
  }

  @override
  void close() => _inner.close();
}
