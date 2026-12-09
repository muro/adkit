import CryptoKit
import Foundation

public enum UpdateVerifier {
    public static func generateKeyPair() -> (privateKeyBase64: String, publicKeyBase64: String) {
        let key = Curve25519.Signing.PrivateKey()
        return (key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
    }

    /// Version 2 signs every field that affects the release shown or installed.
    /// Keep this format in sync with scripts/sign-update.swift.
    public static func canonicalPayload(for manifest: UpdateManifest) -> Data {
        var payload = Data("v2\n".utf8)
        appendField(manifest.version, to: &payload)
        appendField(String(manifest.build), to: &payload)
        appendField(manifest.sha256, to: &payload)
        appendField(manifest.url.absoluteString, to: &payload)
        appendOptionalField(manifest.minMacOS, to: &payload)
        appendOptionalField(manifest.releaseNotes, to: &payload)
        appendOptionalField(manifest.publishedAt, to: &payload)
        return payload
    }

    private static func appendOptionalField(_ value: String?, to payload: inout Data) {
        guard let value else {
            payload.append(0)
            return
        }
        payload.append(1)
        appendField(value, to: &payload)
    }

    private static func appendField(_ value: String, to payload: inout Data) {
        let bytes = Data(value.utf8)
        var length = UInt64(bytes.count).bigEndian
        withUnsafeBytes(of: &length) { payload.append(contentsOf: $0) }
        payload.append(bytes)
    }

    public static func sign(manifest: UpdateManifest, privateKeyBase64: String) throws -> String {
        guard let bytes = Data(base64Encoded: privateKeyBase64) else {
            throw AppUpdateError.invalidPrivateKey
        }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
        return try key.signature(for: canonicalPayload(for: manifest)).base64EncodedString()
    }

    public static func verify(manifest: UpdateManifest, publicKeyBase64: String) -> Bool {
        guard SemanticVersion(manifest.version) != nil, manifest.build >= 0,
              manifest.sha256.utf8.count == 64,
              manifest.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              isAllowedURL(manifest.url, allowInsecureLocalhost: true),
              let bytes = Data(base64Encoded: publicKeyBase64),
              let signature = Data(base64Encoded: manifest.signature),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else {
            return false
        }
        return key.isValidSignature(signature, for: canonicalPayload(for: manifest))
    }

    /// Call from a background thread.
    public static func sha256Hex(fileAt url: URL) throws -> String {
        checkDiskAccessThread()
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func isAllowedURL(_ url: URL, allowInsecureLocalhost: Bool) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else {
            return false
        }
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || (
            scheme == "http" && allowInsecureLocalhost && (host == "localhost" || host == "127.0.0.1")
        )
    }
}
