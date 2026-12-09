import ADLicense
import ADLicenseSigner
import Foundation

private let usage = """
Usage:
  license-tool keygen
  license-tool sign --product <id> --key-id <id> --license-id <id> --name <name> --email <email>
      --private-key <env:VAR|base64> [--major-version <N>] [--expires-at <ISO8601>] [--out <path>]
  license-tool verify --product <id> --key-id <id> --public-key <base64>
      [--major-version <N>] [--revoked <sha256,...>] (--key <LIC1...> | --file <path>)
  license-tool revoke-hash <license-id>
"""

private struct CLIError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func parseOptions(_ args: ArraySlice<String>, allowed: Set<String>) throws -> [String: String] {
    var options: [String: String] = [:]
    var iterator = args.makeIterator()
    while let opt = iterator.next() {
        guard allowed.contains(opt), options[opt] == nil, let value = iterator.next() else {
            throw CLIError("Invalid, repeated, or missing value for option '\(opt)'.")
        }
        options[opt] = value
    }
    return options
}

private func resolvePrivateKey(_ spec: String) throws -> String {
    let env = ProcessInfo.processInfo.environment
    if spec.hasPrefix("env:") {
        let varName = String(spec.dropFirst(4))
        guard let value = env[varName], !value.isEmpty else {
            throw CLIError("Environment variable '\(varName)' is not set.")
        }
        return value
    }
    return env[spec] ?? spec
}

private func runSign(_ args: ArraySlice<String>) throws {
    let opts = try parseOptions(args, allowed: [
        "--product", "--key-id", "--license-id", "--name", "--email",
        "--private-key", "--major-version", "--expires-at", "--out",
    ])
    guard let product = opts["--product"], let keyID = opts["--key-id"],
          let licenseID = opts["--license-id"], let name = opts["--name"],
          let email = opts["--email"], let keySpec = opts["--private-key"] else {
        throw CLIError("Missing required option for sign.\n\(usage)")
    }
    let major: Int?
    if let rawMajor = opts["--major-version"] {
        guard let parsed = Int(rawMajor), parsed >= 0 else {
            throw CLIError("Invalid --major-version '\(rawMajor)'.")
        }
        major = parsed
    } else {
        major = nil
    }
    let payload = LicensePayload(
        formatVersion: 1,
        product: product,
        keyID: keyID,
        licenseID: licenseID,
        name: name,
        email: email,
        majorVersion: major,
        expiresAt: opts["--expires-at"]
    )
    let privateKey = try resolvePrivateKey(keySpec)
    let key = try LicenseSigner.sign(payload: payload, privateKeyBase64: privateKey)
    if let out = opts["--out"] {
        try Data((key + "\n").utf8).write(to: URL(fileURLWithPath: out), options: .atomic)
    } else {
        print(key)
    }
}

private func runVerify(_ args: ArraySlice<String>) throws {
    let opts = try parseOptions(args, allowed: [
        "--product", "--key-id", "--public-key", "--major-version", "--revoked", "--key", "--file",
    ])
    guard let product = opts["--product"], let keyID = opts["--key-id"], let pub = opts["--public-key"] else {
        throw CLIError("Missing required option for verify.\n\(usage)")
    }
    let major: Int?
    if let rawMajor = opts["--major-version"] {
        guard let parsed = Int(rawMajor), parsed >= 0 else {
            throw CLIError("Invalid --major-version '\(rawMajor)'.")
        }
        major = parsed
    } else {
        major = nil
    }
    let revoked: Set<String> = Set(
        (opts["--revoked"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    )
    let policy = LicensePolicy(
        product: product,
        publicKeys: [keyID: pub],
        revokedLicenseIDHashes: revoked,
        currentMajorVersion: major
    )
    let result: Result<VerifiedLicense, LicenseError>
    if let file = opts["--file"] {
        result = LicenseVerifier.verifyFile(at: URL(fileURLWithPath: file), policy: policy)
    } else if let key = opts["--key"] {
        result = LicenseVerifier.verify(rawKey: key, policy: policy)
    } else {
        throw CLIError("Specify --key or --file.\n\(usage)")
    }
    switch result {
    case .success(let verified):
        print("Valid license for \(verified.payload.name) <\(verified.payload.email)> (id: \(verified.payload.licenseID), product: \(verified.payload.product))")
    case .failure(let error):
        throw CLIError(error.localizedDescription)
    }
}

let arguments = CommandLine.arguments.dropFirst()
do {
    switch arguments.first {
    case "keygen":
        let pair = LicenseSigner.generateKeyPair()
        print("Private key: \(pair.privateKeyBase64)")
        print("Public key:  \(pair.publicKeyBase64)")
    case "sign":
        try runSign(arguments.dropFirst())
    case "verify":
        try runVerify(arguments.dropFirst())
    case "revoke-hash":
        guard let id = arguments.dropFirst().first, !id.isEmpty else {
            throw CLIError("Usage: license-tool revoke-hash <license-id>")
        }
        print(LicenseSigner.revocationHash(for: id))
    case "--help", "-h":
        print(usage)
    default:
        throw CLIError(usage)
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
