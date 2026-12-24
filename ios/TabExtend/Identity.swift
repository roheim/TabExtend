import Foundation
import Security
import TabExtendKit

/// This iPad's key and self-signed certificate, in the keychain.
///
/// The key is made in the Secure Enclave, so it can never leave the device;
/// where there is no enclave (the simulator) it is an ordinary keychain key.
/// The computer remembers the certificate's fingerprint when pairing.
enum Identity {
    private static let label = "tabextend-client"
    private static let tag = Data(label.utf8)

    struct Failure: LocalizedError {
        let what: String
        let status: OSStatus
        var errorDescription: String? { "\(what) failed (\(status))" }
    }

    static func loadOrCreate() throws -> SecIdentity {
        if let identity = load() { return identity }
        delete()  // a half-made one from an interrupted first run
        let key = try makeKey(secureEnclave: true) ?? makeKey(secureEnclave: false)
        guard let key else { throw Failure(what: "Making a key", status: errSecNotAvailable) }
        let der = try Certificate.selfSigned(commonName: "TabExtend iPad", key: key)
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
            throw Failure(what: "Making a certificate", status: errSecDecode)
        }
        let add: [CFString: Any] = [
            kSecClass: kSecClassCertificate, kSecValueRef: certificate, kSecAttrLabel: label,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(what: "Saving the certificate", status: status) }
        guard let identity = load() else { throw Failure(what: "Reading the identity", status: errSecItemNotFound) }
        return identity
    }

    static func delete() {
        SecItemDelete([kSecClass: kSecClassCertificate, kSecAttrLabel: label] as CFDictionary)
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: tag] as CFDictionary)
    }

    private static func load() -> SecIdentity? {
        let query: [CFString: Any] = [kSecClass: kSecClassIdentity, kSecAttrLabel: label, kSecReturnRef: true]
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let found else { return nil }
        return (found as! SecIdentity)
    }

    private static func makeKey(secureEnclave: Bool) throws -> SecKey? {
        var privateKey: [CFString: Any] = [kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag]
        var attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256]
        if secureEnclave {
            guard
                let access = SecAccessControlCreateWithFlags(
                    nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil)
            else { return nil }
            privateKey[kSecAttrAccessControl] = access
            attributes[kSecAttrTokenID] = kSecAttrTokenIDSecureEnclave
        } else {
            privateKey[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        attributes[kSecPrivateKeyAttrs] = privateKey
        var error: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attributes as CFDictionary, &error)
    }
}
