import Foundation
import os
@testable import ADCore
import ADTestSupport
import Testing

@Suite("App updater")
struct AppUpdaterTests {
    @Test func semanticVersionsAndSystemMinimum() throws {
        let version = try #require(SemanticVersion("1.2.0"))
        #expect(SemanticVersion("v1.2.0+3 (altered)") == version)
        #expect(SemanticVersion("1.2.0+ahead") == version)
        #expect(SemanticVersion("1.2.0 (altered)") == version)
        #expect(try #require(SemanticVersion("1.10.0")) > version)
        #expect(try #require(SemanticVersion("2.0.0")) > version)
        for invalid in ["", "1.2", "1.2.0+", "1..0", "1.2.-1", "1.2.0-beta", "1.2.0\n"] {
            #expect(SemanticVersion(invalid) == nil)
        }
        #expect(version.isNewer(than: version, build: 12, otherBuild: 11))
        #expect(!version.isNewer(than: version, build: 11, otherBuild: 11))
        #expect(!version.isNewer(than: version, build: 10, otherBuild: 11))
        #expect(!version.isNewer(than: try #require(SemanticVersion("1.2.1")), build: 100, otherBuild: 1))

        let macOS = OperatingSystemVersion(majorVersion: 14, minorVersion: 1, patchVersion: 2)
        #expect(SemanticVersion.meetsMacOSMinimum("14.0", running: macOS) == true)
        #expect(SemanticVersion.meetsMacOSMinimum("14.1.2", running: macOS) == true)
        #expect(SemanticVersion.meetsMacOSMinimum("14.1.3", running: macOS) == false)
        #expect(SemanticVersion.meetsMacOSMinimum("14.1 (altered)", running: macOS) == nil)
    }

    @Test func signsCanonicalPayloadAndRejectsTampering() throws {
        let key = UpdateVerifier.generateKeyPair()
        let url = try #require(URL(string: "https://updates.example/app.zip"))
        let digest = String(repeating: "a", count: 64)
        let manifest = try signedManifest(
            url: url, digest: digest, privateKey: key.privateKeyBase64,
            minMacOS: "14.0", releaseNotes: "Release notes", publishedAt: "2026-12-08T12:00:00Z"
        )
        #expect(UpdateVerifier.canonicalPayload(for: manifest).starts(with: Data("v2\n".utf8)))
        #expect(UpdateVerifier.verify(manifest: manifest, publicKeyBase64: key.publicKeyBase64))
        #expect(!UpdateVerifier.verify(manifest: manifest, publicKeyBase64: UpdateVerifier.generateKeyPair().publicKeyBase64))

        let otherURL = try #require(URL(string: "https://mirror.example/app.zip"))
        let otherDigest = String(repeating: "b", count: 64)
        let signatureBytes = try #require(Data(base64Encoded: manifest.signature))
        var changedSignature = signatureBytes
        changedSignature[0] ^= 1
        let tampered = [
            UpdateManifest(version: "1.2.1", build: 12, url: url, sha256: digest, signature: manifest.signature),
            UpdateManifest(version: "1.2.0", build: 13, url: url, sha256: digest, signature: manifest.signature),
            UpdateManifest(version: "1.2.0", build: 12, url: otherURL, sha256: digest, signature: manifest.signature),
            UpdateManifest(version: "1.2.0", build: 12, url: url, sha256: otherDigest, signature: manifest.signature),
            UpdateManifest(
                version: manifest.version, build: manifest.build, url: manifest.url, sha256: manifest.sha256,
                signature: manifest.signature, minMacOS: "15.0", releaseNotes: manifest.releaseNotes,
                publishedAt: manifest.publishedAt
            ),
            UpdateManifest(
                version: manifest.version, build: manifest.build, url: manifest.url, sha256: manifest.sha256,
                signature: manifest.signature, minMacOS: manifest.minMacOS, releaseNotes: "Edited release notes",
                publishedAt: manifest.publishedAt
            ),
            UpdateManifest(
                version: manifest.version, build: manifest.build, url: manifest.url, sha256: manifest.sha256,
                signature: manifest.signature, minMacOS: manifest.minMacOS, releaseNotes: manifest.releaseNotes,
                publishedAt: "2026-12-09T12:00:00Z"
            ),
            UpdateManifest(version: "1.2.0", build: 12, url: url, sha256: digest, signature: changedSignature.base64EncodedString()),
            UpdateManifest(version: "1.2.0", build: 12, url: url, sha256: digest, signature: ""),
        ]
        for changed in tampered {
            #expect(!UpdateVerifier.verify(manifest: changed, publicKeyBase64: key.publicKeyBase64))
        }
    }

