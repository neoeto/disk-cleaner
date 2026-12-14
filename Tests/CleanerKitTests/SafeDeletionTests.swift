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
        XCTAssertTrue(summary.succeededPaths.contains(singleFile.standardizedFileURL.path))
        XCTAssertTrue(
            summary.succeededPaths.contains(innerFile.standardizedFileURL.path)
            || summary.succeededPaths.contains(innerFile.resolvingSymlinksInPath().path)
        )
        XCTAssertTrue(summary.succeededContentDirectoryPaths.contains(containerDir.standardizedFileURL.path))
        XCTAssertFalse(summary.succeededPaths.contains("/System"))

        XCTAssertFalse(FileManager.default.fileExists(atPath: singleFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: containerDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: innerFile.path))

        let loaded = auditStore.loadAll()
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(loaded.filter { $0.succeeded }.count, 2)
    }

    func testDeletionProgressCallbacksAndCancellation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensDeleteProgressTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let auditStore = AuditLogStore(fileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let service = SafeDeletionService(safetyGuard: PathSafetyGuard(), auditStore: auditStore)

        let f1 = tempDir.appendingPathComponent("one.tmp")
        let f2 = tempDir.appendingPathComponent("two.tmp")
        let f3 = tempDir.appendingPathComponent("three.tmp")
        try Data(repeating: 1, count: 512).write(to: f1)
        try Data(repeating: 2, count: 512).write(to: f2)
        try Data(repeating: 3, count: 512).write(to: f3)

        let targets = [
            DeletionTarget(url: f1, displayName: "one.tmp", estimatedBytes: 512),
            DeletionTarget(url: f2, displayName: "two.tmp", estimatedBytes: 512),
            DeletionTarget(url: f3, displayName: "three.tmp", estimatedBytes: 512)
        ]

        final class Box: @unchecked Sendable {
            var events: [DeletionProgress] = []
            var cancelNow = false
        }
        let box = Box()

        let summary = service.delete(
            targets: targets,
            mode: .permanent,
            isCancelled: { box.cancelNow },
            onProgress: { progress in
                box.events.append(progress)
                if progress.completedItems >= 1 {
                    box.cancelNow = true
                }
            }
        )

        XCTAssertTrue(summary.cancelled)
        XCTAssertEqual(summary.succeededCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f3.path))
        XCTAssertGreaterThanOrEqual(box.events.count, 2)
        XCTAssertEqual(box.events.first?.currentItemName, "one.tmp")
    }
}
