// Zero-API-key local translator engine:
//   1. Checks optional user-configured local LibreTranslate endpoint (LAN/self-hosted, great for Smart TVs).
//   2. Falls back seamlessly to free keyless translation only when online mode is allowed,
//      or returns the original on-device Whisper text when strictly offline (never fails playback!).

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/captions/free_translate.dart';

class LocalTranslationResult {
  const LocalTranslationResult({
    required this.text,
    required this.detectedLang,
    required this.offline,
  });

  final String text;
  final String detectedLang;
  final bool offline;
}

class LocalTranslatorEngine {
  static const _kLibreUrl = 'ai_captions.libre_translate_url';
  static const _kOfflineOnly = 'ai_captions.offline_only';

  static Future<String> getLibreUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString(_kLibreUrl) ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  static Future<bool> isOfflineOnly() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_kOfflineOnly) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<LocalTranslationResult> translate(
    String text, {
    String sourceLang = 'auto',
    String targetLang = 'id',
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      return const LocalTranslationResult(text: '', detectedLang: 'auto', offline: true);
    }
    if (targetLang == 'orig' || (sourceLang != 'auto' && sourceLang == targetLang)) {
      return LocalTranslationResult(text: clean, detectedLang: sourceLang, offline: true);
    }

    // 1. Optional self-hosted / local LibreTranslate server (zero Google APIs!)
    final libreBase = await getLibreUrl();
    if (libreBase.isNotEmpty) {
      try {
        final uri = Uri.parse('${libreBase.replaceAll(RegExp(r'/$'), '')}/translate');
        final res = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'q': clean,
                'source': sourceLang == 'auto' ? 'auto' : sourceLang,
                'target': targetLang,
                'format': 'text',
              }),
            )
            .timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final j = jsonDecode(res.body);
          if (j is Map && j['translatedText'] is String) {
            return LocalTranslationResult(
              text: j['translatedText'] as String,
              detectedLang: sourceLang,
              offline: true,
            );
          }
        }
      } catch (_) {}
    }

    // 2. Strict offline mode: keep original on-device Whisper text (0 external network calls!)
    if (await isOfflineOnly()) {
      return LocalTranslationResult(text: clean, detectedLang: sourceLang, offline: true);
    }

    // 3. Keyless translation fallback (never uses Google Voice / paid APIs)
    final res = await FreeTranslate.translateOne(
      clean,
      sourceLang: sourceLang,
      targetLang: targetLang,
    );
    return LocalTranslationResult(
      text: res.text,
      detectedLang: res.detectedLang.isNotEmpty ? res.detectedLang : sourceLang,
      offline: false,
    );
  }
}
