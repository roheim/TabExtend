import AVFoundation
import Testing

@testable import TabExtend

@Suite(.serialized) struct AudioPlayerTests {
    @Test func leavesOtherAppsSoundPlaying() throws {
        let player = try #require(AudioPlayer())
        #expect(AVAudioSession.sharedInstance().categoryOptions.contains(.mixWithOthers))
        player.stop()
    }

    @Test func startsAgainAfterTheAudioRouteChanges() throws {
        let player = try #require(AudioPlayer())
        player.engine.stop()  // what the system does before it posts this
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: player.engine)
        #expect(player.engine.isRunning)
        player.stop()
    }

    @Test func startsAgainWhenAnInterruptionEnds() throws {
        let player = try #require(AudioPlayer())
        player.engine.stop()
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
        #expect(player.engine.isRunning)
        player.stop()
    }

    @Test func staysStoppedOnceStopped() throws {
        let player = try #require(AudioPlayer())
        player.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: player.engine)
        #expect(!player.engine.isRunning)
    }
}
