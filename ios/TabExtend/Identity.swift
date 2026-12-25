import Foundation
import Security
import TabExtendKit

/// This device's key and self-signed certificate, in the keychain.
///
/// The key is made in the Secure Enclave, so it can never leave the device;
/// where there is no enclave (the simulator) it is an ordinary keychain key.
/// The computer remembers the certificate's fingerprint when pairing.
enum Identity {
    /// Tests use another, so that running them does not unpair the app.
    static let appLabel = "tabextend-client"

    struct Failure: LocalizedError {
        let what: String
        let status: OSStatus
        var errorDescription: String? { "\(what) failed (\(status))" }
    }

    @MainActor static func loadOrCreate(_ label: String = appLabel) throws -> SecIdentity {
        if let identity = load(label) { return identity }
        delete(label)  // a half-made one from an interrupted first run
        let key = try makeKey(label, secureEnclave: true) ?? makeKey(label, secureEnclave: false)
        guard let key else { throw Failure(what: "Making a key", status: errSecNotAvailable) }
        let der = try Certificate.selfSigned(commonName: "TabExtend \(deviceKind)", key: key)
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
            throw Failure(what: "Making a certificate", status: errSecDecode)
        }
        let add: [CFString: Any] = [
            kSecClass: kSecClassCertificate, kSecValueRef: certificate, kSecAttrLabel: label,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(what: "Saving the certificate", status: status) }
        guard let identity = load(label) else { throw Failure(what: "Reading the identity", status: errSecItemNotFound) }
        return identity
    }

    static func delete(_ label: String = appLabel) {
        SecItemDelete([kSecClass: kSecClassCertificate, kSecAttrLabel: label] as CFDictionary)
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: Data(label.utf8)] as CFDictionary)
    }

    private static func load(_ label: String) -> SecIdentity? {
        let query: [CFString: Any] = [kSecClass: kSecClassIdentity, kSecAttrLabel: label, kSecReturnRef: true]
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let found else { return nil }
        return (found as! SecIdentity)
    }

    private static func makeKey(_ label: String, secureEnclave: Bool) throws -> SecKey? {
        var privateKey: [CFString: Any] = [kSecAttrIsPermanent: true, kSecAttrApplicationTag: Data(label.utf8)]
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