    @Test func streamsSHA256AcrossMultipleChunks() async throws {
        try await Task.detached {
            let sandbox = try TestSandbox(prefix: "UpdateHash")
            defer { try? sandbox.cleanup() }
            let file = try sandbox.writeFile("archive.zip", content: Data(repeating: 97, count: 200_003))
            #expect(try UpdateVerifier.sha256Hex(fileAt: file) == "db24823a63907eee1ca6c34f8453d9474336e64520abb6c179c350ae5e97bc1e")
            let empty = try sandbox.writeFile("empty.zip", content: Data())
            #expect(try UpdateVerifier.sha256Hex(fileAt: empty) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        }.value
    }

    @Test @MainActor func checksAndStagesFromTheMainActor() async throws {
        let fixture = try await Task.detached { try UpdateFixture() }.value
        defer { fixture.cleanup() }
        let updater = fixture.makeUpdater()
        let manifest = try fixture.signedArchive()
        try fixture.serve(manifest)

        #expect(try await updater.checkForUpdate() == .available(manifest))
        #expect(try await updater.checkForUpdate(skippedVersion: "v1.2.0 (altered)") == .skipped(manifest))
        #expect(try await updater.checkForUpdate(skippedVersion: "1.2.0", force: true) == .available(manifest))
        #expect(try await fixture.makeUpdater(currentBuild: 12).checkForUpdate(force: true) == .upToDate)

        let progress = OSAllocatedUnfairLock(initialState: [Double]())
        let staged = try await updater.downloadAndStage(manifest: manifest) { fraction in
            progress.withLock { $0.append(fraction) }
        }
        #expect(staged.manifest == manifest)
        #expect(staged.appURL.lastPathComponent == "Example Tool.app")
        #expect(try await updater.installAndRelaunch(staged: staged) == .revealInFinder(staged.appURL))
        let values = progress.withLock { $0 }
        #expect(values.first == 0)
        #expect(values.last == 1)
        #expect(values == values.sorted())
        #expect(values.contains { $0 > 0 && $0 < 1 })
        #expect(values.allSatisfy { (0...1).contains($0) })
        #expect(mainThreadDiskCallCount == 0)
    }

    @Test func rejectsInvalidUpdatesAndCleansFailedStages() async throws {
        let fixture = try UpdateFixture()
        defer { fixture.cleanup() }
        let updater = fixture.makeUpdater()
        let valid = try fixture.signedArchive()

        let badSignature = UpdateManifest(version: valid.version, build: valid.build, url: valid.url, sha256: valid.sha256, signature: "")
        try fixture.serve(badSignature)
        await #expect(throws: AppUpdateError.invalidSignature) { try await updater.checkForUpdate() }
        await #expect(throws: AppUpdateError.invalidSignature) { try await updater.downloadAndStage(manifest: badSignature) }

        let badDigest = try fixture.signedArchive(digest: String(repeating: "0", count: 64))
        await #expect(throws: AppUpdateError.checksumMismatch) { try await updater.downloadAndStage(manifest: badDigest) }

        let otherApp = fixture.makeUpdater(bundleIdentifier: "example.other")
        await #expect(throws: AppUpdateError.bundleIdentifierMismatch(expected: "example.other", actual: "example.tool")) {
            try await otherApp.downloadAndStage(manifest: valid)
        }

        let future = try fixture.signedArchive(minMacOS: "999.0")
        try fixture.serve(future)
        #expect(try await updater.checkForUpdate(force: true) == .upToDate)
        await #expect(throws: AppUpdateError.unsupportedMacOS("999.0")) { try await updater.downloadAndStage(manifest: future) }

        let insecureURL = try #require(URL(string: "http://example.com/update.zip"))
        let insecure = try fixture.signedArchive(url: insecureURL)
        let localUpdater = fixture.makeUpdater(allowInsecureLocalhost: true)
        await #expect(throws: AppUpdateError.insecureURL(insecureURL)) { try await localUpdater.downloadAndStage(manifest: insecure) }
        let loopbackURL = try #require(URL(string: "http://127.0.0.1/update.zip"))
        let loopback = try fixture.signedArchive(url: loopbackURL)
        await #expect(throws: AppUpdateError.insecureURL(loopbackURL)) { try await updater.downloadAndStage(manifest: loopback) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.staging.path).isEmpty)

        UpdateURLProtocol.set(UpdateURLProtocol.data(for: valid.url), for: loopbackURL)
        defer { UpdateURLProtocol.set(nil, for: loopbackURL) }
        let staged = try await localUpdater.downloadAndStage(manifest: loopback)
        #expect(staged.manifest == loopback)
    }

