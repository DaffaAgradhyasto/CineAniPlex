// Optional CloudStream repository resolver stub.
import '../plugins/js_plugins.dart' show PluginEntry;

Future<String?> csResolve(String input) async => null;
String? csRepoLink(String input) => null;
String? csShortCode(String input) => null;
bool isCsRepo(Object? json) => false;

Future<({String name, List<PluginEntry> plugins})> readCsRepo(
  Map<dynamic, dynamic> json,
  String repoUrl,
  Future<String> Function(String url) fetch,
) =>
    throw UnsupportedError('CloudStream engine is not bundled on this build.');

({String hash, List<String> trackers, String? name})? csMagnet(String url) => null;
