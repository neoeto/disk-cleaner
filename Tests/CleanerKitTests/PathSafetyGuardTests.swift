import CleanerKit
import Darwin
import XCTest

final class PathSafetyGuardTests: XCTestCase {
    func testProtectedSystemAndHomeRootsAreBlocked() {
        let guarder = PathSafetyGuard()
        let home = FileManager.default.homeDirectoryForCurrentUser

        let protectedURLs = [
            URL(fileURLWithPath: "/"),
            URL(fileURLWithPath: "/System"),
            URL(fileURLWithPath: "/usr"),
            URL(fileURLWithPath: "/bin"),
            home,
            home.appendingPathComponent("Library"),
            home.appendingPathComponent("Library/Keychains"),
            home.appendingPathComponent("Desktop")
        ]

        for url in protectedURLs {
            XCTAssertEqual(guarder.classify(url: url), .protected, "Expected \(url.path) to be protected")
            if case .success = guarder.canDelete(url: url) {
                XCTFail("Expected canDelete to reject protected path \(url.path)")
            }
        }
    }

    func testSymlinkEscapeToSystemIsRejected() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensSafetyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let escapingLink = tempDir.appendingPathComponent("sneaky_link")
        XCTAssertEqual(symlink("/System", escapingLink.path), 0)

        let guarder = PathSafetyGuard()
        switch guarder.canDelete(url: escapingLink) {
        case .failure(let err):
            XCTAssertEqual(err, .symlinkEscape(escapingLink.standardizedFileURL.path))
        case .success:
            XCTFail("Symlink pointing to /System must be rejected")
        }
    }

    func testRegularTempFileIsAllowed() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensSafetyAllowTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tempFile = tempDir.appendingPathComponent("deletable.tmp")
        try Data("hello".utf8).write(to: tempFile)

        let guarder = PathSafetyGuard()
        if case .failure(let err) = guarder.canDelete(url: tempFile) {
            XCTFail("Expected temp file to be deletable, got error: \(err)")
        }
    }
}
