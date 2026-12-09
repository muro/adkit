import Foundation

public struct UpdateConfiguration: Sendable {
    public let appName: String
    public let bundleIdentifier: String
    public let currentVersion: String
    public let currentBuild: Int
    public let feedURL: URL
    public let publicKeyBase64: String
    public let appBundleURL: URL?
    public let allowInsecureLocalhost: Bool

    public init(
        appName: String,
        bundleIdentifier: String,
        currentVersion: String,
        currentBuild: Int,
        feedURL: URL,
        publicKeyBase64: String,
        appBundleURL: URL? = nil,
        allowInsecureLocalhost: Bool = false
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.currentVersion = currentVersion
        self.currentBuild = currentBuild
        self.feedURL = feedURL
        self.publicKeyBase64 = publicKeyBase64
        self.appBundleURL = appBundleURL
        self.allowInsecureLocalhost = allowInsecureLocalhost
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate
    case available(UpdateManifest)
    case skipped(UpdateManifest)
}

public struct StagedUpdate: Sendable {
    public let manifest: UpdateManifest
    public let appURL: URL
    /// The private directory that owns the staged app. Remove it to discard the update.
    public let stagingDirectory: URL
    fileprivate let updaterID: UUID
}

public enum InstallOutcome: Equatable, Sendable {
    case relaunching
    case revealInFinder(URL)
}

public enum AppUpdateError: LocalizedError, Equatable {
    case invalidConfiguration
    case invalidPrivateKey
    case insecureURL(URL)
    case invalidResponse
    case httpError(Int)
    case invalidSignature
    case invalidMinimumMacOS(String)
    case unsupportedMacOS(String)
    case updateIsNotNewer
    case checksumMismatch
    case extractionFailed(Int32)
    case expectedBundleMissing(String)
    case multipleExpectedBundles(String)
    case invalidBundle
    case bundleIdentifierMismatch(expected: String, actual: String?)
    case invalidStagedUpdate
    case installationAlreadyScheduled

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: "The app update configuration is invalid."
        case .invalidPrivateKey: "The update signing key is invalid."
        case .insecureURL: "The update address must use HTTPS."
        case .invalidResponse: "The update server returned an invalid response."
        case .httpError(let status): "The update server returned HTTP \(status)."
        case .invalidSignature: "The update manifest signature is invalid."
        case .invalidMinimumMacOS(let version): "The manifest specifies an invalid macOS version (\(version))."
        case .unsupportedMacOS(let version): "This update requires macOS \(version) or later."
        case .updateIsNotNewer: "The update is no newer than the installed app."
        case .checksumMismatch: "The downloaded archive does not match the signed checksum."
        case .extractionFailed(let status): "The update archive could not be extracted (ditto exited with \(status))."
        case .expectedBundleMissing(let name): "The update archive is missing \(name)."
        case .multipleExpectedBundles(let name): "The update archive contains more than one copy of \(name)."
        case .invalidBundle: "The staged app bundle is invalid."
        case .bundleIdentifierMismatch(let expected, let actual):
            "The staged app has bundle identifier \(actual ?? "(missing)"). Expected \(expected)."
        case .invalidStagedUpdate: "The update was staged by a different updater."
        case .installationAlreadyScheduled: "An update is already set to install when the app quits."
        }
    }
}

