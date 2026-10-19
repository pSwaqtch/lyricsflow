// Observes and controls the local macOS Music app through its public scripting dictionary.
#if os(macOS)
import AppKit
import OSLog

@MainActor
final class MusicAppSession: PlaybackSession {
    private let bundleID = "com.apple.Music"
    private let millisecondsPerSecond = 1000.0
    private let automationTimeoutSeconds = 5
    private let maximumArtworkBytes = 2 * 1024 * 1024
    private let logger = Logger(subsystem: "com.krupalvirani.lyricsflow", category: "MusicApp")
    private var artworkTrackID: String?
    private var artworkURL: String?
    private var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    private func run(_ body: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: "with timeout of \(automationTimeoutSeconds) seconds\ntell application id \"\(bundleID)\"\n\(body)\nend tell\nend timeout") else {
            throw PlaybackFailure.invalidArgument
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 { throw PlaybackFailure.permission }
            throw PlaybackFailure.unavailable(error[NSAppleScript.errorMessage] as? String ?? "Music app command failed (\(code)).")
        }
        return result
    }

    func connect(requestPermission: Bool) async throws -> Bool {
        // Dart restores only a previously connected session. Polling waits for
        // Music to open and checks Automation access without launching it.
        if !requestPermission { return true }
        _ = try run("get version")
        return true
    }

    func account() async throws -> [String: Any] {
        ["name": "Music app on this Mac", "canControlPlayback": true, "planLabel": "Local playback"]
    }

    func nowPlaying() throws -> [String: Any]? {
        guard isRunning else { return nil }
        let values = try run("""
            if player state is stopped then return {}
            set t to current track
            return {persistent ID of t, name of t, artist of t, album of t, duration of t, player position, (player state is playing), sound volume}
            """)
        guard values.numberOfItems == 8 else { return nil }
        func text(_ index: Int) -> String { values.atIndex(index)?.stringValue ?? "" }
        func seconds(_ index: Int) -> Double { values.atIndex(index)?.doubleValue ?? 0 }
        if artworkTrackID != text(1) {
            do {
                let artwork = try run("if (count of artworks of current track) > 0 then return raw data of artwork 1 of current track")
                let data = artwork.data
                let mimeType = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
                artworkURL = !data.isEmpty && data.count <= maximumArtworkBytes && NSImage(data: data) != nil
                    ? "data:\(mimeType);base64," + data.base64EncodedString() : nil
            } catch {
                if let failure = error as? PlaybackFailure, case .permission = failure { throw error }
                // Artwork is optional; its failure must not stop lyric timing.
                logger.warning("Music artwork unavailable: \(error.localizedDescription)")
                artworkURL = nil
            }
            artworkTrackID = text(1)
        }
        var result: [String: Any] = ["id": text(1), "title": text(2), "artist": text(3), "album": text(4),
                "durationMs": Int(seconds(5) * millisecondsPerSecond),
                "progressMs": Int(seconds(6) * millisecondsPerSecond),
                "isPlaying": values.atIndex(7)?.booleanValue ?? false,
                "volumePercent": values.atIndex(8)?.int32Value ?? 0]
        result["artUrl"] = artworkURL
        result["coverUrl"] = artworkURL
        return result
    }

    func command(_ name: String, arguments: [String: Any]) async throws -> Any? {
        guard isRunning else { throw PlaybackFailure.unavailable("Open the Music app and start a song first.") }
        let script: String
        switch name {
        case "play": script = "play"
        case "pause": script = "pause"
        case "next": script = "next track"
        case "previous": script = "previous track"
        case "seek":
            guard let position = arguments["positionMs"] as? Int, position >= 0 else { throw PlaybackFailure.invalidArgument }
            script = "set player position to \(Double(position) / millisecondsPerSecond)"
        case "volume":
            guard let percent = arguments["percent"] as? Int, (0...100).contains(percent) else { throw PlaybackFailure.invalidArgument }
            script = "set sound volume to \(percent)"
        default: throw PlaybackFailure.unavailable("The Music app does not expose \(name) through this integration.")
        }
        _ = try run(script)
        return nil
    }

    func disconnect() { /* Music app playback belongs to the user and continues. */ }
}
#endif
