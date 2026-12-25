import Foundation
import Network
import Security
import Testing

@testable import TabExtendKit

@Suite struct SessionPolicyTests {
    @Test func onlyRefusalsThatRetryingCannotFixGiveUp() {
        for reason in [RejectReason.notPaired, .badPairingToken, .unsupportedVersion, .pairingDenied] {
            #expect(!reason.isWorthRetrying, "\(reason)")
        }
        #expect(RejectReason.busy.isWorthRetrying)
        #expect(RejectReason.captureFailed.isWorthRetrying)
    }

    @Test func retriesBackOffUpToFiveSeconds() {
        var backoff = Backoff()
        #expect((0..<6).map { _ in backoff.next() } == [0.5, 1, 2, 4, 5, 5])
        backoff.reset()
        #expect(backoff.next() == 0.5)
    }
}

#if os(macOS)
/// Against the test-pattern host of ios/testhost. Skipped unless
/// TABEXTEND_TESTHOST is set to the path of its run.sh.
@Suite(.serialized, .enabled(if: LiveHost.script != nil))
struct LiveSessionTests {
    @Test func pairsByLinkStreamsReconnectsAndSendsInput() async throws {
        let identity = try LiveHost.identity()
        let link = try LiveHost.restart("pair")

        let first = Recorder()
        let pairing = Session(
            target: .withToken(link.host, token: link.token), identity: identity, deviceName: "Test iPad",
            display: LiveHost.display, events: { first.record($0) }, media: first)
        pairing.start()
        try await first.wait("a picture") { $0.keyframes > 0 && $0.frames > 5 }
        #expect(first.paired == link.host)
        #expect(first.size.map { [$0.0, $0.1] } == [1600, 1200])
        #expect(first.firstFrameWasKeyframe)
        pairing.send([.pointerMove(x: 0.5, y: 0.5), .button(.left, pressed: true), .button(.left, pressed: false)])
        try await Task.sleep(for: .seconds(1))
        #expect(first.gaveUp == nil)
        pairing.stop()

        // Paired: the certificate alone is enough now.
        let second = Recorder()
        let again = Session(
            target: .paired(link.host), identity: identity, deviceName: "Test iPad", display: LiveHost.display,
            events: { second.record($0) }, media: second)
        again.start()
        try await second.wait("a picture again") { $0.frames > 0 }

        // The host restarts: the session waits, then comes back by itself.
        try LiveHost.run("stop")
        try await second.wait("waiting") { $0.waiting }
        try LiveHost.run("serve")
        let before = second.frames
        try await second.wait("the picture after a restart", seconds: 40) { $0.frames > before }
        again.stop()
    }

    @Test func anUnknownDeviceIsRefusedForGood() async throws {
        let link = try LiveHost.restart("pair")
        let recorder = Recorder()
        let session = Session(
            target: .paired(link.host), identity: try LiveHost.identity(), deviceName: "Stranger",
            display: LiveHost.display, events: { recorder.record($0) }, media: recorder)
        session.start()
        try await recorder.wait("a refusal") { $0.gaveUp != nil }
        #expect(recorder.gaveUp?.contains("not paired") == true)
        session.stop()
    }

    @Test func aCertificateThatDoesNotMatchThePinIsNeverAccepted() async throws {
        var link = try LiveHost.restart("pair")
        link.host.fingerprint = Data(repeating: 0, count: 32)
        let recorder = Recorder()
        let session = Session(
            target: .withToken(link.host, token: link.token), identity: try LiveHost.identity(),
            deviceName: "Test iPad", display: LiveHost.display, events: { recorder.record($0) }, media: recorder)
        session.start()
        try await recorder.wait("a TLS failure") { $0.statuses.contains { $0.contains("Secure connection failed") } }
        #expect(recorder.paired == nil && recorder.frames == 0)
        session.stop()
    }

    @Test func pairsByCodeAfterApprovalOnTheComputer() async throws {
        let link = try LiveHost.restart("pair")
        let recorder = Recorder()
        let session = Session(
            target: .byCode(address: link.host.address, port: link.host.port, name: "test"),
            identity: try LiveHost.identity(), deviceName: "Code iPad", display: LiveHost.display,
            events: { recorder.record($0) }, media: recorder)
        session.start()
        try await recorder.wait("a code") { $0.code != nil }
        try await Task.sleep(for: .seconds(1))
        let shown = try LiveHost.run("logs")
        #expect(shown.contains("code:  \(recorder.code!)"), "the computer shows another code")
        try LiveHost.run("yes")
        try await recorder.wait("a picture") { $0.frames > 0 }
        #expect(recorder.paired?.fingerprint == link.host.fingerprint)
        session.stop()
    }
}