    @Test func installerExchangesBundlesAndRollsBackIfOpenFails() throws {
        let sandbox = try TestSandbox(prefix: "UpdateInstall")
        defer { try? sandbox.cleanup() }
        let target = try sandbox.checked(sandbox.root.appendingPathComponent("App 'with spaces'.app"))
        let work = try sandbox.checked(sandbox.root.appendingPathComponent(".App 'with spaces'.app.update.\(UUID().uuidString)"))
        let stage = try sandbox.checked(sandbox.root.appendingPathComponent("ADUpdate-\(UUID().uuidString)"))
        let flag = try sandbox.writeText("\(target.lastPathComponent)/version", text: "old")
        _ = try sandbox.writeText("\(work.lastPathComponent)/replacement.app/version", text: "new")
        _ = try sandbox.writeText("\(stage.lastPathComponent)/staged", text: "new")
        // This positive PID exceeds macOS's PID range, so the helper can proceed immediately.
        #expect(UpdateInstaller.applyUpdate(pid: 999_999, target: target.path, work: work.path, stage: stage.path, launch: "/usr/bin/false") == 1)
        #expect(try String(contentsOf: flag, encoding: .utf8) == "old")
        #expect(FileManager.default.fileExists(atPath: stage.path))

        _ = try sandbox.writeText("\(work.lastPathComponent)/replacement.app/version", text: "new")
        #expect(UpdateInstaller.applyUpdate(pid: 999_999, target: target.path, work: work.path, stage: stage.path, launch: "/usr/bin/true") == 0)
        #expect(try String(contentsOf: flag, encoding: .utf8) == "new")
        #expect(!FileManager.default.fileExists(atPath: work.path))
        #expect(!FileManager.default.fileExists(atPath: stage.path))
    }

    @Test func relocatorClassifiesDownloadsTranslocationAndInstalledLocations() throws {
        let sandbox = try TestSandbox(prefix: "Relocator")
        defer { try? sandbox.cleanup() }
        let downloads = try sandbox.checked(sandbox.root.appendingPathComponent("Downloads", isDirectory: true))
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let inDownloads = try sandbox.writeText("Downloads/Demo.app/Contents/Info.plist", text: "x")
            .deletingLastPathComponent().deletingLastPathComponent()
        let inApps = try sandbox.writeText("Applications/Demo.app/Contents/Info.plist", text: "x")
            .deletingLastPathComponent().deletingLastPathComponent()
        let translocated = URL(fileURLWithPath: "/private/var/folders/aa/bb/T/AppTranslocation/1234/d/Demo.app")
        let plainBinary = try sandbox.writeText("Downloads/tool", text: "x")

        #expect(AppRelocator.location(of: inDownloads, downloadsDirectory: downloads, checkSystemTranslocation: false) == .downloads)
        #expect(AppRelocator.location(of: inApps, downloadsDirectory: downloads, checkSystemTranslocation: false) == .installed)
        #expect(AppRelocator.location(of: translocated, downloadsDirectory: downloads, checkSystemTranslocation: false) == .translocated)
        #expect(AppRelocator.location(of: plainBinary, downloadsDirectory: downloads, checkSystemTranslocation: false) == .installed)
    }

