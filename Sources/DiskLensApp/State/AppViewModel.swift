import AppKit
import CleanerKit
import DiskCore
import Foundation

enum SidebarTab: String, CaseIterable, Identifiable {
    case overview
    case analyzer
    case smartClean
    case developerClean
    case largeFiles
    case duplicates
    case apps
    case history
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .analyzer: return "空间分析"
        case .smartClean: return "智能清理"
        case .developerClean: return "开发者清理"
        case .largeFiles: return "大文件与旧文件"
        case .duplicates: return "重复文件"
        case .apps: return "应用与残留"
        case .history: return "清理记录"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "internaldrive"
        case .analyzer: return "chart.pie"
        case .smartClean: return "sparkles"
        case .developerClean: return "terminal"
        case .largeFiles: return "doc.text.magnifyingglass"
        case .duplicates: return "doc.on.doc"
        case .apps: return "square.grid.2x2"
        case .history: return "clock"
        case .settings: return "gearshape"
        }
    }
}

enum DeveloperFilterTab: String, CaseIterable, Identifiable {
    case all
    case appleXcode
    case packageAndIDE
    case projectArtifacts
    case containersAndAI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .appleXcode: return "Apple / Xcode"
        case .packageAndIDE: return "包管理与 IDE"
        case .projectArtifacts: return "项目构建产物"
        case .containersAndAI: return "容器与 AI 模型"
        }
    }

    var category: DeveloperCleanCategory? {
        switch self {
        case .all: return nil
        case .appleXcode: return .appleXcode
        case .packageAndIDE: return .packageAndIDE
        case .projectArtifacts: return .projectArtifacts
        case .containersAndAI: return .containersAndAI
        }
    }
}

enum ProjectDormancyFilter: Int, CaseIterable, Identifiable {
    case all = 0
    case days14 = 14
    case days30 = 30
    case days90 = 90

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .all: return "全部项目"
        case .days14: return "> 14 天未动"
        case .days30: return "> 30 天未动"
        case .days90: return "> 90 天未动"
        }
    }
}

enum AppsSubTab: String, CaseIterable, Identifiable {
    case installed
    case leftovers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .installed: return "已安装应用"
        case .leftovers: return "孤儿残留"
        }
    }
}

enum AppSortOrder: String, CaseIterable, Identifiable {
    case sizeDesc
    case nameAsc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sizeDesc: return "按总占用"
        case .nameAsc: return "按名称"
        }
    }
}

enum ActiveSheet: String, Identifiable {
    case cleanConfirmation
    case update

    var id: String { rawValue }
}

enum LargeFileFilter: String, CaseIterable, Identifiable {
    case all
    case gt100MB
    case gt500MB
    case gt1GB
    case old6Months
    case video
    case installer
    case archive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .gt100MB: return "> 100 MB"
        case .gt500MB: return "> 500 MB"
        case .gt1GB: return "> 1 GB"
        case .old6Months: return "超过 6 个月"
        case .video: return "视频"
        case .installer: return "安装包"
        case .archive: return "压缩包"
        }
    }
}

@MainActor
final class ScanProgressStore: ObservableObject {
    @Published var progress: ScanProgress?
}

@MainActor
final class DuplicateProgressStore: ObservableObject {
    @Published var progress: DuplicateScanProgress?
}

@MainActor
final class DeletionProgressStore: ObservableObject {
    @Published var progress: DeletionProgress?
}

@MainActor
final class HoverStateStore: ObservableObject {
    @Published var hoveredNodeID: NodeID?
}

@MainActor
final class UpdateProgressStore: ObservableObject {
    @Published var progress: Double = 0
    @Published var installStatus: String?
}

@MainActor
final class DeveloperScanProgressStore: ObservableObject {
    @Published var progress: DeveloperScanProgress?
}

@MainActor
final class AppViewModel: ObservableObject {
    // High-frequency live state isolated from root view model to avoid full-tree / top-bar invalidations
    let scanProgressStore = ScanProgressStore()
    let duplicateProgressStore = DuplicateProgressStore()
    let deletionProgressStore = DeletionProgressStore()
    let hoverStateStore = HoverStateStore()
    let updateProgressStore = UpdateProgressStore()
    let developerProgressStore = DeveloperScanProgressStore()
    let aiAdvisor = AIAdvisorViewModel()

    @Published var selectedTab: SidebarTab = .overview
    @Published var volumes: [VolumeInfo] = []
    @Published var selectedScanURL: URL
    @Published var hasFullDiskAccess: Bool = false

    // Space Analyzer state
    @Published var isScanning: Bool = false
    @Published var scanError: String?
    @Published var snapshot: FileTreeSnapshot?
    @Published var focusedNodeID: NodeID = 0
    @Published var vizMode: VisualizationMode = .sunburst
    @Published var sizeMetric: SizeMetric = .allocated

    // Smart Clean state
    @Published var isScanningJunk: Bool = false
    @Published var hasCompletedJunkScan: Bool = false
    @Published var junkCandidates: [CleanCandidate] = []
    @Published var showAdvancedDeveloperClean: Bool = false

    // Developer Clean state
    @Published var isScanningDeveloper: Bool = false
    @Published var developerScanResult: DeveloperScanResult?
    @Published var developerError: String?
    @Published var developerFilterTab: DeveloperFilterTab = .all
    @Published var developerSearchQuery: String = ""
    @Published var developerDormancyFilter: ProjectDormancyFilter = .all
    @Published var developerToolchainFilter: String? = nil
    @Published var developerWorkspaceRoots: [URL] = [] {
        didSet {
            guard !isInitializingWorkspaceRoots else { return }
            let paths = developerWorkspaceRoots.map { $0.standardizedFileURL.path }
            UserDefaults.standard.set(paths, forKey: Self.developerWorkspaceRootsKey)
        }
    }
    @Published var runningCLICommandID: DeveloperCLICommandID?
    @Published var cliCommandResults: [DeveloperCLICommandID: DeveloperCLIRunResult] = [:]
    @Published var cliCommandErrors: [DeveloperCLICommandID: String] = [:]

    // Large files state
    @Published var largeFileFilter: LargeFileFilter = .all

    // Duplicates state
    @Published var duplicateRootURL: URL
    @Published var duplicateMinBytes: Int64 = 1_000_000
    @Published var isScanningDuplicates: Bool = false
    @Published var hasCompletedDuplicateScan: Bool = false
    @Published var duplicateGroups: [DuplicateGroup] = []
    @Published var duplicateError: String?

    // Apps & Leftovers state
    @Published var isScanningApps: Bool = false
    @Published var hasCompletedAppsScan: Bool = false
    @Published var installedApps: [InstalledAppRecord] = []
    @Published var orphanLeftovers: [OrphanLeftoverGroup] = []
    @Published var appSearchQuery: String = ""
    @Published var appSortOrder: AppSortOrder = .sizeDesc
    @Published var appsSubTab: AppsSubTab = .installed

