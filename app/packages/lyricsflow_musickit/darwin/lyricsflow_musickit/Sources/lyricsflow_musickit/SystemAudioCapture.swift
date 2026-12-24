// Captures everything the Mac plays, except one process, and streams it as 16-bit PCM to a
// local TCP port. While captured, that audio is muted at the speakers; macOS restores it as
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
private final class PCMWriter: @unchecked Sendable {
    private let socket: Int32
    private let lock = NSLock()
    private var heard = false
    private var broken = false
    private var samples: [Int16] = []

    init(port: UInt16) throws {
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { throw CaptureFailure.connection(errno) }
        var noSignal: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        // A stalled server must not block the audio queue, or stopping would hang.
        var limit = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var target = sockaddr_in()
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        target.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            let code = errno
            Darwin.close(socket)
            throw CaptureFailure.connection(code)
        }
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
        lock.lock()
        let usable = !broken
        lock.unlock()
        guard usable else { return }
        let sent = samples.withUnsafeBytes { bytes -> Bool in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.send(socket, bytes.baseAddress! + offset, bytes.count - offset, 0)
                if count <= 0 { return false }
                offset += count
            }
            return true
        }
        lock.lock()
        heard = heard || audible
        broken = broken || !sent
        lock.unlock()
    }

    deinit { Darwin.close(socket) }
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
    func start(excluding pid: pid_t, port: UInt16) throws {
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

            let writer = try PCMWriter(port: port)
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
