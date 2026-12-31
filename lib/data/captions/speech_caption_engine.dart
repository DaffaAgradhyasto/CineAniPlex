// Layer 2: Lightweight Live Speech Caption via Native OS SpeechRecognizer (Android)
// with zero heavy AI model downloads. Falls back gracefully to Layer 3 / subtitle tracks
// on platforms where continuous OS speech recognition is unavailable.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'caption_languages.dart';

class SpeechSegment {
  const SpeechSegment({
    required this.text,
    required this.isFinal,
    required this.detectedLang,
  });

  final String text;
  final bool isFinal;
  final String detectedLang;
}

/// Layer 2 note: Android's system `SpeechRecognizer` microphone loop triggers an
/// intrusive "Google Voice" chime/popup every cycle and cannot listen to internal
/// player audio directly. By default it is **disabled** so ALL platforms use the
/// 100% silent internal-audio pipeline (LRCLIB -> Subtitle+Translate -> mpv
/// `ao=pcm` 16 kHz mono + Silero VAD + Whisper + Google Translate).
class SpeechCaptionEngine {
  static const _channel = MethodChannel('cineaniplex/live_speech');
  static bool _bound = false;
  static final _segments = StreamController<SpeechSegment>.broadcast();
  static final available = ValueNotifier<bool>(false);
  static bool _active = false;

  static Stream<SpeechSegment> get segments => _segments.stream;
  static bool get isActive => _active;

  static void _ensureBound() {
    if (_bound || kIsWeb || !Platform.isAndroid) return;
    _bound = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onResult' && call.arguments is Map) {
        final m = Map<String, dynamic>.from(call.arguments as Map);
        final text = '${m['text'] ?? ''}'.trim();
        if (text.isEmpty) return;
        _segments.add(SpeechSegment(
          text: text,
          isFinal: m['isFinal'] == true,
          detectedLang: '${m['lang'] ?? 'auto'}',
        ));
      } else if (call.method == 'onUnavailable') {
        available.value = false;
        _active = false;
      }
    });
  }

  /// Disabled by default to prevent Android's Google Voice beep/popup.
  /// Pass [allowMicPopup] = true only if the user explicitly opts into microphone mode.
  static Future<bool> start({String sourceLang = 'auto', bool allowMicPopup = false}) async {
    if (!allowMicPopup || kIsWeb || !Platform.isAndroid) {
      available.value = false;
      _active = false;
      return false;
    }
    _ensureBound();
    try {
      final locale = sourceLang == 'auto' ? '' : CaptionLanguages.toSpeechLocale(sourceLang);
      final ok = await _channel.invokeMethod<bool>('start', {'locale': locale}) ?? false;
      _active = ok;
      available.value = ok;
      return ok;
    } catch (_) {
      _active = false;
      available.value = false;
      return false;
    }
  }

  static Future<void> setLanguage(String sourceLang) async {
    if (!_active || kIsWeb || !Platform.isAndroid) return;
    try {
      final locale = sourceLang == 'auto' ? '' : CaptionLanguages.toSpeechLocale(sourceLang);
      await _channel.invokeMethod<void>('setLanguage', {'locale': locale});
    } catch (_) {}
  }

  static Future<void> stop() async {
    _active = false;
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
