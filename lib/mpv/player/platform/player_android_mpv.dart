import '../player_native.dart';
import '../video_rect_support.dart';

/// CineAniPlex addition: upstream's Android mpv backend, plus [VideoRectSupport].
///
/// Upstream only plays full screen, so its Android video container always fills
/// the window. CineAniPlex also shows video inside watch-party tiles, so the
/// container is moved to the [Video] widget's bounds (`setVideoRect` in
/// MpvPlayerCore.kt / MpvPlayerPlugin.kt, marked "CineAniPlex").
class PlayerAndroidMpv extends PlayerNative with VideoRectSupport {
  PlayerAndroidMpv({super.hardwareDecoding});
}
