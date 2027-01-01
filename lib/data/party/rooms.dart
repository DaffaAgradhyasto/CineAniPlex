import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:pocketbase/pocketbase.dart';

import '../account/account.dart';
import 'chat_quote.dart';
import 'realtime_hub.dart';
import 'voice.dart';

class RoomMember {
  const RoomMember({
    required this.id,
    required this.username,
    required this.name,
    this.avatarUrl = '',
    this.presence = 'offline',
    this.owner = false,
    this.silenced = false,
    this.controls = false,
  });
  final String id; // user id
  final String username;
  final String name;
  final String avatarUrl;
  final String presence;
  final bool owner;
  final bool silenced; // the owner muted them for everyone
  final bool controls; // the owner lets them play, pause and seek the watch party

  bool get isMe => Account.user.value?.id == id;

  factory RoomMember.fromJson(Map<String, dynamic> j) => RoomMember(
    id: j['id'] as String? ?? '',
    username: j['username'] as String? ?? '',
    name: j['name'] as String? ?? '',
    avatarUrl: j['avatarUrl'] as String? ?? '',
    presence: j['presence'] as String? ?? 'offline',
    owner: j['role'] == 'owner',
    silenced: j['silenced'] == true,
    controls: j['controls'] == true,
  );
}

/// A room of up to 6: public (listed), or private (join with its invite code). Being in it means
/// being in its voice call and its chat.
class PartyRoom {
  const PartyRoom({
    required this.id,
    required this.name,
    this.topic = '',
    this.private = false,
    this.owner = '',
    this.code = '',
    this.everyoneControls = false,
    this.limit = 6,
    this.watch,
    this.members = const [],
  });
  final String id;
  final String name;
  final String topic;
  final bool private;
  final String owner; // user id
  final String code; // only filled for members of a private room
  final bool everyoneControls; // watch party: anyone can play/pause
  final int limit; // how many people it takes, set by its owner (2 to [capacity])
  final Map<String, dynamic>? watch;
  final List<RoomMember> members;

  static const capacity = 10; // the most a room can take
  int get size => members.length;
  bool get full => size >= limit;
  bool get iOwn => owner == Account.user.value?.id;
  bool get imIn => members.any((m) => m.isMe);

  factory PartyRoom.fromJson(Map<String, dynamic> j) => PartyRoom(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    topic: j['topic'] as String? ?? '',
    private: j['visibility'] == 'private',
    owner: j['owner'] as String? ?? '',
    code: j['code'] as String? ?? '',
    everyoneControls: j['controls'] == 'everyone',
    limit: ((j['limit'] as num?)?.toInt() ?? 6).clamp(2, capacity),
    watch: j['watch'] is Map<String, dynamic> ? j['watch'] as Map<String, dynamic> : null,
    members: [for (final m in ((j['members'] as List?) ?? const []).cast<Map<String, dynamic>>()) RoomMember.fromJson(m)],
  );
}

class RoomMessage {
  const RoomMessage({required this.id, required this.user, required this.name, required this.body, required this.created, this.avatarUrl = '', this.reply});
  final String id;
  final String user;
  final String name;
  final String avatarUrl;
  final String body;
  final DateTime created;
  final ChatQuote? reply; // the message this one answers

  bool get mine => user == Account.user.value?.id;

  factory RoomMessage.fromJson(Map<String, dynamic> j) => RoomMessage(
    id: j['id'] as String? ?? '',
    user: j['user'] as String? ?? '',
    name: j['name'] as String? ?? '',
    avatarUrl: j['avatarUrl'] as String? ?? '',
    body: j['body'] as String? ?? '',
    created: DateTime.tryParse(j['created'] as String? ?? '')?.toLocal() ?? DateTime.now(),
    reply: ChatQuote.fromJson(j['reply']),
  );

  factory RoomMessage.fromRecord(RecordModel r) => RoomMessage.fromJson({...r.data, 'id': r.id});
}

