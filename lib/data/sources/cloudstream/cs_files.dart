// Optional CloudStream cache file manager stub.
import 'dart:io';
import '../plugins/js_plugins.dart' show PluginEntry;

class CsFiles {
  static Future<void> tidy(Directory dir, List<PluginEntry> entries) async {}
  static Future<void> release(Directory dir) async {}
  static Future<String> get(Directory dir, PluginEntry p) =>
      throw UnsupportedError('CloudStream engine is not bundled on this build.');
}
