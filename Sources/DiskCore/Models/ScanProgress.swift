import Foundation

public struct ScanProgress: Sendable {
    public let scannedBytes: Int64
    public let scannedFiles: Int
    public let scannedDirectories: Int
    public let currentPath: String

    public init(
        scannedBytes: Int64,
        scannedFiles: Int,
        scannedDirectories: Int,
        currentPath: String
    ) {
        self.scannedBytes = scannedBytes
        self.scannedFiles = scannedFiles
        self.scannedDirectories = scannedDirectories
        self.currentPath = currentPath
    }
}

public final class ScanCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
