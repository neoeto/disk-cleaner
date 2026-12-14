import CleanerKit
import XCTest

final class JunkRuleScannerTests: XCTestCase {
    private func writePayload(_ url: URL, bytes: Int = 8192) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x33, count: bytes).write(to: url)
    }

    func testScanAllCategoriesAndInstallerAgeFilter() async throws {
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensJunkScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        // 1. Browser cache (safe)
        try writePayload(fakeHome.appendingPathComponent("Library/Caches/Google/Chrome/data_0"))

        // 2. Logs (safe)
        try writePayload(fakeHome.appendingPathComponent("Library/Logs/app.log"))

        // 3. Mail downloads (review)
        try writePayload(fakeHome.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/attachment.pdf"))

        // 4. Trash (review)
        try writePayload(fakeHome.appendingPathComponent(".Trash/deleted.zip"))

        // 5. Downloads: one 45-day-old DMG (should match) and one 2-day-old DMG (must NOT match)
        let oldDMG = fakeHome.appendingPathComponent("Downloads/OldInstaller.dmg")
        try writePayload(oldDMG)
        let fortyFiveDaysAgo = Date().addingTimeInterval(-45 * 24 * 3600)
        try FileManager.default.setAttributes([.modificationDate: fortyFiveDaysAgo], ofItemAtPath: oldDMG.path)

        let recentDMG = fakeHome.appendingPathComponent("Downloads/RecentInstaller.dmg")
        try writePayload(recentDMG)

        // 6. Advanced developer cache
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/Xcode/DerivedData/MyApp/index.dat"))

        let scanner = JunkRuleScanner(
            homeDirectoryURL: fakeHome,
            minCacheBytes: 100,
            minLogBytes: 100
        )
        let results = await scanner.scanAll()

        let ids = Set(results.map { $0.id })
        XCTAssertTrue(ids.contains("cache_chrome"))
        XCTAssertTrue(ids.contains("logs_user"))
        XCTAssertTrue(ids.contains("msg_mail_downloads"))
        XCTAssertTrue(ids.contains("trash_user"))
        XCTAssertTrue(ids.contains("old_installer_OldInstaller.dmg"))
        XCTAssertFalse(ids.contains("old_installer_RecentInstaller.dmg"))
        XCTAssertTrue(ids.contains("dev_xcode_dd"))

        let mailItem = try XCTUnwrap(results.first { $0.id == "msg_mail_downloads" })
        XCTAssertEqual(mailItem.category, .mailAndMessaging)
        XCTAssertEqual(mailItem.riskLevel, .review)

        let chromeItem = try XCTUnwrap(results.first { $0.id == "cache_chrome" })
        XCTAssertEqual(chromeItem.category, .appAndBrowserCaches)
        XCTAssertEqual(chromeItem.riskLevel, .safe)
    }
}
