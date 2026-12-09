import DiskGuardAtomic
import Foundation

/// Number of disk entry points called on the main thread in this process.
public var mainThreadDiskCallCount: UInt64 { disk_guard_count() }

/// Resets the counter (for isolated tests).
public func resetMainThreadDiskCallCount() { disk_guard_reset() }

/// Every disk read, stat, or write in core modules must call this at entry.
public func checkDiskAccessThread() {
    guard Thread.isMainThread else { return }
    #if DEBUG
    preconditionFailure("Disk access must run off the main thread")
    #else
    disk_guard_increment()
    #endif
}
