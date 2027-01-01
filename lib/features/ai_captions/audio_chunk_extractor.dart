// Internal player audio extractor (16 kHz Mono PCM via libmpv `ao=pcm` — NEVER the microphone!)
// with a 5.0-second Look-Ahead Buffer so transcribed captions appear in sync with dialogue.

import 'dart:async';

import '../../data/subtitles/sound_listener.dart';
import '../../data/subtitles/whisper_sync.dart' show WhisperEngine;
import '../../data/subtitles/word_sync.dart' show HeardWords;

class ExtractedSpeechSegment {
  const ExtractedSpeechSegment({
    required this.startSec,
    required this.endSec,
    required this.hasSpeech,
    required this.text,
    required this.detectedLang,
  });

  final double startSec;
  final double endSec;
  final bool hasSpeech;
  final String text;
  final String detectedLang;
}

class AudioChunkExtractor {
  final SoundListener _listener = SoundListener();
  int _gen = 0;

  /// Look-ahead lead time ahead of playback position (seconds).
  static const double lookAheadSec = 5.0;
  static const double chunkSec = 6.0;

  void stop() {
    _gen++;
    _listener.stop();
  }

  Future<ExtractedSpeechSegment?> extractAhead({
    required String streamUrl,
    Map<String, String> headers = const {},
    required double positionSec,
    required WhisperEngine? whisper,
    bool isLive = false,
  }) async {
    if (streamUrl.isEmpty || isLive) return null;
    final gen = _gen;
    final startAt = positionSec + lookAheadSec;

    try {
      final heard = await _listener.hear(
        streamUrl,
        headers,
        startAt,
        length: chunkSec,
        whisper: whisper,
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
          : words.words.map((w) => w.text.trim()).where((s) => s.isNotEmpty).join(' ').trim();

      return ExtractedSpeechSegment(
        startSec: startAt,
        endSec: startAt + chunkSec,
        hasSpeech: hasSpeech,
        text: text,
        detectedLang: (words?.language.isNotEmpty == true) ? words!.language : 'auto',
      );
    } catch (_) {
      return null;
    }
  }
}
