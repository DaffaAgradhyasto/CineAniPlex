import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/services.dart';

import 'account/account.dart';
import 'net.dart';
import 'server_router.dart';

const _filesChannel = MethodChannel('cineaniplex/files');

String? mediaMimeForPath(String path, {bool allowVideo = true}) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (allowVideo) {
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.webm')) return 'video/webm';
  }
  return null;
}

/// Opens either the native Gallery / Photo Picker ([gallery]: true) or the native File Picker
/// ([gallery]: false) on Android, Windows, macOS, and Linux.
/// Returns the local file path, or null if cancelled or unavailable on this device.
Future<String?> pickLocalMedia({bool allowVideo = true, bool gallery = true}) async {
  if (kIsWeb) return null;
  try {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final method = gallery
          ? (allowVideo ? 'pickGalleryMedia' : 'pickGalleryImage')
          : (allowVideo ? 'pickMedia' : 'pickImage');
      final path = await _filesChannel.invokeMethod<String>(method);
      return (path != null && path.trim().isNotEmpty) ? path.trim() : null;
    }
    if (Platform.isWindows) {
      final filter = allowVideo
          ? 'Media files (*.png;*.jpg;*.jpeg;*.webp;*.gif;*.mp4;*.webm)|*.png;*.jpg;*.jpeg;*.webp;*.gif;*.mp4;*.webm|All files (*.*)|*.*'
          : 'Images (*.png;*.jpg;*.jpeg;*.webp;*.gif)|*.png;*.jpg;*.jpeg;*.webp;*.gif|All files (*.*)|*.*';
      final initDir = gallery ? r"$env:USERPROFILE\Pictures" : "";
      final setDir = initDir.isNotEmpty ? "if (Test-Path $initDir) { \$d.InitialDirectory = $initDir }; " : "";
      final script =
          "Add-Type -AssemblyName System.Windows.Forms; "
          "\$d = New-Object System.Windows.Forms.OpenFileDialog; "
          "$setDir"
          "\$d.Filter = '$filter'; "
          "if (\$d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\$d.FileName) }";
      final res = await Process.run('powershell', ['-NoProfile', '-Sta', '-Command', script]);
      final out = '${res.stdout}'.trim();
      return (res.exitCode == 0 && out.isNotEmpty) ? out : null;
    }
    if (Platform.isMacOS) {
      final types = allowVideo
          ? '{"public.image", "public.mpeg-4", "org.webmproject.webm"}'
          : '{"public.image"}';
      final res = await Process.run('osascript', [
        '-e',
        'POSIX path of (choose file of type $types)',
      ]);
      final out = '${res.stdout}'.trim();
      return (res.exitCode == 0 && out.isNotEmpty) ? out : null;
    }
    if (Platform.isLinux) {
      final filter = allowVideo
          ? '--file-filter=Images and Videos | *.png *.jpg *.jpeg *.webp *.gif *.mp4 *.webm'
          : '--file-filter=Images | *.png *.jpg *.jpeg *.webp *.gif';
      final res = await Process.run('zenity', ['--file-selection', '--title=Select media', filter]);
      final out = '${res.stdout}'.trim();
      return (res.exitCode == 0 && out.isNotEmpty) ? out : null;
    }
  } catch (_) {
    // TV boxes or platforms without a picker fall back to path/URL input.
  }
  return null;
}

/// Uploads a local image, GIF, or video (max 18 MB) to the CineAniPlex media endpoint
/// using DNS-over-HTTPS resilient HTTP with retry.
/// Throws a plain-language String error on failure.
Future<String> uploadLocalMediaFile(String rawPath, {bool allowVideo = true}) async {
  final cleanPath = rawPath.trim().replaceAll('"', '');
  if (cleanPath.isEmpty) {
    throw allowVideo
        ? 'Select an image, GIF, or video file first.'
        : 'Select an image or GIF file first.';
  }
  final file = File(cleanPath);
  if (!file.existsSync()) {
    throw 'File not found at that path.';
  }
  final mime = mediaMimeForPath(cleanPath, allowVideo: allowVideo);
  if (mime == null) {
    throw allowVideo
        ? 'Unsupported file. Use PNG, JPG, WebP, GIF, MP4, or WebM.'
        : 'Unsupported image. Use PNG, JPG, WebP, or GIF.';
  }
  final bytes = await file.readAsBytes();
  if (bytes.length > 18 * 1024 * 1024) {
    throw 'File is larger than the 18 MB limit.';
  }
  final token = Account.pb.authStore.token;
  if (token.isEmpty) {
    throw 'Please sign in first to upload from your device.';
  }
  final fname = cleanPath.split(RegExp(r'[\\/]')).last;
  Object? lastErr;
  for (var attempt = 0; attempt < 2; attempt++) {
    final client = resilientClient();
    try {
      final res = await ServerRouter.runWithFailover(
        (base) => client
            .post(
              Uri.parse('$base/api/media/upload'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': mime,
                'X-File-Name': fname,
              },
              body: bytes,
            )
            .timeout(const Duration(seconds: 60)),
        statusOf: (r) => r.statusCode,
      );
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode == 200 && data['ok'] == true && data['url'] is String) {
        return data['url'] as String;
      }
      throw '${data['error'] ?? 'Upload failed (HTTP ${res.statusCode})'}';
    } catch (e) {
      lastErr = e;
      if (e is String) rethrow;
      if (attempt == 0) await Future<void>.delayed(const Duration(milliseconds: 600));
    } finally {
      client.close();
    }
  }
  throw lastErr is String ? lastErr : "Couldn't upload media. Check your connection and try again.";
}
