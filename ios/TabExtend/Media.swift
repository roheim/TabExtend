import Foundation
import TabExtendKit

/// One session's picture and sound.
final class Media: MediaSink, @unchecked Sendable {
    let decoder: VideoDecoder
    private let audio: AudioPlayer?

    init(decoder: VideoDecoder, audio: AudioPlayer?) {
        self.decoder = decoder
        self.audio = audio
    }

    func video(_ data: Data, ptsUs: UInt64, keyframe: Bool) -> Bool { decoder.decode(data) }

    func audio(_ pcm: Data) { audio?.write(pcm) }

    func stop() { audio?.stop() }
}
