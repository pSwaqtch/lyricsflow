import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  /// App-menu actions forwarded to Dart (see `macos_menu.dart`).
  private var menuChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    menuChannel = FlutterMethodChannel(
      name: "lyrics_app/menu",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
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
    menuChannel?.invokeMethod("openSettings", arguments: nil)
  }
}
