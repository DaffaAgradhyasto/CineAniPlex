import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override init() {
    super.init()
    AppDelegate.allowMoreOpenFiles()
  }

  // A Mac gives an app 256 open files (connections included). Asking every source at once can
  // exceed that; raise the soft limit up to the hard limit (max 4096).
  private static func allowMoreOpenFiles() {
    var limit = rlimit()
    guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
    let wanted = min(rlim_t(4096), limit.rlim_max)
    guard limit.rlim_cur < wanted else { return }
    limit.rlim_cur = wanted
    if setrlimit(RLIMIT_NOFILE, &limit) != 0 {
      NSLog("CineAniPlex: the open-file limit stays as it was (errno %d)", errno)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
