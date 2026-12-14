import CleanerKit
import XCTest

final class AppInventoryScannerTests: XCTestCase {
    private func writePlist(bundleID: String, name: String, version: String, to infoPlistURL: URL) throws {
        let dict: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleDisplayName": name,
            "CFBundleShortVersionString": version
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: infoPlistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: infoPlistURL)
    }

    private func writeSizedFile(at url: URL, byteCount: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: byteCount).write(to: url)
    }

    func testInstalledAppsAndOrphanLeftoversDiscovery() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensAppInventoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let sysAppsDir = root.appendingPathComponent("SystemApplications", isDirectory: true)
        let fakeHome = root.appendingPathComponent("Home", isDirectory: true)
        let fakeLib = fakeHome.appendingPathComponent("Library", isDirectory: true)

        // 1. Installed third-party app: DemoApp
        let demoApp = appsDir.appendingPathComponent("DemoApp.app", isDirectory: true)
        try writePlist(
            bundleID: "com.example.demoapp",
            name: "DemoApp",
            version: "2.1.0",
            to: demoApp.appendingPathComponent("Contents/Info.plist")
        )
        try writeSizedFile(at: demoApp.appendingPathComponent("Contents/MacOS/DemoApp"), byteCount: 32 * 1024)

        // 2. Installed system app: Notes
        let notesApp = sysAppsDir.appendingPathComponent("Notes.app", isDirectory: true)
        try writePlist(
            bundleID: "com.apple.Notes",
            name: "Notes",
            version: "4.10",
            to: notesApp.appendingPathComponent("Contents/Info.plist")
        )

        // 3. Associated items for DemoApp
        try writeSizedFile(at: fakeLib.appendingPathComponent("Caches/com.example.demoapp/cache.bin"), byteCount: 16 * 1024)
        try writeSizedFile(at: fakeLib.appendingPathComponent("Application Support/DemoApp/db.sqlite"), byteCount: 24 * 1024)
        try writeSizedFile(at: fakeLib.appendingPathComponent("Preferences/com.example.demoapp.plist"), byteCount: 4096)
        try writeSizedFile(at: fakeLib.appendingPathComponent("Saved Application State/com.example.demoapp.savedState/data.data"), byteCount: 4096)

        // 4. Helper cache for installed DemoApp (must NOT be flagged as orphan!)
        try writeSizedFile(at: fakeLib.appendingPathComponent("Caches/com.example.demoapp.helper/helper.bin"), byteCount: 128 * 1024)

        // 5. Apple system cache (must NOT be flagged as orphan!)
        try writeSizedFile(at: fakeLib.appendingPathComponent("Caches/com.apple.Safari/Cache.db"), byteCount: 128 * 1024)

        // 6. Real orphan leftover from a removed app
        try writeSizedFile(at: fakeLib.appendingPathComponent("Application Support/com.ghost.removedapp/blob.dat"), byteCount: 400 * 1024)
        try writeSizedFile(at: fakeLib.appendingPathComponent("Caches/com.ghost.removedapp/thumb.dat"), byteCount: 250 * 1024)

        let scanner = AppInventoryScanner(
            applicationsDirectories: [appsDir],
            systemApplicationsDirectories: [sysAppsDir],
            homeDirectoryURL: fakeHome,
            orphanMinimumBytes: 100 * 1024
        )

        let result = await scanner.scan(runningBundleIDs: ["com.example.demoapp"])

        XCTAssertEqual(result.installedApps.count, 1)
        let app = try XCTUnwrap(result.installedApps.first)
        XCTAssertEqual(app.name, "DemoApp")
        XCTAssertEqual(app.bundleIdentifier, "com.example.demoapp")
        XCTAssertEqual(app.version, "2.1.0")
        XCTAssertTrue(app.isRunning)
        XCTAssertFalse(app.isProtectedSystemApp)
        XCTAssertEqual(app.associatedItems.count, 4)
        XCTAssertGreaterThan(app.associatedBytes, 0)
        XCTAssertEqual(app.totalBytes, app.appBundleBytes + app.associatedBytes)

        // Only com.ghost.removedapp should appear as an orphan
        XCTAssertEqual(result.orphanLeftovers.count, 1)
        let orphan = try XCTUnwrap(result.orphanLeftovers.first)
        XCTAssertEqual(orphan.bundleIdentifier, "com.ghost.removedapp")
        XCTAssertEqual(orphan.inferredAppName, "Removedapp")
        XCTAssertEqual(orphan.items.count, 2)
        XCTAssertGreaterThan(orphan.totalBytes, 0)
    }
}
