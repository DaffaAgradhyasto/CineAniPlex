// Orchestrates the 3-Layer Hybrid Realtime Lyric, Speech Caption & Auto-Translation pipeline:
//   Layer 1: LRCLIB synced lyrics + batch Google Translate (0 ms sync, local cache)
//   Layer 2: Lightweight Native OS SpeechRecognizer + Google Translate (no heavy AI model)
//   Layer 3: Internal Audio Tap (mpv `ao=pcm` 16 kHz mono, NOT mic) + Silero VAD + 2.5s look-ahead
// Also translates existing subtitle track lines in realtime with caching & offline fallback.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/ai_captions/model_manager.dart';
import '../../features/ai_captions/realtime_caption_controller.dart';
import 'free_translate.dart';
import 'internal_audio_tap.dart';
import 'lrclib_client.dart';
import 'speech_caption_engine.dart';

enum CaptionMode {
  auto('Otomatis'),
  lrclib('Lirik LRCLIB'),
  speech('Deteksi Ucapan');

  const CaptionMode(this.label);
  final String label;
}

@immutable
class CaptionCue {
  const CaptionCue({
    required this.original,
    required this.translated,
    this.layer = '',
    this.detectedLang = '',
    this.seq = 0,
  });

  final String original;
  final String translated;
  final String layer;
  final String detectedLang;
  final int seq;
}

class HybridCaptionController extends ChangeNotifier {
  static const _kEnabled = 'captions.hybrid.enabled';
  static const _kMode = 'captions.hybrid.mode';
  static const _kSrc = 'captions.hybrid.src';
  static const _kDst = 'captions.hybrid.dst';
  static const _kShowOrig = 'captions.hybrid.showOrig';
  static const _kPillX = 'captions.hybrid.pillX';
  static const _kPillY = 'captions.hybrid.pillY';

  final currentCue = ValueNotifier<CaptionCue?>(null);
  final speechActive = ValueNotifier<bool>(false);
  final activeLayer = ValueNotifier<String>('idle');

  bool enabled = false;
  CaptionMode mode = CaptionMode.auto;
  String sourceLang = 'auto';
  String targetLang = 'id';
  bool showOriginal = true;
  double pillX = 0.0; // -1..1 relative alignment offset
  double pillY = 0.68;

  bool _isMusic = false;
  String _title = '';
  String _artist = '';
  String _streamUrl = '';
  Map<String, String> _headers = const {};
  Duration? _duration;
  Duration _position = Duration.zero;
  bool _isLive = false;
  bool _disposed = false;
  int _seq = 0;

  List<TimedLyricLine> _lrcLines = const [];
  int _lrcIdx = -1;
  String _lastSubText = '';
  StreamSubscription<SpeechSegment>? _speechSub;
  final _audioTap = InternalAudioTap();
  final _aiCaptions = RealtimeCaptionController();
  Timer? _lookAheadTimer;
  bool _sampling = false;
  final _lookAheadQueue = <LookAheadSpeechChunk>[];
  String _lastTranslatedChunk = '';

