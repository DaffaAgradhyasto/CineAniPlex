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

class SpeechCaptionEngine {
  static const _channel = MethodChannel('cineaniplex/live_speech');
  static bool _bound = false;
  static final _segments = StreamController<SpeechSegment>.broadcast();
  static final available = ValueNotifier<bool>(!kIsWeb && Platform.isAndroid);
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

  /// Starts continuous lightweight OS speech recognition without modal popup dialogs.
  static Future<bool> start({String sourceLang = 'auto'}) async {
    if (kIsWeb || !Platform.isAndroid) {
      available.value = false;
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
