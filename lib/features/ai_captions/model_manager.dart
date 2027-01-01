// Manages SHA-256-verified on-device Whisper models (whisper.cpp, MIT) for 100% free,
// offline auto-detect speech recognition without Google Voice or any cloud STT API.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/subtitles/whisper_sync.dart';

enum AiCaptionModelSize {
  tiny('Fast · Tiny (32 MB)'),
  base('Accurate · Base (60 MB)');

  const AiCaptionModelSize(this.label);
  final String label;

  WhisperModel get whisperModel =>
      this == AiCaptionModelSize.base ? WhisperModel.base : WhisperModel.tiny;
}

class ModelManagerService extends ChangeNotifier {
  ModelManagerService._();
  static final instance = ModelManagerService._();

  static const _kSizePref = 'ai_captions.model_size';

  AiCaptionModelSize selectedSize = AiCaptionModelSize.tiny;
  String? installedPath;
  bool initialized = false;

  ValueListenable<double?> get downloadProgress => WhisperModels.instance.progress;
  ValueListenable<String?> get downloadStatus => WhisperModels.instance.status;

  /// True on platforms where the native `cineaniplex_whisper` library is bundled
  /// (Windows, Linux, macOS, Android, iOS, Apple TV). Safe `false` on Web / Smart TVs.
  bool get isSupported => !kIsWeb && whisperOffered;
  bool get isReady => installedPath != null && installedPath!.isNotEmpty;
  bool get isDownloading => WhisperModels.instance.progress.value != null;

  Future<void> init() async {
    if (initialized) return;
    initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final idx = (prefs.getInt(_kSizePref) ?? 0).clamp(0, AiCaptionModelSize.values.length - 1);
      selectedSize = AiCaptionModelSize.values[idx];
    } catch (_) {}
    if (isSupported) {
      await refreshInstalled();
    }
    notifyListeners();
  }

  Future<void> selectSize(AiCaptionModelSize size) async {
    if (selectedSize == size) return;
    selectedSize = size;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kSizePref, size.index);
    } catch (_) {}
    await refreshInstalled();
    notifyListeners();
  }

  Future<String?> refreshInstalled() async {
    if (!isSupported) {
      installedPath = null;
      return null;
    }
    // Prefer the selected model, fall back to whichever verified model is already cached.
    var path = await WhisperModels.instance.find(selectedSize.whisperModel);
    if (path == null) {
      for (final m in const [WhisperModel.tiny, WhisperModel.base]) {
        path = await WhisperModels.instance.find(m);
        if (path != null) break;
      }
    }
    installedPath = path;
    notifyListeners();
    return path;
  }

  Future<bool> downloadSelected() async {
    if (!isSupported || isDownloading) return false;
    final ok = await WhisperModels.instance.download(selectedSize.whisperModel);
    await refreshInstalled();
    return ok;
  }

  void cancelDownload() {
    WhisperModels.instance.cancel();
    notifyListeners();
  }

  Future<void> deleteSelected() async {
    if (!isSupported) return;
    await WhisperModels.instance.delete(selectedSize.whisperModel);
    await refreshInstalled();
  }
}