  Future<void> loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled = prefs.getBool(_kEnabled) ?? false;
      final modeIdx = (prefs.getInt(_kMode) ?? 0).clamp(0, CaptionMode.values.length - 1);
      mode = CaptionMode.values[modeIdx];
      sourceLang = prefs.getString(_kSrc) ?? 'auto';
      targetLang = prefs.getString(_kDst) ?? 'id';
      showOriginal = prefs.getBool(_kShowOrig) ?? true;
      pillX = prefs.getDouble(_kPillX) ?? 0.0;
      pillY = prefs.getDouble(_kPillY) ?? 0.68;
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  Future<void> _savePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kEnabled, enabled);
      await prefs.setInt(_kMode, mode.index);
      await prefs.setString(_kSrc, sourceLang);
      await prefs.setString(_kDst, targetLang);
      await prefs.setBool(_kShowOrig, showOriginal);
      await prefs.setDouble(_kPillX, pillX);
      await prefs.setDouble(_kPillY, pillY);
    } catch (_) {}
  }

  void setPillOffset(double x, double y) {
    pillX = x.clamp(-0.9, 0.9);
    pillY = y.clamp(-0.85, 0.85);
    notifyListeners();
    unawaited(_savePrefs());
  }

  Future<void> setEnabled(bool value) async {
    if (enabled == value) return;
    enabled = value;
    notifyListeners();
    unawaited(_savePrefs());
    if (enabled) {
      await _activatePipeline();
    } else {
      _stopEngines();
      currentCue.value = null;
      activeLayer.value = 'idle';
    }
  }

  Future<void> setMode(CaptionMode next) async {
    if (mode == next) return;
    mode = next;
    notifyListeners();
    unawaited(_savePrefs());
    if (enabled) await _activatePipeline();
  }

  Future<void> setLanguages({String? source, String? target}) async {
    final changed = (source != null && source != sourceLang) || (target != null && target != targetLang);
    if (!changed) return;
    if (source != null) sourceLang = source;
    if (target != null) targetLang = target;
    notifyListeners();
    unawaited(_savePrefs());
    if (enabled) {
      if (_lastSubText.isNotEmpty) {
        unawaited(onSubtitleText(_lastSubText, force: true));
      }
      await _activatePipeline();
    }
  }

  void setShowOriginal(bool value) {
    if (showOriginal == value) return;
    showOriginal = value;
    notifyListeners();
    unawaited(_savePrefs());
  }

  /// Updates the active media context whenever a new movie, anime, short, or track starts.
  Future<void> attachMedia({
    required String title,
    String artist = '',
    bool isMusic = false,
    String streamUrl = '',
    Map<String, String> headers = const {},
    Duration? duration,
    bool isLive = false,
  }) async {
    final changed = title != _title || artist != _artist || streamUrl != _streamUrl || isMusic != _isMusic;
    _title = title;
    _artist = artist;
    _isMusic = isMusic;
    _streamUrl = streamUrl;
    _headers = headers;
    _duration = duration;
    _isLive = isLive;
    if (!changed) return;
    _lrcLines = const [];
    _lrcIdx = -1;
    _lookAheadQueue.clear();
    _lastTranslatedChunk = '';
    if (enabled && !_disposed) {
      await _activatePipeline();
    }
  }

  /// Feeds playback clock updates so Layer 1 (LRCLIB) and Layer 3 (look-ahead) display at 0 ms delay.
  void onPosition(Duration position) {
    _position = position;
    if (!enabled || _disposed) return;

    // Layer 1 sync check
    if (_lrcLines.isNotEmpty) {
      final adjusted = position + const Duration(milliseconds: 120);
      var i = -1;
      for (var j = 0; j < _lrcLines.length; j++) {
        if (_lrcLines[j].time <= adjusted) {
          i = j;
        } else {
          break;
        }
      }
      if (i != _lrcIdx) {
        _lrcIdx = i;
        if (i >= 0) {
          final line = _lrcLines[i];
          speechActive.value = true;
          currentCue.value = CaptionCue(
            original: line.text,
            translated: line.translated.isEmpty ? line.text : line.translated,
            layer: 'LRCLIB',
            seq: ++_seq,
          );
        } else {
          speechActive.value = false;
        }
      }
      return;
    }

    // Layer 3 look-ahead playback delivery
    if (_lookAheadQueue.isNotEmpty) {
      final sec = position.inMilliseconds / 1000.0;
      LookAheadSpeechChunk? hit;
      for (final c in _lookAheadQueue) {
        if (sec >= c.startSec - 0.5 && sec <= c.endSec + 0.5) {
          hit = c;
          break;
        }
      }
      if (hit != null) {
        speechActive.value = hit.hasSpeech;
        if (hit.text.isNotEmpty && hit.text != _lastTranslatedChunk) {
          _lastTranslatedChunk = hit.text;
          unawaited(_translateAndEmit(hit.text, layer: 'Audio Tap', detectedLang: hit.detectedLang));
        }
      }
      _lookAheadQueue.removeWhere((c) => sec > c.endSec + 2.0);
    }
  }

  /// Translates incoming subtitle track text (Film, TV, Anime, Shorts) seamlessly in realtime.
  Future<void> onSubtitleText(String raw, {bool force = false}) async {
    final clean = raw.replaceAll(RegExp(r'<[^>]*>'), '').trim();
    if (!force && clean == _lastSubText) return;
    _lastSubText = clean;
    if (!enabled || _disposed) return;
    if (clean.isEmpty) {
      speechActive.value = false;
      currentCue.value = null;
      return;
    }
    speechActive.value = true;
    await _translateAndEmit(clean, layer: 'Subtitle + Translate');
  }

  Future<void> _activatePipeline() async {
    _stopEngines();
    if (!enabled || _disposed) return;

    // Layer 1: LRCLIB + batch Google Translate (for Music, or whenever user selects LRCLIB)
    if (mode == CaptionMode.lrclib || (mode == CaptionMode.auto && _isMusic)) {
      activeLayer.value = 'LRCLIB';
      final lines = await LrclibClient.fetchAndTranslate(
        title: _title,
        artist: _artist,
        duration: _duration,
        sourceLang: sourceLang,
        targetLang: targetLang,
      );
      if (_disposed || !enabled) return;
      if (lines.isNotEmpty) {
        _lrcLines = lines;
        _lrcIdx = -1;
        onPosition(_position);
        return;
      }
      if (mode == CaptionMode.lrclib) {
        activeLayer.value = 'LRCLIB (kosong)';
        return;
      }
    }

    // Layer 2 (Silent, 0 ms, ALL platforms): Realtime Subtitle + Google Translate
    // whenever a subtitle line is already active (Anime, Movies, TV, Shorts).
    if (mode == CaptionMode.auto && _lastSubText.isNotEmpty) {
      activeLayer.value = 'Subtitle + Translate';
      unawaited(onSubtitleText(_lastSubText, force: true));
      return;
    }

    // Layer 3 (Silent Internal Audio Tap — NO mic, NO Google Voice popup/beep!):
    // mpv `ao=pcm` 16 kHz mono + pure-Dart Silero VAD + 2.5s look-ahead + Whisper.
    if (_streamUrl.isNotEmpty && !_isLive) {
      activeLayer.value = 'Audio Tap (Senyap)';
      _lookAheadTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (_sampling || _disposed || !enabled) return;
        unawaited(_pollLookAhead());
      });
      unawaited(_pollLookAhead());
    } else if (_lastSubText.isNotEmpty) {
      activeLayer.value = 'Subtitle + Translate';
      unawaited(onSubtitleText(_lastSubText, force: true));
    } else {
      activeLayer.value = 'Standby (Senyap)';
    }
  }

  Future<void> onModelReady() async {
    if (_disposed || !enabled) return;
    await _activatePipeline();
  }

  Future<void> _pollLookAhead() async {
    if (_sampling || _streamUrl.isEmpty || _isLive || _disposed) return;
    _sampling = true;
    try {
      await ModelManagerService.instance.init();
      if (ModelManagerService.instance.isReady) {
        final cue = await _aiCaptions.sampleAndTranslate(
          streamUrl: _streamUrl,
          headers: _headers,
          positionSec: _position.inMilliseconds / 1000.0,
          sourceLang: sourceLang,
          targetLang: targetLang,
          isLive: _isLive,
        );
        if (!_disposed) activeLayer.value = _aiCaptions.statusText.value;
        if (cue != null && !_disposed) {
          speechActive.value = true;
          _lookAheadQueue.add(LookAheadSpeechChunk(
            startSec: cue.startSec,
            endSec: cue.endSec,
            hasSpeech: true,
            text: cue.original,
            detectedLang: cue.detectedLang,
          ));
        }
        return;
      }
      if (!_disposed) {
        activeLayer.value = 'Audio Tap (Unduh Model AI 32 MB di bawah)';
      }
      final chunk = await _audioTap.sampleAhead(
        streamUrl: _streamUrl,
        headers: _headers,
        positionSec: _position.inMilliseconds / 1000.0,
        isLive: _isLive,
      );
      if (chunk != null && !_disposed) {
        speechActive.value = chunk.hasSpeech;
        if (chunk.text.isNotEmpty) {
          _lookAheadQueue.add(chunk);
        }
      }
    } finally {
      _sampling = false;
    }
  }

  Future<void> _translateAndEmit(String text, {required String layer, String detectedLang = ''}) async {
    final res = await FreeTranslate.translateOne(
      text,
      sourceLang: sourceLang,
      targetLang: targetLang,
    );
    if (_disposed || !enabled) return;
    currentCue.value = CaptionCue(
      original: text,
      translated: res.text,
      layer: layer,
      detectedLang: res.detectedLang.isNotEmpty ? res.detectedLang : detectedLang,
      seq: ++_seq,
    );
  }

  void _stopEngines() {
    _lookAheadTimer?.cancel();
    _lookAheadTimer = null;
    _speechSub?.cancel();
    _speechSub = null;
    unawaited(SpeechCaptionEngine.stop());
    _audioTap.stop();
    _aiCaptions.stop();
    speechActive.value = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopEngines();
    _aiCaptions.dispose();
    currentCue.dispose();
    speechActive.dispose();
    activeLayer.dispose();
    super.dispose();
  }
}
