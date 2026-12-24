// Captures everything the Mac plays, except one process, and streams it as 16-bit PCM to a
// local pipe. While captured, that audio is muted at the speakers; macOS restores it as
// soon as the capture ends, including when this app quits unexpectedly.
#if os(macOS)
import AVFAudio
import CoreAudio
import Foundation

enum CaptureFailure: LocalizedError {
    case unsupported, receiverNotReady, system(String, OSStatus), connection(Int32)
    var errorDescription: String? {
        switch self {
        case .unsupported: return "Playing on several speakers requires macOS 14.4 or later."
        case .receiverNotReady: return "The Mac's own synced speaker did not start."
        case .system(let step, let code): return "macOS could not capture audio (\(step), \(code))."
        case .connection(let code): return "The local audio server refused the sound stream (\(code))."
        }
    }
}

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                               mElement: kAudioObjectPropertyElementMain)
}

private func check(_ status: OSStatus, _ step: String) throws {
    guard status == noErr else { throw CaptureFailure.system(step, status) }
}

private func defaultOutput() throws -> AudioObjectID {
    var device = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    var property = address(kAudioHardwarePropertyDefaultOutputDevice)
    try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device),
              "output device")
    return device
}

/// The rate captured audio arrives at; the audio server must be told the same one.
func defaultOutputSampleRate() throws -> Int {
    var rate = Float64(0)
    var size = UInt32(MemoryLayout<Float64>.size)
    var property = address(kAudioDevicePropertyNominalSampleRate)
    try check(AudioObjectGetPropertyData(try defaultOutput(), &property, 0, nil, &size, &rate), "sample rate")
    return Int(rate)
}

/// Written only from the audio queue; read from the main actor for status.
///
/// The server reads at playing speed, so sound it once fell behind on would wait in the pipe, and
/// delay everything after it, for good. A pipe tells how much is waiting, so that can be trimmed.
private final class PCMWriter: @unchecked Sendable {
    private static let frameSize = 4
    private static let bytesWaiting: UInt = 0x4004_667F // FIONREAD, a C macro Swift cannot import
    private let pipe: Int32
    private let trimAbove: Int, dropAbove: Int // bytes waiting
    private let lock = NSLock()
    private var heard = false
    private var broken = false
    private var dropping = false
    private var sounding = false
    private var silentCallbacks = 0
    private let onSound: @Sendable (Bool) -> Void
    private var samples: [Int16] = []
    private var unsent: [UInt8] = []

    /// [onSound] hears when sound starts and stops.
    init(path: String, rate: Int, onSound: @escaping @Sendable (Bool) -> Void) throws {
        self.onSound = onSound
        trimAbove = rate * Self.frameSize * 40 / 1000
        dropAbove = rate * Self.frameSize * 100 / 1000
        // Also open for reading, so that writing never fails while the server reopens its end.
        pipe = open(path, O_RDWR | O_NONBLOCK)
        guard pipe >= 0 else { throw CaptureFailure.connection(errno) }
    }

    /// Whether any sound arrived since the last call, and whether the stream still works.
    func takeStatus() -> (heard: Bool, broken: Bool) {
        lock.lock()
        defer { heard = false; lock.unlock() }
        return (heard, broken)
    }

