import Darwin
import Foundation

public enum AppInstallLocation: Equatable, Sendable {
    case installed
    case translocated
    case downloads
    case readOnlyVolume

    public var needsMoveToApplications: Bool {
        self != .installed
    }
}

public enum AppRelocator {
    /// Classifies where the app bundle is running from. Call from a background thread.
    public static func location(
        of bundleURL: URL,
        downloadsDirectory: URL? = nil,
        checkSystemTranslocation: Bool = true
    ) -> AppInstallLocation {
        checkDiskAccessThread()
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else { return .installed }

        if isTranslocated(standardized, checkSystemAPI: checkSystemTranslocation) {
            return .translocated
        }
        if (try? standardized.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            return .readOnlyVolume
        }
        let downloads = (downloadsDirectory
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)?
            .standardizedFileURL
        if let downloads {
            let prefix = downloads.path.hasSuffix("/") ? downloads.path : downloads.path + "/"
            if standardized.path.hasPrefix(prefix) {
                return .downloads
            }
        }
        return .installed
    }

    /// Copies the running app bundle into `/Applications` (stripping quarantine xattrs),
    /// elevates via macOS authorization if needed, and relaunches from `/Applications`.
    /// Call from a background thread.
    public static func moveToApplicationsAndRelaunch(
        bundleURL: URL,
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        downloadsDirectory: URL? = nil,
        allowElevation: Bool = true
    ) throws -> InstallOutcome {
        checkDiskAccessThread()
        let source = bundleURL.standardizedFileURL
        guard source.pathExtension.lowercased() == "app" else {
            return .revealInFinder(source)
        }
        let loc = location(of: source, downloadsDirectory: downloadsDirectory)
        let target = applicationsDirectory.standardizedFileURL
            .appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard target.path != source.path else {
            return .revealInFinder(source)
        }
        let cleanupSource = (loc == .downloads) ? source : nil
        return try UpdateInstaller.installBundle(
            from: source,
            to: target,
            stagingDirectory: nil,
            cleanupSource: cleanupSource,
            allowElevation: allowElevation
        )
    }

    static func isTranslocated(_ url: URL, checkSystemAPI: Bool = true) -> Bool {
        if url.path.contains("/AppTranslocation/") {
            return true
        }
        guard checkSystemAPI else { return false }
        return secTranslocateIsTranslocated(url)
    }

    private static func secTranslocateIsTranslocated(_ url: URL) -> Bool {
        typealias SecTranslocateFn = @convention(c) (CFURL, UnsafeMutablePointer<ObjCBool>, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Bool
        guard let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY) else {
            return false
        }
        defer { dlclose(handle) }
        guard let sym = dlsym(handle, "SecTranslocateIsTranslocatedURL") else {
            return false
        }
        let fn = unsafeBitCast(sym, to: SecTranslocateFn.self)
        var isTranslocated: ObjCBool = false
        var error: Unmanaged<CFError>?
        let ok = fn(url as CFURL, &isTranslocated, &error)
        error?.release()
        return ok && isTranslocated.boolValue
    }
}