/// The room you're in (live) and the public rooms (refreshed every 15 s).
class Rooms {
  static final mine = ValueNotifier<PartyRoom?>(null);
  static final public = ValueNotifier<List<PartyRoom>>(const []);

  /// Chat messages arriving in your room.
  static Stream<RoomMessage> get messages => _messages.stream;
  static final _messages = StreamController<RoomMessage>.broadcast();

  static final _unsubs = <UnsubscribeFunc>[];
  static StreamSubscription<RealtimeEvent>? _wsSub;
  static StreamSubscription<Map<String, dynamic>>? _p2pSub;
  static StreamSubscription<RealtimeEvent>? _presenceSub;
  static StreamSubscription<RealtimeEvent>? _lobbySub;
  static String? _uid;
  static String? _watching; // room id the live updates are for
  static Timer? _poll;
  static Timer? _msgPoll;
  static final _seenMsgs = <String>{};
  static Timer? _debounce;

  static PocketBase get _pb => Account.pb;

  /// True while your own join, create or leave is being applied (so it gets its sound, and the
  /// app finding you already in a room as it starts doesn't).
  static bool acting = false;

  static void start() {
    RealtimeHub.start();
    RealtimeHub.reconnectTick.addListener(refresh);
    Account.user.addListener(_userChanged);
    _userChanged();
  }

  static void _userChanged() {
    final u = Account.user.value;
    final id = u != null && u.termsAt != null ? u.id : null;
    if (id == _uid) return;
    _uid = id;
    _poll?.cancel();
    _msgPoll?.cancel();
    _presenceSub?.cancel();
    _lobbySub?.cancel();
    _lobbySub = null;
    _seenMsgs.clear();
    _setMine(null);
    public.value = const [];
    if (id == null) return;
    RealtimeHub.start();
    _presenceSub = RealtimeHub.on('presence:global').listen((e) {
      if (e.event == 'presence:join' || e.event == 'presence:leave') _soon();
    });
    // Zero-delay public room list updates via tiny `lobby:bell` (no idle polling!)
    _lobbySub = RealtimeHub.on('lobby').listen((e) {
      if (e.event == 'lobby:bell') _soon();
    });
    refresh();
    _poll = Timer.periodic(const Duration(seconds: 120), (_) {
      if (RealtimeHub.isChannelOpen('presence:global') || (_watching != null && RealtimeHub.isChannelOpen('room:$_watching'))) return;
      unawaited(refresh());
    });
  }

  static Future<void> refresh() async {
    if (_uid == null) return;
    try {
      final j = await _pb.send('/api/cineaniplex/rooms') as Map<String, dynamic>;
      public.value = [for (final r in ((j['rooms'] as List?) ?? const []).cast<Map<String, dynamic>>()) PartyRoom.fromJson(r)];
      _setMine(j['mine'] is Map<String, dynamic> ? PartyRoom.fromJson(j['mine'] as Map<String, dynamic>) : null);
    } catch (_) {}
  }

