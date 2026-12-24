import AVFoundation
import TabExtendKit

/// Plays the computer's sound as it arrives. A small queue rides out Wi-Fi
/// jitter; anything beyond it is dropped rather than letting delay build up.
final class AudioPlayer: @unchecked Sendable {
    let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(Wire.audioRate), channels: 2)!
    private let lock = NSLock()
    /// About 100 ms.
    private var budget = AudioBudget(limit: Wire.audioRate / 10)
    /// Guards starting and stopping.
    private let control = NSLock()
    private var observers: [NSObjectProtocol] = []
    private var stopped = false

    /// Nil if sound cannot be played; the picture does not depend on it.
    init?() {
        let audio = AVAudioSession.sharedInstance()
        // Mix: the computer's sound must not silence music playing on the iPad.
        try? audio.setCategory(.playback, mode: .default, options: .mixWithOthers)
        try? audio.setPreferredIOBufferDuration(0.005)
        try? audio.setActive(true)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { return nil }
        node.play()
        // The system stops the engine when the sound output changes
        // (headphones, a speaker) and for interruptions such as calls.
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) {
                [weak self] _ in self?.resume()
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: audio, queue: nil) {
                [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if type == AVAudioSession.InterruptionType.ended.rawValue { self?.resume() }
            },
        ]
    }

    private func resume() {
        control.withLock {
            guard !stopped, !engine.isRunning else { return }
            node.stop()
            lock.withLock { budget.reset() }
            try? AVAudioSession.sharedInstance().setActive(true)
            guard (try? engine.start()) != nil else { return }
            node.play()
        }
    }

    func write(_ pcm: Data) {
        let (left, right) = PCM.deinterleave(pcm)
        let frames = left.count
        guard frames > 0, engine.isRunning, lock.withLock({ budget.accept(frames) }),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
            let channels = buffer.floatChannelData
        else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: frames) }
        right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: frames) }
        node.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.budget.played(frames) }
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        control.withLock {
            stopped = true
            node.stop()
            engine.stop()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
