// Layer 3: Internal Audio Tap (PCM 16 kHz Mono via mpv `ao=pcm` SoundListener — NOT mic!)
// + pure-Dart Silero VAD + 2.5s Look-Ahead Buffer for non-live video/audio playback.
// Runs decoding & VAD off the UI thread so playback stays silky 60–120 fps.

import 'dart:async';

import '../subtitles/sound_listener.dart';
import '../subtitles/whisper_sync.dart' show WhisperEngine, WhisperModel, WhisperModels;
import '../subtitles/word_sync.dart' show HeardWords;

class LookAheadSpeechChunk {
  const LookAheadSpeechChunk({
    required this.startSec,
    required this.endSec,
    required this.hasSpeech,
    this.text = '',
    this.detectedLang = 'auto',
  });

  final double startSec;
  final double endSec;
  final bool hasSpeech;
  final String text;
  final String detectedLang;
}

class InternalAudioTap {
  final SoundListener _listener = SoundListener();
  WhisperEngine? _whisper;
  bool _running = false;
  int _gen = 0;

  /// Look-ahead lead time ahead of the player's current position (2.5 s).
  static const double lookAheadSec = 2.5;
  static const double _chunkSec = 6.0;

  bool get isRunning => _running;

  void stop() {
    _gen++;
    _running = false;
    _listener.stop();
    final w = _whisper;
    _whisper = null;
    if (w != null) unawaited(w.close().catchError((Object _) {}));
  }

  /// Decodes a rolling look-ahead stretch from [streamUrl] ahead of [positionSec]
  /// (using internal player audio only, never the microphone), runs pure-Dart Silero VAD,
  /// and transcribes via local Whisper if a Whisper model is already present on device.
  Future<LookAheadSpeechChunk?> sampleAhead({
    required String streamUrl,
    Map<String, String> headers = const {},
    required double positionSec,
    bool isLive = false,
  }) async {
    if (streamUrl.isEmpty || isLive) return null;
    final gen = _gen;
    _running = true;
    final startAt = positionSec + lookAheadSec;

    try {
      _whisper ??= await _tryOpenInstalledWhisper();
      final heard = await _listener.hear(
        streamUrl,
        headers,
        startAt,
        length: _chunkSec,
        whisper: _whisper,
      );
      if (gen != _gen || heard == null) return null;

      var speechFrames = 0;
      for (final f in heard.speech) {
        if (f != 0) speechFrames++;
      }
      final hasSpeech = heard.speech.isNotEmpty && (speechFrames / heard.speech.length) > 0.08;
      final HeardWords? words = heard.words;
      final text = words == null
          ? ''
          : words.words.map((w) => w.text.trim()).where((s) => s.isNotEmpty).join(' ');

      return LookAheadSpeechChunk(
        startSec: startAt,
        endSec: startAt + _chunkSec,
        hasSpeech: hasSpeech,
        text: text,
        detectedLang: words?.language ?? 'auto',
      );
    } catch (_) {
      return null;
    }
  }

  Future<WhisperEngine?> _tryOpenInstalledWhisper() async {
    try {
      for (final model in const [WhisperModel.base, WhisperModel.tiny]) {
        final path = await WhisperModels.instance.find(model);
        if (path != null && path.isNotEmpty) {
          final engine = await WhisperEngine.open(path, model);
          if (engine != null) return engine;
        }
      }
    } catch (_) {}
    return null;
  }
}
