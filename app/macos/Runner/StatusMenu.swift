import Cocoa
import FlutterMacOS

/// The menu bar item, which keeps the player reachable while its window is closed.
/// It asks Dart (`menu_bar.dart`) for the current state whenever it opens.
final class StatusMenu: NSObject, NSMenuDelegate {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let song = NSMenuItem(title: "Nothing is playing", action: nil, keyEquivalent: "")
  private lazy var playPause = item("Play", #selector(sendCommand(_:)), "playPause")
  private lazy var next = item("Next", #selector(sendCommand(_:)), "next")
  private lazy var previous = item("Previous", #selector(sendCommand(_:)), "previous")
  private lazy var speakers = item("Play on Several Speakers", #selector(sendCommand(_:)), "toggleSpeakers")

  init(channel: FlutterMethodChannel, window: NSWindow) {
    self.channel = channel
    self.window = window
    super.init()
    let icon = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Lyricsflow")
    icon?.isTemplate = true
    statusItem.button?.image = icon
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.delegate = self
    menu.items = [
      song, .separator(), playPause, next, previous, .separator(), speakers, .separator(),
      item("Open Lyricsflow", #selector(openWindow)),
    ]
    menu.addItem(.separator())
    let quit = NSMenuItem(title: "Quit Lyricsflow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    quit.target = NSApp
    menu.addItem(quit)
    song.isEnabled = false
    show([:])
    statusItem.menu = menu
  }

  private func item(_ title: String, _ action: Selector, _ command: String? = nil) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    item.representedObject = command
    return item
  }

  func menuWillOpen(_ menu: NSMenu) {
    channel.invokeMethod("state", arguments: nil) { [weak self] reply in
      if let state = reply as? [String: Any] { self?.show(state) }
    }
  }

  private func show(_ state: [String: Any]) {
    let playing = state["playing"] as? Bool ?? false
    song.title = state["song"] as? String ?? "Nothing is playing"
    playPause.title = playing ? "Pause" : "Play"
    for item in [playPause, next, previous] { item.isEnabled = state["connected"] as? Bool ?? false }
    let phase = state["speakersPhase"] as? String
    speakers.isHidden = phase == nil
    speakers.isEnabled = phase == "on" || phase == "off"
    speakers.state = phase == "on" ? .on : phase == "off" ? .off : .mixed
    if #available(macOS 14.4, *) { speakers.subtitle = state["speakersNote"] as? String }
  }

  @objc private func sendCommand(_ sender: NSMenuItem) {
    if let command = sender.representedObject as? String { channel.invokeMethod(command, arguments: nil) }
  }

  @objc func openWindow() {
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
}
