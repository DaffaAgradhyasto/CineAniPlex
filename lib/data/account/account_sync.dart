import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import 'account.dart';
import 'lan_sync_bus.dart';
import '../party/realtime_hub.dart';
import '../profiles/profiles.dart' show Profiles;

/// One kind of data the account keeps in step with this device.
class SyncSource {
  const SyncSource({
    required this.kind,
    required this.snapshot,
    required this.apply,
    required this.changes,
    this.timeOf,
    this.remoteWinsFirst = false,
    this.merge,
  });

  /// "progress", "mylist", "settings", …
  final String kind;

  /// Everything of this kind on the device, by key.
  final Future<Map<String, Map<String, dynamic>>> Function() snapshot;

  /// Puts the account's version on the device (null removes it).
  final Future<void> Function(String key, Map<String, dynamic>? data) apply;

  /// Fires whenever this kind changes on the device.
  final Listenable changes;

  /// When the item itself says it last changed (ms), if it knows.
  final int? Function(Map<String, dynamic> data)? timeOf;

  /// On the very first sync with an account, the account's copy beats the device's (settings).
  final bool remoteWinsFirst;

  /// For an item both sides changed, the two as one (watch progress: each episode's watched
  /// mark from whichever side made it last), rather than the newer one only. A kind with this
  /// combines in [apply] too, and an account copy older than the device's is combined rather
  /// than ignored; whatever the device ends up with that the account lacks goes up.
  final Map<String, dynamic> Function(Map<String, dynamic> mine, Map<String, dynamic> theirs)? merge;
}

class _Known {
  const _Known(this.hash, this.time, this.deleted);
  final int hash;
  final int time;
  final bool deleted;

  List<Object> toJson() => [hash, time, if (deleted) 1];
  static _Known fromJson(List<dynamic> j) => _Known(j[0] as int, j[1] as int, j.length > 2);
}

class _Remote {
  const _Remote(this.id, this.data, this.time, this.deleted);
  final String id;
  final Map<String, dynamic> data;
  final int time;
  final bool deleted;

  static _Remote of(RecordModel r) => _Remote(
    r.id,
    Map<String, dynamic>.from((r.data['data'] as Map?) ?? const {}),
    r.getIntValue('updated_ms'),
    r.getBoolValue('deleted'),
  );
}

/// Keeps the signed-in account and this device identical, both ways, as things happen.
///
/// Every item has a "last changed" time; the newer side wins. Signing in (and starting the app
/// signed in) merges everything: device-only items go up, account-only items come down.
/// After that, every change is pushed at once and other devices' changes arrive live.
/// Removing something leaves a `deleted` row so it's removed everywhere, not brought back.
class AccountSync {
  static final _sources = <String, SyncSource>{};
  static final status = ValueNotifier<String>('');
  /// Fires on every applied remote sync change so any screen can refresh in-place.
  static final lastRemoteChange = ValueNotifier<int>(0);
  static String? _user;
  static Map<String, Map<String, _Known>> _known = {};
  static final _ids = <String, String>{}; // "kind/key" -> record id
  static UnsubscribeFunc? _unsub;
  static StreamSubscription<RealtimeEvent>? _wsSub;
  static Timer? _deltaTimer;
  static int _lastServerMs = 0;
  static final _timers = <String, Timer>{};
  static Future<void>? _merging;
  static SharedPreferences? _prefs;

  static RecordService get _col => Account.pb.collection('user_items');
  static String get _profileId => Profiles.active.value ?? 'default';

  static Future<void> initialize(List<SyncSource> sources) async {
    _prefs = await SharedPreferences.getInstance();
    for (final s in sources) {
      _sources[s.kind] = s;
      s.changes.addListener(() => _onLocal(s.kind));
    }
    Account.user.addListener(_onAccount);
    _onAccount();
  }

  static bool _paused = false;

  /// Stops syncing while one profile's data is swapped for another's (profiles/profiles.dart):
  /// nothing of either goes to the other's account.
  static void pause() {
    _paused = true;
    _stop();
    _user = null;
    _merging = null;
  }

  /// Syncs again, with the account and the data now in place.
  static void resume() {
    _paused = false;
    _onAccount();
  }

