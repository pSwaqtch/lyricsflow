// Plays a Snapcast stream in time with the other speakers, so this device can be one of them.
// Speaks the Snapcast protocol (little-endian messages over TCP) for uncompressed 16-bit stereo.
import AVFAudio
import Foundation
import Network

/// This device's clock in seconds; audio timestamps use the same one.
private func clockNow() -> Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

/// Received sound waiting for its moment. Filled from the network, emptied by the audio thread.
final class PlayoutBuffer: @unchecked Sendable {
    private struct Chunk { let time: Double; let samples: [Int16]; var frames: Int { samples.count / 2 } }
    private let rate: Double
    private let lock = NSLock()
    private var chunks: [Chunk] = []
    private var offset = 0 // frames already played from the first chunk
    private var serverAhead: Double?
    private var delay = 1.0
    private var gain: Float = 1
    private var lastError: Double?
    /// Beyond this the position jumps; within it, single frames are repeated or skipped.
    private let jump = 0.005, tolerance = 0.0005, longest = 10.0

    init(rate: Double) { self.rate = rate }

    func add(time: Double, samples: [Int16]) {
        lock.lock(); defer { lock.unlock() }
        chunks.append(Chunk(time: time, samples: samples))
        while let first = chunks.first, time - first.time > longest { drop(first) }
    }

    func setClock(serverAhead: Double) { lock.lock(); self.serverAhead = serverAhead; lock.unlock() }
    func set(delay: Double, gain: Float) { lock.lock(); self.delay = delay; self.gain = gain; lock.unlock() }

    /// How early (+) or late (-) the last sound was, in seconds; nil while silent.
    var timingError: Double? { lock.lock(); defer { lock.unlock() }; return lastError }

    private func drop(_ chunk: Chunk) { chunks.removeFirst(); offset = 0 }

    private func skip(_ count: Int) {
        var left = count
        while left > 0, let first = chunks.first {
            let available = first.frames - offset
            if available > left { offset += left; return }
            left -= available
            drop(first)
        }
    }

    /// Fills `frames` frames, the first of which is heard at `heardAt` on this device's clock.
    func read(frames: Int, heardAt: Double, into output: (Int, Float, Float) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var written = 0
        defer { while written < frames { output(written, 0, 0); written += 1 } }
        lastError = nil
        guard let serverAhead, chunks.first != nil else { return }
        let due = heardAt + serverAhead - delay
        func early() -> Double? { chunks.first.map { $0.time + Double(offset) / rate - due } }
        if let error = early(), error < -jump { skip(Int(-error * rate)) }
        guard let error = early() else { return }
        if error > jump {
            let silent = min(frames, Int(error * rate))
            while written < silent { output(written, 0, 0); written += 1 }
        } else if error < -tolerance { skip(1) }
        else if error > tolerance, let first = chunks.first {
            output(written, sample(first, offset * 2), sample(first, offset * 2 + 1))
            written += 1
        }
        while written < frames, let first = chunks.first {
            output(written, sample(first, offset * 2), sample(first, offset * 2 + 1))
            written += 1
            offset += 1
            if offset >= first.frames { drop(first) }
            lastError = error
        }
    }

    private func sample(_ chunk: Chunk, _ index: Int) -> Float { Float(chunk.samples[index]) / 32768 * gain }
}

/// Everything here runs on `queue` except the audio callback, which only touches the buffer.
final class SyncedSpeaker: @unchecked Sendable {
    private enum Message: UInt16 { case header = 1, chunk = 2, settings = 3, time = 4, hello = 5 }
    private static let headerSize = 26, largestMessage = 1 << 20
    private static let retryAfter = 2.0, silentLimit = 6.0

    private let host: String, port: UInt16, id: String, name: String
    private let queue = DispatchQueue(label: "lyricsflow.speaker", qos: .userInteractive)
    private var connection: NWConnection?
    private var engine: AVAudioEngine?
    private var buffer: PlayoutBuffer?
    private var observers: [NSObjectProtocol] = []
    private var timer: DispatchSourceTimer?
    private var offsets: [Double] = []
    private var delay = 1.0, gain: Float = 1
    private var lastHeardFrom = 0.0, pings = 0
    private var stopped = false, ready = false

    init(host: String, port: UInt16, id: String, name: String) {
        self.host = host; self.port = port; self.id = id; self.name = name
    }