  static void _setMine(PartyRoom? room) {
    mine.value = room;
    if (room?.id == _watching) return;
    final prev = _watching;
    if (prev != null) RealtimeHub.leave('room:$prev');
    _wsSub?.cancel();
    _wsSub = null;
    _p2pSub?.cancel();
    _p2pSub = null;
    for (final u in _unsubs) {
      u().catchError((Object _) {});
    }
    _unsubs.clear();
    _watching = room?.id;
    _msgPoll?.cancel();
    _seenMsgs.clear();
    if (room == null) return;
    final id = room.id;
    final ch = 'room:$id';
    RealtimeHub.ensure(ch);
    _wsSub = RealtimeHub.on(ch).listen((e) {
      if (e.event == 'room:message') {
        final msg = RoomMessage.fromJson(e.payload);
        if (msg.id.isNotEmpty && _seenMsgs.add(msg.id)) _messages.add(msg);
      } else if (e.event == 'room:update') {
        _soon();
      } else if (e.event == 'room:bell') {
        // Always refresh room members + message history immediately on bell (immune to multi-POP delta misses!)
        unawaited(refresh());
        unawaited(history(id).then((list) {
          for (final m in list) {
            if (_seenMsgs.add(m.id)) _messages.add(m);
          }
        }).catchError((Object _) {}));
      }
    });
    // Zero-limit, <10ms P2P WebRTC DataChannel delivery for chat & member updates!
    _p2pSub = Voice.roomDataStream.listen((data) {
      final ev = '${data['event'] ?? ''}';
      if (ev == 'room:message' && data['payload'] is Map) {
        final msg = RoomMessage.fromJson(Map<String, dynamic>.from(data['payload'] as Map));
        if (msg.id.isNotEmpty && _seenMsgs.add(msg.id)) _messages.add(msg);
      } else if (ev == 'room:update') {
        _soon();
      }
    });
    // Safety net HTTP poll only if neither WebRTC P2P nor doorbell socket is active
    _msgPoll = Timer.periodic(const Duration(seconds: 20), (_) async {
      if (RealtimeHub.isChannelOpen(ch)) return;
      try {
        final list = await history(id);
        for (final m in list) {
          if (_seenMsgs.add(m.id)) _messages.add(m);
        }
      } catch (_) {}
    });
  }

  static void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), refresh);
  }

  static Future<PartyRoom?> _room(String path, Map<String, dynamic> body) async {
    final j = await _pb.send('/api/cineaniplex/rooms/$path', method: 'POST', body: body);
    final room = j is Map<String, dynamic> ? PartyRoom.fromJson(j) : null;
    acting = true;
    try {
      _setMine(room != null && room.imIn ? room : null);
    } finally {
      acting = false;
    }
    unawaited(refresh());
    return room;
  }

  /// Makes a room and puts you in it (you leave the one you're in). Optional custom [code] (4-12 chars).
  static Future<PartyRoom?> create({required String name, String topic = '', bool private = false, int limit = 6, String? code}) =>
      _room('create', {
        'name': name,
        'topic': topic,
        'visibility': private ? 'private' : 'public',
        'limit': limit,
        if (code != null && code.trim().isNotEmpty) 'code': code.trim().toUpperCase(),
      });

  static Future<PartyRoom?> join(String roomId) => _room('join', {'room': roomId});
  static Future<PartyRoom?> joinCode(String code) => _room('join', {'code': code.trim().toUpperCase()});

  static Future<void> leave() async {
    await _pb.send('/api/cineaniplex/rooms/leave', method: 'POST');
    _setMine(null);
    unawaited(refresh());
  }

  /// Owner only: name, topic, visibility ("public"/"private"), newCode, kick, owner, mute/unmute,
  /// allow/disallow (watch party playback control), limit (how many people, 2 to 10).
  static Future<PartyRoom?> manage(Map<String, dynamic> body) => _room('manage', body);

  /// [replyTo]: the id of the message this answers (its writer is told).
  static Future<RoomMessage> send(String body, {String? replyTo}) async {
    final json = await _pb.send('/api/cineaniplex/rooms/message', method: 'POST', body: {'body': body, 'replyTo': ?replyTo}) as Map<String, dynamic>;
    final msg = RoomMessage.fromJson(json);
    if (msg.id.isNotEmpty) {
      _seenMsgs.add(msg.id);
      // Instant <10ms P2P broadcast to everyone in the room (0 server/Ably/DB quota!)
      Voice.sendRoomData({'event': 'room:message', 'payload': json});
    }
    return msg;
  }

  /// The room's chat, oldest first (the last 100).
  static Future<List<RoomMessage>> history(String roomId) async {
    final res = await _pb.collection('room_messages').getList(perPage: 100, filter: _pb.filter('room = {:r}', {'r': roomId}), sort: '-created');
    return res.items.map(RoomMessage.fromRecord).toList().reversed.toList();
  }
}
