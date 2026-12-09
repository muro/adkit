import Darwin
import Foundation

/// A temporary root for test and benchmark files. All removal goes through `remove` or `cleanup`.
public final class TestSandbox: Sendable {
    public let root: URL

    public init(prefix: String = "ADTest") throws {
        // .noindex prevents Spotlight from indexing benchmark fixtures.
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString).noindex", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    public func checked(_ url: URL) throws -> URL {
        let resolved = try validate(url, followFinalLink: true)
        let standardized = url.standardizedFileURL
        guard try validate(standardized, followFinalLink: true) == resolved else {
            throw SandboxError.outsideRoot
        }
        return standardized
    }

    public func writeFile(_ relativePath: String, content: Data) throws -> URL {
        let target = root.appendingPathComponent(relativePath)
        let safe = try checked(target)
        try FileManager.default.createDirectory(at: safe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: safe)
        return safe
    }

    public func writeText(_ relativePath: String, text: String) throws -> URL {
        try writeFile(relativePath, content: Data(text.utf8))
    }

    private func validate(_ url: URL, followFinalLink: Bool) throws -> URL {
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = root.path
        guard let prefix = [rootPath, resolvedRoot.path].first(where: { url.path.hasPrefix($0 + "/") }) else {
            throw SandboxError.outsideRoot
        }
        var pending = String(url.path.dropFirst(prefix.count + 1)).split(separator: "/").map(String.init)
        var resolved = resolvedRoot
        var links = 0
        while !pending.isEmpty {
            let component = pending.removeFirst()
            if component == "." { continue }
            if component == ".." {
                guard resolved != resolvedRoot else { throw SandboxError.outsideRoot }
                resolved.deleteLastPathComponent()
                continue
            }
            let next = resolved.appendingPathComponent(component)
            if !followFinalLink && pending.isEmpty { return next }
            var info = stat()
            if lstat(next.path, &info) == 0 {
                if info.st_mode & S_IFMT == S_IFLNK {
                    links += 1
                    guard links <= 40 else { throw SandboxError.outsideRoot }
                    var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
                    let count = readlink(next.path, &buffer, buffer.count)
                    guard count > 0, count < buffer.count else { throw SandboxError.outsideRoot }
                    let target = String(decoding: buffer.prefix(count), as: UTF8.self)
                    if target.hasPrefix("/") {
                        let prefixes = [resolvedRoot.path, rootPath]
                        guard let prefix = prefixes.first(where: { target.hasPrefix($0 + "/") }) else {
                            throw SandboxError.outsideRoot
                        }
                        resolved = resolvedRoot
                        pending = target.dropFirst(prefix.count + 1).split(separator: "/").map(String.init) + pending
                    } else {
                        pending = target.split(separator: "/").map(String.init) + pending
                    }
                    continue
                }
            } else if errno != ENOENT {
                throw SandboxError.outsideRoot
            }
            resolved = next
        }
        guard resolved != resolvedRoot else { throw SandboxError.outsideRoot }
        return resolved
    }

    public func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: validate(url, followFinalLink: false))
    }

    public func cleanup() throws {
        guard root.lastPathComponent.hasSuffix(".noindex"),
              root.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL else {
            throw SandboxError.outsideRoot
        }
        try FileManager.default.removeItem(at: root)
    }

    /// Returns the same fixture on repeated calls for a given count.
    public func fixture(fileCount: Int) throws -> URL {
        precondition(fileCount >= 0)
        let manager = FileManager.default
        let directory = root.appendingPathComponent("fixture-\(fileCount)", isDirectory: true)
        let complete = directory.appendingPathComponent(".complete")
        if manager.fileExists(atPath: complete.path) { return directory }
        if manager.fileExists(atPath: directory.path) { try remove(directory) }
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let nested = directory.appendingPathComponent("nested/deeper", isDirectory: true)
        let package = directory.appendingPathComponent("Example.app", isDirectory: true)
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        try manager.createDirectory(at: package, withIntermediateDirectories: false)
        for index in 0..<fileCount {
            let name: String
            switch index {
            case 0: name = ".hidden"
            case 1: name = "café"
            case 2: name = "cafe\u{301}"
            default: name = String(format: "file-%06d", index)
            }
            // macOS filesystems may treat composed and decomposed names as identical.
            let parent = index == 2 ? nested : directory
            let url = parent.appendingPathComponent(name)
            try Data(repeating: UInt8(index % 256), count: index % 32).write(to: url)
            try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(index))], ofItemAtPath: url.path)
        }
        try manager.createSymbolicLink(at: directory.appendingPathComponent("link"), withDestinationURL: nested)
        try Data().write(to: complete)
        return directory
    }
}

public enum SandboxError: Error {
    case outsideRoot
}
