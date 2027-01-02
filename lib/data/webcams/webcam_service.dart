import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../net.dart';

/// Country metadata from Famelack Webcams v2 (`countries_metadata.json`).
@immutable
class WebcamCountry {
  const WebcamCountry({
    required this.code,
    required this.name,
    required this.capital,
    required this.timeZone,
    required this.count,
  });

  final String code; // lowercase ISO-2, e.g. 'id', 'jp', 'us'
  final String name;
  final String capital;
  final String timeZone;
  final int count;

  String get flag => countryCodeToFlag(code);
}

/// A live worldwide webcam from https://famelack.com/webcams (3,694 cameras across 94 countries).
@immutable
class WebcamEntry {
  const WebcamEntry({
    required this.id,
    required this.name,
    required this.country,
    required this.youtubeEmbedUrl,
    this.videoId,
    this.isGeoBlocked = false,
  });

  final String id;
  final String name;
  final String country; // lowercase ISO-2
  final String youtubeEmbedUrl;
  final String? videoId;
  final bool isGeoBlocked;

  String get flag => countryCodeToFlag(country);

  String get watchUrl => videoId != null && videoId!.isNotEmpty
      ? 'https://www.youtube.com/watch?v=$videoId'
      : youtubeEmbedUrl;

  String? get thumbnailUrl => videoId != null && videoId!.isNotEmpty
      ? 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg'
      : null;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'country': country,
        'embed': youtubeEmbedUrl,
        'vid': videoId,
        'geo': isGeoBlocked,
      };

  static WebcamEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['nanoid'] ?? raw['id'] ?? ''}'.trim();
    final name = '${raw['name'] ?? ''}'.trim();
    final country = '${raw['country'] ?? ''}'.trim().toLowerCase();
    String embed = '${raw['embed'] ?? ''}'.trim();
    if (embed.isEmpty) {
      final srcs = raw['sources'];
      if (srcs is Map && srcs['youtube'] is List && (srcs['youtube'] as List).isNotEmpty) {
        embed = '${(srcs['youtube'] as List).first}'.trim();
      }
    }
    if (id.isEmpty || name.isEmpty || embed.isEmpty) return null;
    final vid = (raw['vid'] as String?)?.trim().isNotEmpty == true
        ? '${raw['vid']}'.trim()
        : extractYouTubeId(embed);
    return WebcamEntry(
      id: id,
      name: name,
      country: country,
      youtubeEmbedUrl: embed,
      videoId: vid,
      isGeoBlocked: raw['isGeoBlocked'] == true || raw['geo'] == true,
    );
  }
}

String? extractYouTubeId(String url) {
  final m = RegExp(
    r'(?:embed/|watch\?v=|youtu\.be/|live/)([A-Za-z0-9_-]{11})',
  ).firstMatch(url);
  return m?.group(1);
}

String countryCodeToFlag(String code) {
  final c = code.trim().toUpperCase();
  if (c.length != 2) return '🌍';
  final a = c.codeUnitAt(0);
  final b = c.codeUnitAt(1);
  if (a < 65 || a > 90 || b < 65 || b > 90) return '🌍';
  return String.fromCharCodes([0x1F1E6 + (a - 65), 0x1F1E6 + (b - 65)]);
}

/// All 20 explore categories published by Famelack Webcams.
const webcamCategories = <({String id, String label})>[
  (id: 'all', label: 'All Webcams'),
  (id: 'city', label: 'City'),
  (id: 'traffic', label: 'Traffic'),
  (id: 'beach', label: 'Beach'),
  (id: 'harbor', label: 'Harbor'),
  (id: 'airport', label: 'Airport'),
  (id: 'train', label: 'Train'),
  (id: 'mountain', label: 'Mountain'),
  (id: 'volcano', label: 'Volcano'),
  (id: 'nature', label: 'Nature'),
  (id: 'animals', label: 'Animals'),
  (id: 'landmark', label: 'Landmark'),
  (id: 'weather', label: 'Weather'),
  (id: 'ski', label: 'Ski'),
  (id: 'lake', label: 'Lake'),
  (id: 'river', label: 'River'),
  (id: 'park', label: 'Park'),
  (id: 'sports', label: 'Sports'),
  (id: 'space', label: 'Space'),
  (id: 'underwater', label: 'Underwater'),
  (id: 'construction', label: 'Construction'),
];

/// Fetches & caches Famelack's global live webcam directory (`data.famelack.com/v2/webcams/`)
/// and resolves live YouTube HLS stream URLs via pure-Dart InnerTube for native playback.
class WebcamService {
  WebcamService._();
  static final instance = WebcamService._();

  static const _base = 'https://data.famelack.com/v2/webcams';
  static const _favKey = 'webcams.favorites.v1';
  static const _ttl = Duration(minutes: 20);

  final favorites = ValueNotifier<List<WebcamEntry>>(const []);
  bool _favsLoaded = false;

  ({DateTime at, List<WebcamCountry> items})? _countriesCache;
  final Map<String, ({DateTime at, List<WebcamEntry> items})> _listCache = {};

