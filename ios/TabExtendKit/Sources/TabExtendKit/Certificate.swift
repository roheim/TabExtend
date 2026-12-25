import Foundation
import Security

/// Just enough DER to write one self-signed certificate; iOS has no API that
/// issues one.
enum DER {
    static func encode(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        if content.count < 128 {
            out.append(UInt8(content.count))
        } else {
            let length = withUnsafeBytes(of: UInt32(content.count).bigEndian) { Data($0).drop { $0 == 0 } }
            out.append(0x80 | UInt8(length.count))
            out.append(contentsOf: length)
        }
        out.append(content)
        return out
    }

    static func sequence(_ parts: Data...) -> Data { encode(0x30, parts.reduce(Data(), +)) }
    static func set(_ parts: Data...) -> Data { encode(0x31, parts.reduce(Data(), +)) }
    static func oid(_ bytes: [UInt8]) -> Data { encode(0x06, Data(bytes)) }
    static func bitString(_ content: Data) -> Data { encode(0x03, Data([0]) + content) }
}

public enum Certificate {
    public enum Failure: Error { case noPublicKey, signing(String) }

    /// An X.509 v3 certificate for a P-256 key, signed by that key. The host
    /// only remembers its fingerprint, so the fields are of no consequence.
    public static func selfSigned(commonName: String, key: SecKey) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(key),
            let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?
        else { throw Failure.noPublicKey }

        let ecdsaWithSHA256 = DER.sequence(DER.oid([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02]))
        let name = DER.sequence(
            DER.set(DER.sequence(DER.oid([0x55, 0x04, 0x03]), DER.encode(0x0c, Data(commonName.utf8)))))
        var serial = Data((0..<8).map { _ in UInt8.random(in: 0...255) })
        serial[0] = serial[0] & 0x3f | 0x40  // positive, no leading zero
        let publicKeyInfo = DER.sequence(
            DER.sequence(
                DER.oid([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]),  // EC public key
                DER.oid([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07])),  // P-256
            DER.bitString(point))
        let body = DER.sequence(
            DER.encode(0xa0, DER.encode(0x02, Data([2]))),  // v3
            DER.encode(0x02, serial),
            ecdsaWithSHA256,
            name,
            DER.sequence(
                DER.encode(0x17, Data("250101000000Z".utf8)),
                DER.encode(0x18, Data("20750101000000Z".utf8))),
            name,
            publicKeyInfo)

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, body as CFData, &error)
        else { throw Failure.signing(String(describing: error?.takeRetainedValue())) }
        return DER.sequence(body, ecdsaWithSHA256, DER.bitString(signature as Data))
    }
}
