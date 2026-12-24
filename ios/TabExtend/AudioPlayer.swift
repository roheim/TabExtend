import AVFoundation
import TabExtendKit

/// Plays the computer's sound as it arrives. A small queue rides out Wi-Fi
/// jitter; anything beyond it is dropped rather than letting delay build up.
final class AudioPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(Wire.audioRate), channels: 2)!
    private let lock = NSLock()
    /// About 100 ms.
    private var budget = AudioBudget(limit: Wire.audioRate / 10)

    /// Nil if sound cannot be played; the picture does not depend on it.
    init?() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .default)
        try? audio.setPreferredIOBufferDuration(0.005)
        try? audio.setActive(true)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { return nil }
        node.play()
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
        node.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
