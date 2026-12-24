import Foundation
import Security
import Testing

@testable import TabExtend

/// Needs the keychain, so it runs inside the app (on a simulator or iPad).
@Suite(.serialized) struct IdentityTests {
    private let label = "tabextend-test"

    @Test func theIdentityIsCreatedOnceAndKept() throws {
        Identity.delete(label)
        defer { Identity.delete(label) }
        let first = try Identity.loadOrCreate(label)
        let second = try Identity.loadOrCreate(label)
        #expect(try fingerprint(first) == fingerprint(second))

        var key: SecKey?
        #expect(SecIdentityCopyPrivateKey(first, &key) == errSecSuccess)
        let privateKey = try #require(key)
        #expect(SecKeyIsAlgorithmSupported(privateKey, .sign, .ecdsaSignatureMessageX962SHA256))

        Identity.delete(label)
        #expect(try fingerprint(Identity.loadOrCreate(label)) != fingerprint(first))
    }

    private func fingerprint(_ identity: SecIdentity) throws -> Data {
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        return SecCertificateCopyData(try #require(certificate)) as Data
    }
}
