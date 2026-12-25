import Foundation
import Network
import Testing

@testable import TabExtendKit

@Suite struct FailureMessageTests {
    @Test func everyFailureReadsAsASentence() {
        let failures: [Error] = [
            LinkError.unreachable, LinkError.tls, LinkError.closed, LinkError.localNetworkDenied,
            ProtocolError.truncated, ProtocolError.unknownTag(99),
        ]
        for failure in failures {
            let text = failure.localizedDescription
            #expect(!text.contains("LinkError") && !text.contains("ProtocolError"), "\(text)")
            #expect(text.hasSuffix("."), "\(text)")
        }
    }

    @Test func aDeniedLocalNetworkIsToldApartFromASilentComputer() {
        #expect(LinkError.waiting(.localNetworkDenied) == .localNetworkDenied)
        #expect(LinkError.waiting(.notAvailable) == .unreachable)
        #expect(LinkError.waiting(nil) == .unreachable)
        #expect(LinkError.localNetworkDenied.localizedDescription.contains("Settings"))
    }

    @Test func audioStartsOverWithAnEmptyQueue() {
        var budget = AudioBudget(limit: 100)
        _ = budget.accept(100)
        budget.reset()
        let accepted = budget.accept(100)
        #expect(accepted)
    }
}

#if os(macOS)
@Suite struct PairingFailureTests {
    @Test func aCodePairingThatCannotConnectSaysSoInWords() async throws {
        let recorder = Recorder()
        let session = Session(
            target: .byCode(address: "127.0.0.1", port: 1, name: "nobody"), identity: try LiveHost.identity(),
            deviceName: "Test iPad", display: LiveHost.display, events: { recorder.record($0) }, media: recorder)
        session.start()
        try await recorder.wait("a failure") { $0.gaveUp != nil }
        #expect(recorder.gaveUp == "Pairing failed: \(LinkError.unreachable.localizedDescription)")
        #expect(recorder.gaveUp?.contains("LinkError") == false)
        session.stop()
    }
}
#endif
