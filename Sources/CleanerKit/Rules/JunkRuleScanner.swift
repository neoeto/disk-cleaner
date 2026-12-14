import DiskCore
import Foundation

public final class JunkRuleScanner: @unchecked Sendable {
    private let homeURL: URL
    private let minCacheBytes: Int64
    private let minLogBytes: Int64
    private let scanner = FastScanner()

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        minCacheBytes: Int64 = 1_000_000,
        minLogBytes: Int64 = 500_000
    ) {
        self.homeURL = homeDirectoryURL
        self.minCacheBytes = max(0, minCacheBytes)
        self.minLogBytes = max(0, minLogBytes)
    }

    public func scanAll() async -> [CleanCandidate] {
        var candidates: [CleanCandidate] = []

        // 1. Browser & App Caches
        let cacheSpecs: [(id: String, title: String, relPath: String)] = [
            ("cache_chrome", "Google Chrome 缓存", "Library/Caches/Google/Chrome"),
            ("cache_safari", "Safari 网页与图标缓存", "Library/Caches/com.apple.Safari"),
            ("cache_edge", "Microsoft Edge 缓存", "Library/Caches/com.microsoft.edgemac"),
            ("cache_arc", "Arc 浏览器缓存", "Library/Caches/company.thebrowser.Browser"),
            ("cache_firefox", "Firefox 浏览器缓存", "Library/Caches/Firefox"),
            ("cache_brave", "Brave 浏览器缓存", "Library/Caches/BraveSoftware/Brave-Browser"),
            ("cache_opera", "Opera 浏览器缓存", "Library/Caches/com.operasoftware.Opera"),
            ("cache_spotify", "Spotify 媒体缓存", "Library/Caches/com.spotify.client")
        ]

        for spec in cacheSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let stats = await measureDirectory(at: url), stats.bytes >= minCacheBytes {
                candidates.append(CleanCandidate(
                    id: spec.id,
                    category: .appAndBrowserCaches,
                    title: spec.title,
                    subtitle: "~/\(spec.relPath)",
                    url: url,
                    sizeBytes: stats.bytes,
                    itemCount: stats.items,
                    riskLevel: .safe,
                    deleteContentsOnly: true
                ))
            }
        }

        // Other large third-party caches in ~/Library/Caches
        let cachesRoot = homeURL.appendingPathComponent("Library/Caches")
        let excludedCacheFolders: Set<String> = [
            "Google", "com.apple.Safari", "com.microsoft.edgemac",
            "company.thebrowser.Browser", "Firefox", "BraveSoftware",
            "com.operasoftware.Opera", "com.spotify.client", "com.electron.lark",
            "Homebrew", "Yarn", "pip", "CocoaPods",
            "com.apple.aned", "com.apple.iconservices.store", "CloudKit"
        ]
        let dynamicMinBytes = max(minCacheBytes, 10_000_000)
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: cachesRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                let name = entry.lastPathComponent
                if excludedCacheFolders.contains(name) || name.hasPrefix("com.apple.") {
                    continue
                }
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if let stats = await measureDirectory(at: entry), stats.bytes >= dynamicMinBytes {
                    candidates.append(CleanCandidate(
                        id: "cache_other_\(name)",
                        category: .appAndBrowserCaches,
                        title: "\(name) 应用缓存",
                        subtitle: "~/Library/Caches/\(name)",
                        url: entry,
                        sizeBytes: stats.bytes,
                        itemCount: stats.items,
                        riskLevel: .safe,
                        deleteContentsOnly: true
                    ))
                }
            }
        }

        // 2. Logs & Crash Reports
        let logSpecs: [(id: String, title: String, relPath: String)] = [
            ("logs_user", "用户应用运行日志", "Library/Logs"),
            ("logs_diag", "崩溃与诊断报告", "Library/Logs/DiagnosticReports")
        ]
        for spec in logSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let stats = await measureDirectory(at: url), stats.bytes >= minLogBytes {
                candidates.append(CleanCandidate(
                    id: spec.id,
                    category: .logsAndReports,
                    title: spec.title,
                    subtitle: "~/\(spec.relPath)",
                    url: url,
                    sizeBytes: stats.bytes,
                    itemCount: stats.items,
                    riskLevel: .safe,
                    deleteContentsOnly: true
                ))
            }
        }

        // 3. Mail & Messaging pure cache paths (never chat databases)
        let messagingSpecs: [(id: String, title: String, relPath: String)] = [
            ("msg_mail_downloads", "Apple 邮件附件下载缓存", "Library/Containers/com.apple.mail/Data/Library/Mail Downloads"),
            ("msg_wechat_cache", "微信运行缓存（不含聊天记录）", "Library/Containers/com.tencent.xinWeChat/Data/Library/Caches"),
            ("msg_qq_cache", "QQ 运行缓存（不含聊天记录）", "Library/Containers/com.tencent.qq/Data/Library/Caches"),
            ("msg_lark_cache", "飞书客户端缓存", "Library/Caches/com.electron.lark")
        ]
        for spec in messagingSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let stats = await measureDirectory(at: url), stats.bytes >= minCacheBytes {
                candidates.append(CleanCandidate(
                    id: spec.id,
                    category: .mailAndMessaging,
                    title: spec.title,
                    subtitle: "~/\(spec.relPath)",
                    url: url,
                    sizeBytes: stats.bytes,
                    itemCount: stats.items,
                    riskLevel: .review,
                    deleteContentsOnly: true
                ))
            }
        }

        // 4. Trash & Old Installers (> 30 days in ~/Downloads)
        let trashURL = homeURL.appendingPathComponent(".Trash")
        if let stats = await measureDirectory(at: trashURL), stats.bytes > 0 {
            candidates.append(CleanCandidate(
                id: "trash_user",
                category: .trashAndOldInstallers,
                title: "废纸篓待清空项目",
                subtitle: "~/.Trash",
                url: trashURL,
                sizeBytes: stats.bytes,
                itemCount: stats.items,
                riskLevel: .review,
                deleteContentsOnly: true
            ))
        }

        let downloadsURL = homeURL.appendingPathComponent("Downloads")
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        let installerExts: Set<String> = ["dmg", "pkg", "iso"]
        if let downloads = try? FileManager.default.contentsOfDirectory(
            at: downloadsURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .totalFileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for item in downloads {
                let ext = item.pathExtension.lowercased()
                guard installerExts.contains(ext) else { continue }
                guard let vals = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .totalFileSizeKey, .contentModificationDateKey]),
                      vals.isRegularFile == true else { continue }
                let modDate = vals.contentModificationDate ?? Date()
                if modDate <= cutoff {
                    let size = Int64(vals.fileAllocatedSize ?? vals.totalFileSize ?? 0)
                    if size > 0 {
                        candidates.append(CleanCandidate(
                            id: "old_installer_\(item.lastPathComponent)",
                            category: .trashAndOldInstallers,
                            title: item.lastPathComponent,
                            subtitle: "~/Downloads（超过 30 天未动）",
                            url: item,
                            sizeBytes: size,
                            itemCount: 1,
                            riskLevel: .review,
                            deleteContentsOnly: false
                        ))
                    }
                }
            }
        }

        // 5. Advanced Developer Caches (collapsed by default in UI)
        let devSpecs: [(id: String, title: String, relPath: String, risk: RiskLevel)] = [
            ("dev_xcode_dd", "Xcode DerivedData 构建缓存", "Library/Developer/Xcode/DerivedData", .safe),
            ("dev_xcode_ds", "Xcode iOS DeviceSupport 符号", "Library/Developer/Xcode/iOS DeviceSupport", .review),
            ("dev_coresim", "CoreSimulator 模拟器缓存", "Library/Developer/CoreSimulator/Caches", .safe),
            ("dev_homebrew", "Homebrew 下载包缓存", "Library/Caches/Homebrew", .safe),
            ("dev_npm", "npm 下载缓存", ".npm/_cacache", .safe),
            ("dev_yarn", "Yarn 包缓存", "Library/Caches/Yarn", .safe),
            ("dev_pip", "Python pip 缓存", "Library/Caches/pip", .safe),
            ("dev_cocoapods", "CocoaPods 缓存", "Library/Caches/CocoaPods", .safe),
            ("dev_cargo", "Rust Cargo 注册表缓存", ".cargo/registry/cache", .safe),
            ("dev_gradle", "Gradle 构建缓存", ".gradle/caches", .safe)
        ]
        for spec in devSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let stats = await measureDirectory(at: url), stats.bytes >= minCacheBytes {
                candidates.append(CleanCandidate(
                    id: spec.id,
                    category: .advancedDeveloper,
                    title: spec.title,
                    subtitle: "~/\(spec.relPath)",
                    url: url,
                    sizeBytes: stats.bytes,
                    itemCount: stats.items,
                    riskLevel: spec.risk,
                    deleteContentsOnly: true
                ))
            }
        }

        return candidates.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func measureDirectory(at url: URL) async -> (bytes: Int64, items: Int)? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        guard let snapshot = try? await scanner.scan(rootURL: url),
              let root = snapshot.rootNode else {
            return nil
        }
        return (root.allocatedSize, max(1, Int(root.fileCount)))
    }
}
