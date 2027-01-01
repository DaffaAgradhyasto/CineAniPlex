import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, EditableText, FocusManager;
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/lang.dart';
import '../account/account.dart';
import '../net.dart';
import 'realtime_hub.dart';
import 'rooms.dart';
import 'voice_background.dart';
import 'voice_lg.dart';

const _audioChannel = MethodChannel('cineaniplex/audio');

enum VoiceState { off, connecting, on }

/// Voice in your Party room: LiveKit over WebRTC, through our own LiveKit server (the token
/// comes from PocketBase, only for members of the room). One call at a time; leaving the room
/// ends it.
class Voice {
  static final state = ValueNotifier<VoiceState>(VoiceState.off);
  static final micOn = ValueNotifier<bool>(true);

  /// This device gave no microphone when the call started (most TVs have none an app can use):
  /// you are in the call listening, and nothing is sent.
  static final noMic = ValueNotifier<bool>(false);
  static final deafened = ValueNotifier<bool>(false);

  /// Who's talking right now (user ids).
  static final speaking = ValueNotifier<Set<String>>(const {});

  /// Everyone in the call (user id → their mic is on), you included.
  static final inCall = ValueNotifier<Map<String, bool>>(const {});

  /// Per-person volume you chose (user id → 0..2), kept across calls.
  static final volumes = <String, double>{};

  // Microphone clean-up (WebRTC's own), saved on this device. Turning noise suppression off
  // sounds more natural on a good mic; on means less background noise but can sound muffled.
  static final noiseSuppression = ValueNotifier<bool>(true);
  static final echoCancellation = ValueNotifier<bool>(true);
  static final autoGain = ValueNotifier<bool>(true);

  /// Push to talk: the mic stays muted except while [pttKey] (desktop) or the talk button (phones)
  /// is held. Handy without headphones during a watch party.
  static final pushToTalk = ValueNotifier<bool>(false);
  static final pttKey = ValueNotifier<LogicalKeyboardKey>(LogicalKeyboardKey.backquote);

  /// The push-to-talk key or button is held right now.
  static final talking = ValueNotifier<bool>(false);

  /// Opus at 64 kbps, sent continuously: no DTX, which clips the first and last syllables, and
  /// enough bitrate that voices don't sound underwater. RED adds a backup copy against loss.
  static const _publish = lk.AudioPublishOptions(dtx: false, red: true, encoding: lk.AudioEncoding(maxBitrate: 64000));

  static lk.AudioCaptureOptions get _capture => lk.AudioCaptureOptions(
    deviceId: lk.Hardware.instance.selectedAudioInput?.deviceId,
    noiseSuppression: noiseSuppression.value,
    echoCancellation: echoCancellation.value,
    autoGainControl: autoGain.value,
    highPassFilter: true,
    voiceIsolation: noiseSuppression.value,
    typingNoiseDetection: false, // it gates your voice while you type
    // push to talk mutes and unmutes constantly: keep the mic open so the first word isn't lost
    stopAudioCaptureOnMute: !pushToTalk.value,
  );

  /// Whether your mic should be sending right now.
  static bool get _sending => canTalk && !noMic.value && !deafened.value && (pushToTalk.value ? talking.value : micOn.value);

  static Future<void> _applyMic() async {
    if (_meshActive) {
      for (final t in _localStream?.getAudioTracks() ?? const <rtc.MediaStreamTrack>[]) {
        t.enabled = _sending;
      }
      _refresh();
      return;
    }
    if (!noMic.value) await _room?.localParticipant?.setMicrophoneEnabled(_sending);
    _refresh();
  }

  static lk.Room? _room;
  static lk.EventsListener<lk.RoomEvent>? _events;
  static String? _roomId;

  /// On an LG TV the call goes through CineAniPlex's own listening client (voice_lg.dart): what it
  /// says is read a few times a second.
  static Timer? _lgTimer;
  static bool get _lg => _lgTimer != null;

