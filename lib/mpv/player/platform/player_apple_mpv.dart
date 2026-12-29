import '../player_native.dart';
import '../video_rect_support.dart';

/// CineAniPlex addition: upstream's iOS/macOS mpv backend, plus [VideoRectSupport].
///
/// Upstream's Apple video layer always fills the window; CineAniPlex also shows video
/// inside watch-party tiles, so the layer follows the [Video] widget's bounds
/// (`setVideoRect` / `cineaniplexSetVideoRect` in Runner/MpvPlayer, marked "CineAniPlex").
class PlayerAppleMpv extends PlayerNative with VideoRectSupport {
  PlayerAppleMpv();
}
