import Foundation

enum UpdateStaging {
    static func makeDirectory(in parent: URL) throws -> URL {
        checkDiskAccessThread()
        let directory = parent.appendingPathComponent("ADUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    static func extract(_ archive: URL, into directory: URL, appName: String, bundleIdentifier: String) throws -> URL {
        checkDiskAccessThread()
        let contents = directory.appendingPathComponent("Contents", isDirectory: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", archive.path, contents.path]
        ditto.standardInput = FileHandle.nullDevice
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw AppUpdateError.extractionFailed(ditto.terminationStatus)
        }
        let app = try findBundle(named: appName + ".app", in: contents)
        try validateBundle(at: app, identifier: bundleIdentifier)
        return app
    }

    private static func findBundle(named name: String, in contents: URL) throws -> URL {
        checkDiskAccessThread()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let entries = FileManager.default.enumerator(
            at: contents, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        )
        var match: URL?
        while let entry = entries?.nextObject() as? URL {
            let values = try entry.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true || entry.pathExtension.lowercased() == "app" {
                entries?.skipDescendants()
            }
            if values.isDirectory == true, values.isSymbolicLink != true, entry.lastPathComponent == name {
                guard match == nil else { throw AppUpdateError.multipleExpectedBundles(name) }
                match = entry
            }
        }
        guard let match else { throw AppUpdateError.expectedBundleMissing(name) }
        return match
    }

    static func validateBundle(at app: URL, identifier: String) throws {
        checkDiskAccessThread()
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let plist = contents.appendingPathComponent("Info.plist")
        for directory in [app, contents] {
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw AppUpdateError.invalidBundle
            }
        }
        let values = try plist.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw AppUpdateError.invalidBundle
        }
        let data = try Data(contentsOf: plist)
        let properties = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let actual = properties?["CFBundleIdentifier"] as? String
        guard actual == identifier else {
            throw AppUpdateError.bundleIdentifierMismatch(expected: identifier, actual: actual)
        }
    }
}
