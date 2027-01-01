// Optional CloudStream JVM host stub (JVM engine is not bundled in CineAniPlex builds).
import 'dart:async';

class CsLoaded {
  const CsLoaded();
  String get name => '';
  String get mainUrl => '';
  List<String> get tvTypes => const [];
}

class CsHost {
  static bool get ready => false;
  static bool get borrowed => false;
  static Future<CsLoaded> open(String path, {String name = '', String url = ''}) =>
      throw UnsupportedError('CloudStream engine is not bundled on this build.');
  static void log(String plugin, String message) {}
}
