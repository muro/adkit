#!/usr/bin/env swift
import CryptoKit
import Foundation
import Security

private let usage = """
Usage:
  swift scripts/sign-update.swift keygen [--keychain <service>] [--force]
  swift scripts/sign-update.swift sign --zip <path> --version <X.Y.Z> --build <N> --url <download-url>
      --key <keychain:service|env:VAR|private-key-base64> [--notes <text>] [--min-macos 14.0]
      [--published-at <timestamp>] [--out update.json]

Examples:
  swift scripts/sign-update.swift keygen --keychain app.yowah.update-signing-key
  swift scripts/sign-update.swift sign --zip Yowah.zip --version 1.2.0 --build 42 \\
      --url https://downloads.yowah.app/Yowah-1.2.0.zip --key keychain:app.yowah.update-signing-key
"""

private struct UsageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct Manifest: Encodable {
    let version: String
    let build: Int
    let url: URL
    let sha256: String
    var signature = ""
    let minMacOS: String?
    let releaseNotes: String?
    let publishedAt: String?

    // This format also lives in ADCore's UpdateVerifier.
    var payload: Data {
        var payload = Data("v2\n".utf8)
        appendField(version, to: &payload)
        appendField(String(build), to: &payload)
        appendField(sha256, to: &payload)
        appendField(url.absoluteString, to: &payload)
        appendOptionalField(minMacOS, to: &payload)
        appendOptionalField(releaseNotes, to: &payload)
        appendOptionalField(publishedAt, to: &payload)
        return payload
    }
}

private func appendOptionalField(_ value: String?, to payload: inout Data) {
    guard let value else {
        payload.append(0)
        return
    }
    payload.append(1)
    appendField(value, to: &payload)
}

private func appendField(_ value: String, to payload: inout Data) {
    let bytes = Data(value.utf8)
    var length = UInt64(bytes.count).bigEndian
    withUnsafeBytes(of: &length) { payload.append(contentsOf: $0) }
    payload.append(bytes)
}

private func sign(_ arguments: ArraySlice<String>) throws {
    let knownOptions: Set<String> = ["--zip", "--version", "--build", "--url", "--key", "--notes", "--min-macos", "--published-at", "--out"]
    var options: [String: String] = [:]
    var arguments = arguments.makeIterator()
    while let option = arguments.next() {
        guard knownOptions.contains(option), options[option] == nil, let value = arguments.next() else {
            throw UsageError("Invalid, repeated, or missing value for an option.")
        }
        options[option] = value
    }

    guard let zip = options["--zip"], let version = options["--version"], let build = options["--build"],
          let address = options["--url"], let key = options["--key"] else {
        throw UsageError("Missing a required option.")
    }
    guard isNumericVersion(version, lengths: [3]) else { throw UsageError("Enter a version in X.Y.Z form.") }
    guard let build = Int(build), build >= 0 else { throw UsageError("Enter a nonnegative build number.") }
    if let minimum = options["--min-macos"], !isNumericVersion(minimum, lengths: [2, 3]) {
        throw UsageError("Enter a minimum macOS version such as 14.0.")
    }
    guard let url = URL(string: address), let host = url.host?.lowercased(), !host.isEmpty,
          url.user == nil, url.password == nil,
          url.scheme?.lowercased() == "https" ||
            (url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1"].contains(host)) else {
        throw UsageError("Enter an HTTPS download URL or a loopback HTTP URL for local tests.")
    }
    let encodedKey = try resolvePrivateKey(key)
    guard let rawKey = Data(base64Encoded: encodedKey.trimmingCharacters(in: .whitespacesAndNewlines)),
          let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: rawKey) else {
        throw UsageError("The private key is missing or invalid.")
    }

    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: zip))
    defer { try? file.close() }
    var hash = SHA256()
    while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
        hash.update(data: chunk)
    }
    let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
    var manifest = Manifest(
        version: version, build: build, url: url, sha256: digest,
        minMacOS: options["--min-macos"], releaseNotes: options["--notes"], publishedAt: options["--published-at"]
    )
    manifest.signature = try privateKey.signature(for: manifest.payload).base64EncodedString()

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    var json = try encoder.encode(manifest)
    json.append(0x0a)
    try json.write(to: URL(fileURLWithPath: options["--out"] ?? "update.json"), options: .atomic)
}

private func isNumericVersion(_ version: String, lengths: Set<Int>) -> Bool {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    return lengths.contains(parts.count) && parts.allSatisfy {
        !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } && Int($0) != nil
    }
}

private func resolvePrivateKey(_ spec: String) throws -> String {
    if spec.hasPrefix("keychain:") {
        let service = String(spec.dropFirst("keychain:".count))
        guard !service.isEmpty else { throw UsageError("Provide a Keychain service name after keychain:.") }
        return try readKeychainKey(service: service)
    }
    let environment = ProcessInfo.processInfo.environment
    if spec.hasPrefix("env:") {
        guard let value = environment[String(spec.dropFirst(4))] else {
            throw UsageError("Environment variable \(spec.dropFirst(4)) is not set.")
        }
        return value
    }
    return environment[spec] ?? spec
}

private func readKeychainKey(service: String) throws -> String {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
        let detail = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
        throw UsageError("Could not read Keychain item '\(service)': \(detail)")
    }
    return value
}

private func storeKeychainKey(_ value: String, service: String, force: Bool) throws {
    let baseQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: NSUserName(),
    ]
    let data = Data(value.utf8)
    var addQuery = baseQuery
    addQuery[kSecValueData as String] = data
    let status = SecItemAdd(addQuery as CFDictionary, nil)
    if status == errSecDuplicateItem {
        guard force else {
            throw UsageError("Keychain item '\(service)' already exists. Pass --force to replace it.")
        }
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard updateStatus == errSecSuccess else {
            let detail = (SecCopyErrorMessageString(updateStatus, nil) as String?) ?? "OSStatus \(updateStatus)"
            throw UsageError("Could not update Keychain item '\(service)': \(detail)")
        }
        return
    }
    guard status == errSecSuccess else {
        let detail = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
        throw UsageError("Could not save Keychain item '\(service)': \(detail)")
    }
}

private func keygen(_ arguments: ArraySlice<String>) throws {
    var service: String?
    var force = false
    var iterator = arguments.makeIterator()
    while let arg = iterator.next() {
        switch arg {
        case "--keychain":
            guard service == nil, let value = iterator.next(), !value.isEmpty else {
                throw UsageError("Provide a Keychain service name after --keychain.")
            }
            service = value
        case "--force":
            force = true
        default:
            throw UsageError("Unknown keygen option '\(arg)'.")
        }
    }
    let key = Curve25519.Signing.PrivateKey()
    let privateBase64 = key.rawRepresentation.base64EncodedString()
    let publicBase64 = key.publicKey.rawRepresentation.base64EncodedString()
    if let service {
        try storeKeychainKey(privateBase64, service: service, force: force)
        print("Stored private key in macOS Keychain under service '\(service)'.")
        print("Public key: \(publicBase64)")
    } else {
        print("Private key: \(privateBase64)")
        print("Public key:  \(publicBase64)")
    }
}

let arguments = CommandLine.arguments.dropFirst()
do {
    switch arguments.first {
    case "keygen":
        try keygen(arguments.dropFirst())
    case "sign":
        try sign(arguments.dropFirst())
    case "--help", "-h":
        print(usage)
    default:
        throw UsageError(usage)
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
