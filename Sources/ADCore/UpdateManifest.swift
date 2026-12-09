import Foundation

public struct SemanticVersion: Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ version: String) {
        var version = version[...]
        if version.hasSuffix(" (altered)") { version = version.dropLast(" (altered)".count) }
        if version.hasPrefix("v") { version = version.dropFirst() }
        let parts = version.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 {
            let metadata = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            guard !metadata.isEmpty, metadata.allSatisfy({ part in
                !part.isEmpty && part.utf8.allSatisfy {
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
                }
            }) else { return nil }
        }
        guard let number = Self(components: parts[0], allowsMissingPatch: false) else { return nil }
        self = number
    }

    private init?(components: Substring, allowsMissingPatch: Bool) {
        let parts = components.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 || (allowsMissingPatch && parts.count == 2) else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        guard numbers.count == parts.count else { return nil }
        major = numbers[0]
        minor = numbers[1]
        patch = numbers.count == 3 ? numbers[2] : 0
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public func isNewer(than other: Self, build: Int, otherBuild: Int) -> Bool {
        self > other || (self == other && build > otherBuild)
    }

    /// Returns nil for an invalid minimum system version.
    static func meetsMacOSMinimum(_ minimum: String, running: OperatingSystemVersion) -> Bool? {
        guard let minimum = Self(components: minimum[...], allowsMissingPatch: true) else { return nil }
        return (running.majorVersion, running.minorVersion, running.patchVersion)
            >= (minimum.major, minimum.minor, minimum.patch)
    }
}

public struct UpdateManifest: Codable, Equatable, Sendable {
    public let version: String
    public let build: Int
    public let url: URL
    public let sha256: String
    public let signature: String
    public let minMacOS: String?
    public let releaseNotes: String?
    public let publishedAt: String?

    public init(
        version: String,
        build: Int,
        url: URL,
        sha256: String,
        signature: String,
        minMacOS: String? = nil,
        releaseNotes: String? = nil,
        publishedAt: String? = nil
    ) {
        self.version = version
        self.build = build
        self.url = url
        self.sha256 = sha256
        self.signature = signature
        self.minMacOS = minMacOS
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
    }
}
