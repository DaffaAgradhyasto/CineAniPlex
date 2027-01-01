// Optional CloudStream catalogs stub.
import '../plugins/js_plugins.dart' show PluginCatalog, PluginEntry;
import 'cs_host.dart' show CsLoaded;

class CsCatalogs {
  static List<PluginCatalog> of(PluginEntry p, CsLoaded open) => const [];
  static Future<Object?> page(
    String repoUrl,
    PluginEntry p,
    PluginCatalog pc, {
    int page = 1,
    String? search,
  }) async =>
      const {'metas': []};
  static Future<Object?> meta(String repoUrl, PluginEntry p, String own) async => const {'meta': null};
}
