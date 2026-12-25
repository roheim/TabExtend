import Foundation
import Testing

@testable import TabExtendKit

private func bytes(_ value: UInt8, _ count: Int = 32) -> Data { Data(repeating: value, count: count) }

private let good = "tabextend://pair?host=10.134.124.2&port=47420&fp=" + String(repeating: "ab", count: 32)
    + "&token=" + String(repeating: "01", count: 16)

@Suite struct PairingTests {
    // Same vectors as `confirmation_code_known_vector` in crates/core/src/pairing.rs.
    @Test func codeAndCommitmentMatchTheRustVectors() {
        let code = PairingCode.code(host: bytes(1), client: bytes(2), hostNonce: bytes(3), clientNonce: bytes(4))
        #expect(PairingCode.format(code) == "778 062")
        #expect(PairingCode.commitment(bytes(5)).hex == "0db0815fb87772ab13658c18214590e48ab9889ab1aa2f09db39ec051393bb7d")
    }

    @Test func codeDependsOnEveryInput() {
        let code = { (h: UInt8, c: UInt8, hn: UInt8, cn: UInt8) in
            PairingCode.code(host: bytes(h), client: bytes(c), hostNonce: bytes(hn), clientNonce: bytes(cn))
        }
        for other in [code(9, 2, 3, 4), code(1, 9, 3, 4), code(1, 2, 9, 4), code(1, 2, 3, 9), code(2, 1, 3, 4)] {
            #expect(other != code(1, 2, 3, 4))
        }
    }

    @Test func codesAlwaysShowSixDigits() {
        #expect(PairingCode.format(0) == "000 000")
        #expect(PairingCode.format(42) == "000 042")
        #expect(PairingCode.format(999_999) == "999 999")
    }

    @Test func noncesAre32FreshBytes() {
        #expect(PairingCode.newNonce().count == 32)
        #expect(PairingCode.newNonce() != PairingCode.newNonce())
    }

    @Test func parsesTheHostsLink() throws {
        let link = try #require(PairingLink(good))
        #expect(link.host == Computer(address: "10.134.124.2", port: 47420, fingerprint: bytes(0xab)))
        #expect(link.token == bytes(1, 16))
    }

    @Test func acceptsIpv6AndIgnoresUnknownKeys() {
        #expect(PairingLink(good.replacingOccurrences(of: "10.134.124.2", with: "[fe80::1]") + "&v=2")?.host.address == "[fe80::1]")
    }

    // Mirrors `malformed_links_are_rejected` in crates/core/src/pairing.rs.
    @Test func rejectsTheSameMalformedLinksAsTheHost() {
        func replaced(_ a: String, _ b: String) -> String { good.replacingOccurrences(of: a, with: b) }
        let bad = [
            replaced("tabextend://", "https://"),
            replaced("port=47420", "port=0"),
            replaced("port=47420", "port=99999"),
            replaced("port=47420", "port=-1"),
            replaced("&fp=", "&fp=zz"),
            replaced("&token=", "&token=0"),
            replaced("10.134.124.2", "evil host/"),
            replaced("10.134.124.2", ""),
            replaced("10.134.124.2", "ｅvil"),
            replaced("fp=abab", "fp=+1ab"),
            good + "&token=00",
            replaced("&fp=", "&nofp="),
            good + "&flag",
            "",
        ]
        for uri in bad {
            #expect(PairingLink(uri) == nil, "accepted \(uri)")
        }
    }

    @Test func fingerprintsAreShownAsTheHostShowsThem() {
        #expect(Data([0xe3, 0x0a]).colonHex == "e3:0a")
    }

    // `host_id` in crates/host/src/mdns.rs.
    @Test func followsThePairedComputerToANewAddress() {
        let host = Computer(address: "192.168.1.10", port: 47420, fingerprint: bytes(0xab))
        func found(_ id: String, _ address: String, _ port: UInt16 = 47420) -> FoundComputer {
            FoundComputer(name: "fedora", address: address, port: port, id: id, pairing: false)
        }
        #expect(host.id == "abababababababab")
        let others = [found("1111111111111111", "192.168.1.5"), found("abababababababab", "192.168.1.23")]
        #expect(host.relocated(in: others) == Computer(address: "192.168.1.23", port: 47420, fingerprint: host.fingerprint))
        #expect(host.relocated(in: [found("abababababababab", "192.168.1.10", 47421)])?.port == 47421)
        #expect(host.relocated(in: [found("abababababababab", "192.168.1.10")]) == nil)
        #expect(host.relocated(in: [found("1111111111111111", "192.168.1.23")]) == nil)
    }

    @Test func readsAnAnnouncement() {
        let txt = ["v": "1", "id": "abababababababab", "pair": "1"]
        let computer = FoundComputer(serviceName: "TabExtend on fedora", txt: txt, address: "10.0.0.2", port: 47420)
        #expect(computer == FoundComputer(name: "fedora", address: "10.0.0.2", port: 47420, id: "abababababababab", pairing: true))
        #expect(FoundComputer(serviceName: "x", txt: ["v": "2"], address: "10.0.0.2", port: 1) == nil)
    }
}