  Future<void> loadFavorites() async {
    if (_favsLoaded) return;
    _favsLoaded = true;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_favKey);
      if (raw == null || raw.isEmpty) return;
      final list = json.decode(raw);
      if (list is List) {
        favorites.value = [
          for (final item in list)
            if (WebcamEntry.fromJson(item) case final cam?) cam,
        ];
      }
    } catch (_) {}
  }

  bool isFavorite(String id) => favorites.value.any((c) => c.id == id);

  Future<void> toggleFavorite(WebcamEntry cam) async {
    await loadFavorites();
    final next = [...favorites.value];
    final idx = next.indexWhere((c) => c.id == cam.id);
    if (idx >= 0) {
      next.removeAt(idx);
    } else {
      next.insert(0, cam);
    }
    favorites.value = next;
    try {
      await (await SharedPreferences.getInstance()).setString(
        _favKey,
        json.encode([for (final c in next) c.toJson()]),
      );
    } catch (_) {}
  }

  Future<List<WebcamCountry>> countries({bool forceRefresh = false}) async {
    final hit = _countriesCache;
    if (!forceRefresh && hit != null && DateTime.now().difference(hit.at) < _ttl) {
      return hit.items;
    }
    final res = await netClient
        .get(Uri.parse('$_base/countries_metadata.json'), headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw http.ClientException('Famelack countries HTTP ${res.statusCode}');
    }
    final decoded = json.decode(utf8.decode(res.bodyBytes));
    final out = <WebcamCountry>[];
    if (decoded is Map) {
      for (final e in decoded.entries) {
        final v = e.value;
        if (v is! Map) continue;
        final count = (v['channelCount'] as num?)?.toInt() ?? 0;
        if (v['hasChannels'] != true || count <= 0) continue;
        out.add(WebcamCountry(
          code: '${e.key}'.toLowerCase(),
          name: '${v['country'] ?? e.key}',
          capital: '${v['capital'] ?? ''}',
          timeZone: '${v['timeZone'] ?? ''}',
          count: count,
        ));
      }
    }
    out.sort((a, b) => b.count.compareTo(a.count));
    _countriesCache = (at: DateTime.now(), items: out);
    return out;
  }

  Future<List<WebcamEntry>> byCategory(String categoryId, {bool forceRefresh = false}) =>
      _loadList('cat:$categoryId', '$_base/categories/$categoryId.json', forceRefresh);

  Future<List<WebcamEntry>> byCountry(String countryCode, {bool forceRefresh = false}) {
    final code = countryCode.trim().toLowerCase();
    return _loadList('cc:$code', '$_base/countries/$code.json', forceRefresh);
  }

  Future<List<WebcamEntry>> all({bool forceRefresh = false}) => byCategory('all', forceRefresh: forceRefresh);

  Future<List<WebcamEntry>> _loadList(String key, String url, bool forceRefresh) async {
    final hit = _listCache[key];
    if (!forceRefresh && hit != null && DateTime.now().difference(hit.at) < _ttl) {
      return hit.items;
    }
    final res = await netClient
        .get(Uri.parse(url), headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw http.ClientException('Famelack HTTP ${res.statusCode}');
    }
    final decoded = json.decode(utf8.decode(res.bodyBytes));
    final out = <WebcamEntry>[];
    if (decoded is List) {
      for (final raw in decoded) {
        final entry = WebcamEntry.fromJson(raw);
        if (entry != null) out.add(entry);
      }
    }
    _listCache[key] = (at: DateTime.now(), items: out);
    return out;
  }

  /// Resolves a YouTube live webcam to a direct HLS `.m3u8` (or progressive MP4) URL
  /// using pure-Dart InnerTube `/youtubei/v1/player` so CineAniPlex plays it natively
  /// inside `openLivePlayer`. Returns `null` when unavailable so the UI falls back cleanly
  /// to opening [WebcamEntry.watchUrl] in the browser/YouTube app.
  Future<String?> resolveLiveStream(WebcamEntry cam) async {
    final vid = cam.videoId;
    if (vid == null || vid.isEmpty) return null;

    const clients = <({String name, String version, int id, String ua})>[
      (
        name: 'IOS',
        version: '20.10.4',
        id: 5,
        ua: 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
      ),
      (
        name: 'ANDROID',
        version: '20.10.38',
        id: 3,
        ua: 'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip',
      ),
      (
        name: 'VISIONOS',
        version: '0.1',
        id: 101,
        ua: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15',
      ),
    ];

    for (final c in clients) {
      try {
        final res = await netClient
            .post(
              Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
              headers: {
                'Content-Type': 'application/json',
                'User-Agent': c.ua,
                'X-YouTube-Client-Name': '${c.id}',
                'X-YouTube-Client-Version': c.version,
              },
              body: json.encode({
                'context': {
                  'client': {
                    'clientName': c.name,
                    'clientVersion': c.version,
                    'hl': 'en',
                    'gl': 'US',
                  },
                },
                'videoId': vid,
                'contentCheckOk': true,
                'racyCheckOk': true,
              }),
            )
            .timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) continue;
        final j = json.decode(utf8.decode(res.bodyBytes));
        if (j is! Map) continue;
        final streaming = j['streamingData'];
        if (streaming is! Map) continue;
        final hls = streaming['hlsManifestUrl'];
        if (hls is String && hls.startsWith('http')) return hls;
        final formats = streaming['formats'];
        if (formats is List) {
          for (final f in formats.reversed) {
            if (f is Map && f['url'] is String && '${f['url']}'.startsWith('http')) {
              return '${f['url']}';
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }
}
