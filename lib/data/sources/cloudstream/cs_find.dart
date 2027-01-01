// Optional CloudStream finder stub.
import 'dart:async';
import '../film_sources/common.dart' show FoundStream;
import '../plugins/js_plugins.dart' show PluginEntry;

const String csAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';

class CsFind {
  static Future<List<FoundStream>> streams(
    PluginEntry p,
    String file,
    Map<String, Object?> query, {
    Future<void>? stop,
    void Function(List<FoundStream>)? onSome,
  }) async =>
      const [];
}