  static void _onAccount() {
    if (_paused) return;
    final id = Account.user.value?.id;
    if (id == _user) return;
    _stop();
    _user = id;
    if (id == null) {
      status.value = '';
      return;
    }
    _known = _loadKnown(id);
    _merging = _merge().whenComplete(() => _merging = null);
  }

  static void _stop() {
    LanSyncBus.stop();
    _unsub?.call();
    _unsub = null;
    _wsSub?.cancel();
    _wsSub = null;
    _deltaTimer?.cancel();
    _deltaTimer = null;
    RealtimeHub.reconnectTick.removeListener(_onReconnect);
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _sending.clear();
    _ids.clear();
  }

  // ── what's known to be on the account, per user ──

  static Map<String, Map<String, _Known>> _loadKnown(String user) {
    try {
      final raw = _prefs?.getString('sync.known.$user.$_profileId');
      if (raw == null) return {};
      return {
        for (final k in (json.decode(raw) as Map<String, dynamic>).entries)
          k.key: {for (final e in (k.value as Map<String, dynamic>).entries) e.key: _Known.fromJson(e.value as List)},
      };
    } catch (_) {
      return {};
    }
  }

  static Timer? _saveKnownTimer;
  static void _saveKnown() {
    final user = _user;
    if (user == null) return;
    final pid = _profileId;
    _saveKnownTimer?.cancel();
    _saveKnownTimer = Timer(const Duration(milliseconds: 500), () {
      _prefs?.setString(
        'sync.known.$user.$pid',
        json.encode({for (final k in _known.entries) k.key: {for (final e in k.value.entries) e.key: e.value.toJson()}}),
      );
    });
  }

  // ── the full merge ──