  // Free Forever P2P WebRTC audio mesh state (DO WebSocket signaling + Perfect Negotiation)
  static bool _meshActive = false;
  static Timer? _meshTimer;
  static Timer? _statsTimer;
  static StreamSubscription<RealtimeEvent>? _wsSub;
  static int _meshSince = 0;
  static String? _myPeerId;
  static rtc.MediaStream? _localStream;
  static List<Map<String, dynamic>> _iceServers = const [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun.cloudflare.com:3478'},
  ];
  static final _peers = <String, rtc.RTCPeerConnection>{};
  static final _dataChannels = <String, rtc.RTCDataChannel>{};
  static final _iceWatchdogs = <String, Timer>{};
  static final _roomData = StreamController<Map<String, dynamic>>.broadcast();
  /// Direct P2P WebRTC DataChannel stream (`<10 ms`, 0 server/DB/Ably/Cloudflare quota!).
  static Stream<Map<String, dynamic>> get roomDataStream => _roomData.stream;
  static final _makingOffer = <String>{};
  static final _ignoringOffer = <String>{};
  static final _remoteTracks = <String, rtc.MediaStreamTrack>{};
  static String? _selectedMobileOutputId;

  static bool get canTalk => _room?.localParticipant?.permissions.canPublish ?? true;

  static Future<void> start() async {
    Rooms.mine.addListener(_roomChanged);
    HardwareKeyboard.instance.addHandler(_onKey);
    // a key released while another window had focus never arrives: let go when we lose focus
    AppLifecycleListener(onInactive: () => setTalking(false), onHide: () => setTalking(false));
    try {
      final prefs = await SharedPreferences.getInstance();
      noiseSuppression.value = prefs.getBool('voice.ns') ?? true;
      echoCancellation.value = prefs.getBool('voice.ec') ?? true;
      autoGain.value = prefs.getBool('voice.agc') ?? true;
      pushToTalk.value = prefs.getBool('voice.ptt') ?? false;
      final key = LogicalKeyboardKey.findKeyByKeyId(prefs.getInt('voice.pttKey') ?? -1);
      if (key != null) pttKey.value = key;
    } catch (_) {}
  }