    @Test func installerMovesFreshBundleAndElevatesWhenReadOnlyTarget() throws {
        let sandbox = try TestSandbox(prefix: "UpdateElevate")
        defer { try? sandbox.cleanup() }
        let appsDir = try sandbox.checked(sandbox.root.appendingPathComponent("Applications", isDirectory: true))
        let downloadsDir = try sandbox.checked(sandbox.root.appendingPathComponent("Downloads", isDirectory: true))
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let sourceInDownloads = try sandbox.writeText("Downloads/Demo.app/Contents/version", text: "v2")
            .deletingLastPathComponent().deletingLastPathComponent()
        let nonDownloadsSource = try sandbox.writeText("Other/Keep.app/Contents/version", text: "keep")
            .deletingLastPathComponent().deletingLastPathComponent()
        let target = appsDir.appendingPathComponent("Demo.app", isDirectory: true)
        let stage = try sandbox.checked(sandbox.root.appendingPathComponent("ADUpdate-\(UUID().uuidString)"))
        _ = try sandbox.writeText("\(stage.lastPathComponent)/staged", text: "v2")

        // 1. Fresh install via applyElevatedUpdate (target does not exist yet) + cleanup of Downloads copy only.
        #expect(UpdateInstaller.applyElevatedUpdate(
            pid: 999_999, uid: getuid(), target: target.path, source: sourceInDownloads.path,
            stage: stage.path, launch: "/usr/bin/true", cleanupSource: sourceInDownloads.path
        ) == 0)
        #expect(try String(contentsOf: target.appendingPathComponent("Contents/version"), encoding: .utf8) == "v2")
        #expect(!FileManager.default.fileExists(atPath: sourceInDownloads.path))
        #expect(!FileManager.default.fileExists(atPath: stage.path))

        // Cleanup guard refuses to delete paths outside a Downloads directory.
        let target2 = appsDir.appendingPathComponent("Keep.app", isDirectory: true)
        #expect(UpdateInstaller.applyElevatedUpdate(
            pid: 999_999, uid: getuid(), target: target2.path, source: nonDownloadsSource.path,
            stage: "", launch: "/usr/bin/true", cleanupSource: nonDownloadsSource.path
        ) == 0)
        #expect(FileManager.default.fileExists(atPath: nonDownloadsSource.path))

        // 2. Non-writable parent directory triggers elevation callback, and falls back to revealInFinder on cancel.
        let lockedApps = try sandbox.checked(sandbox.root.appendingPathComponent("LockedApps", isDirectory: true))
        try FileManager.default.createDirectory(at: lockedApps, withIntermediateDirectories: true)
        let lockedTarget = lockedApps.appendingPathComponent("Demo.app", isDirectory: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedApps.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedApps.path) }

        var capturedArgs: [String]?
        let outcome = try UpdateInstaller.installBundle(
            from: target, to: lockedTarget, stagingDirectory: nil, cleanupSource: nil,
            helperExecutable: URL(fileURLWithPath: "/usr/bin/true"),
            allowElevation: true,
            runElevated: { _, args in
                capturedArgs = args
                return true
            }
        )
        #expect(outcome == .relaunching)
        #expect(capturedArgs?.first == UpdateInstaller.elevatedHelperFlag)
        #expect(capturedArgs?.contains(lockedTarget.path) == true)

        let cancelled = try UpdateInstaller.installBundle(
            from: target, to: lockedTarget, stagingDirectory: nil, cleanupSource: nil,
            helperExecutable: URL(fileURLWithPath: "/usr/bin/true"),
            allowElevation: true,
            runElevated: { _, _ in false }
        )
        #expect(cancelled == .revealInFinder(target))
    }

    @Test func standaloneSignerProducesAVerifiableManifest() throws {
        let sandbox = try TestSandbox(prefix: "UpdateSigner")
        defer { try? sandbox.cleanup() }
        let archive = try sandbox.writeText("input.zip", text: "hashed by the CLI")
        let output = try sandbox.checked(sandbox.root.appendingPathComponent("update.json"))
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/sign-update.swift")
        let key = UpdateVerifier.generateKeyPair()
        var environment = ProcessInfo.processInfo.environment
        environment["PANEKIT_TEST_UPDATE_KEY"] = key.privateKeyBase64
        let arguments = [
            "swift", script.path, "sign", "--zip", archive.path, "--version", "1.2.0", "--build", "12",
            "--url", "https://updates.example/archive.zip?download=1", "--key", "env:PANEKIT_TEST_UPDATE_KEY",
            "--notes", "Release notes", "--min-macos", "14.0", "--published-at", "2026-12-08T12:00:00Z",
            "--out", output.path,
        ]
        try #require(runChild(URL(fileURLWithPath: "/usr/bin/env"), arguments: arguments, timeout: 30, environment: environment) == 0)
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: Data(contentsOf: output))
        #expect(UpdateVerifier.verify(manifest: manifest, publicKeyBase64: key.publicKeyBase64))
        #expect(try UpdateVerifier.sha256Hex(fileAt: archive) == manifest.sha256)
        #expect(manifest.minMacOS == "14.0")
        #expect(manifest.releaseNotes == "Release notes")
        #expect(manifest.publishedAt == "2026-12-08T12:00:00Z")
    }
}