    // Menu bar & Settings state
    @Published var showMenuBarMonitor: Bool {
        didSet { UserDefaults.standard.set(showMenuBarMonitor, forKey: Self.menuBarKey) }
    }
    @Published var lowSpaceThresholdGB: Int {
        didSet { UserDefaults.standard.set(lowSpaceThresholdGB, forKey: Self.lowSpaceThresholdKey) }
    }
    @Published var autoCheckUpdates: Bool {
        didSet { UserDefaults.standard.set(autoCheckUpdates, forKey: Self.autoCheckUpdatesKey) }
    }
    @Published var lastUpdateCheckDate: Date? {
        didSet { UserDefaults.standard.set(lastUpdateCheckDate, forKey: Self.lastUpdateCheckKey) }
    }
    @Published var skippedUpdateVersion: String? {
        didSet { UserDefaults.standard.set(skippedUpdateVersion, forKey: Self.skippedUpdateKey) }
    }
    @Published var glassEffectEnabled: Bool {
        didSet { UserDefaults.standard.set(glassEffectEnabled, forKey: Self.glassEnabledKey) }
    }
    @Published var glassTransparencyPercent: Double {
        didSet { UserDefaults.standard.set(glassTransparencyPercent, forKey: Self.glassTransparencyKey) }
    }
    @Published var glassBackdropPreset: GlassBackdropPreset {
        didSet { UserDefaults.standard.set(glassBackdropPreset.rawValue, forKey: Self.glassBackdropPresetKey) }
    }
    @Published var glassBackdropSeed: Int {
        didSet { UserDefaults.standard.set(glassBackdropSeed, forKey: Self.glassBackdropSeedKey) }
    }
    @Published var activeSheet: ActiveSheet?

    // Auto-update state
    @Published var isCheckingUpdates: Bool = false
    @Published var availableUpdate: ReleaseUpdateInfo?
    @Published var updateStatusMessage: String?
    @Published var isInstallingUpdate: Bool = false
    @Published var updateErrorMessage: String?

    // Collector & Deletion state
    @Published var collectorItems: [CollectorItem] = [] {
        didSet {
            if collectorItems.isEmpty && isCollectorDrawerExpanded {
                isCollectorDrawerExpanded = false
            }
        }
    }
    @Published var isCollectorDrawerExpanded: Bool = false
    @Published var isCleaning: Bool = false
    @Published var deletionCompletedSummary: String?
    @Published var lastCleanBanner: String?
    @Published var auditEntries: [AuditLogEntry] = []

    var onRequestTerminateForUpdate: (() -> Void)?

    private static let menuBarKey = "DiskLens.showMenuBarMonitor"
    private static let lowSpaceThresholdKey = "DiskLens.lowSpaceThresholdGB"
    private static let autoCheckUpdatesKey = "DiskLens.autoCheckUpdates"
    private static let lastUpdateCheckKey = "DiskLens.lastUpdateCheckDate"
    private static let skippedUpdateKey = "DiskLens.skippedUpdateVersion"
    private static let glassEnabledKey = "DiskLens.glassEffectEnabled"
    private static let glassTransparencyKey = "DiskLens.glassTransparencyPercent"
    private static let glassBackdropPresetKey = "DiskLens.glassBackdropPreset"
    private static let glassBackdropSeedKey = "DiskLens.glassBackdropSeed"
    private static let developerWorkspaceRootsKey = "DiskLens.developerWorkspaceRoots"

    private let volumeService = VolumeService()
    private let permissionService = PermissionService()
    private let scanner = FastScanner()
    private let junkScanner = JunkRuleScanner()
    private let developerScanner = DeveloperCleanScanner()
    private let developerCLIRunner = DeveloperCLIRunner()
    private let appInventoryScanner = AppInventoryScanner()
    private let duplicateFinder = DuplicateFinder()
    private let updateService = UpdateService(owner: "neoeto", repo: "disk-cleaner")
    private lazy var updateInstaller = AppUpdateInstaller(updateService: updateService)
    private let safetyGuard = PathSafetyGuard()
    private let auditStore = AuditLogStore()
    private lazy var deletionService = SafeDeletionService(safetyGuard: safetyGuard, auditStore: auditStore)
    private var activeCancellation: ScanCancellationToken?
    private var duplicateCancellation: ScanCancellationToken?
    private var deletionCancellation: ScanCancellationToken?
    private var developerCancellation: ScanCancellationToken?
    private var isInitializingWorkspaceRoots = false

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.selectedScanURL = home
        self.duplicateRootURL = home
        if UserDefaults.standard.object(forKey: Self.menuBarKey) == nil {
            self.showMenuBarMonitor = true
        } else {
            self.showMenuBarMonitor = UserDefaults.standard.bool(forKey: Self.menuBarKey)
        }
        let savedThreshold = UserDefaults.standard.integer(forKey: Self.lowSpaceThresholdKey)
        self.lowSpaceThresholdGB = savedThreshold > 0 ? savedThreshold : 20

        if UserDefaults.standard.object(forKey: Self.autoCheckUpdatesKey) == nil {
            self.autoCheckUpdates = true
        } else {
            self.autoCheckUpdates = UserDefaults.standard.bool(forKey: Self.autoCheckUpdatesKey)
        }
        self.lastUpdateCheckDate = UserDefaults.standard.object(forKey: Self.lastUpdateCheckKey) as? Date
        self.skippedUpdateVersion = UserDefaults.standard.string(forKey: Self.skippedUpdateKey)

        if UserDefaults.standard.object(forKey: Self.glassEnabledKey) == nil {
            self.glassEffectEnabled = true
        } else {
            self.glassEffectEnabled = UserDefaults.standard.bool(forKey: Self.glassEnabledKey)
        }
        if UserDefaults.standard.object(forKey: Self.glassTransparencyKey) == nil {
            self.glassTransparencyPercent = 65
        } else {
            let savedGlassPct = UserDefaults.standard.double(forKey: Self.glassTransparencyKey)
            self.glassTransparencyPercent = min(100, max(0, savedGlassPct))
        }
        if let rawPreset = UserDefaults.standard.string(forKey: Self.glassBackdropPresetKey),
           let preset = GlassBackdropPreset(rawValue: rawPreset) {
            self.glassBackdropPreset = preset
        } else {
            self.glassBackdropPreset = .none
        }
        let savedSeed = UserDefaults.standard.integer(forKey: Self.glassBackdropSeedKey)
        self.glassBackdropSeed = savedSeed > 0 ? savedSeed : 42

        self.isInitializingWorkspaceRoots = true
        if let savedPaths = UserDefaults.standard.stringArray(forKey: Self.developerWorkspaceRootsKey) {
            self.developerWorkspaceRoots = DeveloperCleanScanner.deduplicateWorkspaceRoots(
                savedPaths.map { URL(fileURLWithPath: $0) }
            )
        } else {
            self.developerWorkspaceRoots = DeveloperCleanScanner.defaultWorkspaceRoots(homeDirectoryURL: home)
        }
        self.isInitializingWorkspaceRoots = false

        refreshVolumes()
        checkPermissions()
        reloadAuditHistory()
        scheduleAutomaticUpdateCheck()