    /// Interleaved or planar Float32 stereo in, interleaved Int16 stereo out.
    func write(_ list: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let left = first.mData?.assumingMemoryBound(to: Float32.self) else { return }
        let planar = buffers.count > 1
        let channels = planar ? 1 : max(1, Int(first.mNumberChannels))
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float32>.size / channels
        let right = planar ? buffers[1].mData?.assumingMemoryBound(to: Float32.self) : nil
        if samples.count != frames * 2 { samples = [Int16](repeating: 0, count: frames * 2) }
        var audible = false
        for frame in 0..<frames {
            let l = left[frame * channels]
            let r = right?[frame] ?? (channels > 1 ? left[frame * channels + 1] : l)
            if l != 0 || r != 0 { audible = true }
            samples[frame * 2] = Int16(max(-1, min(1, l)) * Float32(Int16.max))
            samples[frame * 2 + 1] = Int16(max(-1, min(1, r)) * Float32(Int16.max))
        }
        // One silent callback can be part of the music.
        silentCallbacks = audible ? 0 : silentCallbacks + 1
        if audible != sounding, audible || silentCallbacks >= 2 {
            sounding = audible
            onSound(audible)
        }
        var inPipe: Int32 = 0
        var sent = ioctl(pipe, Self.bytesWaiting, &inPipe) == 0
        let waiting = Int(inPipe) + unsent.count
        if waiting > dropAbove { dropping = true } else if waiting <= trimAbove { dropping = false }
        if sent, !dropping {
            // One frame less per callback is inaudible and slowly empties the pipe.
            let skipped = waiting > trimAbove ? Self.frameSize : 0
            samples.withUnsafeBytes { unsent.append(contentsOf: $0.dropFirst(skipped)) }
        }
        // Whatever doesn't fit goes first next time, so that frames are never cut apart.
        if !unsent.isEmpty {
            let count = Darwin.write(pipe, unsent, unsent.count)
            if count > 0 { unsent.removeFirst(count) } else if errno != EAGAIN { sent = false }
        }
        lock.lock()
        heard = heard || audible
        broken = broken || !sent
        lock.unlock()
    }

    deinit { Darwin.close(pipe) }
}

@available(macOS 14.4, *)
@MainActor
final class SystemAudioCapture {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var callback: AudioDeviceIOProcID?
    private var writer: PCMWriter?
    private let queue = DispatchQueue(label: "lyricsflow.capture", qos: .userInteractive)

    /// [excluding] is the Mac's own synced speaker; capturing it would feed back.
    func start(excluding pid: pid_t, pipe: String, onSound: @escaping @Sendable (Bool) -> Void) throws {
        stop()
        do {
            let receiver = try processObject(pid)
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [receiver])
            description.name = "Lyricsflow"
            description.isPrivate = true
            description.muteBehavior = .mutedWhenTapped
            try check(AudioHardwareCreateProcessTap(description, &tap), "create capture")

            var uid = "" as CFString
            var size = UInt32(MemoryLayout<CFString>.size)
            var property = address(kAudioDevicePropertyDeviceUID)
            let output = try defaultOutput()
            try check(withUnsafeMutablePointer(to: &uid) {
                AudioObjectGetPropertyData(output, &property, 0, nil, &size, $0)
            }, "output name")
            let device: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Lyricsflow capture",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: true
                ]]
            ]
            try check(AudioHardwareCreateAggregateDevice(device as CFDictionary, &aggregate), "capture device")

            let writer = try PCMWriter(path: pipe, rate: defaultOutputSampleRate(), onSound: onSound)
            self.writer = writer
            try check(AudioDeviceCreateIOProcIDWithBlock(&callback, aggregate, queue) { _, input, _, _, _ in
                writer.write(input)
            }, "capture callback")
            try check(AudioDeviceStart(aggregate, callback), "start capture")
        } catch {
            stop()
            throw error
        }
    }

    func status() -> [String: Any] {
        let state = writer?.takeStatus()
        return ["running": writer != nil && state?.broken == false, "heard": state?.heard ?? false]
    }

    func stop() {
        if aggregate != kAudioObjectUnknown {
            if let callback {
                AudioDeviceStop(aggregate, callback)
                AudioDeviceDestroyIOProcID(aggregate, callback)
            }
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        callback = nil
        writer = nil
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    /// Unknown until the process has opened an audio output.
    private func processObject(_ pid: pid_t) throws -> AudioObjectID {
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var property = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        guard status == noErr, object != kAudioObjectUnknown else { throw CaptureFailure.receiverNotReady }
        return object
    }
}
#endif
