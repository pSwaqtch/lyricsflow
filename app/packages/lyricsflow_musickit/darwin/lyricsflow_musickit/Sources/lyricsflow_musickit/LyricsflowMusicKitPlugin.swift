// Routes Flutter calls to an authorized native player without exporting credentials.
import Foundation
#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

@MainActor
public final class LyricsflowMusicKitPlugin: NSObject, @preconcurrency FlutterPlugin {
    private var sessions: [String: any PlaybackSession] = [:]

    public nonisolated static func register(with registrar: FlutterPluginRegistrar) {
        // Flutter registers plugins on the main thread through a nonisolated generated function.
        // Keep registration synchronous so the channel is ready before Dart sends its first call.
        MainActor.assumeIsolated {
            #if os(macOS)
            let messenger = registrar.messenger
            #else
            let messenger = registrar.messenger()
            #endif
            let channel = FlutterMethodChannel(name: "lyricsflow/musickit", binaryMessenger: messenger)
            registrar.addMethodCallDelegate(LyricsflowMusicKitPlugin(), channel: channel)
        }
    }

    private func session(_ mode: String) throws -> any PlaybackSession {
        guard mode == "appleMusic" || mode == "musicApp" else { throw PlaybackFailure.invalidArgument }
        if let existing = sessions[mode] { return existing }
        let created: any PlaybackSession
        #if os(macOS)
        if mode == "musicApp" { created = MusicAppSession() }
        else if #available(macOS 14.0, *) { created = MusicKitSession() }
        else { throw PlaybackFailure.unavailable("MusicKit playback requires macOS 14 or later. Choose Music app mode on this Mac.") }
        #else
        created = MusicKitSession(followsMusicApp: mode == "musicApp")
        #endif
        sessions[mode] = created
        return created
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let arguments = call.arguments as? [String: Any], let mode = arguments["mode"] as? String else {
            result(FlutterError(code: "invalid_argument", message: "Missing Apple Music playback mode.", details: nil))
            return
        }
        Task { @MainActor in
            do {
                let player = try session(mode)
                if call.method == "restore" || call.method == "connect" {
                    result(try await player.connect(requestPermission: call.method == "connect"))
                } else if call.method == "disconnect" {
                    player.disconnect()
                    result(nil)
                } else {
                    #if os(macOS)
                    let requiresAuthorization = mode != "musicApp"
                    #else
                    let requiresAuthorization = true
                    #endif
                    if requiresAuthorization {
                        guard try await player.connect(requestPermission: false) else { throw PlaybackFailure.permission }
                    }
                    switch call.method {
                    case "profile": result(try await player.account())
                    case "nowPlaying": result(try player.nowPlaying())
                    default: result(try await player.command(call.method, arguments: arguments))
                    }
                }
            } catch {
                let code: String
                if let failure = error as? PlaybackFailure, case .permission = failure { code = "permission_denied" }
                else { code = "apple_music_error" }
                result(FlutterError(code: code, message: error.localizedDescription, details: nil))
            }
        }
    }
}