        self.aiAdvisor.onOpenAISettings = { [weak self] in
            self?.openSettings()
        }
    }

    var glassAppearance: GlassAppearance {
        GlassAppearance(
            isEnabled: glassEffectEnabled,
            transparencyPercent: glassTransparencyPercent,
            backdropPreset: glassBackdropPreset,
            backdropSeed: glassBackdropSeed
        )
    }

    func randomizeGlassBackdrop() {
        var next = Int.random(in: 1...999_999)
        if next == glassBackdropSeed {
            next = (glassBackdropSeed % 999_999) + 1
        }
        glassBackdropSeed = next
    }

    func setGlassTransparency(_ percent: Double) {
        let clamped = min(100, max(0, round(percent)))
        glassTransparencyPercent = clamped
        glassEffectEnabled = clamped > 0
    }

    func setGlassEffectEnabled(_ enabled: Bool) {
        glassEffectEnabled = enabled
        if enabled && glassTransparencyPercent <= 0 {
            glassTransparencyPercent = 65
        }
    }

    var currentAppVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return (v?.isEmpty == false) ? v! : "0.1.0"
    }

    var showCleanConfirmation: Bool {
        get { activeSheet == .cleanConfirmation }
        set {
            if newValue {
                deletionCompletedSummary = nil
                if !isCleaning { deletionProgressStore.progress = nil }
                activeSheet = .cleanConfirmation
            } else if activeSheet == .cleanConfirmation {
                activeSheet = nil
            }
        }
    }

    func openSettings() {
        if activeSheet != nil {
            activeSheet = nil
        }
        selectedTab = .settings
    }

    var showUpdateSheet: Bool {
        get { activeSheet == .update }
        set { activeSheet = newValue ? .update : nil }
    }

    var primaryVolume: VolumeInfo? {
        volumes.first(where: { $0.isRoot }) ?? volumes.first
    }

    var collectorTotalBytes: Int64 {
        collectorItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    var collectedIDs: Set<String> {
        Set(collectorItems.map { $0.id })
    }

    var totalHistoryBytesFreed: Int64 {
        auditEntries.filter { $0.succeeded }.reduce(Int64(0)) { $0 + $1.bytesFreed }
    }

    var fdaSettingsHint: String {
        permissionService.settingsNavigationHint
    }

    func refreshVolumes() {
        volumes = volumeService.listMountedVolumes()
    }

    func checkPermissions() {
        hasFullDiskAccess = permissionService.hasFullDiskAccess()
    }

    func openFDASettings() {
        NSWorkspace.shared.open(permissionService.fullDiskAccessSettingsURL)
    }

    func reloadAuditHistory() {
        auditEntries = auditStore.loadAll()
    }

    // MARK: - Auto Update
    private func scheduleAutomaticUpdateCheck() {
        guard autoCheckUpdates else { return }
        if let last = lastUpdateCheckDate, Date().timeIntervalSince(last) < 24 * 3600 {
            return
        }
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool) {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        if userInitiated {
            updateStatusMessage = nil
            updateErrorMessage = nil
        }

        let currentVersion = currentAppVersion
        Task {
            do {
                let outcome = try await updateService.checkForUpdates(currentVersion: currentVersion)
                self.isCheckingUpdates = false
                self.lastUpdateCheckDate = Date()

                switch outcome {
                case .updateAvailable(let info):
                    if !userInitiated && self.skippedUpdateVersion == info.tagName {
                        return
                    }
                    self.availableUpdate = info
                    self.updateStatusMessage = "发现新版本 \(info.tagName)"
                    if userInitiated {
                        self.activeSheet = .update
                    }

                case .upToDate:
                    self.availableUpdate = nil
                    if userInitiated {
                        self.updateStatusMessage = "当前已是最新版本 (v\(currentVersion))"
                    }
                }
            } catch {
                self.isCheckingUpdates = false
                if userInitiated {
                    self.updateStatusMessage = error.localizedDescription
                }
            }
        }
    }

    func skipAvailableUpdate() {
        if let tag = availableUpdate?.tagName {
            skippedUpdateVersion = tag
        }
        availableUpdate = nil
        if activeSheet == .update {
            activeSheet = nil
        }
    }

    func openReleasePageInBrowser() {
        let url = availableUpdate?.htmlURL ?? updateService.releasesPageURL
        NSWorkspace.shared.open(url)
    }

    func downloadAndInstallUpdate() {
        guard let release = availableUpdate, !isInstallingUpdate else { return }
        isInstallingUpdate = true
        updateProgressStore.progress = 0
        updateErrorMessage = nil
        updateProgressStore.installStatus = "准备下载更新..."

        Task {
            do {
                let result = try await updateInstaller.downloadAndInstall(release: release) { stage in
                    Task { @MainActor in
                        switch stage {
                        case .downloading(let progress):
                            self.updateProgressStore.progress = progress
                            self.updateProgressStore.installStatus = "正在下载安装包... \(Int(progress * 100))%"
                        case .verifyingChecksum:
                            self.updateProgressStore.progress = 1.0
                            self.updateProgressStore.installStatus = "正在校验 SHA-256 完整性..."
                        case .extracting:
                            self.updateProgressStore.installStatus = "正在解压并验证签名..."
                        case .installing:
                            self.updateProgressStore.installStatus = "正在替换应用并准备重启..."
                        }
                    }
                }

                self.isInstallingUpdate = false
                switch result {
                case .readyToTerminateForRelaunch:
                    self.updateProgressStore.installStatus = "更新已就绪，正在重启 DiskLens..."
                    if let terminate = self.onRequestTerminateForUpdate {
                        terminate()
                    } else {
                        NSApp.terminate(nil)
                    }
                case .savedToDownloads(let fileURL):
                    self.updateProgressStore.installStatus = "安装包已保存至「下载」：\(fileURL.lastPathComponent)"
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                }
            } catch {
                self.isInstallingUpdate = false
                self.updateErrorMessage = error.localizedDescription
                self.updateProgressStore.installStatus = nil
            }
        }
    }

    // MARK: - Disk Scan
    func startScan(url: URL? = nil) {
        let targetURL = (url ?? selectedScanURL).standardizedFileURL
        selectedScanURL = targetURL
        selectedTab = .analyzer

        activeCancellation?.cancel()
        let token = ScanCancellationToken()
        activeCancellation = token

        isScanning = true
        scanError = nil
        scanProgressStore.progress = ScanProgress(scannedBytes: 0, scannedFiles: 0, scannedDirectories: 0, currentPath: targetURL.path)
        hoverStateStore.hoveredNodeID = nil

        Task {
            do {
                let result = try await scanner.scan(rootURL: targetURL, cancellation: token) { progress in
                    Task { @MainActor in
                        self.scanProgressStore.progress = progress
                    }
                }
                self.snapshot = result
                self.focusedNodeID = 0
                self.isScanning = false
                self.activeCancellation = nil
            } catch is CancellationError {
                self.isScanning = false
                self.activeCancellation = nil
            } catch FastScannerError.cancelled {
                self.isScanning = false
                self.activeCancellation = nil
            } catch {
                self.scanError = error.localizedDescription
                self.isScanning = false
                self.activeCancellation = nil
            }
        }
    }

    func cancelScan() {
        activeCancellation?.cancel()
        isScanning = false
    }

    func chooseCustomFolderAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "扫描此目录"
        panel.message = "选择要分析磁盘空间占用的文件夹或宗卷"
        if panel.runModal() == .OK, let url = panel.url {
            startScan(url: url)
        }
    }

    // MARK: - Space Navigation
    func drillDown(to nodeID: NodeID) {
        guard let snapshot = snapshot,
              let node = snapshot.node(for: nodeID),
              node.isDirectory else { return }
        focusedNodeID = nodeID
        hoverStateStore.hoveredNodeID = nil
    }

    func drillUp() {
        guard let snapshot = snapshot,
              let current = snapshot.node(for: focusedNodeID),
              current.parentID >= 0 else { return }
        focusedNodeID = current.parentID
        hoverStateStore.hoveredNodeID = nil
    }

    func jumpToAncestor(_ nodeID: NodeID) {
        focusedNodeID = nodeID
        hoverStateStore.hoveredNodeID = nil
    }

    func showInFinder(nodeID: NodeID) {
        guard let snapshot = snapshot else { return }
        let url = snapshot.url(for: nodeID)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func quickLook(nodeID: NodeID) {
        guard let snapshot = snapshot else { return }
        let url = snapshot.url(for: nodeID)
        QuickLookController.shared.preview(url: url)
    }

    // MARK: - AI File & Folder Advisor
    func inspectWithAI(nodeID: NodeID, source: AIContextSource = .spaceAnalyzer) {
        guard let snapshot = snapshot,
              let target = aiAdvisor.buildTarget(
                from: snapshot,
                nodeID: nodeID,
                metric: sizeMetric,
                source: source
              ) else { return }
        aiAdvisor.inspect(target: target)
    }

    func inspectFocusedDirectoryWithAI() {
        guard snapshot != nil else {
            aiAdvisor.openPanel()
            return
        }
        inspectWithAI(nodeID: focusedNodeID, source: .spaceAnalyzer)
    }

    func inspectWithAI(candidate: CleanCandidate) {
        let target = aiAdvisor.buildTarget(
            url: candidate.url,
            collectorID: "junk:\(candidate.id)",
            displayName: candidate.title,
            subtitle: candidate.subtitle,
            sizeBytes: candidate.sizeBytes,
            deleteContentsOnly: candidate.deleteContentsOnly,
            source: .smartClean,
            extraHint: "智能清理分类：\(candidate.category.title)（共 \(candidate.itemCount) 项）"
        )
        aiAdvisor.inspect(target: target)
    }

    func inspectWithAI(devItem: DeveloperCleanItem) {
        var hints: [String] = [
            "开发者清理分类：\(devItem.category.title)",
            "工具链：\(devItem.toolchainTag)",
            "重建说明：\(devItem.rebuildHint)"
        ]
        if let days = devItem.inactiveDays {
            hints.append("最近活跃：\(days) 天前")
        }
        if let cmd = devItem.recommendedCommand {
            hints.append("推荐命令：\(cmd.displayCommand)")
        }
        let target = aiAdvisor.buildTarget(
            url: devItem.url,
            collectorID: "dev:\(devItem.id)",
            displayName: devItem.title,
            subtitle: devItem.subtitle,
            sizeBytes: devItem.sizeBytes,
            deleteContentsOnly: devItem.deleteContentsOnly,
            source: .developerClean,
            inferredAppName: devItem.toolchainTag,
            extraHint: hints.joined(separator: "；")
        )
        aiAdvisor.inspect(target: target)
    }

    func inspectWithAI(duplicate: DuplicateFileEntry) {
        let target = aiAdvisor.buildTarget(
            url: duplicate.url,
            collectorID: "dup:\(duplicate.url.path)",
            displayName: "\(duplicate.name)（重复副本）",
            subtitle: duplicate.url.path,
            sizeBytes: duplicate.sizeBytes,
            deleteContentsOnly: false,
            source: .duplicates,
            extraHint: duplicate.isRecommendedToKeep ? "系统建议保留此副本" : "已通过 SHA-256 验证存在完全一致的副本"
        )
        aiAdvisor.inspect(target: target)
    }

    func inspectWithAI(app: InstalledAppRecord, item: AppAssociatedItem) {
        let target = aiAdvisor.buildTarget(
            url: item.url,
            collectorID: "appitem:\(item.url.path)",
            displayName: "\(app.name) · \(item.kind.displayName)",
            subtitle: item.url.path,
            sizeBytes: item.sizeBytes,
            deleteContentsOnly: false,
            isRunningAppWarning: app.isRunning,
            source: .installedApp,
            inferredAppName: "\(app.name) (\(app.bundleIdentifier))",
            extraHint: "已安装应用的关联数据（类型：\(item.kind.displayName)）"
        )
        aiAdvisor.inspect(target: target)
    }

    func inspectWithAI(orphanGroup: OrphanLeftoverGroup) {
        guard let primaryItem = orphanGroup.items.max(by: { $0.sizeBytes < $1.sizeBytes }) else { return }
        let pathsSummary = orphanGroup.items.prefix(5).map { $0.url.lastPathComponent }.joined(separator: ", ")
        let target = aiAdvisor.buildTarget(
            url: primaryItem.url,
            collectorID: "orphan:\(primaryItem.url.path)",
            displayName: "\(orphanGroup.inferredAppName) 残留 · \(primaryItem.kind.displayName)",
            subtitle: primaryItem.url.path,
            sizeBytes: primaryItem.sizeBytes,
            deleteContentsOnly: false,
            source: .orphanLeftover,
            inferredAppName: "\(orphanGroup.inferredAppName) (\(orphanGroup.bundleIdentifier))",
            extraHint: "疑似已卸载应用的孤儿残留（该组共 \(orphanGroup.items.count) 项，主要包含：\(pathsSummary)）"
        )
        aiAdvisor.inspect(target: target)
    }

    func inspectWithAI(orphanItem: AppAssociatedItem, group: OrphanLeftoverGroup) {
        let target = aiAdvisor.buildTarget(
            url: orphanItem.url,
            collectorID: "orphan:\(orphanItem.url.path)",
            displayName: "\(group.inferredAppName) 残留 · \(orphanItem.kind.displayName)",
            subtitle: orphanItem.url.path,
            sizeBytes: orphanItem.sizeBytes,
            deleteContentsOnly: false,
            source: .orphanLeftover,
            inferredAppName: "\(group.inferredAppName) (\(group.bundleIdentifier))",
            extraHint: "疑似已卸载应用的孤儿残留项（类型：\(orphanItem.kind.displayName)）"
        )
        aiAdvisor.inspect(target: target)
    }

    func inspectWithAI(collectorItem: CollectorItem) {
        if activeSheet == .cleanConfirmation {
            activeSheet = nil
        }
        let target = aiAdvisor.buildTarget(
            url: collectorItem.url,
            collectorID: collectorItem.id,
            displayName: collectorItem.displayName,
            subtitle: collectorItem.subtitle,
            sizeBytes: collectorItem.sizeBytes,
            deleteContentsOnly: collectorItem.deleteContentsOnly,
            isRunningAppWarning: collectorItem.isRunningAppWarning,
            source: .collector,
            extraHint: "用户已加入待清理篮子，正在执行删除前二次确认"
        )
        aiAdvisor.inspect(target: target)
    }

    func isInspectionTargetCollected(_ target: AIInspectionTarget) -> Bool {
        if collectedIDs.contains(target.collectorID) {
            return true
        }
        let targetPath = target.url.standardizedFileURL.path
        return collectorItems.contains { $0.url.standardizedFileURL.path == targetPath }
    }

    func toggleCollectInspectionTarget(_ target: AIInspectionTarget) {
        guard target.canBeCollected else { return }
        let targetPath = target.url.standardizedFileURL.path
        if let idx = collectorItems.firstIndex(where: {
            $0.id == target.collectorID || $0.url.standardizedFileURL.path == targetPath
        }) {
            collectorItems.remove(at: idx)
        } else {
            collectorItems.append(CollectorItem(
                id: target.collectorID,
                displayName: target.displayName,
                subtitle: target.subtitle,
                url: target.url,
                sizeBytes: target.sizeBytes,
                riskLevel: target.riskLevel,
                deleteContentsOnly: target.deleteContentsOnly,
                isRunningAppWarning: target.isRunningAppWarning,
                source: CollectorSource(aiContextSource: target.context.source)
            ))
        }
    }

    // MARK: - Smart Clean
    func scanJunk() {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        Task {
            let results = await junkScanner.scanAll()
            self.junkCandidates = results
            self.hasCompletedJunkScan = true
            self.isScanningJunk = false
        }
    }

    func selectAllSafeJunk() {
        let safeCandidates = junkCandidates.filter {
            $0.riskLevel == .safe && $0.category != .advancedDeveloper
        }
        for candidate in safeCandidates {
            let itemID = "junk:\(candidate.id)"
            if !collectorItems.contains(where: { $0.id == itemID }) {
                collectorItems.append(CollectorItem(
                    id: itemID,
                    displayName: candidate.title,
                    subtitle: candidate.subtitle,
                    url: candidate.url,
                    sizeBytes: candidate.sizeBytes,
                    riskLevel: candidate.riskLevel,
                    deleteContentsOnly: candidate.deleteContentsOnly,
                    source: .smartClean
                ))
            }
        }
    }

    // MARK: - Developer Clean
    func startDeveloperScan() {
        developerCancellation?.cancel()
        let token = ScanCancellationToken()
        developerCancellation = token

        isScanningDeveloper = true
        developerError = nil
        developerProgressStore.progress = DeveloperScanProgress(
            phase: "正在准备开发者清理扫描...",
            currentPath: "",
            discoveredCount: 0,
            discoveredBytes: 0
        )

        let roots = developerWorkspaceRoots
        Task {
            do {
                let result = try await developerScanner.scanAll(
                    workspaceRoots: roots,
                    cancellation: token
                ) { progress in
                    Task { @MainActor in
                        guard self.isScanningDeveloper else { return }
                        self.developerProgressStore.progress = progress
                    }
                }
                self.developerScanResult = result
                self.isScanningDeveloper = false
                self.developerCancellation = nil
            } catch is CancellationError {
                self.isScanningDeveloper = false
                self.developerCancellation = nil
            } catch FastScannerError.cancelled {
                self.isScanningDeveloper = false
                self.developerCancellation = nil
            } catch {
                self.developerError = error.localizedDescription
                self.isScanningDeveloper = false
                self.developerCancellation = nil
            }
        }
    }

    func cancelDeveloperScan() {
        developerCancellation?.cancel()
        isScanningDeveloper = false
    }

    func addDeveloperWorkspaceRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加代码目录"
        panel.message = "选择存放代码仓库的文件夹，DiskLens 将仅扫描其中的依赖与构建产物（自动保护源码与 .git）"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let combined = developerWorkspaceRoots + panel.urls
            developerWorkspaceRoots = DeveloperCleanScanner.deduplicateWorkspaceRoots(combined)
            if developerScanResult != nil {
                startDeveloperScan()
            }
        }
    }

    func removeDeveloperWorkspaceRoot(_ url: URL) {
        let targetPath = url.standardizedFileURL.path
        developerWorkspaceRoots.removeAll { $0.standardizedFileURL.path == targetPath }
        if developerScanResult != nil {
            startDeveloperScan()
        }
    }

    func resetDeveloperWorkspaceRootsToDefault() {
        developerWorkspaceRoots = DeveloperCleanScanner.defaultWorkspaceRoots()
        if developerScanResult != nil {
            startDeveloperScan()
        }
    }

    func filteredDeveloperGroups() -> [DeveloperCleanGroup] {
        guard let result = developerScanResult else { return [] }
        let query = developerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let categoryFiltered: [DeveloperCleanGroup]
        if let targetCategory = developerFilterTab.category {
            guard targetCategory != .projectArtifacts else { return [] }
            categoryFiltered = result.groups.filter { $0.category == targetCategory }
        } else {
            categoryFiltered = result.groups
        }

        guard !query.isEmpty else { return categoryFiltered }

        return categoryFiltered.compactMap { group in
            let groupMatches = group.title.lowercased().contains(query)
                || group.toolchainTag.lowercased().contains(query)
                || group.description.lowercased().contains(query)
            if groupMatches {
                return group
            }
            let matchingItems = group.items.filter { item in
                item.title.lowercased().contains(query)
                    || item.subtitle.lowercased().contains(query)
                    || item.toolchainTag.lowercased().contains(query)
            }
            guard !matchingItems.isEmpty else { return nil }
            return DeveloperCleanGroup(
                id: group.id,
                category: group.category,
                title: group.title,
                description: group.description,
                toolchainTag: group.toolchainTag,
                items: matchingItems,
                recommendedCommand: group.recommendedCommand
            )
        }
    }

    func availableProjectToolchains() -> [String] {
        guard let artifacts = developerScanResult?.projectArtifacts else { return [] }
        return Array(Set(artifacts.map { $0.toolchainTag })).sorted()
    }

    func filteredProjectArtifacts() -> [DeveloperCleanItem] {
        guard let artifacts = developerScanResult?.projectArtifacts else { return [] }
        let query = developerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let minDays = developerDormancyFilter.rawValue

        return artifacts.filter { item in
            if minDays > 0 {
                guard let days = item.inactiveDays, days >= minDays else { return false }
            }
            if let tag = developerToolchainFilter, !tag.isEmpty, item.toolchainTag != tag {
                return false
            }
            if !query.isEmpty {
                let matches = item.title.lowercased().contains(query)
                    || item.subtitle.lowercased().contains(query)
                    || item.toolchainTag.lowercased().contains(query)
                    || (item.projectName?.lowercased().contains(query) ?? false)
                if !matches { return false }
            }
            return true
        }
    }

    func isCollected(devItem: DeveloperCleanItem) -> Bool {
        let itemID = "dev:\(devItem.id)"
        if collectedIDs.contains(itemID) { return true }
        let targetPath = devItem.url.standardizedFileURL.path
        return collectorItems.contains { $0.url.standardizedFileURL.path == targetPath }
    }

    func toggleCollector(devItem: DeveloperCleanItem) {
        guard devItem.canAddToCollector, devItem.riskLevel != .protected else { return }
        let itemID = "dev:\(devItem.id)"
        let targetPath = devItem.url.standardizedFileURL.path
        if let idx = collectorItems.firstIndex(where: {
            $0.id == itemID || $0.url.standardizedFileURL.path == targetPath
        }) {
            collectorItems.remove(at: idx)
        } else {
            collectorItems.append(CollectorItem(
                id: itemID,
                displayName: devItem.title,
                subtitle: devItem.subtitle,
                url: devItem.url,
                sizeBytes: devItem.sizeBytes,
                riskLevel: devItem.riskLevel,
                deleteContentsOnly: devItem.deleteContentsOnly,
                source: .developerClean
            ))
        }
    }

    func selectAllSafeDeveloperItems() {
        guard let result = developerScanResult else { return }
        let safeItems = result.groups.flatMap { $0.items }.filter {
            $0.riskLevel == .safe && $0.canAddToCollector
        }
        appendDeveloperItemsToCollector(safeItems)
    }

    func selectAllSafeInGroup(_ group: DeveloperCleanGroup) {
        let safeItems = group.items.filter { $0.riskLevel == .safe && $0.canAddToCollector }
        appendDeveloperItemsToCollector(safeItems)
    }

    func selectFilteredProjectArtifacts() {
        let items = filteredProjectArtifacts().filter { $0.canAddToCollector && $0.riskLevel != .protected }
        appendDeveloperItemsToCollector(items)
    }

    private func appendDeveloperItemsToCollector(_ items: [DeveloperCleanItem]) {
        for item in items {
            let itemID = "dev:\(item.id)"
            let targetPath = item.url.standardizedFileURL.path
            if !collectorItems.contains(where: { $0.id == itemID || $0.url.standardizedFileURL.path == targetPath }) {
                collectorItems.append(CollectorItem(
                    id: itemID,
                    displayName: item.title,
                    subtitle: item.subtitle,
                    url: item.url,
                    sizeBytes: item.sizeBytes,
                    riskLevel: item.riskLevel,
                    deleteContentsOnly: item.deleteContentsOnly,
                    source: .developerClean
                ))
            }
        }
    }

    func copyDeveloperCommand(_ command: DeveloperCLICommand) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(command.displayCommand, forType: .string)
        lastCleanBanner = "已复制命令到剪贴板：\(command.displayCommand)"
    }

    func runSafeDeveloperCommand(_ command: DeveloperCLICommand) {
        guard let commandID = command.executableID, runningCLICommandID == nil else { return }
        runningCLICommandID = commandID
        cliCommandErrors[commandID] = nil

        Task {
            do {
                let result = try await developerCLIRunner.run(commandID: commandID)
                self.runningCLICommandID = nil
                self.cliCommandResults[commandID] = result
                if result.succeeded {
                    self.lastCleanBanner = "命令已执行：\(result.displayCommand)"
                    self.refreshVolumes()
                    self.startDeveloperScan()
                } else {
                    self.cliCommandErrors[commandID] = "命令返回退出码 \(result.exitCode)"
                }
            } catch {
                self.runningCLICommandID = nil
                self.cliCommandErrors[commandID] = error.localizedDescription
            }
        }
    }

    // MARK: - Duplicate Finder
    func startDuplicateScan(url: URL? = nil) {
        let target = (url ?? duplicateRootURL).standardizedFileURL
        duplicateRootURL = target

        duplicateCancellation?.cancel()
        let token = ScanCancellationToken()
        duplicateCancellation = token

        isScanningDuplicates = true
        hasCompletedDuplicateScan = false
        duplicateError = nil
        duplicateProgressStore.progress = nil
        let minBytes = duplicateMinBytes

        Task {
            do {
                let groups = try await duplicateFinder.findDuplicates(
                    in: target,
                    minFileBytes: minBytes,
                    cancellation: token
                ) { progress in
                    Task { @MainActor in
                        self.duplicateProgressStore.progress = progress
                    }
                }
                self.duplicateGroups = groups
                self.hasCompletedDuplicateScan = true
                self.isScanningDuplicates = false
                self.duplicateCancellation = nil
            } catch is CancellationError {
                self.isScanningDuplicates = false
                self.duplicateCancellation = nil
            } catch FastScannerError.cancelled {
                self.isScanningDuplicates = false
                self.duplicateCancellation = nil
            } catch {
                self.duplicateError = error.localizedDescription
                self.isScanningDuplicates = false
                self.duplicateCancellation = nil
            }
        }
    }

    func cancelDuplicateScan() {
        duplicateCancellation?.cancel()
        isScanningDuplicates = false
    }

    func chooseDuplicateFolderAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "查重此目录"
        panel.message = "选择要扫描重复文件的目录"
        if panel.runModal() == .OK, let url = panel.url {
            startDuplicateScan(url: url)
        }
    }

    func isDuplicateCollected(_ entry: DuplicateFileEntry) -> Bool {
        collectedIDs.contains("dup:\(entry.url.path)")
    }

    func toggleCollectDuplicate(_ entry: DuplicateFileEntry) {
        let risk = safetyGuard.classify(url: entry.url)
        guard risk != .protected else { return }

        let itemID = "dup:\(entry.url.path)"
        if let idx = collectorItems.firstIndex(where: { $0.id == itemID }) {
            collectorItems.remove(at: idx)
        } else {
            collectorItems.append(CollectorItem(
                id: itemID,
                displayName: "\(entry.name)（重复副本）",
                subtitle: entry.url.path,
                url: entry.url,
                sizeBytes: entry.sizeBytes,
                riskLevel: risk,
                deleteContentsOnly: false,
                source: .duplicates
            ))
        }
    }

    func selectRedundantDuplicatesKeepOne() {
        for group in duplicateGroups {
            let uncollectedCount = group.files.filter { !isDuplicateCollected($0) }.count
            guard uncollectedCount > 1 else { continue }

            // Always keep the recommended copy (or the first copy if none flagged)
            let keeperID = group.files.first(where: { $0.isRecommendedToKeep })?.id ?? group.files.first?.id
            for entry in group.files where entry.id != keeperID {
                let risk = safetyGuard.classify(url: entry.url)
                guard risk != .protected else { continue }
                let itemID = "dup:\(entry.url.path)"
                if !collectorItems.contains(where: { $0.id == itemID }) {
                    collectorItems.append(CollectorItem(
                        id: itemID,
                        displayName: "\(entry.name)（重复副本）",
                        subtitle: entry.url.path,
                        url: entry.url,
                        sizeBytes: entry.sizeBytes,
                        riskLevel: risk,
                        deleteContentsOnly: false,
                        source: .duplicates
                    ))
                }
            }
        }
    }

    // MARK: - Apps & Leftovers
    func scanApps() {
        guard !isScanningApps else { return }
        isScanningApps = true
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        Task {
            let result = await appInventoryScanner.scan(runningBundleIDs: runningIDs)
            self.installedApps = result.installedApps
            self.orphanLeftovers = result.orphanLeftovers
            self.hasCompletedAppsScan = true
            self.isScanningApps = false
        }
    }

    func filteredInstalledApps() -> [InstalledAppRecord] {
        let query = appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = query.isEmpty ? installedApps : installedApps.filter {
            $0.name.lowercased().contains(query) || $0.bundleIdentifier.lowercased().contains(query)
        }
        switch appSortOrder {
        case .sizeDesc:
            return filtered.sorted { $0.totalBytes > $1.totalBytes }
        case .nameAsc:
            return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func filteredOrphanLeftovers() -> [OrphanLeftoverGroup] {
        let query = appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return orphanLeftovers }
        return orphanLeftovers.filter {
            $0.inferredAppName.lowercased().contains(query) || $0.bundleIdentifier.lowercased().contains(query)
        }
    }

    func isFullAppCollected(_ app: InstalledAppRecord) -> Bool {
        collectedIDs.contains("app:\(app.bundleURL.path)")
    }

    func toggleCollectFullApp(_ app: InstalledAppRecord) {
        guard !app.isProtectedSystemApp else { return }
        let bundleItemID = "app:\(app.bundleURL.path)"
        let associatedIDs = Set(app.associatedItems.map { "appitem:\($0.url.path)" })

        if isFullAppCollected(app) {
            collectorItems.removeAll { $0.id == bundleItemID || associatedIDs.contains($0.id) }
        } else {
            if !collectorItems.contains(where: { $0.id == bundleItemID }) {
                collectorItems.append(CollectorItem(
                    id: bundleItemID,
                    displayName: "\(app.name).app（应用本体）",
                    subtitle: app.bundleURL.path,
                    url: app.bundleURL,
                    sizeBytes: app.appBundleBytes,
                    riskLevel: .review,
                    deleteContentsOnly: false,
                    isRunningAppWarning: app.isRunning,
                    source: .apps
                ))
            }
            for item in app.associatedItems {
                let itemID = "appitem:\(item.url.path)"
                if !collectorItems.contains(where: { $0.id == itemID }) {
                    collectorItems.append(CollectorItem(
                        id: itemID,
                        displayName: "\(app.name) · \(item.kind.displayName)",
                        subtitle: item.url.path,
                        url: item.url,
                        sizeBytes: item.sizeBytes,
                        riskLevel: .review,
                        deleteContentsOnly: false,
                        isRunningAppWarning: app.isRunning,
                        source: .apps
                    ))
                }
            }
        }
    }

    func isAppAssociatedItemCollected(_ item: AppAssociatedItem) -> Bool {
        collectedIDs.contains("appitem:\(item.url.path)")
    }

    func toggleCollectAppItem(app: InstalledAppRecord, item: AppAssociatedItem) {
        let itemID = "appitem:\(item.url.path)"
        if let idx = collectorItems.firstIndex(where: { $0.id == itemID }) {
            collectorItems.remove(at: idx)
        } else {
            collectorItems.append(CollectorItem(
                id: itemID,
                displayName: "\(app.name) · \(item.kind.displayName)",
                subtitle: item.url.path,
                url: item.url,
                sizeBytes: item.sizeBytes,
                riskLevel: .review,
                deleteContentsOnly: false,
                isRunningAppWarning: app.isRunning,
                source: .apps
            ))
        }
    }

    func isOrphanGroupCollected(_ group: OrphanLeftoverGroup) -> Bool {
        guard !group.items.isEmpty else { return false }
        return group.items.allSatisfy { collectedIDs.contains("orphan:\($0.url.path)") }
    }

    func toggleCollectOrphanGroup(_ group: OrphanLeftoverGroup) {
        let groupIDs = Set(group.items.map { "orphan:\($0.url.path)" })
        if isOrphanGroupCollected(group) {
            collectorItems.removeAll { groupIDs.contains($0.id) }
        } else {
            for item in group.items {
                let itemID = "orphan:\(item.url.path)"
                if !collectorItems.contains(where: { $0.id == itemID }) {
                    collectorItems.append(CollectorItem(
                        id: itemID,
                        displayName: "\(group.inferredAppName) 残留 · \(item.kind.displayName)",
                        subtitle: item.url.path,
                        url: item.url,
                        sizeBytes: item.sizeBytes,
                        riskLevel: .review,
                        deleteContentsOnly: false,
                        source: .orphanLeftover
                    ))
                }
            }
        }
    }

    // MARK: - Collector Management
    func toggleCollector(nodeID: NodeID, source: CollectorSource = .spaceAnalyzer) {
        guard let snapshot = snapshot, let node = snapshot.node(for: nodeID) else { return }
        let url = snapshot.url(for: nodeID)
        let risk = safetyGuard.classify(url: url)
        guard risk != .protected else { return }

        let itemID = "node:\(nodeID)"
        if let idx = collectorItems.firstIndex(where: { $0.id == itemID }) {
            collectorItems.remove(at: idx)
        } else {
            let item = CollectorItem(
                id: itemID,
                displayName: node.name,
                subtitle: url.path,
                url: url,
                sizeBytes: node.size(using: sizeMetric),
                riskLevel: risk,
                deleteContentsOnly: false,
                source: source
            )
            collectorItems.append(item)
        }
    }

    func toggleCollector(candidate: CleanCandidate) {
        guard candidate.riskLevel != .protected else { return }
        let itemID = "junk:\(candidate.id)"
        if let idx = collectorItems.firstIndex(where: { $0.id == itemID }) {
            collectorItems.remove(at: idx)
        } else {
            let item = CollectorItem(
                id: itemID,
                displayName: candidate.title,
                subtitle: candidate.subtitle,
                url: candidate.url,
                sizeBytes: candidate.sizeBytes,
                riskLevel: candidate.riskLevel,
                deleteContentsOnly: candidate.deleteContentsOnly,
                source: .smartClean
            )
            collectorItems.append(item)
        }
    }

    func isCollected(candidate: CleanCandidate) -> Bool {
        collectedIDs.contains("junk:\(candidate.id)")
    }

    func isCollected(nodeID: NodeID) -> Bool {
        collectedIDs.contains("node:\(nodeID)")
    }

    func toggleCollectorDrawer() {
        if isCollectorDrawerExpanded {
            isCollectorDrawerExpanded = false
        } else if !collectorItems.isEmpty && !isCleaning {
            isCollectorDrawerExpanded = true
        }
    }

    func removeCollectorItem(id: String) {
        collectorItems.removeAll { $0.id == id }
    }

    func revealCollectorItemInFinder(_ item: CollectorItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func quickLookCollectorItem(_ item: CollectorItem) {
        QuickLookController.shared.preview(url: item.url)
    }

    func clearCollector() {
        isCollectorDrawerExpanded = false
        collectorItems.removeAll()
    }

    func cancelClean() {
        deletionCancellation?.cancel()
    }

    func executeClean(permanent: Bool) {
        guard !collectorItems.isEmpty, !isCleaning else { return }

        isCollectorDrawerExpanded = false
        let cancelToken = ScanCancellationToken()
        deletionCancellation = cancelToken
        isCleaning = true
        deletionCompletedSummary = nil

        let itemsToDelete = collectorItems
        let totalEst = itemsToDelete.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let mode: DeletionMode = permanent ? .permanent : .trash
        let metric = sizeMetric
        deletionProgressStore.progress = DeletionProgress(
            phase: permanent ? .preparing : .deleting,
            mode: mode,
            completedItems: 0,
            totalItems: itemsToDelete.count,
            completedUnits: 0,
            totalUnits: permanent ? 0 : itemsToDelete.count,
            isFileGranularity: permanent,
            currentItemName: permanent ? "正在统计待删除文件..." : (itemsToDelete.first?.displayName ?? ""),
            currentItemDetail: "",
            bytesFreedSoFar: 0,
            totalEstimatedBytes: totalEst
        )

        Task.detached(priority: .userInitiated) { [deletionService] in
            let targets = itemsToDelete.map {
                DeletionTarget(
                    url: $0.url,
                    displayName: $0.displayName,
                    estimatedBytes: $0.sizeBytes,
                    deleteContentsOnly: $0.deleteContentsOnly
                )
            }
            let summary = deletionService.delete(
                targets: targets,
                mode: mode,
                sizeMetric: metric,
                isCancelled: { cancelToken.isCancelled },
                onProgress: { progress in
                    Task { @MainActor in
                        guard self.isCleaning else { return }
                        self.deletionProgressStore.progress = progress
                    }
                }
            )

            await MainActor.run {
                self.isCleaning = false
                self.deletionCancellation = nil

                let freedText = ByteFormatting.format(summary.totalBytesFreed)
                let summaryText: String
                if permanent && summary.deletedFileCount > 0 {
                    let countStr = NumberFormatter.localizedString(
                        from: NSNumber(value: summary.deletedFileCount),
                        number: .decimal
                    )
                    if summary.cancelled {
                        summaryText = "已中止清理：已删除 \(countStr) 个文件，释放约 \(freedText)"
                    } else if summary.failedItems.isEmpty {
                        summaryText = "彻底删除完成：已删除 \(countStr) 个文件，释放约 \(freedText)"
                    } else {
                        summaryText = "已删除 \(countStr) 个文件（释放 \(freedText)），\(summary.failedItems.count) 项因权限或占用跳过"
                    }
                } else {
                    if summary.cancelled {
                        summaryText = "已中止清理：已完成 \(summary.succeededCount) 项，释放约 \(freedText)"
                    } else if summary.failedItems.isEmpty {
                        summaryText = "清理完成：已处理 \(summary.succeededCount) 项，释放约 \(freedText)"
                    } else {
                        summaryText = "已完成 \(summary.succeededCount) 项（释放 \(freedText)），\(summary.failedItems.count) 项因权限或占用跳过"
                    }
                }

                self.lastCleanBanner = summaryText
                self.deletionCompletedSummary = summaryText

                let succeededPathSet = Set(summary.succeededPaths)
                let succeededContentDirSet = Set(summary.succeededContentDirectoryPaths)

                // 1. Update collector items accurately
                if !summary.cancelled && summary.failedItems.isEmpty {
                    self.collectorItems.removeAll()
                } else if !succeededPathSet.isEmpty || !succeededContentDirSet.isEmpty {
                    self.collectorItems.removeAll { item in
                        let std = item.url.standardizedFileURL.path
                        return succeededPathSet.contains(std) || succeededContentDirSet.contains(std)
                    }
                }

                // 2. Instant in-memory FileTreeSnapshot pruning & roll-up (updates Sunburst, Treemap, OutlineView, LargeFiles)
                if let currentSnapshot = self.snapshot,
                   (!succeededPathSet.isEmpty || !succeededContentDirSet.isEmpty) {
                    let previousFocusedURL = currentSnapshot.url(for: self.focusedNodeID)
                    let prunedSnapshot = currentSnapshot.pruning(
                        deletedPaths: succeededPathSet,
                        deletedContentDirectoryPaths: succeededContentDirSet
                    )
                    self.snapshot = prunedSnapshot
                    self.hoverStateStore.hoveredNodeID = nil

                    var cursorURL = previousFocusedURL
                    var restoredID: NodeID?
                    while restoredID == nil {
                        restoredID = prunedSnapshot.nodeID(forPath: cursorURL.path)
                        if restoredID != nil || cursorURL.path == prunedSnapshot.rootURL.path || cursorURL.path == "/" {
                            break
                        }
                        cursorURL = cursorURL.deletingLastPathComponent()
                    }
                    self.focusedNodeID = restoredID ?? 0
                }

                // 3. Instant DuplicateGroups pruning (across any tab)
                if !self.duplicateGroups.isEmpty && (!succeededPathSet.isEmpty || !succeededContentDirSet.isEmpty) {
                    self.duplicateGroups = self.duplicateGroups.compactMap { group in
                        let remaining = group.files.filter { entry in
                            let path = entry.url.standardizedFileURL.path
                            if succeededPathSet.contains(path) { return false }
                            for dir in succeededContentDirSet {
                                let prefix = dir == "/" ? "/" : dir + "/"
                                if path.hasPrefix(prefix) { return false }
                            }
                            return FileManager.default.fileExists(atPath: path)
                        }
                        guard remaining.count >= 2 else { return nil }
                        let normalized = remaining.enumerated().map { idx, item in
                            DuplicateFileEntry(
                                url: item.url,
                                name: item.name,
                                sizeBytes: item.sizeBytes,
                                modificationDate: item.modificationDate,
                                isRecommendedToKeep: idx == 0
                            )
                        }
                        return DuplicateGroup(id: group.id, fileSizeBytes: group.fileSizeBytes, files: normalized)
                    }
                }

                // 4. Refresh audit history & volume capacities (plus delayed APFS reclamation poll)
                self.reloadAuditHistory()
                self.refreshVolumes()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    self.refreshVolumes()
                }

                // 5. Refresh Smart Clean, Developer Clean & Apps inventories when populated or active
                let hadAppOrOrphan = itemsToDelete.contains {
                    $0.id.hasPrefix("app:") || $0.id.hasPrefix("appitem:") || $0.id.hasPrefix("orphan:")
                }
                let hadDevItem = itemsToDelete.contains {
                    $0.source == .developerClean || $0.id.hasPrefix("dev:")
                }
                if self.selectedTab == .smartClean || !self.junkCandidates.isEmpty {
                    self.scanJunk()
                }
                if self.selectedTab == .developerClean || hadDevItem || self.developerScanResult != nil {
                    self.startDeveloperScan()
                }
                if self.selectedTab == .apps || hadAppOrOrphan || (!self.installedApps.isEmpty && !succeededPathSet.isEmpty) {
                    self.scanApps()
                }

                // Auto-dismiss confirmation sheet after a short moment so user sees completion checkmark
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 750_000_000)
                    if self.activeSheet == .cleanConfirmation && !self.isCleaning {
                        self.activeSheet = nil
                    }
                }
            }
        }
    }

    // MARK: - Large Files Query
    func filteredLargeFiles() -> [FileNode] {
        guard let snapshot = snapshot else { return [] }
        let baseMin: Int64
        switch largeFileFilter {
        case .gt500MB: baseMin = 500_000_000
        case .gt1GB: baseMin = 1_000_000_000
        default: baseMin = 100_000_000
        }

        let candidates = snapshot.topLargeFiles(limit: 300, minBytes: baseMin, metric: sizeMetric)
        let sixMonthsAgo = Date().timeIntervalSince1970 - (180 * 24 * 3600)
        let videoExts: Set<String> = ["mov", "mp4", "mkv", "avi", "m4v", "prores"]
        let installerExts: Set<String> = ["dmg", "pkg", "iso", "app"]
        let archiveExts: Set<String> = ["zip", "tar", "gz", "rar", "7z", "xz"]

        return candidates.filter { node in
            let ext = (node.name as NSString).pathExtension.lowercased()
            switch largeFileFilter {
            case .all, .gt100MB, .gt500MB, .gt1GB:
                return true
            case .old6Months:
                return node.accessDate > 0 && node.accessDate <= sixMonthsAgo
            case .video:
                return videoExts.contains(ext)
            case .installer:
                return installerExts.contains(ext)
            case .archive:
                return archiveExts.contains(ext)
            }
        }
    }
}
