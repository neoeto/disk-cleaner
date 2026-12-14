import CleanerKit
import XCTest

final class SafeDeletionTests: XCTestCase {
    func testSafeDeletionAndAuditLogPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensDeleteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let auditURL = tempDir.appendingPathComponent("audit.jsonl")
        let auditStore = AuditLogStore(fileURL: auditURL)
        let service = SafeDeletionService(safetyGuard: PathSafetyGuard(), auditStore: auditStore)

        // 1. Delete single file permanently (avoids polluting user's real Trash during automated tests)
        let singleFile = tempDir.appendingPathComponent("cache_blob.dat")
        try Data(repeating: 1, count: 2048).write(to: singleFile)

        // 2. Delete contents of a directory while keeping directory intact
        let containerDir = tempDir.appendingPathComponent("CacheContainer", isDirectory: true)
        try FileManager.default.createDirectory(at: containerDir, withIntermediateDirectories: true)
        let innerFile = containerDir.appendingPathComponent("inner.log")
        try Data(repeating: 2, count: 1024).write(to: innerFile)

        // 3. Also include a protected path that must fail safely
        let targets = [
            DeletionTarget(url: singleFile, displayName: "cache_blob.dat", estimatedBytes: 2048, deleteContentsOnly: false),
            DeletionTarget(url: containerDir, displayName: "CacheContainer", estimatedBytes: 1024, deleteContentsOnly: true),
            DeletionTarget(url: URL(fileURLWithPath: "/System"), displayName: "System", estimatedBytes: 9999, deleteContentsOnly: false)
        ]

        let summary = service.delete(targets: targets, mode: .permanent)
        XCTAssertEqual(summary.succeededCount, 2)
        XCTAssertEqual(summary.totalBytesFreed, 3072)
        XCTAssertEqual(summary.failedItems.count, 1)

        XCTAssertFalse(FileManager.default.fileExists(atPath: singleFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: containerDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: innerFile.path))

        let loaded = auditStore.loadAll()
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(loaded.filter { $0.succeeded }.count, 2)
    }
}
