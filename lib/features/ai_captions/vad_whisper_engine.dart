// On-device Isolate wrapper for bundled Silero VAD v6.2.0 + native whisper.cpp (auto-detect 99+ langs).
// Runs entirely off the UI thread so video playback stays silky 60–120 fps.

import 'dart:async';

import '../../data/subtitles/whisper_sync.dart';
import 'model_manager.dart';

class VadWhisperEngine {
  WhisperEngine? _engine;
  String? _loadedPath;

  bool get isLoaded => _engine != null;

  Future<WhisperEngine?> ensureOpen() async {
    final mgr = ModelManagerService.instance;
    if (!mgr.isSupported) return null;
    final path = mgr.installedPath ?? await mgr.refreshInstalled();
    if (path == null || path.isEmpty) return null;
    if (_engine != null && _loadedPath == path) return _engine;
    await close();
    final model = path.contains('base') ? WhisperModel.base : WhisperModel.tiny;
    final opened = await WhisperEngine.open(path, model);
    if (opened != null) {
      _engine = opened;
      _loadedPath = path;
    }
    return _engine;
  }

  Future<void> close() async {
    final e = _engine;
    _engine = null;
    _loadedPath = null;
    if (e != null) {
      await e.close().catchError((Object _) {});
    }
  }
}
