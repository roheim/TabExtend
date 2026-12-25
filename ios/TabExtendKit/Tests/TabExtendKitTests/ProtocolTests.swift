import Foundation
import Testing

@testable import TabExtendKit

private let display = DisplayInfo(width: 2752, height: 2064, densityDpi: 264, refreshMillihz: 60_000)

private func allMessages() -> [Message] {
    [
        .hello(version: 1, pairing: .token(Data(repeating: 7, count: 16)), deviceName: "iPad ✓", display: display),
        .hello(version: 1, pairing: .none, deviceName: "", display: display),
        .hello(version: 1, pairing: .confirm(commitment: Data(repeating: 9, count: 32)), deviceName: "tab", display: display),
        .welcome(version: 1, width: 1280, height: 800),
        .reject(reason: .notPaired, detail: "pair first"),
        .reject(reason: .pairingDenied, detail: ""),
        .video(ptsUs: .max, keyframe: true, data: Data([0, 0, 0, 1, 0x67, 0x42])),
        .video(ptsUs: 0, keyframe: false, data: Data()),
        .ping(id: 4_000_000_000, sentUs: .max),
        .pong(id: 9, sentUs: 123),
        .requestKeyframe,
        .pairChallenge(nonce: Data(repeating: 1, count: 32)),
        .pairReveal(nonce: Data(repeating: 2, count: 32)),
        .touch(slot: 3, phase: .move, x: 0.25, y: 1),
        .pointerMove(x: 0.5, y: 0),
        .button(.right, pressed: true),
        .scroll(horizontal: -2, vertical: 3),
        .key(code: 30, pressed: false),
        .audio(ptsUs: 7, pcm: Data([1, 2, 3, 4])),
    ]
}

/// The bytes after the length prefix.
private func body(_ message: Message) -> Data { Data(message.encoded().dropFirst(4)) }

@Suite struct ProtocolTests {
    // Same vectors as `known_bytes_for_*` in crates/core/src/protocol.rs.
    @Test func pingMatchesTheRustWireFormat() {
        #expect(Message.ping(id: 1, sentUs: 2).encoded() == Data([0, 0, 0, 13, 5, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2]))
    }

    @Test func touchMatchesTheRustWireFormat() {
        #expect(Message.touch(slot: 1, phase: .down, x: 0.5, y: 1).encoded()
            == Data([0, 0, 0, 11, 10, 1, 0, 0x3f, 0, 0, 0, 0x3f, 0x80, 0, 0]))
    }

    @Test func everyMessageRoundTrips() throws {
        for message in allMessages() {
            let encoded = message.encoded()
            let length = encoded.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            #expect(length == encoded.count - 4)
            #expect(try Message.checkLength(UInt32(length), tag: encoded[encoded.startIndex + 4]) == length)
            #expect(try Message.decode(body(message)) == message)
        }
    }

    @Test func decodesASliceThatDoesNotStartAtZero() throws {
        let padded = Data([0xff, 0xff]) + body(.pong(id: 9, sentUs: 123))
        #expect(try Message.decode(padded.dropFirst(2)) == .pong(id: 9, sentUs: 123))
    }

    @Test func everyTruncationIsAnError() {
        for message in allMessages() {
            let body = body(message)
            // Video and audio cut after their header are valid, just shorter.
            let header: Int
            switch message {
            case .video: header = 10
            case .audio: header = 9
            default: header = .max
            }
            for cut in 0..<body.count where cut < header {
                #expect(throws: ProtocolError.self) { try Message.decode(body.prefix(cut)) }
            }
        }
    }

    @Test func oversizedLengthsAreRefusedFromTheHeader() throws {
        for (tag, max) in [(UInt8(1), 4096), (4, 1 + 16 * 1024 * 1024 + 9), (15, 1 + 8 + 64 * 1024)] {
            #expect(try Message.checkLength(UInt32(max), tag: tag) == max)
            #expect(throws: ProtocolError.self) { try Message.checkLength(UInt32(max + 1), tag: tag) }
        }
        #expect(throws: ProtocolError.self) { try Message.checkLength(.max, tag: 4) }
        #expect(throws: ProtocolError.self) { try Message.checkLength(0, tag: 5) }
        #expect(throws: ProtocolError.self) { try Message.checkLength(10, tag: 99) }
    }

    @Test func malformedValuesAreRejected() {
        let longName = Data([1, 0, 1, 0, 0, 65]) + Data(repeating: 0x61, count: 65) + Data(count: 16)
        let bad: [Data] = [
            Data(),
            Data([99]),  // unknown tag
            Data([2, 0, 1, 9, 0, 0, 0, 1, 0, 0, 0, 1]),  // codec 9
            Data([4, 0, 0, 0, 0, 0, 0, 0, 0, 2]),  // keyframe flag 2
            Data([7, 0]),  // trailing byte
            Data([3, 2, 0, 2, 0xff, 0xfe]),  // not UTF-8
            Data([3, 7, 0, 0]),  // reject reason 7
            Data([10, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0]),  // touch phase 4
            Data([12, 6, 1]),  // mouse button 6
            Data([1, 0, 1, 3]) + Data(count: 18),  // pairing mode 3
            longName + Data(),
        ]
        for body in bad {
            #expect(throws: ProtocolError.self, "\(Array(body))") { try Message.decode(body) }
        }
    }

    @Test func longDeviceNamesAreCutAtACharacterWithinTheByteLimit() throws {
        let message = Message.hello(
            version: 1, pairing: .none, deviceName: String(repeating: "é", count: 100), display: display)
        guard case .hello(_, _, let name, _) = try Message.decode(body(message)) else {
            Issue.record("not a hello")
            return
        }
        #expect(name == String(repeating: "é", count: 32))  // 64 bytes: the host's limit
    }

    @Test func arbitraryBytesNeverCrash() {
        var rng = SeededGenerator(state: 0x7ab5_e7e2_d0c0_ffee)
        let real = allMessages().map(body)
        for _ in 0..<20_000 {
            let noise = Data((0..<Int.random(in: 0..<96, using: &rng)).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
            _ = try? Message.decode(noise)
            var damaged = real.randomElement(using: &rng)!
            damaged[Int.random(in: 0..<damaged.count, using: &rng)] = UInt8.random(in: .min ... .max, using: &rng)
            _ = try? Message.decode(damaged.prefix(Int.random(in: 0...damaged.count, using: &rng)))
        }
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
