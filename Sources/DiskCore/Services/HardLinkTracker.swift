import Darwin
import Foundation

public final class HardLinkTracker: @unchecked Sendable {
    private struct HardLinkKey: Hashable {
        let dev: Int32
        let inode: UInt64
    }

    private let lock = NSLock()
    private var seen = Set<HardLinkKey>()

    public init() {}

    /// Returns true if this file's size should be counted toward total disk usage.
    /// Hard-linked regular files (`linkCount > 1`) are counted only on their first encounter.
    public func shouldCount(dev: dev_t, inode: UInt64, linkCount: UInt32) -> Bool {
        guard linkCount > 1 else { return true }
        let key = HardLinkKey(dev: Int32(dev), inode: inode)
        lock.lock()
        defer { lock.unlock() }
        return seen.insert(key).inserted
    }
}
