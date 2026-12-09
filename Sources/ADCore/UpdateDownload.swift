import Foundation
import os

final class UpdateTransferDelegate: NSObject, URLSessionDataDelegate {
    private let allowInsecureLocalhost: Bool
    private let download: UpdateDownload?

    init(allowInsecureLocalhost: Bool, download: UpdateDownload? = nil) {
        self.allowInsecureLocalhost = allowInsecureLocalhost
        self.download = download
    }

    func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, let url = response.url else {
            throw AppUpdateError.invalidResponse
        }
        guard UpdateVerifier.isAllowedURL(url, allowInsecureLocalhost: allowInsecureLocalhost) else {
            throw AppUpdateError.insecureURL(url)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw AppUpdateError.httpError(response.statusCode)
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, UpdateVerifier.isAllowedURL(url, allowInsecureLocalhost: allowInsecureLocalhost) else {
            return nil
        }
        return request
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        do {
            try validate(response)
            let length = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init)
            download?.expect(bytes: length ?? response.expectedContentLength)
            return .allow
        } catch {
            download?.recordFailure(error)
            return .cancel
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let download else { return }
        do {
            try download.append(data)
        } catch {
            download.recordFailure(error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        download?.complete(error: error)
    }
}

/// Each archive gets a session with a serial delegate queue. The lock also covers cancellation
/// from the caller, which can arrive before the session task is created.
final class UpdateDownload: Sendable {
    private struct State {
        var written: Int64 = 0
        var expected: Int64 = -1
        var cancelled = false
        var failure: (any Error)?
        var task: URLSessionDataTask?
        var continuation: CheckedContinuation<Void, any Error>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let file: FileHandle
    private let progress: (@Sendable (Double) -> Void)?

    private init(file: FileHandle, progress: (@Sendable (Double) -> Void)?) {
        self.file = file
        self.progress = progress
    }

    static func fetch(
        _ request: URLRequest, to archive: URL, settings: URLSessionConfiguration, allowInsecureLocalhost: Bool,
        progress: (@Sendable (Double) -> Void)?
    ) async throws {
        checkDiskAccessThread()
        try Data().write(to: archive)
        let file = try FileHandle(forWritingTo: archive)
        defer { try? file.close() }
        let download = UpdateDownload(file: file, progress: progress)
        let delegate = UpdateTransferDelegate(allowInsecureLocalhost: allowInsecureLocalhost, download: download)
        let session = URLSession(configuration: settings, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        progress?(0)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                let cancelled = download.state.withLock { state in
                    state.task = task
                    state.continuation = continuation
                    return state.cancelled
                }
                if cancelled { task.cancel() }
                task.resume()
            }
        } onCancel: {
            let task = download.state.withLock { state in
                state.cancelled = true
                return state.task
            }
            task?.cancel()
        }
        try Task.checkCancellation()
        try file.close()
        progress?(1)
    }

    func expect(bytes: Int64) {
        state.withLock { $0.expected = bytes }
    }

    func append(_ data: Data) throws {
        checkDiskAccessThread()
        let (written, expected) = try state.withLock { state in
            if let failure = state.failure { throw failure }
            try file.write(contentsOf: data)
            state.written += Int64(data.count)
            return (state.written, state.expected)
        }
        if written > 0, written < expected {
            progress?(Double(written) / Double(expected))
        }
    }

    func recordFailure(_ error: any Error) {
        state.withLock { state in
            if state.failure == nil { state.failure = error }
        }
    }

    func complete(error: (any Error)?) {
        let (continuation, failure) = state.withLock { state in
            let continuation = state.continuation
            state.continuation = nil
            state.task = nil
            return (continuation, state.failure ?? error)
        }
        if let failure {
            continuation?.resume(throwing: failure)
        } else {
            continuation?.resume()
        }
    }
}
