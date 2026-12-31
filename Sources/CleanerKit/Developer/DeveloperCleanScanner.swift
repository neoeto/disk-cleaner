import Darwin
import DiskCore
import Foundation

public final class DeveloperCleanScanner: @unchecked Sendable {
    private let homeURL: URL
    private let minItemBytes: Int64
    private let maxProjectDepth: Int
    private let scanner = FastScanner()

    private static let skippedTraversalDirectoryNames: Set<String> = [
        ".git", ".hg", ".svn",
        ".Trash", "Library", "Applications",
        "Movies", "Music", "Pictures", "Public",
        "node_modules", ".pnpm-store", "Pods",
        ".venv", "venv", "__pycache__",
        ".build", ".dart_tool", ".gradle", ".cargo",
        ".next", ".nuxt", ".turbo", ".vite", ".parcel-cache",
        ".pytest_cache", ".mypy_cache", ".ruff_cache",
        "DerivedData"
    ]

    private static let projectActivityProbeNames: [String] = [
        ".git/HEAD",
        ".git/index",
        "package.json",
        "Cargo.toml",
        "Package.swift",
        "pom.xml",
        "build.gradle",
        "build.gradle.kts",
        "pyproject.toml",
        "requirements.txt",
        "Podfile",
        "pubspec.yaml",
        "go.mod",
        "build.zig"
    ]

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        minItemBytes: Int64 = 1_000_000,
        maxProjectDepth: Int = 6
    ) {
        self.homeURL = homeDirectoryURL.standardizedFileURL
        self.minItemBytes = max(0, minItemBytes)
        self.maxProjectDepth = max(1, maxProjectDepth)
    }

    /// Auto-discovers common developer workspace directories under the user's home folder.
    public static func defaultWorkspaceRoots(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        let home = homeDirectoryURL.standardizedFileURL
        let candidateRelPaths = [
            "Workspace",
            "workspace",
            "Projects",
            "projects",
            "Developer",
            "Code",
            "code",
            "dev",
            "src",
            "Documents/Projects",
            "Documents/Workspace"
        ]

        var seenCanonical = Set<String>()
        var found: [URL] = []
        let fm = FileManager.default

        for rel in candidateRelPaths {
            let candidate = home.appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let canonical = PathSafetyGuard.resolveCanonicalPath(candidate.path) ?? candidate.standardizedFileURL.path
            if seenCanonical.insert(canonical).inserted {
                found.append(candidate.standardizedFileURL)
            }
        }
        return deduplicateWorkspaceRoots(found)
    }

    /// Removes duplicates and child folders that are already contained within another selected root.
    public static func deduplicateWorkspaceRoots(_ roots: [URL]) -> [URL] {
        let normalized: [(url: URL, canonical: String)] = roots.compactMap { url in
            let std = url.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue else {
                return nil
            }
            let canonical = PathSafetyGuard.resolveCanonicalPath(std.path) ?? std.path
            return (std, canonical)
        }
        .sorted { $0.canonical.count < $1.canonical.count }

        var kept: [(url: URL, canonical: String)] = []
        for entry in normalized {
            let isContained = kept.contains { parent in
                if entry.canonical == parent.canonical { return true }
                let prefix = parent.canonical == "/" ? "/" : parent.canonical + "/"
                return entry.canonical.hasPrefix(prefix)
            }
            if !isContained {
                kept.append(entry)
            }
        }
        return kept.map { $0.url }
    }

    public func scanAll(
        workspaceRoots: [URL]? = nil,
        cancellation: ScanCancellationToken = ScanCancellationToken(),
        onProgress: (@Sendable (DeveloperScanProgress) -> Void)? = nil
    ) async throws -> DeveloperScanResult {
        let resolvedRoots = Self.deduplicateWorkspaceRoots(
            workspaceRoots ?? Self.defaultWorkspaceRoots(homeDirectoryURL: homeURL)
        )

        var groups: [DeveloperCleanGroup] = []
        var discoveredCount = 0
        var discoveredBytes: Int64 = 0
        var lastProgressTime: CFAbsoluteTime = 0

        func emitProgress(phase: String, path: String, force: Bool = false) {
            guard let onProgress else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if force || (now - lastProgressTime >= 0.08) {
                lastProgressTime = now
                onProgress(DeveloperScanProgress(
                    phase: phase,
                    currentPath: path,
                    discoveredCount: discoveredCount,
                    discoveredBytes: discoveredBytes
                ))
            }
        }

        func checkCancel() throws {
            if cancellation.isCancelled || Task.isCancelled {
                throw FastScannerError.cancelled
            }
        }

        // Phase 1: Apple / Xcode Ecosystem
        try checkCancel()
        emitProgress(phase: "正在扫描 Apple / Xcode 生态...", path: "~/Library/Developer", force: true)
        let appleGroups = try await scanAppleXcodeEcosystem(
            cancellation: cancellation,
            onStep: { path, addedCount, addedBytes in
                discoveredCount += addedCount
                discoveredBytes += addedBytes
                emitProgress(phase: "正在扫描 Apple / Xcode 生态...", path: path)
            }
        )
        groups.append(contentsOf: appleGroups)

        // Phase 2: Package Managers & IDE Caches
        try checkCancel()
        emitProgress(phase: "正在扫描包管理器与 IDE 缓存...", path: "~/Library/Caches", force: true)
        let pkgGroups = try await scanPackageAndIDECaches(
            cancellation: cancellation,
            onStep: { path, addedCount, addedBytes in
                discoveredCount += addedCount
                discoveredBytes += addedBytes
                emitProgress(phase: "正在扫描包管理器与 IDE 缓存...", path: path)
            }
        )
        groups.append(contentsOf: pkgGroups)

        // Phase 3: Local Codebase Project Artifacts
        try checkCancel()
        emitProgress(phase: "正在扫描本地代码仓库构建产物...", path: resolvedRoots.first.map { abbreviatedPath($0) } ?? "未配置工作区", force: true)
        let projectArtifacts = try await scanProjectArtifacts(
            in: resolvedRoots,
            cancellation: cancellation,
            onStep: { path, addedCount, addedBytes in
                discoveredCount += addedCount
                discoveredBytes += addedBytes
                emitProgress(phase: "正在扫描本地代码仓库构建产物...", path: path)
            }
        )

        // Phase 4: Containers & Local AI Models
        try checkCancel()
        emitProgress(phase: "正在检测容器与本地 AI 模型...", path: "~/.ollama / Docker", force: true)
        let containerAIGroups = try await scanContainersAndAIModels(
            cancellation: cancellation,
            onStep: { path, addedCount, addedBytes in
                discoveredCount += addedCount
                discoveredBytes += addedBytes
                emitProgress(phase: "正在检测容器与本地 AI 模型...", path: path)
            }
        )
        groups.append(contentsOf: containerAIGroups)

        try checkCancel()
        emitProgress(phase: "扫描完成", path: "", force: true)

        let sortedGroups = groups.sorted { $0.totalBytes > $1.totalBytes }
        let sortedArtifacts = projectArtifacts.sorted { $0.sizeBytes > $1.sizeBytes }

        return DeveloperScanResult(
            groups: sortedGroups,
            projectArtifacts: sortedArtifacts,
            scannedWorkspaceRoots: resolvedRoots
        )
    }

    // MARK: - Phase 1: Apple / Xcode Ecosystem

    private func scanAppleXcodeEcosystem(
        cancellation: ScanCancellationToken,
        onStep: (String, Int, Int64) -> Void
    ) async throws -> [DeveloperCleanGroup] {
        var result: [DeveloperCleanGroup] = []

        // 1.1 Xcode DerivedData (fine-grained per project folder)
        let derivedDataURL = homeURL.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        let ddItems = try await scanSubdirectories(
            under: derivedDataURL,
            category: .appleXcode,
            groupID: "xcode_derived_data",
            idPrefix: "xcode_dd",
            riskLevel: .safe,
            toolchainTag: "Xcode",
            rebuildHint: "下次编译自动重建",
            cancellation: cancellation,
            onStep: onStep
        )
        if !ddItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "xcode_derived_data",
                category: .appleXcode,
                title: "Xcode DerivedData 构建缓存",
                description: "按项目拆分的 Xcode 编译中间产物与索引，可跳过当前在研项目、仅清理旧项目缓存。",
                toolchainTag: "Xcode",
                items: ddItems
            ))
        }

        // 1.2 Xcode Archives (nested YYYY-MM-DD/*.xcarchive)
        let archivesURL = homeURL.appendingPathComponent("Library/Developer/Xcode/Archives")
        let archiveItems = try await scanXcodeArchives(
            under: archivesURL,
            cancellation: cancellation,
            onStep: onStep
        )
        if !archiveItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "xcode_archives",
                category: .appleXcode,
                title: "Xcode 历史打包归档 (Archives)",
                description: "保存历史 .xcarchive 与 dSYM 符号表；若旧版本已不再维护或 dSYM 已归档可安全清理。",
                toolchainTag: "Xcode",
                items: archiveItems
            ))
        }

        // 1.3 DeviceSupport (iOS / watchOS / tvOS)
        var deviceSupportItems: [DeveloperCleanItem] = []
        let deviceSupportSpecs: [(platform: String, relPath: String)] = [
            ("iOS", "Library/Developer/Xcode/iOS DeviceSupport"),
            ("watchOS", "Library/Developer/Xcode/watchOS DeviceSupport"),
            ("tvOS", "Library/Developer/Xcode/tvOS DeviceSupport")
        ]
        for spec in deviceSupportSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            let subItems = try await scanSubdirectories(
                under: url,
                category: .appleXcode,
                groupID: "xcode_device_support",
                idPrefix: "xcode_ds_\(spec.platform.lowercased())",
                titleFormatter: { "\(spec.platform) \($0)" },
                riskLevel: .safe,
                toolchainTag: "Xcode",
                rebuildHint: "重连同版本真机自动提取",
                cancellation: cancellation,
                onStep: onStep
            )
            deviceSupportItems.append(contentsOf: subItems)
        }
        if !deviceSupportItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "xcode_device_support",
                category: .appleXcode,
                title: "Xcode 真机调试符号 (DeviceSupport)",
                description: "历史连接真机时提取的系统调试符号，可优先清理已淘汰旧系统版本。",
                toolchainTag: "Xcode",
                items: deviceSupportItems.sorted { $0.sizeBytes > $1.sizeBytes }
            ))
        }

        // 1.4 CoreSimulator & SwiftUI Previews
        var simItems: [DeveloperCleanItem] = []
        let simCachesURL = homeURL.appendingPathComponent("Library/Developer/CoreSimulator/Caches")
        if let item = try await measureSingleDirectoryItem(
            id: "apple_coresim_caches",
            category: .appleXcode,
            groupID: "apple_simulators",
            title: "CoreSimulator 模拟器缓存",
            url: simCachesURL,
            riskLevel: .safe,
            deleteContentsOnly: true,
            canAddToCollector: true,
            toolchainTag: "Simulator",
            rebuildHint: "启动模拟器时自动重建",
            cancellation: cancellation
        ) {
            onStep(item.subtitle, 1, item.sizeBytes)
            simItems.append(item)
        }

        let previewsURL = homeURL.appendingPathComponent("Library/Developer/Xcode/UserData/Previews/Simulator Devices")
        if let item = try await measureSingleDirectoryItem(
            id: "apple_swiftui_previews",
            category: .appleXcode,
            groupID: "apple_simulators",
            title: "SwiftUI Previews 预览设备缓存",
            url: previewsURL,
            riskLevel: .safe,
            deleteContentsOnly: true,
            canAddToCollector: true,
            toolchainTag: "Xcode",
            rebuildHint: "打开 SwiftUI 预览时自动重建",
            cancellation: cancellation
        ) {
            onStep(item.subtitle, 1, item.sizeBytes)
            simItems.append(item)
        }

        let simUnavailableCmd = DeveloperCLICommand(
            executableID: .xcrunDeleteUnavailableSimulators,
            title: "清理不可用模拟器",
            displayCommand: "xcrun simctl delete unavailable",
            safetyNote: "仅移除旧版 Xcode 遗留的不可用模拟器镜像，不影响当前可用模拟器。"
        )
        let simDevicesURL = homeURL.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        if let item = try await measureSingleDirectoryItem(
            id: "apple_coresim_devices",
            category: .appleXcode,
            groupID: "apple_simulators",
            title: "CoreSimulator 模拟器设备数据（建议通过 xcrun 清理）",
            url: simDevicesURL,
            riskLevel: .review,
            deleteContentsOnly: true,
            canAddToCollector: false,
            toolchainTag: "Simulator",
            rebuildHint: "请使用 xcrun simctl 安全清理",
            recommendedCommand: simUnavailableCmd,
            cancellation: cancellation
        ) {
            onStep(item.subtitle, 1, item.sizeBytes)
            simItems.append(item)
        }

        if !simItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "apple_simulators",
                category: .appleXcode,
                title: "模拟器与 SwiftUI Previews",
                description: "CoreSimulator 缓存与 SwiftUI 实时预览设备可安全清理；模拟器设备主体建议使用官方 xcrun 命令释放不可用版本。",
                toolchainTag: "Simulator",
                items: simItems.sorted { $0.sizeBytes > $1.sizeBytes },
                recommendedCommand: simUnavailableCmd
            ))
        }

        // 1.5 SwiftPM & CocoaPods Global Caches
        var applePkgItems: [DeveloperCleanItem] = []
        let applePkgSpecs: [(id: String, title: String, relPath: String, tag: String)] = [
            ("apple_swiftpm_cache", "Swift Package Manager 缓存", "Library/Caches/org.swift.swiftpm", "SwiftPM"),
            ("apple_swiftpm_global", "SwiftPM 全局包元数据", "Library/org.swift.swiftpm", "SwiftPM"),
            ("apple_cocoapods_cache", "CocoaPods 全局缓存", "Library/Caches/CocoaPods", "CocoaPods")
        ]
        for spec in applePkgSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .appleXcode,
                groupID: "apple_pkg_caches",
                title: spec.title,
                url: url,
                riskLevel: .safe,
                deleteContentsOnly: true,
                canAddToCollector: true,
                toolchainTag: spec.tag,
                rebuildHint: "下次解析依赖时自动拉取",
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                applePkgItems.append(item)
            }
        }
        if !applePkgItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "apple_pkg_caches",
                category: .appleXcode,
                title: "SwiftPM 与 CocoaPods 缓存",
                description: "Apple 生态包管理器下载缓存，不影响已构建项目，需要时自动重新拉取。",
                toolchainTag: "Swift",
                items: applePkgItems.sorted { $0.sizeBytes > $1.sizeBytes }
            ))
        }

        return result
    }

    private func scanXcodeArchives(
        under archivesRoot: URL,
        cancellation: ScanCancellationToken,
        onStep: (String, Int, Int64) -> Void
    ) async throws -> [DeveloperCleanItem] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: archivesRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        var items: [DeveloperCleanItem] = []
        guard let dateFolders = try? FileManager.default.contentsOfDirectory(
            at: archivesRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        for dateFolder in dateFolders {
            if cancellation.isCancelled || Task.isCancelled {
                throw FastScannerError.cancelled
            }
            guard !isSymlink(dateFolder) else { continue }

            // Direct .xcarchive or date subfolder containing .xcarchive bundles
            let entries: [URL]
            if dateFolder.pathExtension.lowercased() == "xcarchive" {
                entries = [dateFolder]
            } else {
                entries = (try? FileManager.default.contentsOfDirectory(
                    at: dateFolder,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
            }

            for entry in entries where entry.pathExtension.lowercased() == "xcarchive" {
                if cancellation.isCancelled || Task.isCancelled {
                    throw FastScannerError.cancelled
                }
                guard !isSymlink(entry) else { continue }
                let modDate = modificationDate(of: entry)
                if let stats = try await measureDirectory(at: entry, cancellation: cancellation),
                   stats.bytes >= minItemBytes {
                    let subtitle = abbreviatedPath(entry)
                    let item = DeveloperCleanItem(
                        id: "xcode_archive_\(entry.path)",
                        category: .appleXcode,
                        groupID: "xcode_archives",
                        title: entry.deletingPathExtension().lastPathComponent,
                        subtitle: subtitle,
                        url: entry,
                        sizeBytes: stats.bytes,
                        itemCount: stats.items,
                        lastModifiedDate: modDate,
                        inactiveDays: daysSince(modDate),
                        riskLevel: .review,
                        deleteContentsOnly: false,
                        canAddToCollector: true,
                        toolchainTag: "Xcode",
                        rebuildHint: "删除后无法再本地导出该历史归档"
                    )
                    onStep(subtitle, 1, stats.bytes)
                    items.append(item)
                }
            }
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - Phase 2: Package Managers & IDE Caches

    private func scanPackageAndIDECaches(
        cancellation: ScanCancellationToken,
        onStep: (String, Int, Int64) -> Void
    ) async throws -> [DeveloperCleanGroup] {
        var result: [DeveloperCleanGroup] = []

        // 2.1 JavaScript / TypeScript (npm / pnpm / Yarn / Bun)
        let npmCmd = DeveloperCLICommand(
            executableID: .npmCacheClean,
            title: "清理 npm 缓存",
            displayCommand: "npm cache clean --force",
            safetyNote: "通过 npm 官方命令清理下载缓存。"
        )
        let pnpmCmd = DeveloperCLICommand(
            executableID: .pnpmStorePrune,
            title: "修剪 pnpm 孤立包",
            displayCommand: "pnpm store prune",
            safetyNote: "仅移除不再被任何本地项目硬链接引用的孤立依赖包，避免破坏现有项目。"
        )
        var jsItems: [DeveloperCleanItem] = []
        let jsSpecs: [(id: String, title: String, relPath: String, tag: String, risk: RiskLevel, canCollect: Bool, hint: String, cmd: DeveloperCLICommand?)] = [
            ("pkg_npm_cache", "npm 全局下载缓存", ".npm/_cacache", "npm", .safe, true, "下次 npm install 自动拉取", npmCmd),
            ("pkg_yarn_cache", "Yarn 包缓存", "Library/Caches/Yarn", "Yarn", .safe, true, "下次 yarn install 自动拉取", nil),
            ("pkg_bun_cache", "Bun 包安装缓存", ".bun/install/cache", "Bun", .safe, true, "下次 bun install 自动拉取", nil),
            ("pkg_pnpm_store_lib", "pnpm 全局存储 (Library)（建议 prune）", "Library/pnpm/store", "pnpm", .review, false, "请使用 pnpm store prune 精准修剪", pnpmCmd),
            ("pkg_pnpm_store_home", "pnpm 全局存储 (~/.pnpm-store)（建议 prune）", ".pnpm-store", "pnpm", .review, false, "请使用 pnpm store prune 精准修剪", pnpmCmd)
        ]
        for spec in jsSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .packageAndIDE,
                groupID: "pkg_js",
                title: spec.title,
                url: url,
                riskLevel: spec.risk,
                deleteContentsOnly: true,
                canAddToCollector: spec.canCollect,
                toolchainTag: spec.tag,
                rebuildHint: spec.hint,
                recommendedCommand: spec.cmd,
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                jsItems.append(item)
            }
        }
        if !jsItems.isEmpty {
            let groupCmd: DeveloperCLICommand? = jsItems.contains(where: { $0.toolchainTag == "pnpm" })
                ? pnpmCmd
                : (jsItems.contains(where: { $0.toolchainTag == "npm" }) ? npmCmd : nil)
            result.append(DeveloperCleanGroup(
                id: "pkg_js",
                category: .packageAndIDE,
                title: "JavaScript / Node.js 包缓存",
                description: "npm、Yarn、Bun 缓存可放心清理；pnpm 全局 store 采用硬链接复用，建议通过官方 prune 修剪。",
                toolchainTag: "Node.js",
                items: jsItems.sorted { $0.sizeBytes > $1.sizeBytes },
                recommendedCommand: groupCmd
            ))
        }

        // 2.2 Homebrew
        let brewCmd = DeveloperCLICommand(
            executableID: .brewCleanup,
            title: "执行 brew cleanup",
            displayCommand: "brew cleanup -s",
            safetyNote: "移除所有已安装 Formulae/Casks 的旧版本下载包与缓存。"
        )
        if let brewItem = try await measureSingleDirectoryItem(
            id: "pkg_homebrew",
            category: .packageAndIDE,
            groupID: "pkg_homebrew",
            title: "Homebrew 下载包与 Bottles 缓存",
            url: homeURL.appendingPathComponent("Library/Caches/Homebrew"),
            riskLevel: .safe,
            deleteContentsOnly: true,
            canAddToCollector: true,
            toolchainTag: "Homebrew",
            rebuildHint: "不影响已安装软件",
            recommendedCommand: brewCmd,
            cancellation: cancellation
        ) {
            onStep(brewItem.subtitle, 1, brewItem.sizeBytes)
            result.append(DeveloperCleanGroup(
                id: "pkg_homebrew",
                category: .packageAndIDE,
                title: "Homebrew 缓存",
                description: "brew install / upgrade 遗留的安装归档与 bottles，清理完全不影响现有命令。",
                toolchainTag: "Homebrew",
                items: [brewItem],
                recommendedCommand: brewCmd
            ))
        }

        // 2.3 Python (pip / uv / Poetry / Conda)
        var pyItems: [DeveloperCleanItem] = []
        let pySpecs: [(id: String, title: String, relPath: String, tag: String, risk: RiskLevel, hint: String)] = [
            ("pkg_pip_cache", "Python pip 下载缓存", "Library/Caches/pip", "pip", .safe, "下次 pip install 自动重新下载"),
            ("pkg_uv_lib_cache", "uv 包管理器缓存 (Library)", "Library/Caches/uv", "uv", .safe, "下次 uv sync / pip 自动拉取"),
            ("pkg_uv_dot_cache", "uv 包管理器缓存 (~/.cache)", ".cache/uv", "uv", .safe, "下次 uv sync / pip 自动拉取"),
            ("pkg_poetry_cache", "Poetry 依赖缓存", "Library/Caches/pypoetry", "Poetry", .safe, "下次 poetry install 自动拉取"),
            ("pkg_conda_dot", "Conda 包缓存 (~/.conda/pkgs)", ".conda/pkgs", "Conda", .review, "建议先确认无离线环境依赖"),
            ("pkg_miniconda_pkgs", "Miniconda 包缓存", "miniconda3/pkgs", "Conda", .review, "建议先确认无离线环境依赖"),
            ("pkg_anaconda_pkgs", "Anaconda 包缓存", "anaconda3/pkgs", "Conda", .review, "建议先确认无离线环境依赖")
        ]
        for spec in pySpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .packageAndIDE,
                groupID: "pkg_python",
                title: spec.title,
                url: url,
                riskLevel: spec.risk,
                deleteContentsOnly: true,
                canAddToCollector: true,
                toolchainTag: spec.tag,
                rebuildHint: spec.hint,
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                pyItems.append(item)
            }
        }
        if !pyItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "pkg_python",
                category: .packageAndIDE,
                title: "Python 生态缓存 (pip / uv / Conda)",
                description: "Python wheel 与包下载缓存，不触碰任何虚拟环境本体或业务代码。",
                toolchainTag: "Python",
                items: pyItems.sorted { $0.sizeBytes > $1.sizeBytes }
            ))
        }

        // 2.4 Rust & Go
        let goCmd = DeveloperCLICommand(
            executableID: .goCleanCache,
            title: "清理 Go 构建缓存",
            displayCommand: "go clean -cache",
            safetyNote: "清理 Go 编译器构建缓存，不影响已编译产物与模块源码。"
        )
        var sysLangItems: [DeveloperCleanItem] = []
        let sysLangSpecs: [(id: String, title: String, relPath: String, tag: String, risk: RiskLevel, hint: String, cmd: DeveloperCLICommand?)] = [
            ("pkg_cargo_cache", "Rust Cargo Crate 压缩包缓存", ".cargo/registry/cache", "Rust", .safe, "下次 cargo build 自动重新下载", nil),
            ("pkg_cargo_src", "Rust Cargo 解压源码缓存", ".cargo/registry/src", "Rust", .safe, "下次 cargo build 自动重新解压", nil),
            ("pkg_cargo_git", "Rust Cargo Git 依赖检出缓存", ".cargo/git/checkouts", "Rust", .safe, "下次 cargo build 自动重新检出", nil),
            ("pkg_go_build", "Go 编译构建缓存", "Library/Caches/go-build", "Go", .safe, "下次 go build 自动重建", goCmd),
            ("pkg_go_mod", "Go Module 下载缓存", "go/pkg/mod/cache", "Go", .review, "清理后首次构建需重新拉取 go.mod 依赖", nil)
        ]
        for spec in sysLangSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .packageAndIDE,
                groupID: "pkg_rust_go",
                title: spec.title,
                url: url,
                riskLevel: spec.risk,
                deleteContentsOnly: true,
                canAddToCollector: true,
                toolchainTag: spec.tag,
                rebuildHint: spec.hint,
                recommendedCommand: spec.cmd,
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                sysLangItems.append(item)
            }
        }
        if !sysLangItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "pkg_rust_go",
                category: .packageAndIDE,
                title: "Rust 与 Go 工具链缓存",
                description: "Cargo 注册表缓存与 Go 构建/模块缓存，常在多版本迭代后占用数 GB 空间。",
                toolchainTag: "Rust / Go",
                items: sysLangItems.sorted { $0.sizeBytes > $1.sizeBytes },
                recommendedCommand: sysLangItems.contains(where: { $0.id == "pkg_go_build" }) ? goCmd : nil
            ))
        }

        // 2.5 JVM & Android (Gradle / Maven / Android)
        var jvmItems: [DeveloperCleanItem] = []
        let jvmSpecs: [(id: String, title: String, relPath: String, tag: String, risk: RiskLevel, hint: String)] = [
            ("pkg_gradle_caches", "Gradle 依赖与构建缓存", ".gradle/caches", "Gradle", .safe, "下次 Gradle 构建时自动拉取"),
            ("pkg_gradle_dists", "Gradle Wrapper 分发包缓存", ".gradle/wrapper/dists", "Gradle", .review, "下次使用对应版本 Wrapper 时重新下载"),
            ("pkg_maven_repo", "Maven 本地仓库缓存 (~/.m2)", ".m2/repository", "Maven", .review, "内网私有源不稳定环境请谨慎清理"),
            ("pkg_android_cache", "Android 构建与 SDK 缓存", ".android/cache", "Android", .safe, "下次构建自动重建")
        ]
        for spec in jvmSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .packageAndIDE,
                groupID: "pkg_jvm_android",
                title: spec.title,
                url: url,
                riskLevel: spec.risk,
                deleteContentsOnly: true,
                canAddToCollector: true,
                toolchainTag: spec.tag,
                rebuildHint: spec.hint,
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                jvmItems.append(item)
            }
        }
        if !jvmItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "pkg_jvm_android",
                category: .packageAndIDE,
                title: "JVM 与 Android 构建缓存",
                description: "Gradle、Maven 与 Android 本地依赖缓存，不触碰源代码与签名密钥。",
                toolchainTag: "Gradle / Maven",
                items: jvmItems.sorted { $0.sizeBytes > $1.sizeBytes }
            ))
        }

        // 2.6 IDEs & Automation Browsers (JetBrains / VS Code / Cursor / Playwright / Puppeteer)
        var ideItems: [DeveloperCleanItem] = []
        let jetbrainsRoot = homeURL.appendingPathComponent("Library/Caches/JetBrains")
        let jbSubItems = try await scanSubdirectories(
            under: jetbrainsRoot,
            category: .packageAndIDE,
            groupID: "pkg_ide_caches",
            idPrefix: "ide_jetbrains",
            titleFormatter: { "JetBrains · \($0) 索引缓存" },
            riskLevel: .safe,
            toolchainTag: "JetBrains",
            rebuildHint: "下次打开 IDE 自动重建索引",
            cancellation: cancellation,
            onStep: onStep
        )
        ideItems.append(contentsOf: jbSubItems)

        let editorSpecs: [(id: String, title: String, relPath: String, tag: String, risk: RiskLevel, hint: String)] = [
            ("ide_vscode_cache", "VS Code 网页与运行缓存", "Library/Application Support/Code/Cache", "VS Code", .safe, "重启 VS Code 自动重建"),
            ("ide_vscode_cached_data", "VS Code V8 编译缓存", "Library/Application Support/Code/CachedData", "VS Code", .safe, "重启 VS Code 自动重建"),
            ("ide_vscode_vsix", "VS Code 扩展安装包缓存", "Library/Application Support/Code/CachedExtensionVSIXs", "VS Code", .safe, "不影响已安装插件"),
            ("ide_cursor_cache", "Cursor 运行缓存", "Library/Application Support/Cursor/Cache", "Cursor", .safe, "重启 Cursor 自动重建"),
            ("ide_cursor_cached_data", "Cursor V8 编译缓存", "Library/Application Support/Cursor/CachedData", "Cursor", .safe, "重启 Cursor 自动重建"),
            ("ide_cursor_vsix", "Cursor 扩展安装包缓存", "Library/Application Support/Cursor/CachedExtensionVSIXs", "Cursor", .safe, "不影响已安装插件"),
            ("ide_playwright", "Playwright 测试浏览器内核", "Library/Caches/ms-playwright", "Playwright", .review, "执行 playwright install 可恢复"),
            ("ide_puppeteer", "Puppeteer 浏览器内核缓存", ".cache/puppeteer", "Puppeteer", .review, "下次运行或安装 Puppeteer 时自动拉取")
        ]
        for spec in editorSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .packageAndIDE,
                groupID: "pkg_ide_caches",
                title: spec.title,
                url: url,
                riskLevel: spec.risk,
                deleteContentsOnly: true,
                canAddToCollector: true,
                toolchainTag: spec.tag,
                rebuildHint: spec.hint,
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                ideItems.append(item)
            }
        }
        if !ideItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "pkg_ide_caches",
                category: .packageAndIDE,
                title: "IDE 索引与测试浏览器缓存",
                description: "JetBrains 旧版本索引、VS Code / Cursor 运行缓存以及 Playwright / Puppeteer 浏览器镜像（不触碰配置文件与插件列表）。",
                toolchainTag: "IDE",
                items: ideItems.sorted { $0.sizeBytes > $1.sizeBytes }
            ))
        }

        return result
    }

    // MARK: - Phase 3: Local Codebase Project Artifacts

    private func scanProjectArtifacts(
        in roots: [URL],
        cancellation: ScanCancellationToken,
        onStep: (String, Int, Int64) -> Void
    ) async throws -> [DeveloperCleanItem] {
        guard !roots.isEmpty else { return [] }

        var matchedTargets: [(url: URL, parentURL: URL, kind: ProjectArtifactKind)] = []
        var visitedCanonicalDirs = Set<String>()
        let fm = FileManager.default

        for root in roots {
            if cancellation.isCancelled || Task.isCancelled {
                throw FastScannerError.cancelled
            }
            var stack: [(url: URL, depth: Int)] = [(root.standardizedFileURL, 0)]

            while let (currentDir, depth) = stack.popLast() {
                if cancellation.isCancelled || Task.isCancelled {
                    throw FastScannerError.cancelled
                }
                guard depth <= maxProjectDepth else { continue }
                guard !isSymlink(currentDir) else { continue }

                let canonical = PathSafetyGuard.resolveCanonicalPath(currentDir.path) ?? currentDir.path
                guard visitedCanonicalDirs.insert(canonical).inserted else { continue }

                guard let entries = try? fm.contentsOfDirectory(
                    at: currentDir,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                    options: []
                ) else {
                    continue
                }

                let siblingNames = Set(entries.map { $0.lastPathComponent })

                for entry in entries {
                    let name = entry.lastPathComponent
                    if name == "." || name == ".." { continue }

                    guard let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]),
                          vals.isDirectory == true,
                          vals.isSymbolicLink != true else {
                        continue
                    }

                    // Check if this directory is a verified project artifact
                    if let kind = ProjectArtifactKind.match(directoryName: name, siblingNames: siblingNames) {
                        matchedTargets.append((url: entry.standardizedFileURL, parentURL: currentDir, kind: kind))
                        // Never descend into a matched artifact directory
                        continue
                    }

                    // Prune non-project / VCS / bundle directories
                    if Self.skippedTraversalDirectoryNames.contains(name) {
                        continue
                    }
                    if vals.isPackage == true {
                        continue
                    }
                    // Skip hidden directories (like .cache, .vscode, .idea, .github) when traversing projects
                    if name.hasPrefix(".") {
                        continue
                    }

                    if depth + 1 <= maxProjectDepth {
                        stack.append((entry.standardizedFileURL, depth + 1))
                    }
                }
            }
        }

        // Measure matched artifact directories
        var items: [DeveloperCleanItem] = []
        var seenArtifactPaths = Set<String>()

        for target in matchedTargets {
            if cancellation.isCancelled || Task.isCancelled {
                throw FastScannerError.cancelled
            }
            let stdPath = target.url.standardizedFileURL.path
            guard seenArtifactPaths.insert(stdPath).inserted else { continue }

            onStep(abbreviatedPath(target.url), 0, 0)
            guard let stats = try await measureDirectory(at: target.url, cancellation: cancellation),
                  stats.bytes >= minItemBytes else {
                continue
            }

            let projectName = target.parentURL.lastPathComponent
            let activityDate = estimateProjectLastActivityDate(projectDir: target.parentURL, artifactURL: target.url)
            let inactiveDays = daysSince(activityDate)
            let subtitle = abbreviatedPath(target.url)

            let item = DeveloperCleanItem(
                id: "proj_\(stdPath)",
                category: .projectArtifacts,
                groupID: "project_artifacts",
                title: "\(projectName) / \(target.url.lastPathComponent)",
                subtitle: subtitle,
                url: target.url,
                sizeBytes: stats.bytes,
                itemCount: stats.items,
                lastModifiedDate: activityDate,
                inactiveDays: inactiveDays,
                riskLevel: target.kind.riskLevel,
                deleteContentsOnly: false,
                canAddToCollector: true,
                toolchainTag: target.kind.toolchainTag,
                rebuildHint: target.kind.rebuildHint,
                projectName: projectName
            )
            onStep(subtitle, 1, stats.bytes)
            items.append(item)
        }

        return items
    }

    private func estimateProjectLastActivityDate(projectDir: URL, artifactURL: URL) -> Date? {
        var latest: Date?
        for rel in Self.projectActivityProbeNames {
            let probe = projectDir.appendingPathComponent(rel)
            if let mod = modificationDate(of: probe) {
                if latest == nil || mod > latest! {
                    latest = mod
                }
            }
        }
        if let dirMod = modificationDate(of: projectDir) {
            if latest == nil || dirMod > latest! {
                latest = dirMod
            }
        }
        if latest == nil {
            latest = modificationDate(of: artifactURL)
        }
        return latest
    }

    // MARK: - Phase 4: Containers & Local AI Models

    private func scanContainersAndAIModels(
        cancellation: ScanCancellationToken,
        onStep: (String, Int, Int64) -> Void
    ) async throws -> [DeveloperCleanGroup] {
        var result: [DeveloperCleanGroup] = []

        // 4.1 Docker / OrbStack / Colima
        let dockerCmd = DeveloperCLICommand(
            executableID: nil,
            title: "清理 Docker 无用镜像与缓存",
            displayCommand: "docker system prune -a",
            safetyNote: "将清理停止的容器、未使用的镜像与构建缓存；请在终端确认后再执行，切勿直接删除 Docker.raw。"
        )
        let orbCmd = DeveloperCLICommand(
            executableID: nil,
            title: "查看 OrbStack 磁盘占用",
            displayCommand: "docker system df && docker builder prune",
            safetyNote: "请在终端使用 Docker/OrbStack 命令回收镜像空间，勿直接删除 ~/.orbstack。"
        )
        let colimaCmd = DeveloperCLICommand(
            executableID: nil,
            title: "清理 Colima 内部镜像",
            displayCommand: "colima ssh -- docker system prune -a",
            safetyNote: "请通过 Colima/Docker 命令清理容器数据，勿直接删除虚拟机磁盘。"
        )

        var containerItems: [DeveloperCleanItem] = []
        let containerSpecs: [(id: String, title: String, relPath: String, tag: String, hint: String, cmd: DeveloperCLICommand)] = [
            ("container_docker_vms", "Docker Desktop 虚拟磁盘与容器数据", "Library/Containers/com.docker.docker/Data/vms", "Docker", "请使用 docker system prune 清理", dockerCmd),
            ("container_orbstack", "OrbStack 容器与虚拟机数据", ".orbstack", "OrbStack", "请使用 docker / orbctl 命令回收空间", orbCmd),
            ("container_colima", "Colima 虚拟机与容器镜像", ".colima", "Colima", "请使用 colima / docker 命令清理", colimaCmd)
        ]
        for spec in containerSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .containersAndAI,
                groupID: "containers_runtime",
                title: spec.title,
                url: url,
                riskLevel: .review,
                deleteContentsOnly: false,
                canAddToCollector: false,
                toolchainTag: spec.tag,
                rebuildHint: spec.hint,
                recommendedCommand: spec.cmd,
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                containerItems.append(item)
            }
        }
        if !containerItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "containers_runtime",
                category: .containersAndAI,
                title: "Docker 与容器虚拟磁盘",
                description: "虚拟磁盘文件受保护不可直接移至废纸篓，请复制下方官方命令在终端安全回收无用镜像与构建层。",
                toolchainTag: "Docker",
                items: containerItems.sorted { $0.sizeBytes > $1.sizeBytes },
                recommendedCommand: containerItems.first?.recommendedCommand
            ))
        }

        // 4.2 Ollama Local Models
        let ollamaCmd = DeveloperCLICommand(
            executableID: nil,
            title: "查看并按需移除 Ollama 模型",
            displayCommand: "ollama list",
            safetyNote: "先运行 ollama list 查看全部已拉取模型，再使用 `ollama rm <模型名>` 精准删除。"
        )
        let ollamaModelsURL = homeURL.appendingPathComponent(".ollama/models")
        if let ollamaItem = try await measureSingleDirectoryItem(
            id: "ai_ollama_models",
            category: .containersAndAI,
            groupID: "ai_ollama",
            title: "Ollama 本地大语言模型权重库",
            url: ollamaModelsURL,
            riskLevel: .review,
            deleteContentsOnly: false,
            canAddToCollector: false,
            toolchainTag: "Ollama",
            rebuildHint: "建议使用 ollama rm 精准移除单个模型",
            recommendedCommand: ollamaCmd,
            cancellation: cancellation
        ) {
            onStep(ollamaItem.subtitle, 1, ollamaItem.sizeBytes)
            result.append(DeveloperCleanGroup(
                id: "ai_ollama",
                category: .containersAndAI,
                title: "Ollama 本地大模型",
                description: "Ollama 权重文件以内容寻址分块存放，建议在终端通过 `ollama list` 与 `ollama rm` 精准删除不需要的模型。",
                toolchainTag: "Ollama",
                items: [ollamaItem],
                recommendedCommand: ollamaCmd
            ))
        }

        // 4.3 HuggingFace Hub Models (fine-grained per cached model repo)
        let hfHubURL = homeURL.appendingPathComponent(".cache/huggingface/hub")
        let hfItems = try await scanSubdirectories(
            under: hfHubURL,
            category: .containersAndAI,
            groupID: "ai_huggingface",
            idPrefix: "ai_hf",
            titleFormatter: { Self.formatHuggingFaceRepoName($0) },
            riskLevel: .review,
            toolchainTag: "HuggingFace",
            rebuildHint: "重新加载模型时将重新从 Hub 下载",
            cancellation: cancellation,
            onStep: onStep
        )
        if !hfItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "ai_huggingface",
                category: .containersAndAI,
                title: "HuggingFace Hub 模型缓存",
                description: "按单个模型/数据集独立存放的本地权重缓存，可逐条勾选不再使用的模型移至废纸篓。",
                toolchainTag: "HuggingFace",
                items: hfItems
            ))
        }

        // 4.4 LM Studio / PyTorch / Whisper Caches
        var otherAIItems: [DeveloperCleanItem] = []
        let lmStudioRoots = [
            homeURL.appendingPathComponent(".cache/lm-studio/models"),
            homeURL.appendingPathComponent(".lmstudio/models")
        ]
        for lmRoot in lmStudioRoots {
            let lmSub = try await scanSubdirectories(
                under: lmRoot,
                category: .containersAndAI,
                groupID: "ai_other_models",
                idPrefix: "ai_lmstudio",
                titleFormatter: { "LM Studio · \($0)" },
                riskLevel: .review,
                toolchainTag: "LM Studio",
                rebuildHint: "可在 LM Studio 中重新下载",
                cancellation: cancellation,
                onStep: onStep
            )
            otherAIItems.append(contentsOf: lmSub)
        }

        let mlCacheSpecs: [(id: String, title: String, relPath: String, tag: String)] = [
            ("ai_torch_cache", "PyTorch 模型与 Hub 缓存", ".cache/torch", "PyTorch"),
            ("ai_whisper_cache", "Whisper 语音模型缓存", ".cache/whisper", "Whisper")
        ]
        for spec in mlCacheSpecs {
            let url = homeURL.appendingPathComponent(spec.relPath)
            if let item = try await measureSingleDirectoryItem(
                id: spec.id,
                category: .containersAndAI,
                groupID: "ai_other_models",
                title: spec.title,
                url: url,
                riskLevel: .safe,
                deleteContentsOnly: true,
                canAddToCollector: true,
                toolchainTag: spec.tag,
                rebuildHint: "下次运行推理时自动重新下载",
                cancellation: cancellation
            ) {
                onStep(item.subtitle, 1, item.sizeBytes)
                otherAIItems.append(item)
            }
        }

        if !otherAIItems.isEmpty {
            result.append(DeveloperCleanGroup(
                id: "ai_other_models",
                category: .containersAndAI,
                title: "其他本地 AI / ML 模型缓存",
                description: "LM Studio、PyTorch 与 Whisper 下载的本地模型与推理缓存。",
                toolchainTag: "AI / ML",
                items: otherAIItems.sorted { $0.sizeBytes > $1.sizeBytes }
            ))
        }

        return result
    }

    // MARK: - Helpers

    private func scanSubdirectories(
        under parentURL: URL,
        category: DeveloperCleanCategory,
        groupID: String,
        idPrefix: String,
        titleFormatter: (String) -> String = { $0 },
        riskLevel: RiskLevel,
        toolchainTag: String,
        rebuildHint: String,
        cancellation: ScanCancellationToken,
        onStep: (String, Int, Int64) -> Void
    ) async throws -> [DeveloperCleanItem] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parentURL.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        guard let children = try? FileManager.default.contentsOfDirectory(
            at: parentURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [DeveloperCleanItem] = []
        for child in children {
            if cancellation.isCancelled || Task.isCancelled {
                throw FastScannerError.cancelled
            }
            guard !isSymlink(child) else { continue }
            let childIsDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard childIsDir else { continue }

            let subtitle = abbreviatedPath(child)
            onStep(subtitle, 0, 0)
            guard let stats = try await measureDirectory(at: child, cancellation: cancellation),
                  stats.bytes >= minItemBytes else {
                continue
            }

            let modDate = modificationDate(of: child)
            let item = DeveloperCleanItem(
                id: "\(idPrefix)_\(child.lastPathComponent)",
                category: category,
                groupID: groupID,
                title: titleFormatter(child.lastPathComponent),
                subtitle: subtitle,
                url: child.standardizedFileURL,
                sizeBytes: stats.bytes,
                itemCount: stats.items,
                lastModifiedDate: modDate,
                inactiveDays: daysSince(modDate),
                riskLevel: riskLevel,
                deleteContentsOnly: false,
                canAddToCollector: true,
                toolchainTag: toolchainTag,
                rebuildHint: rebuildHint
            )
            onStep(subtitle, 1, stats.bytes)
            items.append(item)
        }
        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func measureSingleDirectoryItem(
        id: String,
        category: DeveloperCleanCategory,
        groupID: String,
        title: String,
        url: URL,
        riskLevel: RiskLevel,
        deleteContentsOnly: Bool,
        canAddToCollector: Bool,
        toolchainTag: String,
        rebuildHint: String,
        recommendedCommand: DeveloperCLICommand? = nil,
        cancellation: ScanCancellationToken
    ) async throws -> DeveloperCleanItem? {
        guard !isSymlink(url) else { return nil }
        guard let stats = try await measureDirectory(at: url, cancellation: cancellation),
              stats.bytes >= minItemBytes else {
            return nil
        }
        let modDate = modificationDate(of: url)
        return DeveloperCleanItem(
            id: id,
            category: category,
            groupID: groupID,
            title: title,
            subtitle: abbreviatedPath(url),
            url: url.standardizedFileURL,
            sizeBytes: stats.bytes,
            itemCount: stats.items,
            lastModifiedDate: modDate,
            inactiveDays: daysSince(modDate),
            riskLevel: riskLevel,
            deleteContentsOnly: deleteContentsOnly,
            canAddToCollector: canAddToCollector,
            toolchainTag: toolchainTag,
            rebuildHint: rebuildHint,
            recommendedCommand: recommendedCommand
        )
    }

    private func measureDirectory(
        at url: URL,
        cancellation: ScanCancellationToken
    ) async throws -> (bytes: Int64, items: Int)? {
        if cancellation.isCancelled || Task.isCancelled {
            throw FastScannerError.cancelled
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        do {
            let snapshot = try await scanner.scan(rootURL: url, cancellation: cancellation)
            guard let root = snapshot.rootNode else { return nil }
            return (root.allocatedSize, max(1, Int(root.fileCount)))
        } catch FastScannerError.cancelled {
            throw FastScannerError.cancelled
        } catch is CancellationError {
            throw FastScannerError.cancelled
        } catch {
            return nil
        }
    }

    private func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func daysSince(_ date: Date?) -> Int? {
        guard let date else { return nil }
        let seconds = Date().timeIntervalSince(date)
        return max(0, Int(seconds / 86_400))
    }

    private func abbreviatedPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let home = homeURL.path
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    /// Formats HuggingFace cache folder names like `models--Qwen--Qwen2.5-7B-Instruct` -> `Qwen/Qwen2.5-7B-Instruct`.
    public static func formatHuggingFaceRepoName(_ folderName: String) -> String {
        let prefixes = ["models--", "datasets--", "spaces--"]
        for prefix in prefixes where folderName.hasPrefix(prefix) {
            let body = String(folderName.dropFirst(prefix.count))
            let formatted = body.replacingOccurrences(of: "--", with: "/")
            let kindLabel = prefix == "datasets--" ? "[数据集] " : (prefix == "spaces--" ? "[Space] " : "")
            return kindLabel + formatted
        }
        return folderName
    }
}
