import Darwin
import Foundation

public enum UpdateInstaller {
    public static let helperFlag = "--ad-apply-update"
    public static let elevatedHelperFlag = "--ad-apply-update-elevated"

    /// Call at the top of `main.swift` before initializing `NSApplication`.
    /// When launched internally to finish an update or relocation, this swaps/moves
    /// the app bundles, relaunches the app, and terminates the helper process.
    public static func handleHelperIfRequested(arguments: [String] = CommandLine.arguments) {
        guard arguments.count >= 2 else { return }
        switch arguments[1] {
        case helperFlag:
            guard arguments.count >= 6, let pid = Int32(arguments[2]), pid > 0 else { Darwin.exit(1) }
            let target = arguments[3]
            let work = arguments[4]
            let stage = arguments[5]
            let launch = arguments.count >= 7 && !arguments[6].isEmpty ? arguments[6] : "/usr/bin/open"
            let cleanupSource = arguments.count >= 8 && !arguments[7].isEmpty ? arguments[7] : nil
            Darwin.exit(applyUpdate(
                pid: pid, target: target, work: work, stage: stage,
                launch: launch, cleanupSource: cleanupSource
            ))
        case elevatedHelperFlag:
            guard arguments.count >= 8,
                  let pid = Int32(arguments[2]), pid > 0,
                  let uid = uid_t(arguments[3]) else { Darwin.exit(1) }
            let target = arguments[4]
            let source = arguments[5]
            let stage = arguments[6]
            let launch = arguments[7].isEmpty ? "/usr/bin/open" : arguments[7]
            let cleanupSource = arguments.count >= 9 && !arguments[8].isEmpty ? arguments[8] : nil
            Darwin.exit(applyElevatedUpdate(
                pid: pid, uid: uid, target: target, source: source, stage: stage,
                launch: launch, cleanupSource: cleanupSource
            ))
        default:
            return
        }
    }

    typealias ElevationRunner = (_ executable: URL, _ helperArguments: [String]) -> Bool

    static func install(
        _ staged: StagedUpdate,
        target: URL?,
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        downloadsDirectory: URL? = nil,
        helperExecutable: URL? = nil,
        allowElevation: Bool = true,
        runElevated: ElevationRunner? = nil
    ) throws -> InstallOutcome {
        checkDiskAccessThread()
        guard let target, target.isFileURL else { return .revealInFinder(staged.appURL) }

        let standardizedTarget = target.standardizedFileURL
        let loc = AppRelocator.location(of: standardizedTarget, downloadsDirectory: downloadsDirectory)
        let resolvedTarget: URL
        let cleanupSource: URL?
        if loc.needsMoveToApplications {
            resolvedTarget = applicationsDirectory.standardizedFileURL
                .appendingPathComponent(staged.appURL.lastPathComponent, isDirectory: true)
            cleanupSource = (loc == .downloads) ? standardizedTarget : nil
        } else {
            resolvedTarget = standardizedTarget
            cleanupSource = nil
        }

        return try installBundle(
            from: staged.appURL,
            to: resolvedTarget,
            stagingDirectory: staged.stagingDirectory,
            cleanupSource: cleanupSource,
            helperExecutable: helperExecutable,
            allowElevation: allowElevation,
            runElevated: runElevated
        )
    }

