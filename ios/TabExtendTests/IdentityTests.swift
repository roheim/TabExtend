import Foundation
import Security
import Testing

@testable import TabExtend

/// Needs the keychain, so it runs inside the app (on a simulator or iPad).
@Suite(.serialized) struct IdentityTests {
    @Test func theIdentityIsCreatedOnceAndKept() throws {
        Identity.delete()
        let first = try Identity.loadOrCreate()
        let second = try Identity.loadOrCreate()
        #expect(try fingerprint(first) == fingerprint(second))

        var key: SecKey?
        #expect(SecIdentityCopyPrivateKey(first, &key) == errSecSuccess)
        let privateKey = try #require(key)
        #expect(SecKeyIsAlgorithmSupported(privateKey, .sign, .ecdsaSignatureMessageX962SHA256))

        Identity.delete()
        #expect(try fingerprint(Identity.loadOrCreate()) != fingerprint(first))
    }

    private func fingerprint(_ identity: SecIdentity) throws -> Data {
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        return SecCertificateCopyData(try #require(certificate)) as Data
    }
}
