import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../net.dart';
import 'live_favorites.dart';
import 'live_tv.dart';

@immutable
class IptvCountry {
  const IptvCountry({required this.code, required this.name, required this.flag});
  final String code; // uppercase ISO-2
  final String name;
  final String flag;
}

@immutable
class IptvCategory {
  const IptvCategory({required this.id, required this.name});
  final String id;
  final String name;
}

/// One live playable TV channel joined from https://github.com/iptv-org/iptv JSON APIs
/// (`channels.json` + `streams.json` + `logos.json` = 18,000+ live streams worldwide).
@immutable
class IptvOrgChannel {
  const IptvOrgChannel({
    required this.id,
    required this.name,
    required this.country,
    required this.categories,
    required this.url,
    this.logo,
    this.quality,
    this.isNsfw = false,
  });

  final String id;
  final String name;
  final String country; // uppercase ISO-2
  final List<String> categories;
  final String url;
  final String? logo;
  final String? quality;
  final bool isNsfw;

  LiveItem toLiveItem({String? countryName}) => LiveItem(
        title: name,
        url: url,
        logo: logo,
        subtitle: [
          if (countryName != null && countryName.isNotEmpty) countryName else if (country.isNotEmpty) country,
          if (quality != null && quality!.isNotEmpty) quality!,
          if (categories.isNotEmpty) categories.first,
        ].join('  ·  '),
        live: true,
        favoriteKey: LiveFavorites.keyOfM3u(url),
      );
}

/// Loads & caches the complete worldwide `iptv-org/iptv` directory once per run so users
/// can browse, search, filter by country/category, and watch 18,000+ free live TV channels
/// with zero M3U setup required.
class IptvOrgCatalog {
  IptvOrgCatalog._();
  static final instance = IptvOrgCatalog._();

  static const _apiBase = 'https://iptv-org.github.io/api';

  Future<void>? _loadFuture;
  List<IptvOrgChannel> _channels = const [];
  List<IptvCountry> _countries = const [];
  List<IptvCategory> _categories = const [];
  Map<String, IptvCountry> _countryByCode = const {};
  Map<String, int> _countryCounts = const {};
  bool loaded = false;

  List<IptvOrgChannel> get channels => _channels;
  List<IptvCountry> get countries => _countries;
  List<IptvCategory> get categories => _categories;
  Map<String, int> get countryCounts => _countryCounts;
  String countryName(String code) => _countryByCode[code.toUpperCase()]?.name ?? code;
  String countryFlag(String code) => _countryByCode[code.toUpperCase()]?.flag ?? '📺';

  Future<void> ensureLoaded({bool forceRefresh = false}) {
    if (loaded && !forceRefresh) return Future.value();
    if (_loadFuture != null && !forceRefresh) return _loadFuture!;
    _loadFuture = _fetchAll().catchError((Object e) {
      _loadFuture = null;
      throw e;
    });
    return _loadFuture!;
  }