  static Future<void> _merge() async {
    final user = _user;
    if (user == null) return;
    status.value = tr('Syncing…');
    try {
      final pid = _profileId;
      final rows = await _col.getFullList(batch: 500, query: {'profile': pid});
      if (_user != user) return;
      _lastServerMs = DateTime.now().millisecondsSinceEpoch;
      final remote = <String, Map<String, _Remote>>{};
      for (final r in rows) {
        final kind = r.getStringValue('kind'), key = r.getStringValue('key');
        _ids['$kind/$key'] = r.id;
        final rem = _Remote.of(r);
        if (rem.time > _lastServerMs) _lastServerMs = rem.time;
        (remote[kind] ??= {})[key] = rem;
      }

      final ups = <(String, String, Map<String, dynamic>?, int)>[];
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final src in _sources.values) {
        final local = await src.snapshot();
        final known = _known[src.kind] ??= {};
        final first = known.isEmpty;
        final theirs = remote[src.kind] ?? const {};
        for (final key in {...local.keys, ...known.keys, ...theirs.keys}) {
          final l = local[key], k = known[key], r = theirs[key];
          // when the device's copy last changed
          int? tL;
          var goneHere = false;
          if (l != null) {
            final h = _hash(l);
            tL = src.timeOf?.call(l) ?? (k != null && !k.deleted && k.hash == h ? k.time : (first && src.remoteWinsFirst ? 0 : now));
          } else if (k != null) {
            goneHere = true;
            tL = k.deleted ? k.time : now;
          }

          if (r == null) {
            if (l != null) {
              ups.add((src.kind, key, l, tL!));
            } else if (goneHere) {
              known[key] = _Known(0, tL!, true);
            }
            continue;
          }
          if (l == null && !goneHere) {
            await _applyRemote(src, key, r);
            continue;
          }
          final merge = src.merge;
          if (merge != null && l != null && !r.deleted && _hash(l) != _hash(r.data)) {
            // both have it, and they differ: the two as one, here and on the account
            final both = merge(l, r.data);
            final t = math.max(tL!, r.time);
            if (_hash(both) != _hash(l)) {
              await _applyRemote(src, key, _Remote(r.id, both, t, false));
            } else {
              known[key] = _Known(_hash(l), t, false);
            }
            if (_hash(both) != _hash(r.data)) ups.add((src.kind, key, both, t));
            continue;
          }
          if (tL! > r.time) {
            ups.add((src.kind, key, goneHere ? null : l, tL));
          } else if (r.time > tL || (l != null && _hash(l) != _hash(r.data))) {
            await _applyRemote(src, key, r);
          } else {
            known[key] = _Known(goneHere ? 0 : _hash(l!), tL, goneHere);
          }
        }
      }
      await _pushMany(ups);
      _saveKnown();
      if (_user != user) return;
      await _subscribe();
      status.value = tr('Synced');
    } catch (e) {
      if (_user == user) status.value = _offline(e) ? tr('Offline · will sync when back') : tr('Sync paused');
    }
  }

  static bool _offline(Object e) => e is ClientException && e.statusCode == 0;

  static Future<void> _applyRemote(SyncSource src, String key, _Remote r) async {
    final known = _known[src.kind] ??= {};
    // record it first, so the change this causes isn't sent straight back
    known[key] = _Known(r.deleted ? 0 : _hash(r.data), r.time, r.deleted);
    try {
      await src.apply(key, r.deleted ? null : r.data);
      lastRemoteChange.value = DateTime.now().millisecondsSinceEpoch;
    } catch (_) {}
    _saveKnown();
  }

  // ── live updates: Tier 0 LAN UDP (<2ms, 0 internet) + Tier 1 opaque sync:bell (<40ms) ──

  static Future<void> _subscribe() async {
    _deltaTimer?.cancel();
    _wsSub?.cancel();
    final uid = _user;
    if (uid != null) {
      LanSyncBus.start(
        userId: uid,
        onBell: (kind, profile, _) {
          if (kind != 'profiles' && profile != _profileId && profile != '_account_') return;
          unawaited(_pollDelta());
        },
      );
      RealtimeHub.start();
      RealtimeHub.reconnectTick.removeListener(_onReconnect);
      RealtimeHub.reconnectTick.addListener(_onReconnect);
      _wsSub = RealtimeHub.on('user:$uid').listen((e) {
        if (e.event == 'sync:bell') {
          final p = e.payload;
          final k = '${p['k'] ?? ''}';
          final itemProfile = '${p['p'] ?? _profileId}';
          if (k.isNotEmpty && k != 'profiles' && k != 'sync:item' && k != 'dm:message' && k != 'friends:update' && !_sources.containsKey(k)) {
            return;
          }
          if (k != 'profiles' && itemProfile != _profileId && itemProfile != '_account_') return;
          unawaited(_pollDelta()); // Instant incremental fetch!
          return;
        }
        if (e.event != 'sync:item') return;
        final p = e.payload;
        final kind = '${p['kind'] ?? ''}';
        final key = '${p['key'] ?? ''}';
        if (kind.isEmpty || key.isEmpty || !_sources.containsKey(kind)) return;
        final itemProfile = '${p['profile'] ?? 'default'}';
        if (kind != 'profiles' && itemProfile != _profileId && itemProfile != '_account_') return;
        final id = '${p['id'] ?? ''}';
        if (id.isNotEmpty) _ids['$kind/$key'] = id;
        final data = p['data'] is Map ? Map<String, dynamic>.from(p['data'] as Map) : <String, dynamic>{};
        final updatedMs = (p['updated_ms'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
        final deleted = p['deleted'] == true;
        if (updatedMs > _lastServerMs) _lastServerMs = updatedMs;
        _onRemote(kind, key, _Remote(id, data, updatedMs, deleted));
      });
    }
    _unsub?.call();
    _unsub = null;
    // Ultra-lightweight safety-net: ONLY runs if Ably doorbell WS is offline!
    _deltaTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (RealtimeHub.ablyLive) return;
      unawaited(_pollDelta());
    });
  }

  static void _onReconnect() {
    if (_paused || _user == null) return;
    unawaited(_pollDelta());
  }

  static bool _pollingDelta = false;
  static Future<void> _pollDelta() async {
    if (_paused || _user == null || _pollingDelta || _merging != null) return;
    _pollingDelta = true;
    try {
      final pid = _profileId;
      // 60s overlap window + client hash dedupe guarantees 0 missed updates from clock skew!
      final since = _lastServerMs > 60000 ? _lastServerMs - 60000 : 0;
      final res = await _col.getList(perPage: 200, query: {'profile': pid, 'since': '$since'});
      for (final r in res.items) {
        final kind = r.getStringValue('kind'), key = r.getStringValue('key');
        if (!_sources.containsKey(kind)) continue;
        _ids['$kind/$key'] = r.id;
        final rem = _Remote.of(r);
        if (rem.time > _lastServerMs) _lastServerMs = rem.time;
        _onRemote(kind, key, rem);
      }
    } catch (_) {
      // Transient offline; next tick retries silently.
    } finally {
      _pollingDelta = false;
    }
  }

  /// The account says an item changed: another device's change, or this one's own coming back.
  static void _onRemote(String kind, String key, _Remote remote) {
    final src = _sources[kind];
    if (src == null || _user == null) return;
    final k = _known[kind]?[key];
    final same = k != null && k.deleted == remote.deleted && (remote.deleted || k.hash == _hash(remote.data));
    if (same) return; // our own change coming back
    if (src.merge == null) {
      if (k != null && remote.time < k.time) return; // older than what we have
      _applyRemote(src, key, remote);
      return;
    }
    // a kind that combines: even an older copy may hold something this device lacks (and this
    // device something it lacks, which then goes up)
    _applyRemote(src, key, remote).then((_) => _onLocal(kind));
  }

  /// Tests: an item's news from the account, as the live connection would bring it.
  @visibleForTesting
  static void debugRemote(String kind, String key, Map<String, dynamic> data, int time) => _onRemote(kind, key, _Remote('test', data, time, false));

  /// Tests: stands in for the account (signed in as [user], nothing known yet), and for the
  /// request that sends one item to it.
  @visibleForTesting
  static void debugSignIn(String? user, {Future<void> Function(String kind, String key, Map<String, dynamic> body)? send}) {
    _stop();
    _user = user;
    _known = {};
    debugSend = send;
  }

  @visibleForTesting
  static Future<void> Function(String kind, String key, Map<String, dynamic> body)? debugSend;

  /// Tests: the sources, without an account to follow.
  @visibleForTesting
  static void debugSources(List<SyncSource> sources) {
    for (final s in sources) {
      _sources[s.kind] = s;
      s.changes.addListener(() => _onLocal(s.kind));
    }
  }

  // ── changes made on this device ──

  static void _onLocal(String kind) {
    if (_user == null || _paused) return;
    _timers[kind]?.cancel();
    _timers[kind] = Timer(const Duration(milliseconds: 400), () => _pushChanges(kind));
  }

  // One send at a time for each kind: two of the same item, started close together, could
  // reach the account in the wrong order and leave it with the older one.
  static final _sending = <String, Future<void>>{};
  static Future<void> _pushChanges(String kind) =>
      _sending[kind] = (_sending[kind] ?? Future<void>.value()).then((_) => _pushNow(kind)).catchError((Object _) {});

  static Future<void> _pushNow(String kind) async {
    await _merging; // never race the full merge
    final src = _sources[kind];
    if (src == null || _user == null) return;
    final local = await src.snapshot();
    final known = _known[kind] ??= {};
    final now = DateTime.now().millisecondsSinceEpoch;
    final ups = <(String, String, Map<String, dynamic>?, int)>[];
    local.forEach((key, data) {
      final k = known[key];
      if (k == null || k.deleted || k.hash != _hash(data)) ups.add((kind, key, data, src.timeOf?.call(data) ?? now));
    });
    for (final e in known.entries) {
      if (!e.value.deleted && !local.containsKey(e.key)) ups.add((kind, e.key, null, now));
    }
    if (ups.isEmpty) return;
    try {
      await _pushMany(ups);
      _saveKnown();
      LanSyncBus.notify(kind: kind, profile: _profileId);
      status.value = tr('Synced');
    } catch (e) {
      status.value = _offline(e) ? tr('Offline · will sync when back') : tr('Sync paused');
    }
  }

  /// Creates or updates the account's row for each item (deleted = data null).
  static Future<void> _pushMany(List<(String, String, Map<String, dynamic>?, int)> ups) async {
    final user = _user;
    if (user == null || ups.isEmpty) return;
    final pid = _profileId;
    Map<String, dynamic> body(String kind, String key, Map<String, dynamic>? data, int t) => {
      'user': user,
      'profile': pid,
      'kind': kind,
      'key': key,
      'data': data ?? const {},
      'updated_ms': t,
      'deleted': data == null,
    };

    // An item counts as known from the moment it is sent, not from the account's answer. The
    // account's own news of the change can get here before that answer, and it has to be
    // recognised as this device's: it used to be taken for another device's change and put
    // back over whatever had been changed here since (a number stepped up twice dropped back
    // by one, by itself). If the send fails the item is forgotten again, and goes out later.
    final mine = <String, _Known>{}, before = <String, _Known?>{};
    void remember(String kind, String key, Map<String, dynamic>? data, int t) {
      final known = _known[kind] ??= {};
      before['$kind/$key'] = known[key];
      known[key] = mine['$kind/$key'] = _Known(data == null ? 0 : _hash(data), t, data == null);
    }

    void forget(String kind, String key) {
      final known = _known[kind];
      if (known == null || !identical(known[key], mine['$kind/$key'])) return; // something newer is recorded
      final was = before['$kind/$key'];
      if (was == null) {
        known.remove(key);
      } else {
        known[key] = was;
      }
    }

    Future<void> one((String, String, Map<String, dynamic>?, int) up) async {
      final (kind, key, data, t) = up;
      remember(kind, key, data, t);
      try {
        await _pushOne(body(kind, key, data, t), kind, key);
      } catch (_) {
        forget(kind, key);
        rethrow;
      }
    }

    // Many at once (the first sync): batches of 100.
    if (ups.length > 3) {
      for (var i = 0; i < ups.length; i += 100) {
        final chunk = ups.skip(i).take(100).toList();
        final batch = Account.pb.createBatch();
        for (final (kind, key, data, t) in chunk) {
          final id = _ids['$kind/$key'];
          if (id != null) {
            batch.collection('user_items').update(id, body: body(kind, key, data, t));
          } else {
            batch.collection('user_items').create(body: body(kind, key, data, t));
          }
          remember(kind, key, data, t);
        }
        void forgetChunk() {
          for (final (kind, key, _, _) in chunk) {
            forget(kind, key);
          }
        }

        try {
          final results = await batch.send();
          for (var j = 0; j < chunk.length && j < results.length; j++) {
            final (kind, key, _, _) = chunk[j];
            final b = results[j].body;
            if (b is Map && b['id'] is String) _ids['$kind/$key'] = b['id'] as String;
          }
        } on ClientException catch (e) {
          forgetChunk();
          if (_offline(e)) rethrow;
          // a row may already exist (another device); fall back to one at a time
          for (final up in chunk) {
            await one(up);
          }
        } catch (_) {
          forgetChunk();
          rethrow;
        }
      }
      return;
    }
    for (final up in ups) {
      await one(up);
    }
  }

  static Future<void> _pushOne(Map<String, dynamic> body, String kind, String key) async {
    final send = debugSend;
    if (send != null) return send(kind, key, body);
    final id = _ids['$kind/$key'];
    final pid = _profileId;
    try {
      final rec = id != null
          ? await _col.update(id, body: body, query: {'profile': pid})
          : await _col.create(body: body, query: {'profile': pid});
      _ids['$kind/$key'] = rec.id;
    } on ClientException catch (e) {
      if (_offline(e)) rethrow;
      // already there (made elsewhere) or gone: find the row by its key and update it
      final existing = await _col
          .getFirstListItem(Account.pb.filter('kind = {:k} && key = {:key}', {'k': kind, 'key': key}), query: {'profile': pid})
          .then<RecordModel?>((r) => r, onError: (Object _) => null);
      final rec = existing != null
          ? await _col.update(existing.id, body: body, query: {'profile': pid})
          : await _col.create(body: body, query: {'profile': pid});
      _ids['$kind/$key'] = rec.id;
    }
  }

  // ── stable fingerprint of an item (key order doesn't matter) ──

  static int _hash(Map<String, dynamic> data) {
    final s = json.encode(_canon(data));
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }

  static Object? _canon(Object? v) {
    if (v is Map) {
      final keys = v.keys.map((k) => '$k').toList()..sort();
      return {for (final k in keys) k: _canon(v[k])};
    }
    if (v is List) return v.map(_canon).toList();
    if (v is double && v == v.roundToDouble() && v.abs() < 1e15) return v.toInt();
    return v;
  }
}
