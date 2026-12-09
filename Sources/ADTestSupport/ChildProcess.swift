import Darwin
import Foundation

public struct ChildProcessTimeout: Error, Sendable {
    public let processIdentifier: Int32

    public init(processIdentifier: Int32) {
        self.processIdentifier = processIdentifier
    }
}

// Callers read Pipe output after runChild returns. Back it with a temporary file
// so neither a verbose child nor forwarding app diagnostics can fill a pipe.
private final class ChildOutput {
    let destination: Any?
    let file: FileHandle?

    init(_ destination: Any?, at url: URL) throws {
        self.destination = destination
        if destination is Pipe {
            _ = FileManager.default.createFile(atPath: url.path, contents: nil)
            file = try FileHandle(forUpdating: url)
        } else {
            file = nil
        }
    }

    var childHandle: Any? { file ?? destination }

    func finish() throws {
        guard let file, let pipe = destination as? Pipe else { return }
        try file.seek(toOffset: 0)
        guard dup2(file.fileDescriptor, pipe.fileHandleForReading.fileDescriptor) >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try pipe.fileHandleForWriting.close()
        try file.close()
    }
}

@discardableResult
public func runChild(
    _ executable: URL,
    arguments: [String],
    timeout: TimeInterval = 10,
    standardError: Any? = nil,
    standardOutput: Any? = nil,
    environment: [String: String]? = nil,
    unattendedEnvVar: String? = "AD_UNATTENDED",
    diagnosticsAppName: String? = nil
) throws -> Int32 {
    let sandbox = try TestSandbox(prefix: "ADChild")
    var keepDiagnostics = false
    defer { if !keepDiagnostics { try? sandbox.cleanup() } }
    let output = try ChildOutput(standardOutput, at: sandbox.root.appendingPathComponent("stdout"))
    let errors = try ChildOutput(standardError, at: sandbox.root.appendingPathComponent("stderr"))
    defer {
        try? output.finish()
        try? errors.finish()
    }

    let process = Process()
    // Process has no process-group option. This tiny exec trampoline establishes
    // the group before any tested program can fork, avoiding a parent-side race.
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-c", "import os,sys; os.setpgid(0,0); os.execv(sys.argv[1],sys.argv[1:])", executable.path] + arguments
    var childEnvironment = environment ?? ProcessInfo.processInfo.environment
    if let unattendedEnvVar, !unattendedEnvVar.isEmpty, childEnvironment[unattendedEnvVar] == nil {
        childEnvironment[unattendedEnvVar] = "1"
    }
    let isApp = diagnosticsAppName != nil && executable.lastPathComponent == diagnosticsAppName
    var log: FileHandle?
    var diagnostics: URL?
    if isApp {
        let directory = sandbox.root.appendingPathComponent("launch-diagnostics")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stderrURL = directory.appendingPathComponent("stderr.txt")
        _ = FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
        log = try FileHandle(forWritingTo: stderrURL)
        diagnostics = directory
    }
    process.environment = childEnvironment
    process.standardError = log ?? errors.childHandle
    process.standardOutput = output.childHandle

    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()

    let timedOut = exited.wait(timeout: .now() + timeout) == .timedOut
    if timedOut {
        // Give launch wrappers a chance to kill and collect their own groups.
        kill(-process.processIdentifier, SIGTERM)
        // A shell can exit before its launch wrappers finish cleaning up. Keep
        // the full grace period even when the immediate child has already exited.
        Thread.sleep(forTimeInterval: 1)
        kill(-process.processIdentifier, SIGKILL)
    }
    process.waitUntilExit()
    try log?.close()
    if let diagnostics, let appName = diagnosticsAppName {
        keepDiagnostics = timedOut || process.terminationStatus != 0
        if keepDiagnostics {
            FileHandle.standardError.write(Data("Launch diagnostics: \(diagnostics.path)\n".utf8))
            try? FileManager.default.copyItem(at: executable, to: diagnostics.appendingPathComponent(appName))
            let status = "status=\(process.terminationStatus) reason=\(process.terminationReason.rawValue)\n"
            try Data(status.utf8).write(to: diagnostics.appendingPathComponent("termination.txt"))
        }
        let data = try Data(contentsOf: diagnostics.appendingPathComponent("stderr.txt"))
        if let handle = errors.childHandle as? FileHandle { handle.write(data) }
        else if keepDiagnostics { FileHandle.standardError.write(data) }
    }
    if timedOut { throw ChildProcessTimeout(processIdentifier: process.processIdentifier) }
    return process.terminationStatus
}