    func start() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        // After a call or alarm the engine stays stopped until told otherwise.
        observe(AVAudioSession.interruptionNotification) { note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.ended.rawValue { try? session.setActive(true); return true }
            return false
        }
        #endif
        observe(.AVAudioEngineConfigurationChange) { _ in true } // e.g. headphones plugged in
        queue.async { self.connect() }
    }

    func stop() {
        queue.sync {
            stopped = true
            timer?.cancel()
            connection?.cancel()
            connection = nil
            engine?.stop()
            engine = nil
        }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// Whether the server answers, and how far off the sound is (nil while silent).
    func status() -> (connected: Bool, error: Double?) { queue.sync { (ready, buffer?.timingError) } }

    private func observe(_ name: Notification.Name, restart: @escaping (Notification) -> Bool) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] in
            guard restart($0) else { return }
            self?.queue.async { [weak self] in
                guard let self, !self.stopped, let engine = self.engine, !engine.isRunning else { return }
                try? engine.start()
            }
        })
    }

    // MARK: Connection

    private func connect() {
        guard !stopped, let port = NWEndpoint.Port(rawValue: port) else { return }
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: nil, tcp: options))
        self.connection = connection
        ready = false
        offsets = []
        pings = 0
        lastHeardFrom = clockNow()
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, connection === self.connection else { return }
            switch state {
            case .ready: self.greet(); self.receiveHeader(connection)
            case .waiting, .failed: self.reconnect()
            default: break
            }
        }
        connection.start(queue: queue)
        schedulePing(after: 0.1)
    }

    private func reconnect() {
        connection?.cancel()
        connection = nil
        ready = false
        timer?.cancel()
        queue.asyncAfter(deadline: .now() + Self.retryAfter) { [weak self] in
            guard let self, self.connection == nil else { return }
            self.connect()
        }
    }

    private func greet() {
        let hello: [String: Any] = [
            "ID": id, "MAC": id, "HostName": name, "ClientName": "Lyricsflow", "Instance": 1,
            "OS": ProcessInfo.processInfo.operatingSystemVersionString, "Arch": "arm64",
            "Version": "1", "SnapStreamProtocolVersion": 2
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: hello) else { return }
        var body = Data()
        body.append(UInt32(json.count))
        body.append(json)
        send(.hello, body)
    }

    /// Quick at first to learn the server's clock, then once a second.
    private func schedulePing(after seconds: Double) {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            if clockNow() - self.lastHeardFrom > Self.silentLimit { return self.reconnect() }
            if self.ready { self.send(.time, Data(count: 8)); self.pings += 1 }
            self.schedulePing(after: self.pings < 30 ? 0.1 : 1)
        }
        self.timer = timer
        timer.resume()
    }

    private func send(_ type: Message, _ body: Data) {
        var data = Data()
        data.append(type.rawValue)
        data.append(UInt16(0))
        data.append(UInt16(0))
        let now = clockNow()
        data.append(Int32(now))
        data.append(Int32((now - now.rounded(.down)) * 1_000_000))
        data.append(Data(count: 8))
        data.append(UInt32(body.count))
        data.append(body)
        connection?.send(content: data, completion: .idempotent)
    }

    private func receiveHeader(_ connection: NWConnection) {
        receive(connection, Self.headerSize) { [weak self] header in
            guard let self else { return }
            let size = Int(header.uint32(22))
            guard size <= Self.largestMessage else { return self.reconnect() }
            let received = clockNow()
            self.lastHeardFrom = received
            self.ready = true
            guard size > 0 else { return self.receiveHeader(connection) }
            self.receive(connection, size) { [weak self] body in
                self?.handle(header, body, received: received)
                self?.receiveHeader(connection)
            }
        }
    }

    private func receive(_ connection: NWConnection, _ count: Int, then: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, _ in
            guard let self, connection === self.connection else { return }
            guard let data, data.count == count else { return self.reconnect() }
            then(Data(data))
        }
    }

    // MARK: Messages

    private func handle(_ header: Data, _ body: Data, received: Double) {
        switch Message(rawValue: header.uint16(0)) {
        case .settings where body.count > 4:
            guard let json = try? JSONSerialization.jsonObject(with: body.dropFirst(4)) as? [String: Any] else { return }
            let milliseconds = (json["bufferMs"] as? Double ?? 1000) - (json["latency"] as? Double ?? 0)
            delay = milliseconds / 1000
            gain = json["muted"] as? Bool == true ? 0 : Float(json["volume"] as? Double ?? 100) / 100
            buffer?.set(delay: delay, gain: gain)
        case .header: startPlaying(body)
        case .chunk where body.count >= 12:
            let count = min(Int(body.uint32(8)), body.count - 12) / 4 * 2
            let samples = body.withUnsafeBytes { raw in
                (0..<count).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: 12 + $0 * 2, as: Int16.self)) }
            }
            if !samples.isEmpty { buffer?.add(time: body.time(0), samples: samples) }
        case .time where body.count >= 8:
            // Half the difference between the two directions cancels the travel time.
            let toServer = body.time(0), toHere = received - header.time(6)
            offsets.append((toServer - toHere) / 2)
            if offsets.count > 60 { offsets.removeFirst() }
            buffer?.setClock(serverAhead: offsets.sorted()[offsets.count / 2])
        default: break
        }
    }

    private func startPlaying(_ body: Data) {
        let nameLength = Int(body.uint32(0)), wave = 4 + nameLength + 4
        guard body.count >= wave + 44, String(data: body[4..<4 + nameLength], encoding: .utf8) == "pcm",
              body.uint16(wave + 22) == 2, body.uint16(wave + 34) == 16 else { return }
        let rate = Double(body.uint32(wave + 24))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        engine?.stop()
        let engine = AVAudioEngine(), buffer = PlayoutBuffer(rate: rate)
        buffer.set(delay: delay, gain: gain)
        if !offsets.isEmpty { buffer.setClock(serverAhead: offsets.sorted()[offsets.count / 2]) }
        let output = engine.outputNode
        let node = AVAudioSourceNode(format: format) { _, timestamp, frames, list in
            let channels = UnsafeMutableAudioBufferListPointer(list)
            guard channels.count == 2, let left = channels[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = channels[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let heardAt = AVAudioTime.seconds(forHostTime: timestamp.pointee.mHostTime) + output.presentationLatency
            buffer.read(frames: Int(frames), heardAt: heardAt) { left[$0] = $1; right[$0] = $2 }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.buffer = buffer
        self.engine = engine
        try? engine.start()
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
    func uint16(_ at: Int) -> UInt16 {
        withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt16.self)) }
    }
    func uint32(_ at: Int) -> UInt32 {
        withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
    }
    /// Snapcast times are whole seconds followed by microseconds.
    func time(_ at: Int) -> Double {
        Double(Int32(bitPattern: uint32(at))) + Double(Int32(bitPattern: uint32(at + 4))) / 1_000_000
    }
}
