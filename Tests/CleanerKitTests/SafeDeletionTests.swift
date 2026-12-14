@testable import CleanerKit
import Darwin
import DiskCore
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

        let summary = service.delete(targets: targets, mode: .permanent, sizeMetric: .logical)
        XCTAssertEqual(summary.succeededCount, 2)
        XCTAssertEqual(summary.deletedFileCount, 2)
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
            sizeMetric: .logical,
            isCancelled: { box.cancelNow },
            onProgress: { progress in
                box.events.append(progress)
                if progress.phase == .deleting && progress.completedItems >= 1 {
                    box.cancelNow = true
                }
            }
        )

        XCTAssertTrue(summary.cancelled)
        XCTAssertEqual(summary.succeededCount, 1)
        XCTAssertEqual(summary.deletedFileCount, 1)
        XCTAssertEqual(summary.totalBytesFreed, 512)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f3.path))

        XCTAssertTrue(box.events.contains(where: { $0.phase == .preparing }))
        let deletingEvents = box.events.filter { $0.phase == .deleting }
        XCTAssertGreaterThanOrEqual(deletingEvents.count, 2)
        XCTAssertEqual(deletingEvents.first?.currentItemName, "one.tmp")
        XCTAssertTrue(deletingEvents.allSatisfy { $0.isFileGranularity && $0.totalUnits == 3 })
        XCTAssertEqual(deletingEvents.last?.completedUnits, 1)
        XCTAssertEqual(deletingEvents.last?.bytesFreedSoFar, 512)
    }

    func testPermanentRecursiveDirectoryDeletionReportsFileLevelProgressAndSymlinkSafety() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensRecursiveDeleteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outsideFile = tempDir.appendingPathComponent("outside_keep.txt")
        try Data(repeating: 9, count: 1234).write(to: outsideFile)

        let rootDir = tempDir.appendingPathComponent("TargetFolder", isDirectory: true)
        let subDir = rootDir.appendingPathComponent("nested", isDirectory: true)
        let deepDir = subDir.appendingPathComponent("deep", isDirectory: true)
        try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)

        let fileA = rootDir.appendingPathComponent("alpha.bin")
        let fileB = subDir.appendingPathComponent("beta.log")
        let fileC = deepDir.appendingPathComponent("gamma.dat")
        let symlinkD = subDir.appendingPathComponent("escape_link")
        try Data(repeating: 1, count: 1000).write(to: fileA)
        try Data(repeating: 2, count: 2500).write(to: fileB)
        try Data(repeating: 3, count: 500).write(to: fileC)
        try FileManager.default.createSymbolicLink(at: symlinkD, withDestinationURL: outsideFile)

        let auditStore = AuditLogStore(fileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let service = SafeDeletionService(
            safetyGuard: PathSafetyGuard(),
            auditStore: auditStore,
            progressReportInterval: 0
        )

        final class Box: @unchecked Sendable {
            var events: [DeletionProgress] = []
        }
        let box = Box()

        let summary = service.delete(
            targets: [DeletionTarget(url: rootDir, displayName: "TargetFolder", estimatedBytes: 4000)],
            mode: .permanent,
            sizeMetric: .logical,
            onProgress: { progress in
                box.events.append(progress)
            }
        )

        XCTAssertFalse(summary.cancelled)
        XCTAssertEqual(summary.succeededCount, 1)
        XCTAssertEqual(summary.deletedFileCount, 4)
        XCTAssertEqual(summary.totalBytesFreed, 4000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))

        XCTAssertTrue(box.events.contains(where: { $0.phase == .preparing }))
        let deletingEvents = box.events.filter { $0.phase == .deleting }
        XCTAssertFalse(deletingEvents.isEmpty)
        XCTAssertTrue(deletingEvents.allSatisfy { $0.isFileGranularity && $0.totalUnits == 4 })

        var prevUnits = 0
        var prevBytes: Int64 = 0
        for ev in deletingEvents {
            XCTAssertGreaterThanOrEqual(ev.completedUnits, prevUnits)
            XCTAssertGreaterThanOrEqual(ev.bytesFreedSoFar, prevBytes)
            prevUnits = ev.completedUnits
            prevBytes = ev.bytesFreedSoFar
        }
        XCTAssertEqual(deletingEvents.last?.completedUnits, 4)
        XCTAssertEqual(deletingEvents.last?.bytesFreedSoFar, 4000)

        let names = Set(deletingEvents.map { $0.currentItemName })
        XCTAssertTrue(names.contains("alpha.bin"))
        XCTAssertTrue(names.contains("beta.log"))
        XCTAssertTrue(names.contains("gamma.dat"))
        XCTAssertTrue(names.contains("escape_link"))

        let logs = auditStore.loadAll()
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.bytesFreed, 4000)
        XCTAssertEqual(logs.first?.succeeded, true)
    }

    func testPermanentDeletionMidDirectoryCancellation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensMidCancelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dir = tempDir.appendingPathComponent("ManyFiles", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<30 {
            let f = dir.appendingPathComponent("file_\(i).dat")
            try Data(repeating: UInt8(i % 255), count: 256).write(to: f)
        }

        let auditStore = AuditLogStore(fileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let service = SafeDeletionService(
            safetyGuard: PathSafetyGuard(),
            auditStore: auditStore,
            progressReportInterval: 0
        )

        final class Box: @unchecked Sendable {
            var cancelNow = false
        }
        let box = Box()

        let summary = service.delete(
            targets: [DeletionTarget(url: dir, displayName: "ManyFiles", estimatedBytes: 30 * 256)],
            mode: .permanent,
            sizeMetric: .logical,
            isCancelled: { box.cancelNow },
            onProgress: { progress in
                if progress.phase == .deleting && progress.completedUnits >= 5 {
                    box.cancelNow = true
                }
            }
        )

        XCTAssertTrue(summary.cancelled)
        XCTAssertGreaterThanOrEqual(summary.deletedFileCount, 5)
        XCTAssertLessThan(summary.deletedFileCount, 30)
        XCTAssertGreaterThan(summary.totalBytesFreed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))

        let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(remaining.count, 30 - summary.deletedFileCount)
        XCTAssertEqual(summary.succeededPaths.count, summary.deletedFileCount)
        XCTAssertFalse(summary.succeededPaths.contains(dir.standardizedFileURL.path))
    }

    func testPermanentAllocatedSizeMetricCountsDiskBlocks() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensAllocatedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let f1 = tempDir.appendingPathComponent("primary.bin")
        let f2 = tempDir.appendingPathComponent("hardlink.bin")
        try Data(repeating: 7, count: 5000).write(to: f1)
        XCTAssertEqual(link(f1.path, f2.path), 0)

        var st = stat()
        XCTAssertEqual(lstat(f1.path, &st), 0)
        let expectedAllocated = Int64(st.st_blocks) * 512
        XCTAssertGreaterThan(expectedAllocated, 0)

        let auditStore = AuditLogStore(fileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let service = SafeDeletionService(safetyGuard: PathSafetyGuard(), auditStore: auditStore)

        let summary = service.delete(
            targets: [
                DeletionTarget(url: f1, displayName: "primary.bin", estimatedBytes: expectedAllocated),
                DeletionTarget(url: f2, displayName: "hardlink.bin", estimatedBytes: expectedAllocated)
            ],
            mode: .permanent,
            sizeMetric: .allocated
        )

        XCTAssertEqual(summary.succeededCount, 2)
        XCTAssertEqual(summary.deletedFileCount, 2)
        XCTAssertEqual(summary.totalBytesFreed, expectedAllocated)
    }

    func testTrashModeDeleteContentsOnlyReportsChildProgressAndRealTimeBytes() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensTrashModeTests-\(UUID().uuidString)", isDirectory: true)
        let mockTrashDir = tempDir.appendingPathComponent("MockTrash", isDirectory: true)
        let cacheRoot = tempDir.appendingPathComponent("AppCache", isDirectory: true)
        let subFolder = cacheRoot.appendingPathComponent("SubCacheDir", isDirectory: true)
        try FileManager.default.createDirectory(at: mockTrashDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let topFile = cacheRoot.appendingPathComponent("index.db")
        let nestedFile = subFolder.appendingPathComponent("chunk.bin")
        try Data(repeating: 4, count: 1500).write(to: topFile)
        try Data(repeating: 5, count: 2500).write(to: nestedFile)

        let auditStore = AuditLogStore(fileURL: tempDir.appendingPathComponent("audit.jsonl"))
        let service = SafeDeletionService(
            safetyGuard: PathSafetyGuard(),
            auditStore: auditStore,
            progressReportInterval: 0,
            trashItemHandler: { url in
                let dest = mockTrashDir.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: dest)
            }
        )

        final class Box: @unchecked Sendable {
            var events: [DeletionProgress] = []
        }
        let box = Box()

        let summary = service.delete(
            targets: [
                DeletionTarget(
                    url: cacheRoot,
                    displayName: "AppCache",
                    estimatedBytes: 4000,
                    deleteContentsOnly: true
                )
            ],
            mode: .trash,
            sizeMetric: .logical,
            onProgress: { progress in
                box.events.append(progress)
            }
        )

        XCTAssertFalse(summary.cancelled)
        XCTAssertEqual(summary.succeededCount, 1)
        XCTAssertEqual(summary.totalBytesFreed, 4000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheRoot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mockTrashDir.appendingPathComponent("index.db").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mockTrashDir.appendingPathComponent("SubCacheDir/chunk.bin").path))

        let deletingEvents = box.events.filter { $0.phase == .deleting }
        XCTAssertTrue(deletingEvents.allSatisfy { !$0.isFileGranularity && $0.mode == .trash && $0.totalUnits == 2 })
        XCTAssertTrue(deletingEvents.contains { $0.completedUnits == 1 && $0.bytesFreedSoFar > 0 && $0.bytesFreedSoFar < 4000 })
        XCTAssertEqual(deletingEvents.last?.completedUnits, 2)
        XCTAssertEqual(deletingEvents.last?.bytesFreedSoFar, 4000)
    }
}