  Future<void> _fetchAll() async {
    Future<List<dynamic>> fetchList(String file) async {
      final res = await netClient
          .get(Uri.parse('$_apiBase/$file'), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw http.ClientException('iptv-org $file HTTP ${res.statusCode}');
      final decoded = json.decode(utf8.decode(res.bodyBytes));
      return decoded is List ? decoded : const [];
    }

    final results = await Future.wait([
      fetchList('channels.json'),
      fetchList('streams.json'),
      fetchList('countries.json'),
      fetchList('categories.json'),
      fetchList('logos.json').catchError((_) => const <dynamic>[]),
    ]);

    final rawChannels = results[0];
    final rawStreams = results[1];
    final rawCountries = results[2];
    final rawCategories = results[3];
    final rawLogos = results[4];

    // Map channelId -> best logo URL
    final logoMap = <String, String>{};
    for (final raw in rawLogos) {
      if (raw is! Map) continue;
      final cid = '${raw['channel'] ?? ''}';
      final url = '${raw['url'] ?? ''}';
      if (cid.isEmpty || !url.startsWith('http')) continue;
      logoMap.putIfAbsent(cid, () => url);
    }

    // Map channelId -> channel metadata
    final metaMap = <String, Map<String, dynamic>>{};
    for (final raw in rawChannels) {
      if (raw is! Map) continue;
      final cid = '${raw['id'] ?? ''}';
      if (cid.isEmpty || raw['closed'] != null) continue;
      metaMap[cid] = Map<String, dynamic>.from(raw);
    }

    // Join streams -> playable channels (preferring first stream per channel+quality)
    final out = <IptvOrgChannel>[];
    final seenUrls = <String>{};
    final counts = <String, int>{};

    for (final raw in rawStreams) {
      if (raw is! Map) continue;
      final url = '${raw['url'] ?? ''}'.trim();
      if (!url.startsWith('http') || !seenUrls.add(url)) continue;
      final cid = '${raw['channel'] ?? ''}'.trim();
      final meta = cid.isNotEmpty ? metaMap[cid] : null;
      final title = '${raw['title'] ?? meta?['name'] ?? ''}'.trim();
      final name = (meta?['name'] as String?)?.trim().isNotEmpty == true ? '${meta!['name']}'.trim() : title;
      if (name.isEmpty) continue;
      final country = '${meta?['country'] ?? ''}'.trim().toUpperCase();
      final catsRaw = meta?['categories'];
      final cats = catsRaw is List ? [for (final c in catsRaw) '$c'] : const <String>[];
      final quality = (raw['quality'] as String?)?.trim();
      final isNsfw = meta?['is_nsfw'] == true || cats.contains('xxx');
      if (country.isNotEmpty) counts[country] = (counts[country] ?? 0) + 1;

      out.add(IptvOrgChannel(
        id: cid.isNotEmpty ? cid : url,
        name: name,
        country: country,
        categories: cats,
        url: url,
        logo: logoMap[cid],
        quality: quality?.isNotEmpty == true ? quality : null,
        isNsfw: isNsfw,
      ));
    }

    // Countries with at least 1 live stream, sorted by stream count desc
    final countryList = <IptvCountry>[];
    final countryMap = <String, IptvCountry>{};
    for (final raw in rawCountries) {
      if (raw is! Map) continue;
      final code = '${raw['code'] ?? ''}'.trim().toUpperCase();
      final name = '${raw['name'] ?? code}'.trim();
      final flag = '${raw['flag'] ?? '📺'}';
      if (code.isEmpty) continue;
      final c = IptvCountry(code: code, name: name, flag: flag);
      countryMap[code] = c;
      if ((counts[code] ?? 0) > 0) countryList.add(c);
    }
    countryList.sort((a, b) => (counts[b.code] ?? 0).compareTo(counts[a.code] ?? 0));

    final catList = <IptvCategory>[];
    for (final raw in rawCategories) {
      if (raw is! Map) continue;
      final id = '${raw['id'] ?? ''}'.trim();
      final name = '${raw['name'] ?? id}'.trim();
      if (id.isNotEmpty) catList.add(IptvCategory(id: id, name: name));
    }

    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _channels = out;
    _countries = countryList;
    _categories = catList;
    _countryByCode = countryMap;
    _countryCounts = counts;
    loaded = true;
  }

  List<IptvOrgChannel> filter({
    String query = '',
    String? countryCode,
    String? categoryId,
    bool includeNsfw = false,
  }) {
    final q = query.trim().toLowerCase();
    final cc = countryCode?.trim().toUpperCase();
    final cat = categoryId?.trim().toLowerCase();
    return [
      for (final c in _channels)
        if ((includeNsfw || !c.isNsfw) &&
            (cc == null || cc.isEmpty || c.country == cc) &&
            (cat == null || cat.isEmpty || c.categories.contains(cat)) &&
            (q.isEmpty ||
                c.name.toLowerCase().contains(q) ||
                c.id.toLowerCase().contains(q) ||
                countryName(c.country).toLowerCase().contains(q)))
          c,
    ];
  }
}
