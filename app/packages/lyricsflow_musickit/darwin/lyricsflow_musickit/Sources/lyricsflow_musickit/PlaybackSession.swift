// Defines the native playback contract and serialized metadata shared with Dart.
import Foundation
import MusicKit

enum PlaybackFailure: LocalizedError {
    case unavailable(String), permission, subscription, invalidArgument, emptyQueue
    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): return reason
        case .permission: return "Allow Lyricsflow to access Music in your device's privacy settings, then reconnect."
        case .subscription: return "An active Apple Music subscription is required for catalog playback."
        case .invalidArgument: return "The Apple Music command contains an invalid argument."
        case .emptyQueue: return "Search Apple Music and choose a song to start playback."
        }
    }
}

@MainActor
protocol PlaybackSession: AnyObject {
    func connect(requestPermission: Bool) async throws -> Bool
    func account() async throws -> [String: Any]
    func nowPlaying() throws -> [String: Any]?
    func command(_ name: String, arguments: [String: Any]) async throws -> Any?
    func disconnect()
}

@available(macOS 14.0, iOS 15.0, *)
func songMetadata(_ song: Song) -> [String: Any] {
    let millisecondsPerSecond = 1000.0
    var data: [String: Any] = [
        "id": song.id.rawValue, "uri": song.id.rawValue, "title": song.title,
        "artist": song.artistName, "album": song.albumTitle ?? "",
        "durationMs": Int((song.duration ?? 0) * millisecondsPerSecond)
    ]
    data["artUrl"] = song.artwork?.url(width: 300, height: 300)?.absoluteString
    data["coverUrl"] = song.artwork?.url(width: 600, height: 600)?.absoluteString
    return data
}
