import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  /// App-menu actions forwarded to Dart (see `main.dart`).
  private var menuChannel: FlutterMethodChannel?
  private(set) var statusMenu: StatusMenu?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "lyricsflow/menu",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    menuChannel = channel
    statusMenu = StatusMenu(channel: channel, window: self)
    // Closing only hides it: the player goes on, and the menu bar item reopens it.
    isReleasedWhenClosed = false
    hookSettingsMenuItem()

    super.awakeFromNib()
  }

  // Start hidden: Dart (window_manager) shows the window once it is sized
  // and, if enabled, full screen, so no blank frame flashes at launch.
  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }

  /// The template's "Preferences…" item (Cmd+,) has no action; point it at
  /// the app's settings overlay and use the current macOS name.
  private func hookSettingsMenuItem() {
    guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
      let item = appMenu.items.first(where: { $0.keyEquivalent == "," })
    else { return }
    item.title = "Settings…"
    item.target = self
    item.action = #selector(openSettings(_:))
  }

  @objc private func openSettings(_ sender: Any?) {
    statusMenu?.openWindow()
    menuChannel?.invokeMethod("openSettings", arguments: nil)
  }
}
