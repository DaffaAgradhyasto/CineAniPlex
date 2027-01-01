import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';

import '../account/account.dart';
import 'party.dart';
import 'realtime_hub.dart';

/// Your friends, requests both ways, and who you blocked.
class FriendLists {
  const FriendLists({this.friends = const [], this.incoming = const [], this.outgoing = const [], this.blocked = const []});
  final List<PartyProfile> friends; // online first
  final List<PartyProfile> incoming;
  final List<PartyProfile> outgoing;
  final List<PartyProfile> blocked;

  static const empty = FriendLists();

  Set<String> get blockedIds => {for (final b in blocked) b.id};
}

/// Friends and blocks for the signed-in account (once they've joined Party): kept current by
/// live updates on requests and blocks, and a 30 s refresh for friends' status.
class Friends {
  static final lists = ValueNotifier<FriendLists>(FriendLists.empty);
  static final _unsubs = <UnsubscribeFunc>[];
  static StreamSubscription<RealtimeEvent>? _wsSub;
  static StreamSubscription<RealtimeEvent>? _presSub;
  static String? _uid;
  static Timer? _poll;
  static Timer? _debounce;
  static bool _loading = false;
  static bool _again = false;

  static void start() {
    RealtimeHub.start();
    RealtimeHub.onlineIds.addListener(_applyLiveOnline);
    RealtimeHub.reconnectTick.addListener(refresh);
    Account.user.addListener(_userChanged);
    _userChanged();
  }

  static void _applyLiveOnline() {
    final live = RealtimeHub.onlineIds.value;
    final cur = lists.value;
    if (cur.friends.isEmpty) return;
    var changed = false;
    final updated = [
      for (final f in cur.friends)
        () {
          final isNowOn = live.contains(f.id);
          if (isNowOn && f.presence == 'offline') {
            changed = true;
            return PartyProfile(
              id: f.id,
              username: f.username,
              name: f.name,
              avatarUrl: f.avatarUrl,
              bannerUrl: f.bannerUrl,
              bio: f.bio,
              customStatus: f.customStatus,
              private: f.private,
              presence: 'online',
              activity: f.activity,
              joined: f.joined,
              lastSeen: f.lastSeen,
              role: f.role,
              group: f.group,
              relation: f.relation,
            );
          }
          if (!isNowOn && f.presence != 'offline') {
            changed = true;
            return PartyProfile(
              id: f.id,
              username: f.username,
              name: f.name,
              avatarUrl: f.avatarUrl,
              bannerUrl: f.bannerUrl,
              bio: f.bio,
              customStatus: f.customStatus,
              private: f.private,
              presence: 'offline',
              activity: f.activity,
              joined: f.joined,
              lastSeen: DateTime.now(),
              role: f.role,
              group: f.group,
              relation: f.relation,
            );
          }
          return f;
        }(),
    ]..sort(_onlineFirst);
    if (changed) {
      lists.value = FriendLists(friends: updated, incoming: cur.incoming, outgoing: cur.outgoing, blocked: cur.blocked);
    }
  }

  static void _userChanged() {
    final u = Account.user.value;
    final id = u != null && u.termsAt != null ? u.id : null;
    if (id == _uid) return;
    _uid = id;
    _stop();
    if (id == null) {
      lists.value = FriendLists.empty;
      return;
    }
    RealtimeHub.start();
    _wsSub = RealtimeHub.on('user:$id').listen((e) {
      if (e.event == 'friends:update') {
        _soon();
      } else if (e.event == 'sync:bell') {
        final k = '${e.payload['k'] ?? ''}';
        if (k.isEmpty || k == 'friends:update' || k == 'sync:item') _soon();
      }
    });
    _presSub = RealtimeHub.on('presence:global').listen((e) {
      if (e.event == 'presence:join' || e.event == 'presence:leave' || e.event == 'presence:update') {
        _applyLiveOnline();
      }
    });
    refresh();
    _poll = Timer.periodic(const Duration(seconds: 180), (_) {
      if (RealtimeHub.isChannelOpen('user:$id')) return;
      unawaited(refresh());
    });
  }

  static void _stop() {
    _poll?.cancel();
    _poll = null;
    _wsSub?.cancel();
    _wsSub = null;
    _presSub?.cancel();
    _presSub = null;
    for (final u in _unsubs) {
      u().catchError((Object _) {});
    }
    _unsubs.clear();
  }

  static void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), refresh);
  }

  static Future<void> refresh() async {
    if (_uid == null) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final j = await Account.pb.send('/api/cineaniplex/social/friends') as Map<String, dynamic>;
      List<PartyProfile> list(String k) => ((j[k] as List?) ?? const []).cast<Map<String, dynamic>>().map(PartyProfile.fromJson).toList();
      final friends = list('friends')..sort(_onlineFirst);
      lists.value = FriendLists(friends: friends, incoming: list('incoming'), outgoing: list('outgoing'), blocked: list('blocked'));
    } catch (_) {
      // keep what's showing; the next refresh tries again
    } finally {
      _loading = false;
      if (_again) {
        _again = false;
        unawaited(refresh());
      }
    }
  }

  static int _onlineFirst(PartyProfile a, PartyProfile b) {
    final ao = a.presence != 'offline', bo = b.presence != 'offline';
    if (ao != bo) return ao ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  /// Sends a request (or accepts theirs). [user] is an id or a username. Returns the new
  /// relation: "outgoing" or "friends".
  static Future<String> request(String user) => _act('request', user);
  static Future<String> accept(String user) => _act('accept', user);

  /// Declines, cancels or unfriends.
  static Future<String> remove(String user) => _act('remove', user);
  static Future<String> block(String user) => _act('block', user);
  static Future<String> unblock(String user) => _act('unblock', user);

  static Future<String> _act(String what, String user) async {
    final j = await Account.pb.send('/api/cineaniplex/social/$what', method: 'POST', body: {'user': user}) as Map<String, dynamic>;
    await refresh();
    return j['status'] as String? ?? '';
  }
}
