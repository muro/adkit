import CryptoKit
import Darwin
import Foundation

public struct LicensePayload: Codable, Equatable, Sendable {
    public let formatVersion: Int
    public let product: String
    public let keyID: String
    public let licenseID: String
    public let name: String
    public let email: String
    public let majorVersion: Int?
    public let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case product
        case keyID = "key_id"
        case licenseID = "license_id"
        case name
        case email
        case majorVersion = "major_version"
        case expiresAt = "expires_at"
    }

    public init(
        formatVersion: Int = 1,
        product: String,
        keyID: String,
        licenseID: String,
        name: String,
        email: String,
        majorVersion: Int? = nil,
        expiresAt: String? = nil
    ) {
        self.formatVersion = formatVersion
        self.product = product
        self.keyID = keyID
        self.licenseID = licenseID
        self.name = name
        self.email = email
        self.majorVersion = majorVersion
        self.expiresAt = expiresAt
    }
}

public struct LicensePolicy: Equatable, Sendable {
    public let product: String
    /// Maps `key_id` to base64-encoded 32-byte Ed25519 public key.
    public let publicKeys: [String: String]
    /// Lowercase SHA-256 hex digests of revoked `license_id` values.
    public let revokedLicenseIDHashes: Set<String>
    /// Optional major version of the running app. When both this and `payload.majorVersion`
    /// are set, `payload.majorVersion` must be >= `currentMajorVersion`.
    public let currentMajorVersion: Int?

    public init(
        product: String,
        publicKeys: [String: String],
        revokedLicenseIDHashes: Set<String> = [],
        currentMajorVersion: Int? = nil
    ) {
        self.product = product
        self.publicKeys = publicKeys
        self.revokedLicenseIDHashes = Set(revokedLicenseIDHashes.map { $0.lowercased() })
        self.currentMajorVersion = currentMajorVersion
    }
}

public struct VerifiedLicense: Equatable, Sendable {
    public let payload: LicensePayload
    public let canonicalKey: String

    public init(payload: LicensePayload, canonicalKey: String) {
        self.payload = payload
        self.canonicalKey = canonicalKey
    }
}

public enum LicenseError: Error, Equatable, Sendable, LocalizedError {
    case fileNotFound
    case notRegularFile
    case fileTooLarge
    case unreadableFile
    case invalidFormat
    case invalidSignature
    case invalidPayload
    case unsupportedFormatVersion(Int)
    case wrongProduct(expected: String, actual: String)
    case keyIDMismatch
    case revoked
    case expired
    case upgradeRequired(licensedMajor: Int, requiredMajor: Int)
    case invalidPolicy

    public var errorDescription: String? {
        switch self {
        case .fileNotFound: "License file was not found."
        case .notRegularFile: "License path must be a regular file."
        case .fileTooLarge: "License file exceeds the 16 KB limit."
        case .unreadableFile: "License file could not be read."
        case .invalidFormat: "License key format is invalid. Expected LIC1.<payload>.<signature>."
        case .invalidSignature: "License signature could not be verified."
        case .invalidPayload: "License payload is malformed."
        case .unsupportedFormatVersion(let v): "Unsupported license format version (\(v))."
        case .wrongProduct: "This license key is for a different product."
        case .keyIDMismatch: "License key identifier does not match the signing key."
        case .revoked: "This license key has been revoked."
        case .expired: "This license key has expired."
        case .upgradeRequired(let licensed, let required):
            "This license covers version \(licensed); version \(required) requires an upgrade."
        case .invalidPolicy: "Application license verification policy has no valid public keys."
        }
    }
}

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ string: String) -> Data? {
        guard !string.isEmpty else { return nil }
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }
}

public enum LicenseVerifier {
    public static let maxFileBytes: Int64 = 16 * 1024
    public static let prefix = "LIC1"

    /// Computes the lowercase SHA-256 hex digest of a `license_id` for offline revocation checks.
    public static func revocationHash(for licenseID: String) -> String {
        let digest = SHA256.hash(data: Data(licenseID.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Strips all whitespace and line wraps so keys copied from email decode cleanly.
    public static func normalize(_ raw: String) -> String {
        String(raw.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    }

    /// Vets a license file (regular file, <= 16 KB) before reading and verifying its contents.
    public static func verifyFile(
        at url: URL,
        policy: LicensePolicy,
        now: Date = Date()
    ) -> Result<VerifiedLicense, LicenseError> {
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            return .failure(errno == ENOENT ? .fileNotFound : .unreadableFile)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            return .failure(.notRegularFile)
        }
        guard info.st_size <= maxFileBytes else {
            return .failure(.fileTooLarge)
        }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            return .failure(.unreadableFile)
        }
        return verify(rawKey: text, policy: policy, now: now)
    }

    /// Verifies a pasteable or file-loaded `LIC1.<payload>.<signature>` string.
    /// Ed25519 signature verification runs over exact raw payload bytes *before* JSON decoding.
    public static func verify(
        rawKey: String,
        policy: LicensePolicy,
        now: Date = Date()
    ) -> Result<VerifiedLicense, LicenseError> {
        let normalized = normalize(rawKey)
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == prefix else {
            return .failure(.invalidFormat)
        }
        guard let payloadData = Base64URL.decode(String(parts[1])),
              let signatureData = Base64URL.decode(String(parts[2])),
              signatureData.count == 64 else {
            return .failure(.invalidFormat)
        }

        // Parse configured public keys up front.
        var parsedKeys: [(id: String, key: Curve25519.Signing.PublicKey)] = []
        for (keyID, base64) in policy.publicKeys {
            guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
                continue
            }
            parsedKeys.append((keyID, key))
        }
        guard !parsedKeys.isEmpty else {
            return .failure(.invalidPolicy)
        }

        // Verify signature over exact raw payload bytes BEFORE decoding JSON.
        guard let matched = parsedKeys.first(where: { $0.key.isValidSignature(signatureData, for: payloadData) }) else {
            return .failure(.invalidSignature)
        }

        let payload: LicensePayload
        do {
            payload = try JSONDecoder().decode(LicensePayload.self, from: payloadData)
        } catch {
            return .failure(.invalidPayload)
        }

        guard payload.formatVersion == 1 else {
            return .failure(.unsupportedFormatVersion(payload.formatVersion))
        }
        guard payload.keyID == matched.id else {
            return .failure(.keyIDMismatch)
        }
        guard payload.product == policy.product else {
            return .failure(.wrongProduct(expected: policy.product, actual: payload.product))
        }
        guard !payload.licenseID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !payload.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !payload.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.invalidPayload)
        }
        if policy.revokedLicenseIDHashes.contains(revocationHash(for: payload.licenseID)) {
            return .failure(.revoked)
        }
        if let licensedMajor = payload.majorVersion, let requiredMajor = policy.currentMajorVersion,
           licensedMajor < requiredMajor {
            return .failure(.upgradeRequired(licensedMajor: licensedMajor, requiredMajor: requiredMajor))
        }
        if let expiresAt = payload.expiresAt {
            guard let expiryDate = parseISO8601(expiresAt) else {
                return .failure(.invalidPayload)
            }
            if now >= expiryDate {
                return .failure(.expired)
            }
        }

        return .success(VerifiedLicense(payload: payload, canonicalKey: normalized))
    }

    private static func parseISO8601(_ string: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }
}