enum LiveHost {
    static let script = ProcessInfo.processInfo.environment["TABEXTEND_TESTHOST"]
    static let display = DisplayInfo(width: 1600, height: 1200, densityDpi: 264, refreshMillihz: 60_000)

    @discardableResult
    static func run(_ command: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script!, command]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self)
    }

    static func restart(_ command: String) throws -> PairingLink {
        let output = try run(command)
        let line = output.split(separator: "\n").first { $0.hasPrefix("tabextend://") }
        let uri = try #require(line, "no link in: \(output)")
        // The host prints its own port; PORT is where the container publishes it.
        let port = ProcessInfo.processInfo.environment["PORT"] ?? "47420"
        return try #require(PairingLink(
            uri.replacingOccurrences(of: "host=0.0.0.0", with: "host=127.0.0.1")
                .replacingOccurrences(of: "port=47420", with: "port=\(port)")))
    }

    /// A fresh client identity that never touches a keychain, with the
    /// certificate the app itself would issue.
    static func identity() throws -> SecIdentity {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let openssl = { (arguments: [String]) throws in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = arguments
            process.currentDirectoryURL = dir
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "key.pem"])
        try openssl(["ec", "-in", "key.pem", "-outform", "DER", "-out", "key.der"])
        // SEC1: the 32-byte secret at offset 7, the 65-byte point at the end.
        let sec1 = try Data(contentsOf: dir.appendingPathComponent("key.der"))
        let x963 = sec1.suffix(65) + sec1.dropFirst(7).prefix(32)
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        let key = try #require(SecKeyCreateWithData(x963 as CFData, attributes as CFDictionary, nil))
        let der = try Certificate.selfSigned(commonName: "TabExtend test", key: key)
        let pem = "-----BEGIN CERTIFICATE-----\n\(der.base64EncodedString(options: .lineLength64Characters))\n-----END CERTIFICATE-----\n"
        try pem.replacingOccurrences(of: "\r\n", with: "\n").write(to: dir.appendingPathComponent("cert.pem"), atomically: true, encoding: .utf8)
        try openssl(["pkcs12", "-export", "-inkey", "key.pem", "-in", "cert.pem", "-passout", "pass:test", "-out", "id.p12"])
        let options: [CFString: Any] = [kSecImportExportPassphrase: "test", kSecImportToMemoryOnly: true]
        var items: CFArray?
        let status = SecPKCS12Import(
            try Data(contentsOf: dir.appendingPathComponent("id.p12")) as CFData, options as CFDictionary, &items)
        let first = try #require((items as? [[String: Any]])?.first, "import failed: \(status)")
        return first[kSecImportItemIdentity as String] as! SecIdentity
    }
}

final class Recorder: MediaSink, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var paired: Computer?
    private(set) var size: (Int, Int)?
    private(set) var code: String?
    private(set) var gaveUp: String?
    private(set) var waiting = false
    private(set) var statuses: [String] = []
    private(set) var frames = 0
    private(set) var keyframes = 0
    private(set) var firstFrameWasKeyframe = false

    func record(_ event: SessionEvent) {
        lock.withLock {
            switch event {
            case let .status(text): statuses.append(text)
            case .waiting: waiting = true
            case let .paired(host): paired = host
            case let .confirmCode(value, _): code = value
            case let .streaming(width, height): size = (width, height)
            case let .gaveUp(reason): gaveUp = reason
            }
        }
    }

    func video(_ data: Data, ptsUs: UInt64, keyframe: Bool) -> Bool {
        lock.withLock {
            if frames == 0 { firstFrameWasKeyframe = keyframe }
            frames += 1
            if keyframe { keyframes += 1 }
        }
        return true
    }

    func audio(_ pcm: Data) {}

    func wait(_ what: String, seconds: Double = 20, until: (Recorder) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !lock.withLock({ until(self) }) {
            try #require(Date() < deadline, "timed out waiting for \(what); status: \(statuses), gave up: \(gaveUp ?? "-")")
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
#endif