  /// Push-to-talk key, held anywhere in the app (except while typing in a text box).
  static bool _onKey(KeyEvent e) {
    if (!pushToTalk.value || state.value != VoiceState.on || e.logicalKey != pttKey.value) return false;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null && focus.findAncestorWidgetOfExactType<EditableText>() != null) return false;
    if (e is KeyDownEvent) setTalking(true);
    if (e is KeyUpEvent) setTalking(false);
    return true;
  }

  static void setTalking(bool on) {
    if (talking.value == on) return;
    talking.value = on;
    if (pushToTalk.value) unawaited(_applyMic());
  }

  static Future<void> setPushToTalk(bool on, {LogicalKeyboardKey? key}) async {
    pushToTalk.value = on;
    if (key != null) pttKey.value = key;
    talking.value = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('voice.ptt', on);
      await prefs.setInt('voice.pttKey', pttKey.value.keyId);
    } catch (_) {}
    // the mic restarts with the right capture mode (kept open for push to talk)
    final lp = _room?.localParticipant;
    if (lp == null) return;
    for (final pub in [...lp.audioTrackPublications]) {
      await lp.removePublishedTrack(pub.sid);
    }
    await lp.setMicrophoneEnabled(_sending, audioCaptureOptions: _capture);
    _refresh();
  }

  /// Changes the mic clean-up; during a call the mic restarts with it (a short blip).
  static Future<void> setProcessing({bool? noise, bool? echo, bool? gain}) async {
    if (noise != null) noiseSuppression.value = noise;
    if (echo != null) echoCancellation.value = echo;
    if (gain != null) autoGain.value = gain;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('voice.ns', noiseSuppression.value);
      await prefs.setBool('voice.ec', echoCancellation.value);
      await prefs.setBool('voice.agc', autoGain.value);
    } catch (_) {}
    final lp = _room?.localParticipant;
    if (lp == null) return;
    for (final pub in [...lp.audioTrackPublications]) {
      await lp.removePublishedTrack(pub.sid);
    }
    await lp.setMicrophoneEnabled(_sending, audioCaptureOptions: _capture);
    _refresh();
  }

  // leaving (or being removed from) the room hangs up
  static void _roomChanged() {
    if (_roomId != null && Rooms.mine.value?.id != _roomId) unawaited(leave());
  }

  /// Joins the voice call of the room you're in.
  static Future<void> join() async {
    final r = Rooms.mine.value;
    if (r == null || state.value != VoiceState.off) return;
    state.value = VoiceState.connecting;
    try {
      final j = await Account.pb.send('/api/cineaniplex/rooms/voice', method: 'POST') as Map<String, dynamic>;
      if (j['mode'] == 'webrtc' || j['url'] == null || '${j['url']}'.isEmpty) {
        await _joinWebRtcMesh(r.id, j);
        return;
      }
      if (LgVoice.available) return await _joinLg(r.id, j['url'] as String, j['token'] as String);
      final room = lk.Room(
        roomOptions: lk.RoomOptions(adaptiveStream: false, dynacast: false, defaultAudioCaptureOptions: _capture, defaultAudioPublishOptions: _publish),
      );
      _room = room;
      _roomId = r.id;
      _events = room.createListener()
        ..on<lk.RoomDisconnectedEvent>((_) => unawaited(_ended()))
        ..on<lk.ActiveSpeakersChangedEvent>((e) => speaking.value = {for (final p in e.speakers) p.identity})
        ..on<lk.ParticipantConnectedEvent>((_) => _refresh())
        ..on<lk.ParticipantDisconnectedEvent>((_) => _refresh())
        ..on<lk.TrackMutedEvent>((_) => _refresh())
        ..on<lk.TrackUnmutedEvent>((_) => _refresh())
        ..on<lk.LocalTrackPublishedEvent>((_) => _refresh())
        ..on<lk.TrackSubscribedEvent>((e) {
          final t = e.track;
          if (t is lk.RemoteAudioTrack) unawaited(_applyListening(e.participant.identity, t));
          _refresh();
        })
        ..on<lk.ParticipantPermissionsUpdatedEvent>((e) async {
          // the owner muted or unmuted you
          if (e.participant is lk.LocalParticipant) await room.localParticipant?.setMicrophoneEnabled(_sending);
          _refresh();
        });
      // the call's signalling goes to the same server: through the same DNS workaround
      await withResilientHttp(() => room.connect(j['url'] as String, j['token'] as String));
      // the first publish always sets up the mic (muted straight away for push to talk). A
      // device with none (a TV) stays in the call, listening.
      noMic.value = false;
      try {
        await room.localParticipant?.setMicrophoneEnabled(canTalk && !deafened.value, audioCaptureOptions: _capture);
        if (!_sending) await room.localParticipant?.setMicrophoneEnabled(false);
      } catch (_) {
        noMic.value = true;
        micOn.value = false;
      }
      state.value = VoiceState.on;
      _refresh();
      unawaited(VoiceBackground.start());
    } catch (e) {
      await _cleanup();
      rethrow;
    }
  }

  static Future<void> leave() async {
    final room = _room;
    if (_lg) LgVoice.leave();
    await _cleanup();
    await room?.disconnect();
  }

  /// An LG TV: joins through CineAniPlex's own client and waits until it is in the call (or says why
  /// not). Listening only: an LG TV gives an app no microphone.
  static Future<void> _joinLg(String roomId, String url, String token) async {
    _roomId = roomId;
    LgVoice.setDeafened(deafened.value);
    for (final e in volumes.entries) {
      LgVoice.setVolume(e.key, e.value);
    }
    LgVoice.join(url, token);
    final until = DateTime.now().add(const Duration(seconds: 25));
    while (true) {
      final s = LgVoice.state();
      if (s['state'] == 'on') break;
      if (s['state'] == 'failed' || s['state'] == 'off' || DateTime.now().isAfter(until)) {
        LgVoice.leave();
        throw Exception(s['error'] is String ? s['error'] as String : tr("Couldn't join the call"));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    noMic.value = true;
    micOn.value = false;
    state.value = VoiceState.on;
    _lgTimer = Timer.periodic(const Duration(milliseconds: 300), (_) => _lgRefresh());
    _lgRefresh();
  }

  static void _lgRefresh() {
    final s = LgVoice.state();
    if (s['state'] != 'on') {
      // (the call ended under it: the server, the network)
      unawaited(_cleanup());
      return;
    }
    final people = s['people'];
    if (people is Map) {
      final next = {for (final e in people.entries) if (e.key is String) e.key as String: e.value == true};
      if (!mapEquals(next, inCall.value)) inCall.value = next;
    }
    final talking = s['speaking'];
    if (talking is List) {
      final next = {for (final t in talking) if (t is String) t};
      if (!setEquals(next, speaking.value)) speaking.value = next;
    }
  }

  static Future<void> _ended() => _cleanup();

  /// Free forever P2P WebRTC audio mesh signaled instantly via Cloudflare Durable Object WebSockets
  /// with Perfect Negotiation (prevents offer/answer glare & stuck "connecting...").
  static Future<void> _joinWebRtcMesh(String roomId, Map<String, dynamic> info) async {
    _meshActive = true;
    _roomId = roomId;
    _myPeerId = '${info['peerId'] ?? Account.user.value?.id ?? ''}';
    _meshSince = 0;
    final rawIce = info['iceServers'];
    if (rawIce is List && rawIce.isNotEmpty) {
      _iceServers = rawIce.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    noMic.value = false;
    try {
      _localStream = await rtc.navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': echoCancellation.value,
          'noiseSuppression': noiseSuppression.value,
          'autoGainControl': autoGain.value,
        },
        'video': false,
      });
      for (final t in _localStream!.getAudioTracks()) {
        t.enabled = _sending;
      }
    } catch (_) {
      noMic.value = true;
      micOn.value = false;
    }

    final ch = 'room:$roomId';
    RealtimeHub.start();
    RealtimeHub.ensure(ch);
    _wsSub?.cancel();
    _wsSub = RealtimeHub.on(ch).listen((e) {
      if (!_meshActive || _roomId != roomId) return;
      if (e.event == 'voice:signal') {
        unawaited(_handleSignal(roomId, e.payload));
      } else if (e.event == 'voice:peer_joined') {
        final pid = '${e.payload['userId'] ?? ''}';
        if (pid.isNotEmpty && pid != _myPeerId) {
          final isPolite = (_myPeerId ?? '').compareTo(pid) < 0;
          unawaited(_ensurePeer(pid, makeOffer: !isPolite));
        }
      } else if (e.event == 'voice:peer_left') {
        final pid = '${e.payload['userId'] ?? ''}';
        if (pid.isNotEmpty) {
          _remoteTracks.remove(pid);
          _peers.remove(pid)?.close().catchError((Object _) {});
          speaking.value = {...speaking.value}..remove(pid);
          _refresh();
        }
      } else if (e.event == 'voice:speaking') {
        final uid = '${e.payload['userId'] ?? ''}';
        final on = e.payload['speaking'] == true;
        if (uid.isNotEmpty && uid != _myPeerId) {
          final next = {...speaking.value};
          if (on) {
            next.add(uid);
          } else {
            next.remove(uid);
          }
          if (!setEquals(next, speaking.value)) speaking.value = next;
        }
      }
    });

    state.value = VoiceState.on;
    final existingPeers = ((info['peers'] as List?) ?? const []).map((e) => '$e').where((id) => id.isNotEmpty && id != _myPeerId).toList();
    for (final pid in existingPeers) {
      final isPolite = (_myPeerId ?? '').compareTo(pid) < 0;
      await _ensurePeer(pid, makeOffer: !isPolite);
    }
    _refresh();
    _meshTimer?.cancel();
    // Fallback HTTP signaling poll only when WebSocket channel is down
    _meshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!RealtimeHub.isChannelOpen(ch)) unawaited(_pollMeshSignals());
    });
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(milliseconds: 350), (_) => unawaited(_pollSpeakingStats()));
    unawaited(VoiceBackground.start());
  }

  static void _emitSignal(String roomId, String to, String kind, Map<String, dynamic> payload) {
    final sentWs = RealtimeHub.send(
      'room:$roomId',
      'voice:signal',
      {'to': to, 'kind': kind, 'payload': payload},
      to: to,
    );
    if (!sentWs) {
      unawaited(Account.pb.send('/api/cineaniplex/rooms/voice/signal', method: 'POST', body: {
        'roomId': roomId,
        'to': to,
        'kind': kind,
        'payload': payload,
      }).catchError((Object _) => null));
    }
  }

  /// Broadcasts a tiny JSON packet directly to every connected WebRTC peer (`<10 ms`, 0 quota!).
  static int sendRoomData(Map<String, dynamic> msg) {
    if (_dataChannels.isEmpty) return 0;
    final encoded = jsonEncode(msg);
    var sent = 0;
    for (final dc in List.of(_dataChannels.values)) {
      if (dc.state == rtc.RTCDataChannelState.RTCDataChannelOpen) {
        try {
          dc.send(rtc.RTCDataChannelMessage(encoded));
          sent++;
        } catch (_) {}
      }
    }
    return sent;
  }

  static void _attachDataChannel(String peerId, rtc.RTCDataChannel dc) {
    _dataChannels[peerId] = dc;
    dc.onMessage = (rtc.RTCDataChannelMessage msg) {
      if (msg.isBinary) return;
      try {
        final obj = jsonDecode(msg.text);
        if (obj is Map) {
          _roomData.add(Map<String, dynamic>.from(obj));
        }
      } catch (_) {}
    };
    dc.onDataChannelState = (s) {
      if (s == rtc.RTCDataChannelState.RTCDataChannelClosed && _dataChannels[peerId] == dc) {
        _dataChannels.remove(peerId);
      }
    };
  }

  static Future<rtc.RTCPeerConnection> _ensurePeer(String peerId, {required bool makeOffer}) async {
    final existing = _peers[peerId];
    if (existing != null) return existing;
    final pc = await rtc.createPeerConnection({'iceServers': _iceServers, 'sdpSemantics': 'unified-plan'});
    _peers[peerId] = pc;
    // Direct P2P DataChannel for zero-limit, <10ms room chat & sync!
    pc.onDataChannel = (dc) => _attachDataChannel(peerId, dc);
    if (makeOffer) {
      try {
        final dc = await pc.createDataChannel(
          'cineaniplex-party',
          rtc.RTCDataChannelInit()..ordered = true,
        );
        _attachDataChannel(peerId, dc);
      } catch (_) {}
    }
    // 4s ICE watchdog so peers never stall forever on "connecting..."
    _iceWatchdogs.remove(peerId)?.cancel();
    _iceWatchdogs[peerId] = Timer(const Duration(seconds: 4), () {
      if (_peers[peerId] == pc && !_remoteTracks.containsKey(peerId)) {
        unawaited(pc.restartIce().catchError((Object _) {}));
        unawaited(_pollMeshSignals());
      }
    });
    final local = _localStream;
    if (local != null) {
      for (final t in local.getAudioTracks()) {
        await pc.addTrack(t, local);
      }
    }
    pc.onIceCandidate = (c) {
      if (c.candidate == null || _roomId == null) return;
      _emitSignal(_roomId!, peerId, 'ice', {
        'candidate': c.candidate,
        'sdpMid': c.sdpMid,
        'sdpMLineIndex': c.sdpMLineIndex,
      });
    };
    pc.onTrack = (e) {
      if (e.track.kind == 'audio') {
        _remoteTracks[peerId] = e.track;
        e.track.enabled = !deafened.value;
        final v = volumes[peerId];
        if (v != null && !kIsWeb) unawaited(rtc.Helper.setVolume(v, e.track));
        _refresh();
      }
    };
    pc.onConnectionState = (s) {
      if (s == rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _iceWatchdogs.remove(peerId)?.cancel();
        _refresh();
      } else if (s == rtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(pc.restartIce());
        unawaited(_pollMeshSignals());
      } else if (s == rtc.RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _iceWatchdogs.remove(peerId)?.cancel();
        _dataChannels.remove(peerId);
        _remoteTracks.remove(peerId);
        _peers.remove(peerId)?.close().catchError((Object _) {});
        _refresh();
      }
    };
    if (makeOffer && _roomId != null) {
      try {
        _makingOffer.add(peerId);
        final offer = await pc.createOffer({'offerToReceiveAudio': true, 'offerToReceiveVideo': false});
        await pc.setLocalDescription(offer);
        _emitSignal(_roomId!, peerId, 'offer', {'sdp': offer.sdp, 'type': offer.type});
      } finally {
        _makingOffer.remove(peerId);
      }
    }
    return pc;
  }

  static Future<void> _handleSignal(String rid, Map<String, dynamic> s) async {
    final ts = (s['createdAt'] as num?)?.toInt() ?? 0;
    if (ts > _meshSince) _meshSince = ts;
    final from = '${s['from'] ?? ''}';
    final kind = '${s['kind'] ?? ''}';
    final payload = s['payload'];
    if (from.isEmpty || from == _myPeerId || payload is! Map) return;
    final isPolite = (_myPeerId ?? '').compareTo(from) < 0;
    try {
      if (kind == 'offer') {
        final pc = await _ensurePeer(from, makeOffer: false);
        final state = pc.signalingState;
        final offerCollision = _makingOffer.contains(from) ||
            state != rtc.RTCSignalingState.RTCSignalingStateStable;
        final ignore = !isPolite && offerCollision;
        if (ignore) {
          _ignoringOffer.add(from);
          return;
        }
        _ignoringOffer.remove(from);
        await pc.setRemoteDescription(rtc.RTCSessionDescription('${payload['sdp']}', '${payload['type']}'));
        final ans = await pc.createAnswer({'offerToReceiveAudio': true, 'offerToReceiveVideo': false});
        await pc.setLocalDescription(ans);
        _emitSignal(rid, from, 'answer', {'sdp': ans.sdp, 'type': ans.type});
      } else if (kind == 'answer') {
        final pc = _peers[from];
        if (pc != null && pc.signalingState != rtc.RTCSignalingState.RTCSignalingStateStable) {
          await pc.setRemoteDescription(rtc.RTCSessionDescription('${payload['sdp']}', '${payload['type']}'));
        }
      } else if (kind == 'ice') {
        if (_ignoringOffer.contains(from)) return;
        final pc = await _ensurePeer(from, makeOffer: false);
        await pc.addCandidate(rtc.RTCIceCandidate(
          payload['candidate'] as String?,
          payload['sdpMid'] as String?,
          (payload['sdpMLineIndex'] as num?)?.toInt(),
        ));
      }
    } catch (_) {
      // Ignore transient negotiation race; ICE restart or peer refresh recovers cleanly
    }
  }

  static Future<void> _pollSpeakingStats() async {
    if (!_meshActive || _peers.isEmpty) return;
    final active = <String>{};
    for (final entry in [..._peers.entries]) {
      try {
        final reports = await entry.value.getStats();
        for (final r in reports) {
          if (r.type == 'inbound-rtp' && r.values['kind'] == 'audio') {
            final lvl = (r.values['audioLevel'] as num?)?.toDouble() ?? 0.0;
            if (lvl > 0.04) active.add(entry.key);
          }
        }
      } catch (_) {}
    }
    if (!setEquals(active, speaking.value)) {
      speaking.value = active;
    }
  }

  static bool _pollingMesh = false;
  static Future<void> _pollMeshSignals() async {
    final rid = _roomId;
    if (!_meshActive || rid == null || _pollingMesh) return;
    _pollingMesh = true;
    try {
      final j = await Account.pb.send('/api/cineaniplex/rooms/voice/signal', query: {'room': rid, 'since': '$_meshSince'}) as Map<String, dynamic>;
      final signals = ((j['signals'] as List?) ?? const []).cast<Map<String, dynamic>>();
      for (final s in signals) {
        await _handleSignal(rid, s);
      }
      final peers = ((j['peers'] as List?) ?? const []).map((e) => '$e').toSet();
      final gone = _peers.keys.where((k) => !peers.contains(k)).toList();
      for (final g in gone) {
        _remoteTracks.remove(g);
        await _peers.remove(g)?.close().catchError((Object _) {});
      }
      _refresh();
    } catch (_) {
      // retry next tick
    } finally {
      _pollingMesh = false;
    }
  }

  static Future<void> _cleanup() async {
    final room = _room, events = _events;
    _lgTimer?.cancel();
    _lgTimer = null;
    _meshTimer?.cancel();
    _meshTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    _meshActive = false;
    _makingOffer.clear();
    _ignoringOffer.clear();
    for (final pc in _peers.values) {
      unawaited(pc.close().catchError((Object _) {}));
    }
    _peers.clear();
    _remoteTracks.clear();
    final ls = _localStream;
    _localStream = null;
    if (ls != null) {
      for (final t in ls.getTracks()) {
        unawaited(t.stop().catchError((Object _) {}));
      }
      unawaited(ls.dispose().catchError((Object _) {}));
    }
    _room = null;
    _events = null;
    _roomId = null;
    talking.value = false;
    state.value = VoiceState.off;
    unawaited(VoiceBackground.stop());
    speaking.value = const {};
    inCall.value = const {};
    await events?.dispose();
    await room?.dispose();
  }

  /// A microphone came after the call started (an iPhone's, lent to an Apple TV): tries to
  /// talk with it. Whether it worked.
  static Future<bool> retryMic() async {
    final lp = _room?.localParticipant;
    if (lp == null || !noMic.value) return !noMic.value;
    try {
      await lp.setMicrophoneEnabled(canTalk && !deafened.value, audioCaptureOptions: _capture);
      noMic.value = false;
      micOn.value = true;
      _refresh();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> toggleMic() async {
    if (noMic.value) return; // (nothing to turn on)
    if (deafened.value) return toggleDeafen(); // talking again also means hearing again
    micOn.value = !micOn.value;
    await _applyMic();
  }

  /// Deafened: you hear nobody and your mic is off.
  static Future<void> toggleDeafen() async {
    deafened.value = !deafened.value;
    if (deafened.value) micOn.value = false;
    if (_lg) return LgVoice.setDeafened(deafened.value);
    if (_meshActive) {
      for (final t in _remoteTracks.values) {
        t.enabled = !deafened.value;
      }
      if (!deafened.value && !noMic.value) micOn.value = true;
      await _applyMic();
      return;
    }
    final room = _room;
    if (room == null) return;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.audioTrackPublications) {
        final t = pub.track;
        if (t != null) await _applyListening(p.identity, t);
      }
    }
    if (!deafened.value && !noMic.value) micOn.value = true;
    await _applyMic();
  }

  /// How loud someone is for you (0 to 2; 1 is normal).
  static Future<void> setVolume(String user, double volume) async {
    volumes[user] = volume;
    if (_lg) return LgVoice.setVolume(user, volume);
    if (_meshActive) {
      final t = _remoteTracks[user];
      if (t != null && !kIsWeb) await rtc.Helper.setVolume(volume, t);
      return;
    }
    final p = _room?.remoteParticipants[user];
    if (p == null) return;
    for (final pub in p.audioTrackPublications) {
      final t = pub.track;
      if (t != null) await _applyListening(user, t);
    }
  }

  static Future<void> _applyListening(String user, lk.RemoteAudioTrack t) async {
    if (deafened.value) {
      await t.disable();
      return;
    }
    await t.enable();
    final v = volumes[user];
    if (v != null && !kIsWeb) await rtc.Helper.setVolume(v, t.mediaStreamTrack);
  }

  static void _refresh() {
    if (_lg) return _lgRefresh();
    if (_meshActive) {
      final myId = _myPeerId ?? Account.user.value?.id ?? '';
      inCall.value = {
        if (myId.isNotEmpty) myId: _sending,
        for (final p in _peers.keys) p: true,
      };
      return;
    }
    final room = _room;
    if (room == null) {
      inCall.value = const {};
      return;
    }
    inCall.value = {
      if (room.localParticipant != null) room.localParticipant!.identity: room.localParticipant!.isMicrophoneEnabled(),
      for (final p in room.remoteParticipants.values) p.identity: p.isMicrophoneEnabled(),
    };
  }

  // ── devices (all platforms: Android, iOS, Windows, macOS, Linux) ──

  static Future<List<lk.MediaDevice>> inputs() => lk.Hardware.instance.audioInputs();
  static Future<List<lk.MediaDevice>> outputs() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final raw = await _audioChannel.invokeMethod<List<dynamic>>('getAudioOutputs');
        if (raw != null && raw.isNotEmpty) {
          return [
            for (final item in raw)
              if (item is Map)
                lk.MediaDevice(
                  '${item['id']}',
                  '${item['label']}',
                  'audiooutput',
                  null,
                ),
          ];
        }
      } catch (_) {}
      return const [
        lk.MediaDevice('speaker', 'Speaker', 'audiooutput', null),
        lk.MediaDevice('earpiece', 'Earpiece', 'audiooutput', null),
      ];
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return const [
        lk.MediaDevice('speaker', 'Speaker', 'audiooutput', null),
        lk.MediaDevice('earpiece', 'Receiver / Headphones', 'audiooutput', null),
      ];
    }
    return lk.Hardware.instance.audioOutputs();
  }

  /// Whether sound looks to be going to headphones, going by the output's name. A hint only:
  /// Windows often calls a plugged-in headset "Speakers".
  static Future<bool> onHeadphones() async {
    try {
      final all = await outputs();
      final nowId = outputId;
      final now = all.where((d) => d.deviceId == nowId).firstOrNull ?? (all.isEmpty ? null : all.first);
      return now != null && RegExp(r'head(phone|set)|ear(phone|bud)|airpods|\bbuds\b|bluetooth|wired', caseSensitive: false).hasMatch(now.label);
    } catch (_) {
      return false;
    }
  }

  static String? get inputId => lk.Hardware.instance.selectedAudioInput?.deviceId;
  static String? get outputId => (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS))
      ? (_selectedMobileOutputId ?? 'speaker')
      : lk.Hardware.instance.selectedAudioOutput?.deviceId;

  static Future<void> useInput(lk.MediaDevice d) async {
    final room = _room;
    room == null ? await lk.Hardware.instance.selectAudioInput(d) : await room.setAudioInputDevice(d);
  }

  static Future<void> useOutput(lk.MediaDevice d) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _selectedMobileOutputId = d.deviceId;
      var ok = false;
      try {
        ok = await _audioChannel.invokeMethod<bool>('setAudioOutput', {'id': d.deviceId}) ?? false;
      } catch (_) {}
      if (!ok) {
        try {
          await rtc.Helper.setSpeakerphoneOn(d.deviceId == 'speaker');
        } catch (_) {}
      }
      return;
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      _selectedMobileOutputId = d.deviceId;
      try {
        await rtc.Helper.setSpeakerphoneOn(d.deviceId == 'speaker');
      } catch (_) {}
      return;
    }
    final room = _room;
    try {
      room == null ? await lk.Hardware.instance.selectAudioOutput(d) : await room.setAudioOutputDevice(d);
    } catch (_) {}
    if (_meshActive) {
      try {
        await rtc.Helper.selectAudioOutput(d.deviceId);
      } catch (_) {}
    }
  }
}
