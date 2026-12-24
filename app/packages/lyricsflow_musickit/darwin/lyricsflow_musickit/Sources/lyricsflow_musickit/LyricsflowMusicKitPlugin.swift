// Routes Flutter calls to an authorized native player without exporting credentials.
import Foundation
#if os(macOS)
import FlutterMacOS
#else
import Flutter
import UIKit
#endif

@MainActor
public final class LyricsflowMusicKitPlugin: NSObject, @preconcurrency FlutterPlugin {
    private var sessions: [String: any PlaybackSession] = [:]
    #if os(macOS)
    private var capture: Any? // SystemAudioCapture; stored untyped for macOS 12
    private var activity: NSObjectProtocol?
    private var channel: FlutterMethodChannel?

    /// Host duties that belong to the Mac rather than to one player. Nil means not handled here.
    private func hostCall(_ call: FlutterMethodCall) throws -> Any?? {
        let arguments = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "hostActivity":
            // Keeps timers and the control server responsive while the window is hidden.
            if arguments["active"] as? Bool == true {
                if activity == nil {
                    activity = ProcessInfo.processInfo.beginActivity(
                        options: .userInitiatedAllowingIdleSystemSleep, reason: "Sharing playback controls")
                }
            } else if let current = activity {
                ProcessInfo.processInfo.endActivity(current)
                activity = nil
            }
            return .some(nil)
        case "captureRate":
            guard #available(macOS 14.4, *) else { throw CaptureFailure.unsupported }
            return try defaultOutputSampleRate()
        case "captureStart":
            guard #available(macOS 14.4, *) else { throw CaptureFailure.unsupported }
            guard let pid = arguments["excludePid"] as? Int,
                  let pipe = arguments["pipe"] as? String else { throw PlaybackFailure.invalidArgument }
            let session = capture as? SystemAudioCapture ?? SystemAudioCapture()
            capture = session
            try session.start(excluding: pid_t(pid), pipe: pipe) { [weak self] on in
                DispatchQueue.main.async { self?.channel?.invokeMethod("soundChanged", arguments: on) }
            }
            return .some(nil)
        case "captureStatus":
            guard #available(macOS 14.4, *), let session = capture as? SystemAudioCapture else {
                return ["running": false, "heard": false]
            }
            return session.status()
        case "captureStop":
            if #available(macOS 14.4, *) { (capture as? SystemAudioCapture)?.stop() }
            capture = nil
            return .some(nil)
        default: return .none
        }
    }
    #else
    private var speaker: SyncedSpeaker?

    /// Playing along with another device. Nil means not handled here.
    private func hostCall(_ call: FlutterMethodCall) throws -> Any?? {
        let arguments = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "speakerStart":
            guard let host = arguments["host"] as? String, let name = arguments["name"] as? String else {
                throw PlaybackFailure.invalidArgument
            }
            speaker?.stop()
            let id = UIDevice.current.identifierForVendor?.uuidString ?? name
            let created = SyncedSpeaker(host: host, port: 1704, id: id, name: name)
            try created.start()
            speaker = created
            return .some(nil)
        case "speakerConnected": return speaker?.status().connected ?? false
        case "speakerStop":
            speaker?.stop()
            speaker = nil
            return .some(nil)
        default: return .none
        }
    }
    #endif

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
            let plugin = LyricsflowMusicKitPlugin()
            #if os(macOS)
            plugin.channel = channel
            #endif
            registrar.addMethodCallDelegate(plugin, channel: channel)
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
        do {
            if let handled = try hostCall(call) {
                result(handled)
                return
            }
        } catch {
            result(FlutterError(code: "host_error", message: error.localizedDescription, details: nil))
            return
        }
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
