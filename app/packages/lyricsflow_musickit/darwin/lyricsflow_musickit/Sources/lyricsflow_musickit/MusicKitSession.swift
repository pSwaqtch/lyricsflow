// Owns an authorized MusicKit player and catalog/queue operations on Apple platforms.
import Foundation
import MusicKit
#if os(iOS)
import AVFAudio
#endif

@available(macOS 14.0, iOS 15.0, *)
@MainActor
final class MusicKitSession: PlaybackSession {
    private let followsMusicApp: Bool
    private var player: MusicKit.MusicPlayer {
        #if os(iOS)
        if followsMusicApp { return SystemMusicPlayer.shared }
        #endif
        return ApplicationMusicPlayer.shared
    }
    private var currentEntry: MusicKit.MusicPlayer.Queue.Entry? {
        #if os(iOS)
        if followsMusicApp { return SystemMusicPlayer.shared.queue.currentEntry }
        #endif
        return ApplicationMusicPlayer.shared.queue.currentEntry
    }
    private var history: [Song] = []
    private var lastSongID: MusicItemID?
    #if os(iOS)
    private var audioSessionConfigured = false
    #endif
    private let historyLimit = 30
    private let searchLimit = 25
    private let millisecondsPerSecond = 1000.0

    init(followsMusicApp: Bool = false) { self.followsMusicApp = followsMusicApp }

    func connect(requestPermission: Bool) async throws -> Bool {
        let status = requestPermission ? await MusicAuthorization.request() : MusicAuthorization.currentStatus
        if status != .authorized {
            if requestPermission { throw PlaybackFailure.permission }
            return false
        }
        #if os(iOS)
        if !followsMusicApp && !audioSessionConfigured {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            audioSessionConfigured = true
        }
        #endif
        return true
    }

    func account() async throws -> [String: Any] {
        if followsMusicApp {
            return ["name": "Music app on this device", "canControlPlayback": true,
                    "planLabel": "Local playback"]
        }
        let subscription = try await MusicSubscription.current
        return ["name": "Apple Music", "canControlPlayback": subscription.canPlayCatalogContent,
                "planLabel": subscription.canPlayCatalogContent ? "Apple Music" : "Subscription required"]
    }

    func nowPlaying() throws -> [String: Any]? {
        guard let entry = currentEntry, case .song(let song) = entry.item else { return nil }
        if song.id != lastSongID {
            lastSongID = song.id
            history.removeAll { $0.id == song.id }
            history.insert(song, at: 0)
            history = Array(history.prefix(historyLimit))
        }
        var data = songMetadata(song)
        data["progressMs"] = Int(max(0, player.playbackTime) * millisecondsPerSecond)
        data["isPlaying"] = player.state.playbackStatus == .playing
        return data
    }

    func command(_ name: String, arguments: [String: Any]) async throws -> Any? {
        switch name {
        case "play":
            guard currentEntry != nil else { throw PlaybackFailure.emptyQueue }
            try await player.play()
        case "pause": player.pause()
        case "next": try await player.skipToNextEntry()
        case "previous": try await player.skipToPreviousEntry()
        case "seek":
            guard let position = arguments["positionMs"] as? Int, position >= 0 else {
                throw PlaybackFailure.invalidArgument
            }
            player.playbackTime = Double(position) / millisecondsPerSecond
        case "search":
            guard let term = arguments["query"] as? String, !term.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw PlaybackFailure.invalidArgument
            }
            var request = MusicCatalogSearchRequest(term: term, types: [Song.self])
            request.limit = searchLimit
            return try await request.response().songs.map(songMetadata)
        case "playTrack":
            guard (try await MusicSubscription.current).canPlayCatalogContent else { throw PlaybackFailure.subscription }
            guard let id = arguments["uri"] as? String, !id.isEmpty else { throw PlaybackFailure.invalidArgument }
            let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
            guard let song = try await request.response().items.first else {
                throw PlaybackFailure.unavailable("This song is not available in your Apple Music storefront.")
            }
            #if os(iOS)
            if followsMusicApp { SystemMusicPlayer.shared.queue = MusicKit.MusicPlayer.Queue(for: [song]) }
            else { ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: [song]) }
            #else
            ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: [song])
            #endif
            try await player.play()
        case "queue":
            guard !followsMusicApp else { throw PlaybackFailure.unavailable("Queue browsing is available in the Lyricsflow player.") }
            let entries = Array(ApplicationMusicPlayer.shared.queue.entries)
            guard let current = currentEntry,
                  let index = entries.firstIndex(where: { $0.id == current.id }) else { return [] }
            return entries.dropFirst(index + 1).compactMap { entry -> [String: Any]? in
                guard case .song(let song) = entry.item else { return nil }
                return songMetadata(song)
            }
        case "recent": return history.map(songMetadata)
        case "skip":
            guard let count = arguments["count"] as? Int, count > 0, count <= searchLimit else {
                throw PlaybackFailure.invalidArgument
            }
            for _ in 0..<count { try await player.skipToNextEntry() }
        default: throw PlaybackFailure.unavailable("Unsupported Apple Music operation: \(name)")
        }
        return nil
    }

    // Disconnect the Lyricsflow session without changing OS-wide Apple authorization.
    func disconnect() {
        if !followsMusicApp { player.pause() }
        history.removeAll()
        lastSongID = nil
    }
}
