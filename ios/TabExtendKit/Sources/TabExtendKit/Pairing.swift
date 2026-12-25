import CryptoKit
import Foundation

/// A computer to connect to: where it is and the certificate it must present.
public struct Computer: Equatable, Sendable, Codable {
    public var address: String
    public var port: UInt16
    /// SHA-256 of the host's certificate.
    public var fingerprint: Data

    public init(address: String, port: UInt16, fingerprint: Data) {
        self.address = address
        self.port = port
        self.fingerprint = fingerprint
    }

    /// The short id the host announces (`host_id` in mdns.rs).
    public var id: String { fingerprint.prefix(8).hex }

    /// This host at a new address, if the network shows it moved. Matched by
    /// announced id; the TLS pin still checks the full certificate, so a fake
    /// announcement cannot impersonate it.
    public func relocated(in found: [FoundComputer]) -> Computer? {
        guard let match = found.first(where: { $0.id == id }),
            match.address != address || match.port != port
        else { return nil }
        return Computer(address: match.address, port: match.port, fingerprint: fingerprint)
    }
}

/// A computer announcing TabExtend on the local network.
public struct FoundComputer: Equatable, Sendable, Identifiable {
    public var name: String
    public var address: String
    public var port: UInt16
    /// Short id of the host certificate.
    public var id: String
    /// Open for pairing right now.
    public var pairing: Bool

    public init(name: String, address: String, port: UInt16, id: String, pairing: Bool) {
        self.name = name
        self.address = address
        self.port = port
        self.id = id
        self.pairing = pairing
    }

    /// From a `_tabextend._tcp` announcement; nil for a version we do not speak.
    public init?(serviceName: String, txt: [String: String], address: String, port: UInt16) {
        guard txt["v"] == "1" else { return nil }
        var name = serviceName
        for prefix in ["TabExtend on ", "TabExtend "] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        self.init(name: name, address: address, port: port, id: txt["id"] ?? "", pairing: txt["pair"] == "1")
    }
}

/// What the host's QR code carries. Mirrors `PairingLink` in
/// `crates/core/src/pairing.rs`, including what counts as malformed.
public struct PairingLink: Equatable, Sendable {
    public var host: Computer
    public var token: Data

    public init?(_ uri: String) {
        let scheme = "tabextend://pair?"
        guard uri.hasPrefix(scheme) else { return nil }
        var fields: [Substring: Substring] = [:]
        for pair in uri.dropFirst(scheme.count).split(separator: "&", omittingEmptySubsequences: false) {
            guard let equals = pair.firstIndex(of: "=") else { return nil }
            let key = pair[..<equals]
            guard ["host", "port", "fp", "token"].contains(key) else { continue }
            guard fields.updateValue(pair[pair.index(after: equals)...], forKey: key) == nil else { return nil }
        }
        guard let address = fields["host"], !address.isEmpty,
            address.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".:-[]".contains($0)) }),
            let port = fields["port"].flatMap({ UInt16($0) }), port != 0,
            let fingerprint = fields["fp"].flatMap({ Data(hex: $0) }), fingerprint.count == 32,
            let token = fields["token"].flatMap({ Data(hex: $0) }), token.count == Wire.tokenLength
        else { return nil }
        host = Computer(address: String(address), port: port, fingerprint: fingerprint)
        self.token = token
    }
}

/// Pairing by code. Mirrors `commitment` and `confirmation_code` in
/// `crates/core/src/pairing.rs`; keep the domain strings in step.
///
/// The device commits to a secret nonce before it sees the host's, so a
/// machine in the middle cannot steer both screens to the same code.
public enum PairingCode {
    public static func newNonce() -> Data {
        var generator = SystemRandomNumberGenerator()  // cryptographically secure
        return Data((0..<Wire.nonceLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    public static func commitment(_ nonce: Data) -> Data {
        sha256(Data("tabextend commitment v1".utf8), nonce)
    }

    public static func code(host: Data, client: Data, hostNonce: Data, clientNonce: Data) -> UInt32 {
        let digest = sha256(Data("tabextend confirmation v1".utf8), host, client, hostNonce, clientNonce)
        return digest.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } % 1_000_000
    }

    /// `123 456`, as the computer shows it.
    public static func format(_ code: UInt32) -> String {
        String(format: "%03u %03u", code / 1000, code % 1000)
    }
}

public func sha256(_ parts: Data...) -> Data {
    var hash = SHA256()
    for part in parts { hash.update(data: part) }
    return Data(hash.finalize())
}

extension Data {
    public var hex: String { map { String(format: "%02x", $0) }.joined() }

    /// Colon-separated pairs, as the host shows fingerprints.
    public var colonHex: String { map { String(format: "%02x", $0) }.joined(separator: ":") }

    public init?(hex: some StringProtocol) {
        let digits = Array(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        func value(_ c: UInt8) -> UInt8? {
            Character(UnicodeScalar(c)).hexDigitValue.map(UInt8.init)
        }
        var bytes = [UInt8]()
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let high = value(digits[i]), let low = value(digits[i + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        self.init(bytes)
    }
}
