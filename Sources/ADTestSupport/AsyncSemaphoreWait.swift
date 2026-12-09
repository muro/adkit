import Foundation

public func waitForTestSignal(_ semaphore: DispatchSemaphore, seconds: Double) async -> DispatchTimeoutResult {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: semaphore.wait(timeout: .now() + seconds))
        }
    }
}
