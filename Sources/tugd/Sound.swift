import AVFoundation
import Foundation
import Synchronization
import TugCore

// What Linux apps play: raw 48 kHz 16 bit stereo from the guest's sound server on vsock port 1026. The engine
// exists only while there is sound and for 5 s of silence after it, so a quiet Tug holds no audio device.
enum Sound {
    static func play() {
        Thread.detachNewThread {
            guard let connection = try? UnixSocket.connect(to: Paths.soundSocket.path) else { return log("no sound: the VM does not answer") }
            let speaker = Speaker(recording: ProcessInfo.processInfo.environment["TUG_SOUND_RECORDING"].map { URL(filePath: $0) })
            var buffer = [UInt8](repeating: 0, count: 16 << 10)
            var waking = false
            while true {
                // Reads wake every second only while the engine runs, to stop it once the silence is long enough.
                if waking != speaker.isOn {
                    waking = speaker.isOn
                    var wait = timeval(tv_sec: waking ? 1 : 0, tv_usec: 0)
                    setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                }
                let count = read(connection, &buffer, buffer.count)
                if count > 0 {
                    speaker.play(buffer[..<count])
                } else if count < 0 && (errno == EAGAIN || errno == EINTR) {
                    speaker.stopAfterSilence()
                } else {
                    break
                }
            }
            close(connection)
        }
    }
}

private final class Speaker {
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private static let bytesPerFrame = 4
    private static let silenceAllowed = Duration.seconds(5)
    // Played ahead of a sound that finds the player empty, so a late packet from the guest does not run it dry.
    private static let cushionFrames: AVAudioFrameCount = 960

    private let recording: URL?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var lastSound = ContinuousClock.now
    private var partFrame: [UInt8] = []
    private let queuedFrames = QueuedFrames()

    init(recording: URL?) {
        self.recording = recording
    }

    var isOn: Bool { engine != nil }

    func play(_ bytes: ArraySlice<UInt8>) {
        let whole = partFrame + bytes
        let usable = whole.count - whole.count % Self.bytesPerFrame
        partFrame = Array(whole[usable...])
        guard usable > 0 else { return }
        let samples = whole[..<usable].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let frames = samples.count / 2
        if samples.contains(where: { $0 != 0 }) {
            lastSound = .now
            if player == nil { start() }
            if let player, queuedFrames.count.load(ordering: .relaxed) == 0, let cushion = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: Self.cushionFrames) {
                cushion.frameLength = Self.cushionFrames
                schedule(cushion, on: player)
            }
        } else {
            stopAfterSilence()
            // Silence is dropped while the player is behind, so a backlog left by the engine's start does not delay later sounds.
            guard queuedFrames.count.load(ordering: .relaxed) < Int(Self.cushionFrames) else { return }
        }
        guard let player, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = buffer.frameCapacity
        let left = buffer.floatChannelData![0], right = buffer.floatChannelData![1]
        for frame in 0..<Int(buffer.frameLength) {
            left[frame] = Float(samples[frame * 2]) / 32768
            right[frame] = Float(samples[frame * 2 + 1]) / 32768
        }
        schedule(buffer, on: player)
    }

    func stopAfterSilence() {
        guard let engine, lastSound.duration(to: .now) > Self.silenceAllowed else { return }
        engine.stop()
        self.engine = nil
        player = nil
        queuedFrames.count.store(0, ordering: .relaxed)
        log("sound stopped after 5 s of silence")
    }

    private func start() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: Self.format)
        if let recording { record(engine, to: recording) }
        do {
            try engine.start()
        } catch {
            return log("no sound: \(error)")
        }
        player.play()
        self.engine = engine
        self.player = player
        log("sound started")
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode) {
        let frames = Int(buffer.frameLength)
        queuedFrames.count.add(frames, ordering: .relaxed)
        player.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [queuedFrames] _ in
            queuedFrames.count.subtract(frames, ordering: .relaxed)
        }
    }

    // A test mode: what the engine sends to the speakers goes to a file too, and each start of sound is logged.
    private func record(_ engine: AVAudioEngine, to url: URL) {
        nonisolated(unsafe) var file: AVAudioFile?
        nonisolated(unsafe) var wasSilent = true
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            file = file ?? (try? AVAudioFile(forWriting: url, settings: buffer.format.settings))
            try? file?.write(from: buffer)
            let silent = !UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)).contains { $0 != 0 }
            if wasSilent && !silent { log("recording heard sound") }
            wasSilent = silent
        }
    }
}

private final class QueuedFrames: Sendable {
    let count = Atomic(0)
}
