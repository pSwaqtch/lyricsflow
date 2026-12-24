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
    /// Playlists and albums from the last [collections] call, so one can be started by id.
    private var playableCollections: [String: any PlayableMusicItem] = [:]
    /// Catalog artwork by song, for songs whose own artwork only MusicKit can load.
    private var catalogArtwork: [MusicItemID: Artwork] = [:]
    private var artworkRequested: Set<MusicItemID> = []
    private var artworkPending: [MusicItemID] = []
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
        var data = metadata(song)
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
            return try await request.response().songs.map(metadata)
        case "playTrack":
            guard (try await MusicSubscription.current).canPlayCatalogContent else { throw PlaybackFailure.subscription }
            let song = try await catalogSong(arguments)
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
                var data = metadata(song)
                data["queueId"] = entry.id
                return data
            }
        case "enqueue":
            try requireOwnQueue()
            let song = try await catalogSong(arguments)
            guard currentEntry != nil else {
                ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: [song])
                try await player.play()
                return nil
            }
            try await ApplicationMusicPlayer.shared.queue.insert(
                song, position: arguments["next"] as? Bool == true ? .afterCurrentEntry : .tail)
        case "dequeue":
            try requireOwnQueue()
            guard let id = arguments["queueId"] as? String, id != currentEntry?.id else {
                throw PlaybackFailure.invalidArgument
            }
            ApplicationMusicPlayer.shared.queue.entries.removeAll { $0.id == id }
        case "move":
            // Places an upcoming song before another one, or last when no other is given.
            try requireOwnQueue()
            var entries = ApplicationMusicPlayer.shared.queue.entries
            guard let id = arguments["queueId"] as? String, id != currentEntry?.id,
                  let from = entries.firstIndex(where: { $0.id == id }) else {
                throw PlaybackFailure.invalidArgument
            }
            let entry = entries.remove(at: from)
            let before = arguments["before"] as? String
            entries.insert(entry, at: entries.firstIndex { $0.id == before } ?? entries.endIndex)
            ApplicationMusicPlayer.shared.queue.entries = entries
        case "collections":
            try requireOwnQueue()
            return try await collections()
        case "playCollection":
            try requireOwnQueue()
            guard (try await MusicSubscription.current).canPlayCatalogContent else { throw PlaybackFailure.subscription }
            guard let id = arguments["id"] as? String else { throw PlaybackFailure.invalidArgument }
            if playableCollections[id] == nil { _ = try await collections() }
            switch playableCollections[id] {
            case let playlist as Playlist:
                ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: [playlist])
            case let album as Album:
                ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: [album])
            default: throw PlaybackFailure.unavailable("That playlist is no longer available. Reload the list.")
            }
            try await player.play()
        case "recent": return history.map(metadata)
        case "skip":
            guard let count = arguments["count"] as? Int, count > 0, count <= searchLimit else {
                throw PlaybackFailure.invalidArgument
            }
            for _ in 0..<count { try await player.skipToNextEntry() }
        default: throw PlaybackFailure.unavailable("Unsupported Apple Music operation: \(name)")
        }
        return nil
    }

    /// Song details whose cover any app or browser can load. Queued songs only carry a
    /// "musicKit:" cover, so theirs is looked up and appears in a later call.
    private func metadata(_ song: Song) -> [String: Any] {
        var data = songMetadata(song)
        if song.artwork?.url(width: 300, height: 300)?.scheme == "https" { return data }
        let artwork = catalogArtwork[song.id]
        data["artUrl"] = artwork?.url(width: 300, height: 300)?.absoluteString
        data["coverUrl"] = artwork?.url(width: 600, height: 600)?.absoluteString
        if artworkRequested.insert(song.id).inserted {
            // The task starts once the caller has gone through its whole list.
            if artworkPending.isEmpty { Task { await loadCatalogArtwork() } }
            artworkPending.append(song.id)
        }
        return data
    }

    private func loadCatalogArtwork() async {
        let ids = artworkPending
        artworkPending = []
        let request = MusicCatalogResourceRequest<Song>(matching: \.id, memberOf: ids)
        guard let songs = try? await request.response().items else { return }
        for song in songs { catalogArtwork[song.id] = song.artwork }
    }

    private func requireOwnQueue() throws {
        guard !followsMusicApp else {
            throw PlaybackFailure.unavailable("Choose the Lyricsflow player to change the queue or browse music.")
        }
    }

    private func catalogSong(_ arguments: [String: Any]) async throws -> Song {
        guard let id = arguments["uri"] as? String, !id.isEmpty else { throw PlaybackFailure.invalidArgument }
        let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
        guard let song = try await request.response().items.first else {
            throw PlaybackFailure.unavailable("This song is not available in your Apple Music storefront.")
        }
        return song
    }

    /// The user's own playlists, then Apple's recommendations.
    private func collections() async throws -> [[String: Any]] {
        guard #available(macOS 14.0, iOS 16.0, *) else {
            throw PlaybackFailure.unavailable("Browsing playlists requires iOS 16 or later.")
        }
        var found: [[String: Any]] = []
        playableCollections.removeAll()
        func add(_ item: any PlayableMusicItem, id: String, title: String, subtitle: String?, section: String,
                 artwork: Artwork?) {
            guard playableCollections[id] == nil else { return }
            playableCollections[id] = item
            var data: [String: Any] = ["id": id, "title": title, "section": section]
            data["subtitle"] = subtitle
            // Library artwork can use a scheme only MusicKit can load.
            if let url = artwork?.url(width: 300, height: 300), url.scheme == "https" {
                data["artUrl"] = url.absoluteString
            }
            found.append(data)
        }
        var library = MusicLibraryRequest<Playlist>()
        library.limit = 100
        for playlist in try await library.response().items {
            add(playlist, id: playlist.id.rawValue, title: playlist.name, subtitle: playlist.curatorName,
                section: "Your playlists", artwork: playlist.artwork)
        }
        for group in try await MusicPersonalRecommendationsRequest().response().recommendations {
            let section = group.title ?? "For you"
            for playlist in group.playlists {
                add(playlist, id: playlist.id.rawValue, title: playlist.name, subtitle: playlist.curatorName,
                    section: section, artwork: playlist.artwork)
            }
            for album in group.albums {
                add(album, id: album.id.rawValue, title: album.title, subtitle: album.artistName,
                    section: section, artwork: album.artwork)
            }
        }
        return found
    }

    // Disconnect the Lyricsflow session without changing OS-wide Apple authorization.
    func disconnect() {
        if !followsMusicApp { player.pause() }
        history.removeAll()
        lastSongID = nil
    }
}