    static func installBundle(
        from source: URL,
        to destination: URL,
        stagingDirectory: URL?,
        cleanupSource: URL?,
        helperExecutable: URL? = nil,
        allowElevation: Bool = true,
        runElevated: ElevationRunner? = nil
    ) throws -> InstallOutcome {
        checkDiskAccessThread()
        let files = FileManager.default
        let destination = destination.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        guard destination.pathExtension.lowercased() == "app" else {
            return .revealInFinder(source)
        }
        let targetExists = files.fileExists(atPath: destination.path)
        if targetExists {
            let targetValues = try? destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard targetValues?.isDirectory == true, targetValues?.isSymbolicLink != true else {
                return .revealInFinder(source)
            }
        }
        guard (try? parent.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly != true,
              (try? parent.resourceValues(forKeys: [.volumeSupportsSwapRenamingKey]))?.volumeSupportsSwapRenaming == true,
              let executable = helperExecutable ?? currentExecutableURL(),
              files.isExecutableFile(atPath: executable.path) else {
            return .revealInFinder(source)
        }

        let writable = files.isWritableFile(atPath: parent.path)
            && (!targetExists || files.isWritableFile(atPath: destination.path))

        if !writable {
            return launchElevatedHelper(
                executable: executable,
                source: source,
                destination: destination,
                stagingDirectory: stagingDirectory,
                cleanupSource: cleanupSource,
                allowElevation: allowElevation,
                runElevated: runElevated
            )
        }

        // Keep each attempt isolated so stale work cannot block later updates.
        let work = parent.appendingPathComponent(".\(destination.lastPathComponent).update.\(UUID().uuidString)", isDirectory: true)
        if mkdir(work.path, 0o700) != 0 {
            switch errno {
            case EACCES, EPERM:
                return launchElevatedHelper(
                    executable: executable,
                    source: source,
                    destination: destination,
                    stagingDirectory: stagingDirectory,
                    cleanupSource: cleanupSource,
                    allowElevation: allowElevation,
                    runElevated: runElevated
                )
            case EROFS:
                return .revealInFinder(source)
            case EEXIST:
                throw AppUpdateError.installationAlreadyScheduled
            case let code:
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }
        var handedOff = false
        defer { if !handedOff { try? files.removeItem(at: work) } }

        let candidate = work.appendingPathComponent("replacement.app", isDirectory: true)
        try copyBundleWithoutQuarantine(from: source, to: candidate)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        helper.arguments = [
            executable.path, helperFlag,
            String(getpid()), destination.path, work.path, stagingDirectory?.path ?? "",
            "/usr/bin/open", cleanupSource?.path ?? "",
        ]
        helper.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        handedOff = true
        return .relaunching
    }

    private static func launchElevatedHelper(
        executable: URL,
        source: URL,
        destination: URL,
        stagingDirectory: URL?,
        cleanupSource: URL?,
        allowElevation: Bool,
        runElevated: ElevationRunner?
    ) -> InstallOutcome {
        guard allowElevation else { return .revealInFinder(source) }
        let args = [
            elevatedHelperFlag,
            String(getpid()),
            String(getuid()),
            destination.path,
            source.standardizedFileURL.path,
            stagingDirectory?.path ?? "",
            "/usr/bin/open",
            cleanupSource?.path ?? "",
        ]
        let runner = runElevated ?? runWithAdministratorPrivileges
        return runner(executable, args) ? .relaunching : .revealInFinder(source)
    }

    static func runWithAdministratorPrivileges(executable: URL, helperArguments: [String]) -> Bool {
        // Build a shell command using AppleScript's `quoted form of` on argv entries
        // so paths with spaces, quotes, or shell metacharacters are never interpolated raw.
        let script = """
        on run argv
            set cmd to ""
            repeat with i from 1 to count of argv
                if i > 1 then set cmd to cmd & " "
                set cmd to cmd & quoted form of (item i of argv)
            end repeat
            do shell script cmd & " >/dev/null 2>&1 &" with administrator privileges
        end run
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, "--", executable.path] + helperArguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    static func applyElevatedUpdate(
        pid: Int32,
        uid: uid_t,
        target: String,
        source: String,
        stage: String,
        launch: String = "/usr/bin/open",
        cleanupSource: String? = nil
    ) -> Int32 {
        let targetURL = URL(fileURLWithPath: target).standardizedFileURL
        let sourceURL = URL(fileURLWithPath: source).standardizedFileURL
        guard targetURL.pathExtension.lowercased() == "app",
              sourceURL.pathExtension.lowercased() == "app" else {
            return 1
        }
        let parent = targetURL.deletingLastPathComponent()
        let workURL = parent.appendingPathComponent(".\(targetURL.lastPathComponent).update.\(UUID().uuidString)", isDirectory: true)
        guard mkdir(workURL.path, 0o700) == 0 else { return 1 }

        let candidate = workURL.appendingPathComponent("replacement.app", isDirectory: true)
        do {
            try copyBundleWithoutQuarantine(from: sourceURL, to: candidate)
        } catch {
            try? FileManager.default.removeItem(at: workURL)
            return 1
        }

        return applyUpdate(
            pid: pid,
            target: targetURL.path,
            work: workURL.path,
            stage: stage,
            launch: launch,
            launchAsUID: (geteuid() == 0 && uid != 0) ? uid : nil,
            cleanupSource: cleanupSource
        )
    }

    static func applyUpdate(
        pid: Int32,
        target: String,
        work: String,
        stage: String,
        launch: String = "/usr/bin/open",
        launchAsUID: uid_t? = nil,
        cleanupSource: String? = nil
    ) -> Int32 {
        let targetURL = URL(fileURLWithPath: target).standardizedFileURL
        let workURL = URL(fileURLWithPath: work).standardizedFileURL
        let expectedPrefix = ".\(targetURL.lastPathComponent).update."
        guard workURL.deletingLastPathComponent().path == targetURL.deletingLastPathComponent().path,
              workURL.lastPathComponent.hasPrefix(expectedPrefix),
              workURL.lastPathComponent.count > expectedPrefix.count else {
            return 1
        }

        let files = FileManager.default
        let candidatePath = workURL.appendingPathComponent("replacement.app", isDirectory: true).path

        var waited = 0
        while Darwin.kill(pid, 0) == 0 || errno == EPERM {
            if waited >= 300 {
                try? files.removeItem(at: workURL)
                return 1
            }
            usleep(200_000)
            waited += 1
        }

        let targetExisted = files.fileExists(atPath: targetURL.path)

        func swapBundles() -> Bool {
            candidatePath.withCString { candidateCStr in
                targetURL.path.withCString { targetCStr in
                    Darwin.renamex_np(candidateCStr, targetCStr, UInt32(RENAME_SWAP)) == 0
                }
            }
        }

        func moveIntoPlace() -> Bool {
            candidatePath.withCString { candidateCStr in
                targetURL.path.withCString { targetCStr in
                    Darwin.rename(candidateCStr, targetCStr) == 0
                }
            }
        }

        func launchTarget() -> Bool {
            let process = Process()
            if let uid = launchAsUID {
                process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                process.arguments = ["asuser", String(uid), launch, "-n", targetURL.path]
            } else {
                process.executableURL = URL(fileURLWithPath: launch)
                process.arguments = ["-n", targetURL.path]
            }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }

        let placed = targetExisted ? swapBundles() : moveIntoPlace()
        if placed {
            if launchTarget() {
                try? files.removeItem(at: workURL)
                if !stage.isEmpty {
                    let stageURL = URL(fileURLWithPath: stage).standardizedFileURL
                    let stageName = stageURL.lastPathComponent
                    if stageName.hasPrefix("ADUpdate-"),
                       UUID(uuidString: String(stageName.dropFirst("ADUpdate-".count))) != nil {
                        try? files.removeItem(at: stageURL)
                    }
                }
                if let cleanupSource, !cleanupSource.isEmpty {
                    let sourceURL = URL(fileURLWithPath: cleanupSource).standardizedFileURL
                    // Only remove old copies directly inside a Downloads directory.
                    if sourceURL.pathExtension.lowercased() == "app",
                       sourceURL.deletingLastPathComponent().lastPathComponent == "Downloads",
                       sourceURL.path != targetURL.path {
                        try? files.removeItem(at: sourceURL)
                    }
                }
                return 0
            }
            // Keep the backup on disk if rollback fails.
            if targetExisted {
                guard swapBundles() else { return 1 }
            } else {
                try? files.removeItem(at: targetURL)
            }
        }

        try? files.removeItem(at: workURL)
        if targetExisted {
            _ = launchTarget()
        }
        return 1
    }

    private static func copyBundleWithoutQuarantine(from source: URL, to destination: URL) throws {
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = ["--noqtn", source.path, destination.path]
        copy.standardInput = FileHandle.nullDevice
        copy.standardOutput = FileHandle.nullDevice
        copy.standardError = FileHandle.nullDevice
        try copy.run()
        copy.waitUntilExit()
        guard copy.terminationStatus == 0 else { throw POSIXError(.EIO) }
    }

    private static func currentExecutableURL() -> URL? {
        var capacity: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &capacity)
        guard capacity > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(capacity))
        guard _NSGetExecutablePath(&buffer, &capacity) == 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path).resolvingSymlinksInPath()
    }
}
