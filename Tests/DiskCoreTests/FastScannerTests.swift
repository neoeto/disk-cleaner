import Darwin
import DiskCore
import XCTest

final class FastScannerTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensFastScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testScanHardLinksSymlinksAndRollup() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let subA = root.appendingPathComponent("SubA", isDirectory: true)
        let emptySub = root.appendingPathComponent("EmptySub", isDirectory: true)
        try FileManager.default.createDirectory(at: subA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: emptySub, withIntermediateDirectories: true)

        // Write a 64 KB file in SubA
        let dataA = Data(repeating: 0x41, count: 64 * 1024)
        let fileA = subA.appendingPathComponent("big_a.bin")
        try dataA.write(to: fileA)

        // Create a hard link to fileA in root — must NOT double count!
        let hardLink = root.appendingPathComponent("big_a_hardlink.bin")
        XCTAssertEqual(link(fileA.path, hardLink.path), 0)

        // Write a 16 KB file in root
        let dataB = Data(repeating: 0x42, count: 16 * 1024)
        let fileB = root.appendingPathComponent("small_b.bin")
        try dataB.write(to: fileB)

        // Create a directory symlink pointing back to root — must NOT cause an infinite loop!
        let loopSymlink = subA.appendingPathComponent("loop_to_root")
        XCTAssertEqual(symlink(root.path, loopSymlink.path), 0)

        let scanner = FastScanner()
        let snapshot = try await scanner.scan(rootURL: root)

        let rootNode = try XCTUnwrap(snapshot.rootNode)
        XCTAssertTrue(rootNode.isDirectory)
        // Exact logical total should be 64 KB + 16 KB = 80 KB (hardlink counted only once!)
        XCTAssertEqual(rootNode.logicalSize, Int64(80 * 1024))
        XCTAssertGreaterThan(rootNode.allocatedSize, 0)

        // Verify topLargeFiles returns descending order
        let top = snapshot.topLargeFiles(limit: 10, minBytes: 1024, metric: .logical)
        XCTAssertEqual(top.count, 2)
        XCTAssertEqual(top.first?.logicalSize, Int64(64 * 1024))
        XCTAssertEqual(top.last?.logicalSize, Int64(16 * 1024))

        // Verify url(for:) reconstructs nested path
        if let first = top.first {
            let reconstructed = snapshot.url(for: first.id)
            XCTAssertTrue(reconstructed.path.hasSuffix("big_a.bin") || reconstructed.path.hasSuffix("big_a_hardlink.bin"))
        }
    }

    func testScanRespectsCancellation() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let token = ScanCancellationToken()
        token.cancel()

        let scanner = FastScanner()
        do {
            _ = try await scanner.scan(rootURL: root, cancellation: token)
            XCTFail("Expected scan to throw when cancelled before starting")
        } catch FastScannerError.cancelled {
            // Expected
        }
    }

    func testSnapshotPruningRecalculatesSizesAndPreservesFocus() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let subA = root.appendingPathComponent("SubA", isDirectory: true)
        let subB = root.appendingPathComponent("SubB", isDirectory: true)
        try FileManager.default.createDirectory(at: subA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subB, withIntermediateDirectories: true)

        let fileA1 = subA.appendingPathComponent("a1.bin")
        let fileA2 = subA.appendingPathComponent("a2.bin")
        let fileB1 = subB.appendingPathComponent("b1.bin")
        try Data(repeating: 1, count: 40_000).write(to: fileA1)
        try Data(repeating: 2, count: 10_000).write(to: fileA2)
        try Data(repeating: 3, count: 25_000).write(to: fileB1)

        let original = try await FastScanner().scan(rootURL: root)
        XCTAssertEqual(original.rootNode?.logicalSize, 75_000)
        XCTAssertEqual(original.totalFiles, 3)

        let subAID = try XCTUnwrap(original.nodeID(forPath: subA.path))
        XCTAssertEqual(original.node(for: subAID)?.logicalSize, 50_000)

        // Prune fileA1 directly and empty subB's contents
        let pruned = original.pruning(
            deletedPaths: [fileA1.path],
            deletedContentDirectoryPaths: [subB.path]
        )

        XCTAssertEqual(pruned.rootNode?.logicalSize, 10_000)
        XCTAssertEqual(pruned.totalFiles, 1)
        XCTAssertNil(pruned.nodeID(forPath: fileA1.path))

        let newSubAID = try XCTUnwrap(pruned.nodeID(forPath: subA.path))
        XCTAssertEqual(pruned.node(for: newSubAID)?.logicalSize, 10_000)
        XCTAssertEqual(pruned.node(for: newSubAID)?.fileCount, 1)

        // subB itself survives as an empty directory
        let newSubBID = try XCTUnwrap(pruned.nodeID(forPath: subB.path))
        XCTAssertEqual(pruned.node(for: newSubBID)?.logicalSize, 0)
        XCTAssertEqual(pruned.node(for: newSubBID)?.childCount, 0)

        let large = pruned.topLargeFiles(limit: 10, minBytes: 1024, metric: .logical)
        XCTAssertEqual(large.map { $0.name }, ["a2.bin"])
    }
}
