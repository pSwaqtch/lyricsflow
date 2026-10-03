// Menubar control for the Mac side of audio-sync.
//
// Drives the two LaunchAgents (com.audiosync.server / .client) rather than
// owning snapserver itself, so KeepAlive and start-at-login keep working.
// "Quit everything" boots the agents out so they stay down until you say
// otherwise -- quitting the tray alone leaves audio playing.

import AppKit

let serverLabel = "com.audiosync.server"
let clientLabel = "com.audiosync.client"
let agentsDir   = ("~/Library/LaunchAgents" as NSString).expandingTildeInPath
let repoDir     = "/Volumes/Power/projects/audio-sync"

@discardableResult
func sh(_ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", args.joined(separator: " ")]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

func guiTarget(_ label: String) -> String { "gui/\(getuid())/\(label)" }

// SF Symbol rasterised into an ordinary bitmap.
//
// An NSImage straight from systemSymbolName is allocated ZERO layout width in
// an NSMenu here -- the item renders with no icon and no gap, whatever the
// template flag or size. Drawing it into a plain NSImage gives it real width
// (measured: 22pt vs 0pt). Marked as a template so it stays monochrome and
// follows light/dark mode.
func icon(_ name: String) -> NSImage? {
    guard let src = NSImage(systemSymbolName: name, accessibilityDescription: nil)
    else { return nil }
    let size = NSSize(width: 16, height: 16)
    let out = NSImage(size: size)
    out.lockFocus()
    src.draw(in: NSRect(origin: .zero, size: size))
    out.unlockFocus()
    out.isTemplate = true
    return out
}

func isLoaded(_ label: String) -> Bool {
    sh(["launchctl", "print", guiTarget(label), ">/dev/null", "2>&1"]).0 == 0
}

func isRunning(_ pattern: String) -> Bool {
    sh(["pgrep", "-f", "'\(pattern)'", ">/dev/null", "2>&1"]).0 == 0
}

final class Tray: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    var timer: Timer?

    let statusItem   = NSMenuItem(title: "Checking…", action: nil, keyEquivalent: "")
    let startItem    = NSMenuItem()
    let restartItem  = NSMenuItem()
    let quitAllItem  = NSMenuItem()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem.isEnabled = false
        menu.addItem(statusItem)
        menu.addItem(.separator())

        restartItem.title = "Restart"
        restartItem.target = self
        restartItem.action = #selector(restart)
        restartItem.image = icon("arrow.clockwise")
        menu.addItem(restartItem)

        startItem.title = "Start"
        startItem.target = self
        startItem.action = #selector(startAgents)
        startItem.image = icon("play.fill")
        menu.addItem(startItem)

        quitAllItem.title = "Stop audio (unload agents)"
        quitAllItem.target = self
        quitAllItem.action = #selector(stopAgents)
        quitAllItem.image = icon("stop.fill")
        menu.addItem(quitAllItem)

        menu.addItem(.separator())

        let web = NSMenuItem(title: "Open Snapweb", action: #selector(openWeb), keyEquivalent: "")
        web.target = self
        web.image = icon("globe")
        menu.addItem(web)

        let logs = NSMenuItem(title: "View server log", action: #selector(viewLog), keyEquivalent: "")
        logs.target = self
        logs.image = icon("doc.text")
        menu.addItem(logs)

        let clientLog = NSMenuItem(title: "View client log", action: #selector(viewClientLog), keyEquivalent: "")
        clientLog.target = self
        clientLog.image = icon("doc.plaintext")
        menu.addItem(clientLog)

        menu.addItem(.separator())

        let quitTray = NSMenuItem(title: "Quit tray (audio keeps playing)",
                                  action: #selector(quitTray), keyEquivalent: "q")
        quitTray.target = self
        quitTray.image = icon("xmark.circle")
        menu.addItem(quitTray)

        item.menu = menu
        menu.delegate = self
        sync()

        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in self.sync() }
    }

    func sync() {
        let serverUp = isRunning("snapserver -c")
        let clientUp = isRunning("snapclient -h 127.0.0.1")
        let loaded   = isLoaded(serverLabel) || isLoaded(clientLabel)

        let title: String
        if serverUp && clientUp      { title = "●"; statusItem.title = "Running" }
        else if serverUp || clientUp { title = "◐"; statusItem.title = serverUp ? "Server only" : "Client only" }
        else if loaded               { title = "○"; statusItem.title = "Loaded, not running" }
        else                         { title = "○"; statusItem.title = "Stopped" }

        statusItem.image = icon(serverUp && clientUp ? "speaker.wave.2.fill" : "speaker.slash.fill")

        // Monochrome: the glyph shape carries the state, so no colour is
        // needed. labelColor follows the menubar in light and dark mode.
        item.button?.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.foregroundColor: NSColor.labelColor,
                         .font: NSFont.systemFont(ofSize: 14)])

        startItem.isEnabled   = !(serverUp && clientUp)
        quitAllItem.isEnabled = loaded || serverUp || clientUp
    }

    @objc func startAgents() {
        let uid = getuid()
        sh(["launchctl", "bootstrap", "gui/\(uid)", "\(agentsDir)/\(serverLabel).plist", "2>/dev/null"])
        sh(["launchctl", "kickstart", "-k", guiTarget(serverLabel), "2>/dev/null"])
        sh(["launchctl", "bootstrap", "gui/\(uid)", "\(agentsDir)/\(clientLabel).plist", "2>/dev/null"])
        sh(["launchctl", "kickstart", "-k", guiTarget(clientLabel), "2>/dev/null"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.sync() }
    }

    @objc func restart() {
        // kickstart -k restarts in place, which is what KeepAlive expects.
        sh(["launchctl", "kickstart", "-k", guiTarget(serverLabel), "2>/dev/null"])
        sh(["launchctl", "kickstart", "-k", guiTarget(clientLabel), "2>/dev/null"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.sync() }
    }

    @objc func stopAgents() {
        // bootout, not just kill: KeepAlive would immediately respawn a kill.
        sh(["launchctl", "bootout", guiTarget(clientLabel), "2>/dev/null"])
        sh(["launchctl", "bootout", guiTarget(serverLabel), "2>/dev/null"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.sync() }
    }

    @objc func openWeb() {
        NSWorkspace.shared.open(URL(string: "http://z-mac.local:1780")!)
    }

    @objc func viewLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/tmp/snapserver.log"))
    }

    @objc func viewClientLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/tmp/snapclient.log"))
    }

    @objc func quitTray() { NSApp.terminate(nil) }
}

extension Tray: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { sync() }
}

let app = NSApplication.shared
let delegate = Tray()
app.delegate = delegate
app.run()
