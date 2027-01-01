// Coordinates the modular on-device AI subtitle pipeline (ModelManagerService +
// AudioChunkExtractor + VadWhisperEngine + LocalTranslatorEngine) and formats cues as WebVTT.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_chunk_extractor.dart';
import 'local_translator_engine.dart';
import 'model_manager.dart';
import 'vad_whisper_engine.dart';

@immutable
class AiSubtitleCue {
  const AiSubtitleCue({
    required this.startSec,
    required this.endSec,
    required this.original,
    required this.translated,
    this.detectedLang = 'auto',
  });

  final double startSec;
  final double endSec;
  final String original;
  final String translated;
  final String detectedLang;
}

class RealtimeCaptionController extends ChangeNotifier {
  final _extractor = AudioChunkExtractor();
  final _whisper = VadWhisperEngine();
  final statusText = ValueNotifier<String>('Siap');
  final detectedLang = ValueNotifier<String>('auto');

  /// Generates standards-compliant WebVTT from collected cues (for `media_kit`/mpv track injection).
  static String toWebVtt(List<AiSubtitleCue> cues) {
    final buf = StringBuffer('WEBVTT\n\n');
    for (final c in cues) {
      buf.writeln('${_fmtVtt(c.startSec)} --> ${_fmtVtt(c.endSec)}');
      buf.writeln(c.translated.trim().isNotEmpty ? c.translated.trim() : c.original.trim());
      buf.writeln();
    }
    return buf.toString();
  }

  static String _fmtVtt(double sec) {
    final msTotal = (sec * 1000).round().clamp(0, 359999999);
    final h = msTotal ~/ 3600000;
    final m = (msTotal % 3600000) ~/ 60000;
    final s = (msTotal % 60000) ~/ 1000;
    final ms = msTotal % 1000;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${ms.toString().padLeft(3, '0')}';
  }

  Future<AiSubtitleCue?> sampleAndTranslate({
    required String streamUrl,
    Map<String, String> headers = const {},
    required double positionSec,
    String sourceLang = 'auto',
    String targetLang = 'id',
    bool isLive = false,
  }) async {
    final mgr = ModelManagerService.instance;
    await mgr.init();
    if (!mgr.isSupported) {
      statusText.value = 'Gunakan subtitle atau LibreTranslate lokal di perangkat ini';
      return null;
    }
    if (!mgr.isReady) {
      statusText.value = 'Model AI belum diunduh (ketuk Unduh di bawah)';
      return null;
    }
    final engine = await _whisper.ensureOpen();
    if (engine == null) {
      statusText.value = 'Gagal membuka model Whisper lokal';
      return null;
    }
    statusText.value = 'Mendeteksi Bahasa: [${detectedLang.value}]…';
    final seg = await _extractor.extractAhead(
      streamUrl: streamUrl,
      headers: headers,
      positionSec: positionSec,
      whisper: engine,
      isLive: isLive,
    );
    if (seg == null) return null;
    if (seg.detectedLang.isNotEmpty) detectedLang.value = seg.detectedLang;
    if (!seg.hasSpeech || seg.text.isEmpty) {
      statusText.value = 'Aktif (Offline • mendengar audio internal…)';
      return null;
    }
    statusText.value = 'Aktif (Offline • ${seg.detectedLang})';
    final tr = await LocalTranslatorEngine.translate(
      seg.text,
      sourceLang: seg.detectedLang == 'auto' ? sourceLang : seg.detectedLang,
      targetLang: targetLang,
    );
    return AiSubtitleCue(
      startSec: seg.startSec,
      endSec: seg.endSec,
      original: seg.text,
      translated: tr.text,
      detectedLang: tr.detectedLang,
    );
  }

  void stop() {
    _extractor.stop();
  }

  @override
  void dispose() {
    _extractor.stop();
    unawaited(_whisper.close());
    statusText.dispose();
    detectedLang.dispose();
    super.dispose();
  }
}