public actor AppUpdater {
    private let configuration: UpdateConfiguration
    private let stagingParent: URL?
    private let sessionConfiguration: URLSessionConfiguration?
    private let id = UUID()
    private var session: URLSession?
    private var installationScheduled = false

    public init(configuration: UpdateConfiguration) {
        self.configuration = configuration
        stagingParent = nil
        sessionConfiguration = nil
    }

    init(configuration: UpdateConfiguration, sessionConfiguration: URLSessionConfiguration, stagingParent: URL) {
        self.configuration = configuration
        self.sessionConfiguration = sessionConfiguration
        self.stagingParent = stagingParent
    }

    /// A forced check ignores a skipped version. It still requires a newer, compatible release.
    public func checkForUpdate(skippedVersion: String? = nil, force: Bool = false) async throws -> UpdateCheckResult {
        let current = try currentVersion()
        let request = try request(for: configuration.feedURL)
        let delegate = UpdateTransferDelegate(allowInsecureLocalhost: configuration.allowInsecureLocalhost)
        let (data, response) = try await updateSession().data(for: request, delegate: delegate)
        try delegate.validate(response)
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        let version = try verifiedVersion(of: manifest)
        guard isNewer(version, manifest: manifest, than: current), try meetsMacOSMinimum(manifest) else {
            return .upToDate
        }
        if !force, skippedVersion.flatMap(SemanticVersion.init) == version {
            return .skipped(manifest)
        }
        return .available(manifest)
    }

    /// Progress is called off the main actor. The caller owns the returned staging directory.
    public func downloadAndStage(
        manifest: UpdateManifest,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StagedUpdate {
        checkDiskAccessThread()
        let current = try currentVersion()
        let version = try verifiedVersion(of: manifest)
        guard isNewer(version, manifest: manifest, than: current) else {
            throw AppUpdateError.updateIsNotNewer
        }
        if let minimum = manifest.minMacOS, try !meetsMacOSMinimum(manifest) {
            throw AppUpdateError.unsupportedMacOS(minimum)
        }
        try Task.checkCancellation()

        let files = FileManager.default
        let directory = try UpdateStaging.makeDirectory(in: stagingParent ?? files.temporaryDirectory)
        var keepDirectory = false
        defer { if !keepDirectory { try? files.removeItem(at: directory) } }

        let request = try request(for: manifest.url)
        let archive = directory.appendingPathComponent("update.zip")
        try await UpdateDownload.fetch(
            request, to: archive, settings: transferSettings(),
            allowInsecureLocalhost: configuration.allowInsecureLocalhost, progress: progress
        )

        try Task.checkCancellation()
        guard try UpdateVerifier.sha256Hex(fileAt: archive) == manifest.sha256 else {
            throw AppUpdateError.checksumMismatch
        }
        try Task.checkCancellation()
        let app = try UpdateStaging.extract(
            archive, into: directory, appName: configuration.appName, bundleIdentifier: configuration.bundleIdentifier
        )
        try Task.checkCancellation()
        try files.removeItem(at: archive)
        keepDirectory = true
        return StagedUpdate(manifest: manifest, appURL: app, stagingDirectory: directory, updaterID: id)
    }

    /// After receiving .relaunching, the caller should quit so the helper can install the update.
    public func installAndRelaunch(staged: StagedUpdate) throws -> InstallOutcome {
        checkDiskAccessThread()
        guard staged.updaterID == id else { throw AppUpdateError.invalidStagedUpdate }
        guard !installationScheduled else { throw AppUpdateError.installationAlreadyScheduled }
        try UpdateStaging.validateBundle(at: staged.appURL, identifier: configuration.bundleIdentifier)
        let outcome = try UpdateInstaller.install(staged, target: configuration.appBundleURL)
        installationScheduled = outcome == .relaunching
        return outcome
    }

    private func currentVersion() throws -> SemanticVersion {
        guard let version = SemanticVersion(configuration.currentVersion), configuration.currentBuild >= 0,
              !configuration.appName.isEmpty, !configuration.appName.contains("/"),
              !configuration.appName.utf8.contains(0), !configuration.bundleIdentifier.isEmpty else {
            throw AppUpdateError.invalidConfiguration
        }
        return version
    }

    private func verifiedVersion(of manifest: UpdateManifest) throws -> SemanticVersion {
        try validateURL(manifest.url)
        guard let version = SemanticVersion(manifest.version),
              UpdateVerifier.verify(manifest: manifest, publicKeyBase64: configuration.publicKeyBase64) else {
            throw AppUpdateError.invalidSignature
        }
        return version
    }

    private func isNewer(_ version: SemanticVersion, manifest: UpdateManifest, than current: SemanticVersion) -> Bool {
        version.isNewer(than: current, build: manifest.build, otherBuild: configuration.currentBuild)
    }

    private func meetsMacOSMinimum(_ manifest: UpdateManifest) throws -> Bool {
        guard let minimum = manifest.minMacOS else { return true }
        guard let supported = SemanticVersion.meetsMacOSMinimum(
            minimum, running: ProcessInfo.processInfo.operatingSystemVersion
        ) else {
            throw AppUpdateError.invalidMinimumMacOS(minimum)
        }
        return supported
    }

    private func updateSession() -> URLSession {
        checkDiskAccessThread()
        if let session { return session }
        let session = URLSession(configuration: transferSettings())
        self.session = session
        return session
    }

    private func transferSettings() -> URLSessionConfiguration {
        checkDiskAccessThread()
        if let sessionConfiguration { return sessionConfiguration }
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        return settings
    }

    private func request(for url: URL) throws -> URLRequest {
        try validateURL(url)
        return URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
    }

    private func validateURL(_ url: URL) throws {
        guard UpdateVerifier.isAllowedURL(url, allowInsecureLocalhost: configuration.allowInsecureLocalhost) else {
            throw AppUpdateError.insecureURL(url)
        }
    }
}
