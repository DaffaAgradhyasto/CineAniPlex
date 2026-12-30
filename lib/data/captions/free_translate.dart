// Ultra-hemat, zero-cost Google Translate client with batching, memory LRU cache,
// persistent on-disk JSON cache, and graceful offline fallback (returns original text).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class FreeTranslateResult {
  const FreeTranslateResult(this.text, {this.detectedLang = ''});
  final String text;
  final String detectedLang;
}

class FreeTranslate {
  static final _memCache = <String, String>{};
  static final _client = http.Client();
  static const _maxMemEntries = 1200;
  static const _separator = '\n[[[CAP]]]\n';
  static Directory? _cacheDir;

  static Future<Directory?> _dir() async {
    if (kIsWeb) return null;
    if (_cacheDir != null) return _cacheDir;
    try {
      final base = await getApplicationSupportDirectory();
      final d = Directory('${base.path}${Platform.pathSeparator}cineaniplex_captions_cache');
      if (!d.existsSync()) d.createSync(recursive: true);
      return _cacheDir = d;
    } catch (_) {
      return null;
    }
  }

  static String _key(String text, String src, String dst) =>
      sha1.convert(utf8.encode('$src|$dst|$text')).toString();

  static void _putMem(String k, String v) {
    if (_memCache.length >= _maxMemEntries) {
      _memCache.remove(_memCache.keys.first);
    }
    _memCache[k] = v;
  }

  /// Translates one short string (for live speech captions). Never throws — returns
  /// the original text seamlessly when offline or rate-limited.
  static Future<FreeTranslateResult> translateOne(
    String text, {
    String sourceLang = 'auto',
    required String targetLang,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return const FreeTranslateResult('');
    final memKey = _key(clean, sourceLang, targetLang);
    final cached = _memCache[memKey];
    if (cached != null) return FreeTranslateResult(cached);

    try {
      final res = await _callGtx(clean, sourceLang: sourceLang, targetLang: targetLang);
      final out = res.text.trim().isEmpty ? clean : res.text.trim();
      _putMem(memKey, out);
      return FreeTranslateResult(out, detectedLang: res.detectedLang);
    } catch (_) {
      return FreeTranslateResult(clean);
    }
  }

  /// Translates an entire list of lyric/subtitle lines in 1–2 batched HTTP requests
  /// and saves the result to local disk cache keyed by [cacheId] for 0 ms replay/offline.
  static Future<List<String>> translateBatchCached(
    List<String> lines, {
    required String cacheId,
    String sourceLang = 'auto',
    required String targetLang,
  }) async {
    if (lines.isEmpty) return const [];
    final diskKey = _key('$cacheId|${lines.length}', sourceLang, targetLang);

    // 1. Check disk cache first (0 ms, works offline!)
    final saved = await _readDiskList(diskKey);
    if (saved != null && saved.length == lines.length) return saved;

    // 2. Translate in safe chunks (~1800 chars per request so Google Translate stays fast)
    final out = List<String>.from(lines);
    var anyTranslated = false;
    var i = 0;
    while (i < lines.length) {
      var j = i;
      var chars = 0;
      while (j < lines.length && (j - i) < 35) {
        final add = lines[j].length + _separator.length;
        if (j > i && chars + add > 1800) break;
        chars += add;
        j++;
      }
      final chunk = lines.sublist(i, j);
      final joined = chunk.join(_separator);
      try {
        final res = await _callGtx(joined, sourceLang: sourceLang, targetLang: targetLang);
        final parts = res.text.split(RegExp(r'\s*\[\[\[\s*CAP\s*\]\]\]\s*'));
        if (parts.length == chunk.length) {
          for (var k = 0; k < chunk.length; k++) {
            final t = parts[k].trim();
            out[i + k] = t.isEmpty ? chunk[k] : t;
            _putMem(_key(chunk[k].trim(), sourceLang, targetLang), out[i + k]);
          }
          anyTranslated = true;
        } else {
          // Separator slightly mangled — fall back to newline split when counts match
          final nlParts = res.text.split('\n').where((s) => !s.contains('[[[')).toList();
          if (nlParts.length == chunk.length) {
            for (var k = 0; k < chunk.length; k++) {
              final t = nlParts[k].trim();
              out[i + k] = t.isEmpty ? chunk[k] : t;
            }
            anyTranslated = true;
          }
        }
      } catch (_) {
        // Offline / rate limit: keep original lines seamlessly without stopping playback
      }
      i = j;
    }

    if (anyTranslated) {
      unawaited(_writeDiskList(diskKey, out));
    }
    return out;
  }

  static Future<FreeTranslateResult> _callGtx(
    String text, {
    required String sourceLang,
    required String targetLang,
  }) async {
    final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
      'client': 'gtx',
      'sl': sourceLang.isEmpty ? 'auto' : sourceLang,
      'tl': targetLang.isEmpty ? 'id' : targetLang,
      'dt': 't',
      'q': text,
    });
    final res = await _client
        .get(uri, headers: {'Accept': 'application/json', 'User-Agent': 'Mozilla/5.0'})
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) {
      throw HttpException('Translate HTTP ${res.statusCode}');
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    if (j is! List || j.isEmpty || j[0] is! List) {
      throw const FormatException('Unexpected translate payload');
    }
    final buf = StringBuffer();
    for (final seg in j[0] as List) {
      if (seg is List && seg.isNotEmpty && seg[0] is String) {
        buf.write(seg[0] as String);
      }
    }
    final detected = j.length > 2 && j[2] is String ? j[2] as String : '';
    return FreeTranslateResult(buf.toString(), detectedLang: detected);
  }

  static Future<List<String>?> _readDiskList(String key) async {
    try {
      final d = await _dir();
      if (d == null) return null;
      final f = File('${d.path}${Platform.pathSeparator}tr_$key.json');
      if (!f.existsSync()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is List) return [for (final x in j) '$x'];
    } catch (_) {}
    return null;
  }

  static Future<void> _writeDiskList(String key, List<String> lines) async {
    try {
      final d = await _dir();
      if (d == null) return;
      final f = File('${d.path}${Platform.pathSeparator}tr_$key.json');
      await f.writeAsString(jsonEncode(lines));
    } catch (_) {}
  }
}
