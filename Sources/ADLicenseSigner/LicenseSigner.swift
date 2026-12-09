import ADLicense
import CryptoKit
import Foundation

public enum LicenseSignerError: Error, LocalizedError, Sendable {
    case invalidPrivateKey

    public var errorDescription: String? {
        switch self {
        case .invalidPrivateKey: "The Ed25519 private key is missing or invalid."
        }
    }
}

public enum LicenseSigner {
    public struct KeyPair: Sendable {
        public let privateKeyBase64: String
        public let publicKeyBase64: String

        public init(privateKeyBase64: String, publicKeyBase64: String) {
            self.privateKeyBase64 = privateKeyBase64
            self.publicKeyBase64 = publicKeyBase64
        }
    }

    public static func generateKeyPair() -> KeyPair {
        let key = Curve25519.Signing.PrivateKey()
        return KeyPair(
            privateKeyBase64: key.rawRepresentation.base64EncodedString(),
            publicKeyBase64: key.publicKey.rawRepresentation.base64EncodedString()
        )
    }

    public static func sign(payload: LicensePayload, privateKeyBase64: String) throws -> String {
        guard let rawKey = Data(base64Encoded: privateKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: rawKey) else {
            throw LicenseSignerError.invalidPrivateKey
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payloadData = try encoder.encode(payload)
        let signature = try privateKey.signature(for: payloadData)
        return "\(LicenseVerifier.prefix).\(Base64URL.encode(payloadData)).\(Base64URL.encode(signature))"
    }

    public static func revocationHash(for licenseID: String) -> String {
        LicenseVerifier.revocationHash(for: licenseID)
    }
}
