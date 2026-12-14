import Darwin
import DiskCore
import XCTest

final class DuplicateFinderTests: XCTestCase {
    func testThreeStageDuplicateDetectionHardLinkAndPartialMismatch() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensDuplicateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Create 3 truly identical 20 KB files with staggered modification dates
        var identicalPayload = Data(count: 20 * 1024)
        for i in 0..<identicalPayload.count {
            identicalPayload[i] = UInt8((i * 13 + 7) & 0xFF)
        }

        let dup1 = root.appendingPathComponent("copy_oldest.bin")
        let dup2 = root.appendingPathComponent("Sub/copy_middle.bin")
        let dup3 = root.appendingPathComponent("Sub/Nested/copy_newest.bin")
        try FileManager.default.createDirectory(at: dup3.deletingLastPathComponent(), withIntermediateDirectories: true)

        try identicalPayload.write(to: dup1)
        try identicalPayload.write(to: dup2)
        try identicalPayload.write(to: dup3)

        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: dup1.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-1800)], ofItemAtPath: dup2.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: dup3.path)

        // 2. Create a hard link to dup1 — must NOT be flagged as a 4th duplicate!
        let hardLink = root.appendingPathComponent("dup1_hardlink.bin")
        XCTAssertEqual(link(dup1.path, hardLink.path), 0)

        // 3. Create 2 files (24 KB) with identical head 4 KB and tail 4 KB, differing only in middle byte!
        var base24K = Data(repeating: 0xAA, count: 24 * 1024)
        let midA = root.appendingPathComponent("same_edges_a.bin")
        let midB = root.appendingPathComponent("same_edges_b.bin")
        try base24K.write(to: midA)
        base24K[12 * 1024] = 0xBB
        try base24K.write(to: midB)

        // 4. Create 1 unique-size file
        let uniqueFile = root.appendingPathComponent("unique.bin")
        try Data(repeating: 0x11, count: 15_000).write(to: uniqueFile)

        let finder = DuplicateFinder()
        let groups = try await finder.findDuplicates(in: root, minFileBytes: 1024)

        XCTAssertEqual(groups.count, 1, "Expected exactly 1 true duplicate group")
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.files.count, 3, "Hard link must not inflate duplicate count")
        XCTAssertEqual(group.fileSizeBytes, Int64(20 * 1024))
        XCTAssertEqual(group.reclaimableBytes, Int64(40 * 1024))

        // Oldest file must be recommended to keep
        XCTAssertEqual(group.files.first?.url.path, dup1.standardizedFileURL.path)
        XCTAssertTrue(group.files.first?.isRecommendedToKeep == true)
        XCTAssertEqual(group.files.filter { $0.isRecommendedToKeep }.count, 1)
    }

    func testDuplicateFinderCancellation() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensDuplicateCancelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let token = ScanCancellationToken()
        token.cancel()

        let finder = DuplicateFinder()
        do {
            _ = try await finder.findDuplicates(in: root, minFileBytes: 1024, cancellation: token)
            XCTFail("Expected cancelled scan to throw")
        } catch FastScannerError.cancelled {
            // Expected
        }
    }
}
