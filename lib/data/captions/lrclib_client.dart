// Layer 1: Music & Synced Lyrics via free LRCLIB API + batch Google Translate + local cache.
// Achieves 0 ms delay translation synchronized tightly to the player clock.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'free_translate.dart';

@immutable
class TimedLyricLine {
  const TimedLyricLine({
    required this.time,
    required this.text,
    this.translated = '',
  });

  final Duration time;
  final String text;
  final String translated;

  Map<String, dynamic> toJson() => {
    't': time.inMilliseconds,
    's': text,
    if (translated.isNotEmpty) 'tr': translated,
  };

  static TimedLyricLine fromJson(Map<String, dynamic> j) => TimedLyricLine(
    time: Duration(milliseconds: (j['t'] as num?)?.toInt() ?? 0),
    text: '${j['s'] ?? ''}',
    translated: '${j['tr'] ?? ''}',
  );
}

class LrclibClient {
  static final _client = http.Client();
  static Directory? _cacheDir;
  static final _lrcLineRe = RegExp(r'^\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\](.*)$');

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

  static String _cacheKey(String title, String artist) =>
      sha1.convert(utf8.encode('lrc|${title.trim().toLowerCase()}|${artist.trim().toLowerCase()}')).toString();

  /// Parses standard LRC text (`[mm:ss.xx] line`) into sorted [TimedLyricLine]s.
  static List<TimedLyricLine> parseLrc(String lrc) {
    final out = <TimedLyricLine>[];
    for (final raw in lrc.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final m = _lrcLineRe.firstMatch(line);
      if (m == null) continue;
      final min = int.tryParse(m.group(1) ?? '0') ?? 0;
      final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
      final fracRaw = m.group(3) ?? '0';
      final ms = fracRaw.length == 1
          ? (int.tryParse(fracRaw) ?? 0) * 100
          : fracRaw.length == 2
              ? (int.tryParse(fracRaw) ?? 0) * 10
              : (int.tryParse(fracRaw.substring(0, 3)) ?? 0);
      final text = (m.group(4) ?? '').trim();
      if (text.isEmpty) continue;
      out.add(TimedLyricLine(time: Duration(minutes: min, seconds: sec, milliseconds: ms), text: text));
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }

  /// Fetches synced LRC lines from local cache or LRCLIB API, then batch-translates
  /// all lines upfront for 0 ms synced playback. Returns empty list if unavailable.
  static Future<List<TimedLyricLine>> fetchAndTranslate({
    required String title,
    String artist = '',
    Duration? duration,
    String sourceLang = 'auto',
    required String targetLang,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return const [];
    final key = _cacheKey(cleanTitle, artist);

    var baseLines = await _readDiskLrc(key);
    if (baseLines == null) {
      final rawLrc = await _queryLrclib(cleanTitle, artist: artist, duration: duration);
      if (rawLrc == null || rawLrc.trim().isEmpty) return const [];
      baseLines = parseLrc(rawLrc);
      if (baseLines.isEmpty) return const [];
      unawaited(_writeDiskLrc(key, baseLines));
    }

    final translated = await FreeTranslate.translateBatchCached(
      [for (final l in baseLines) l.text],
      cacheId: 'lrc:$key',
      sourceLang: sourceLang,
      targetLang: targetLang,
    );
    return [
      for (var i = 0; i < baseLines.length; i++)
        TimedLyricLine(
          time: baseLines[i].time,
          text: baseLines[i].text,
          translated: i < translated.length ? translated[i] : baseLines[i].text,
        ),
    ];
  }

  static Future<String?> _queryLrclib(String title, {String artist = '', Duration? duration}) async {
    // 1. Exact lookup when artist + duration are known
    if (artist.trim().isNotEmpty && duration != null && duration.inSeconds > 15) {
      try {
        final uri = Uri.https('lrclib.net', '/api/get', {
          'track_name': title,
          'artist_name': artist.trim(),
          'duration': '${duration.inSeconds}',
        });
        final r = await _client
            .get(uri, headers: {'User-Agent': 'CineAniPlex/1.6.0 (https://cineaniplex.my.id)'})
            .timeout(const Duration(seconds: 7));
        if (r.statusCode == 200) {
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          if (j is Map && j['syncedLyrics'] is String && (j['syncedLyrics'] as String).isNotEmpty) {
            return j['syncedLyrics'] as String;
          }
        }
      } catch (_) {}
    }

    // 2. Flexible search fallback
    try {
      final q = artist.trim().isNotEmpty ? '$artist $title' : title;
      final uri = Uri.https('lrclib.net', '/api/search', {'q': q});
      final r = await _client
          .get(uri, headers: {'User-Agent': 'CineAniPlex/1.6.0 (https://cineaniplex.my.id)'})
          .timeout(const Duration(seconds: 7));
      if (r.statusCode != 200) return null;
      final list = jsonDecode(utf8.decode(r.bodyBytes));
      if (list is! List) return null;
      for (final item in list) {
        if (item is Map && item['syncedLyrics'] is String && (item['syncedLyrics'] as String).isNotEmpty) {
          return item['syncedLyrics'] as String;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<List<TimedLyricLine>?> _readDiskLrc(String key) async {
    try {
      final d = await _dir();
      if (d == null) return null;
      final f = File('${d.path}${Platform.pathSeparator}lrc_$key.json');
      if (!f.existsSync()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is List) {
        return [for (final x in j) if (x is Map) TimedLyricLine.fromJson(Map<String, dynamic>.from(x))];
      }
    } catch (_) {}
    return null;
  }

  static Future<void> _writeDiskLrc(String key, List<TimedLyricLine> lines) async {
    try {
      final d = await _dir();
      if (d == null) return;
      final f = File('${d.path}${Platform.pathSeparator}lrc_$key.json');
      await f.writeAsString(jsonEncode([for (final l in lines) l.toJson()]));
    } catch (_) {}
  }
}
