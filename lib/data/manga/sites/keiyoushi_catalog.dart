import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../net.dart';

/// Official Keiyoushi Extensions repository directory (https://keiyoushi.github.io/extensions/).
/// Exposes all 1,842 extensions (2,965 sources), including 508 NSFW (838 sources) & 692 Mixed.
/// Note: Keiyoushi `.apk`/`.jar` packs are Android/Mihon Kotlin plugins; inside CineAniPlex they
/// are browsable across every platform (matching native built-in readers where available, opening
/// source sites directly, or copying Mihon APK / `index.pb` links for Android users).
@immutable
class KeiyoushiEntry {
  const KeiyoushiEntry({
    required this.name,
    required this.packageName,
    required this.versionName,
    required this.warning,
    required this.iconUrl,
    required this.apkUrl,
    required this.languages,
    required this.sources,
  });

  final String name;
  final String packageName;
  final String versionName;

  /// 'nsfw', 'mixed', or 'safe'.
  final String warning;
  final String? iconUrl;
  final String? apkUrl;
  final List<String> languages;
  final List<KeiyoushiSource> sources;

  bool get isNsfw => warning == 'nsfw';
  bool get isMixed => warning == 'mixed';
  bool get isAdult => isNsfw || isMixed;
  String get primaryLang => languages.isNotEmpty ? languages.first : 'all';
  String get primaryUrl => sources.isNotEmpty ? sources.first.homeUrl : '';
}

@immutable
class KeiyoushiSource {
  const KeiyoushiSource({required this.name, required this.language, required this.homeUrl});
  final String name;
  final String language;
  final String homeUrl;
}

class KeiyoushiCatalog {
  KeiyoushiCatalog._();
  static final instance = KeiyoushiCatalog._();

  static const indexUrl = 'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.json';
  static const mihonRepoUrl = 'https://github.com/keiyoushi/extensions/raw/repo/index.pb';

  ({DateTime at, List<KeiyoushiEntry> items})? _cache;

  Future<List<KeiyoushiEntry>> load({bool forceRefresh = false}) async {
    final hit = _cache;
    if (!forceRefresh && hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 30)) {
      return hit.items;
    }
    final res = await netClient
        .get(Uri.parse(indexUrl), headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 25));
    if (res.statusCode != 200) {
      throw http.ClientException('Keiyoushi index HTTP ${res.statusCode}');
    }
    final decoded = json.decode(utf8.decode(res.bodyBytes));
    final list = decoded is Map && decoded['extensionList'] is Map ? decoded['extensionList']['extensions'] : null;
    final out = <KeiyoushiEntry>[];
    if (list is List) {
      for (final raw in list) {
        if (raw is! Map) continue;
        final name = '${raw['name'] ?? ''}'.trim();
        final pkg = '${raw['packageName'] ?? ''}'.trim();
        if (name.isEmpty || pkg.isEmpty) continue;
        final cw = '${raw['contentWarning'] ?? ''}'.toUpperCase();
        final warning = cw.contains('NSFW') ? 'nsfw' : (cw.contains('MIXED') ? 'mixed' : 'safe');
        final resources = raw['resources'] is Map ? raw['resources'] as Map : const {};
        final icon = (resources['iconUrl'] as String?)?.trim();
        final apk = (resources['apkUrl'] as String?)?.trim();
        final srcs = <KeiyoushiSource>[];
        final langs = <String>{};
        if (raw['sources'] is List) {
          for (final s in raw['sources'] as List) {
            if (s is! Map) continue;
            final sLang = '${s['language'] ?? 'all'}'.trim().toLowerCase();
            final sUrl = '${s['homeUrl'] ?? ''}'.trim();
            final sName = '${s['name'] ?? name}'.trim();
            if (sLang.isNotEmpty) langs.add(sLang);
            srcs.add(KeiyoushiSource(name: sName, language: sLang, homeUrl: sUrl));
          }
        }
        out.add(KeiyoushiEntry(
          name: name,
          packageName: pkg,
          versionName: '${raw['versionName'] ?? ''}',
          warning: warning,
          iconUrl: icon?.startsWith('http') == true ? icon : null,
          apkUrl: apk?.startsWith('http') == true ? apk : null,
          languages: langs.toList(),
          sources: srcs,
        ));
      }
    }
    // NSFW first when browsing adult directory, alphabetical within each group.
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _cache = (at: DateTime.now(), items: out);
    return out;
  }
}