private func signedManifest(
    url: URL, digest: String, privateKey: String, minMacOS: String? = "14.0",
    releaseNotes: String? = nil, publishedAt: String? = nil
) throws -> UpdateManifest {
    let unsigned = UpdateManifest(
        version: "1.2.0", build: 12, url: url, sha256: digest, signature: "",
        minMacOS: minMacOS, releaseNotes: releaseNotes, publishedAt: publishedAt
    )
    let signature = try UpdateVerifier.sign(manifest: unsigned, privateKeyBase64: privateKey)
    return UpdateManifest(
        version: "1.2.0", build: 12, url: url, sha256: digest, signature: signature,
        minMacOS: minMacOS, releaseNotes: releaseNotes, publishedAt: publishedAt
    )
}

private struct UpdateFixture: Sendable {
    let sandbox: TestSandbox
    let staging: URL
    let feed: URL
    let archive: URL
    let digest: String
    let key = UpdateVerifier.generateKeyPair()

    init() throws {
        sandbox = try TestSandbox(prefix: "UpdateFixture")
        do {
            let base = try #require(URL(string: "https://\(UUID().uuidString).example"))
            feed = base.appendingPathComponent("update.json")
            archive = base.appendingPathComponent("app.zip")
            staging = try sandbox.checked(sandbox.root.appendingPathComponent("staging"))
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": "example.tool"], format: .xml, options: 0
            )
            _ = try sandbox.writeFile("release/Example Tool.app/Contents/Info.plist", content: plist)
            var random = SystemRandomNumberGenerator()
            let payload = Data((0..<256_000).map { _ in UInt8.random(in: .min ... .max, using: &random) })
            _ = try sandbox.writeFile("release/Example Tool.app/Contents/payload", content: payload)
            let wrapper = try sandbox.checked(sandbox.root.appendingPathComponent("release"))
            let zip = try sandbox.checked(sandbox.root.appendingPathComponent("fixture.zip"))
            let status = try runChild(
                URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-c", "-k", "--keepParent", wrapper.path, zip.path]
            )
            try #require(status == 0)
            digest = try UpdateVerifier.sha256Hex(fileAt: zip)
            UpdateURLProtocol.set(try Data(contentsOf: zip), for: archive)
        } catch {
            try? sandbox.cleanup()
            throw error
        }
    }

    func signedArchive(url: URL? = nil, digest: String? = nil, minMacOS: String? = "14.0") throws -> UpdateManifest {
        try signedManifest(url: url ?? archive, digest: digest ?? self.digest, privateKey: key.privateKeyBase64, minMacOS: minMacOS)
    }

    func serve(_ manifest: UpdateManifest) throws {
        UpdateURLProtocol.set(try JSONEncoder().encode(manifest), for: feed)
    }

    func makeUpdater(
        currentBuild: Int = 11, bundleIdentifier: String = "example.tool", allowInsecureLocalhost: Bool = false
    ) -> AppUpdater {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UpdateURLProtocol.self]
        return AppUpdater(
            configuration: UpdateConfiguration(
                appName: "Example Tool", bundleIdentifier: bundleIdentifier,
                currentVersion: "v1.2.0+5 (altered)", currentBuild: currentBuild, feedURL: feed,
                publicKeyBase64: key.publicKeyBase64, allowInsecureLocalhost: allowInsecureLocalhost
            ),
            sessionConfiguration: config,
            stagingParent: staging
        )
    }

    func cleanup() {
        UpdateURLProtocol.set(nil, for: feed)
        UpdateURLProtocol.set(nil, for: archive)
        try? sandbox.cleanup()
    }
}

private final class UpdateURLProtocol: URLProtocol {
    private static let responses = OSAllocatedUnfairLock(initialState: [URL: Data]())

    static func set(_ data: Data?, for url: URL) {
        responses.withLock { $0[url] = data }
    }

    static func data(for url: URL) -> Data? {
        responses.withLock { $0[url] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let data = Self.data(for: url),
              let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": String(data.count)]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for start in stride(from: 0, to: data.count, by: 16_384) {
            client?.urlProtocol(self, didLoad: data.subdata(in: start..<min(start + 16_384, data.count)))
            if data.count > 16_384 { Thread.sleep(forTimeInterval: 0.005) }
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
