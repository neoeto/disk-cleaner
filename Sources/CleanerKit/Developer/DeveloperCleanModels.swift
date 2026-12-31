import Foundation

public enum DeveloperCleanCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleXcode
    case packageAndIDE
    case projectArtifacts
    case containersAndAI

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleXcode: return "Apple / Xcode"
        case .packageAndIDE: return "包管理与 IDE"
        case .projectArtifacts: return "项目构建产物"
        case .containersAndAI: return "容器与 AI 模型"
        }
    }

    public var description: String {
        switch self {
        case .appleXcode:
            return "Xcode 编译缓存、归档、设备符号、模拟器与 SwiftPM/CocoaPods 缓存，支持按项目或系统版本精细清理。"
        case .packageAndIDE:
            return "各语言包管理器（npm/pnpm/pip/uv/Cargo/Go/Gradle/Homebrew）与主流 IDE 缓存，清理后可自动重建。"
        case .projectArtifacts:
            return "本地代码工作区中的依赖与构建产物（node_modules、target、.build、.venv 等），严格校验项目清单并保护源码与 .git。"
        case .containersAndAI:
            return "Docker/OrbStack 虚拟磁盘与 Ollama/HuggingFace/LM Studio 本地大模型占盘识别与安全清理引导。"
        }
    }

    public var systemImage: String {
        switch self {
        case .appleXcode: return "hammer"
        case .packageAndIDE: return "shippingbox"
        case .projectArtifacts: return "chevron.left.slash.chevron.right"
        case .containersAndAI: return "cpu"
        }
    }
}

/// Strictly allowlisted safe maintenance commands that may be executed directly via `Process`
/// (without shell interpolation).
public enum DeveloperCLICommandID: String, Codable, Hashable, Sendable {
    case xcrunDeleteUnavailableSimulators
    case brewCleanup
    case pnpmStorePrune
    case npmCacheClean
    case goCleanCache
}

public struct DeveloperCLICommand: Hashable, Codable, Sendable {
    /// Non-nil only for explicitly allowlisted safe commands that support direct one-click execution.
    public let executableID: DeveloperCLICommandID?
    public let title: String
    public let displayCommand: String
    public let safetyNote: String

    public var allowDirectRun: Bool {
        executableID != nil
    }

    public init(
        executableID: DeveloperCLICommandID? = nil,
        title: String,
        displayCommand: String,
        safetyNote: String
    ) {
        self.executableID = executableID
        self.title = title
        self.displayCommand = displayCommand
        self.safetyNote = safetyNote
    }
}

public struct DeveloperCLIRunResult: Equatable, Sendable {
    public let commandID: DeveloperCLICommandID
    public let displayCommand: String
    public let succeeded: Bool
    public let exitCode: Int32
    public let output: String
    public let durationSeconds: Double

    public init(
        commandID: DeveloperCLICommandID,
        displayCommand: String,
        succeeded: Bool,
        exitCode: Int32,
        output: String,
        durationSeconds: Double
    ) {
        self.commandID = commandID
        self.displayCommand = displayCommand
        self.succeeded = succeeded
        self.exitCode = exitCode
        self.output = output
        self.durationSeconds = durationSeconds
    }
}

public enum ProjectArtifactKind: String, CaseIterable, Codable, Sendable {
    case nodeModules
    case rustTarget
    case mavenTarget
    case swiftBuild
    case gradleBuild
    case frontendBuild
    case pythonVenv
    case pythonCache
    case cocoaPods
    case flutterBuild
    case zigCache

    public var toolchainTag: String {
        switch self {
        case .nodeModules, .frontendBuild: return "Node.js"
        case .rustTarget: return "Rust"
        case .mavenTarget: return "Maven"
        case .swiftBuild: return "Swift"
        case .gradleBuild: return "Gradle"
        case .pythonVenv, .pythonCache: return "Python"
        case .cocoaPods: return "CocoaPods"
        case .flutterBuild: return "Flutter"
        case .zigCache: return "Zig"
        }
    }

    public var riskLevel: RiskLevel {
        switch self {
        case .pythonVenv:
            return .review
        case .nodeModules, .rustTarget, .mavenTarget, .swiftBuild, .gradleBuild,
             .frontendBuild, .pythonCache, .cocoaPods, .flutterBuild, .zigCache:
            return .safe
        }
    }

    public var rebuildHint: String {
        switch self {
        case .nodeModules: return "npm / pnpm install 可恢复"
        case .rustTarget: return "cargo build 自动重建"
        case .mavenTarget: return "mvn compile 自动重建"
        case .swiftBuild: return "swift build 自动重建"
        case .gradleBuild: return "gradle build 自动重建"
        case .frontendBuild: return "重新构建即可生成"
        case .pythonVenv: return "按依赖清单重建虚拟环境"
        case .pythonCache: return "运行 Python 自动重建"
        case .cocoaPods: return "pod install 可恢复"
        case .flutterBuild: return "flutter pub get / build 重建"
        case .zigCache: return "zig build 自动重建"
        }
    }

    /// Directory names matched by this artifact kind.
    public var directoryNames: Set<String> {
        switch self {
        case .nodeModules: return ["node_modules"]
        case .rustTarget: return ["target"]
        case .mavenTarget: return ["target"]
        case .swiftBuild: return [".build"]
        case .gradleBuild: return ["build"]
        case .frontendBuild: return [".next", ".nuxt", ".turbo", ".parcel-cache", ".vite", "dist"]
        case .pythonVenv: return [".venv", "venv"]
        case .pythonCache: return ["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache"]
        case .cocoaPods: return ["Pods"]
        case .flutterBuild: return [".dart_tool", "build"]
        case .zigCache: return [".zig-cache", "zig-cache", "zig-out"]
        }
    }

    /// Sibling manifest filenames required in the parent project directory to prevent false positives.
    /// An empty set means the directory name itself is unambiguous (e.g. `__pycache__`, `.zig-cache`).
    public var requiredSiblingManifests: [String] {
        switch self {
        case .nodeModules, .frontendBuild:
            return ["package.json"]
        case .rustTarget:
            return ["Cargo.toml"]
        case .mavenTarget:
            return ["pom.xml"]
        case .swiftBuild:
            return ["Package.swift"]
        case .gradleBuild:
            return ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
        case .pythonVenv:
            return ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile", "poetry.lock", "uv.lock"]
        case .pythonCache:
            return []
        case .cocoaPods:
            return ["Podfile"]
        case .flutterBuild:
            return ["pubspec.yaml"]
        case .zigCache:
            return ["build.zig", "build.zig.zon"]
        }
    }

    /// Match a directory name against known artifact kinds given the sibling entries in the parent directory.
    public static func match(directoryName: String, siblingNames: Set<String>) -> ProjectArtifactKind? {
        for kind in Self.allCases {
            guard kind.directoryNames.contains(directoryName) else { continue }
            let manifests = kind.requiredSiblingManifests
            if manifests.isEmpty {
                return kind
            }
            if manifests.contains(where: { siblingNames.contains($0) }) {
                return kind
            }
        }
        return nil
    }
}

public struct DeveloperCleanItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let category: DeveloperCleanCategory
    public let groupID: String
    public let title: String
    public let subtitle: String
    public let url: URL
    public let sizeBytes: Int64
    public let itemCount: Int
    public let lastModifiedDate: Date?
    public let inactiveDays: Int?
    public let riskLevel: RiskLevel
    public let deleteContentsOnly: Bool
    public let canAddToCollector: Bool
    public let toolchainTag: String
    public let rebuildHint: String
    public let projectName: String?
    public let recommendedCommand: DeveloperCLICommand?

    public init(
        id: String,
        category: DeveloperCleanCategory,
        groupID: String,
        title: String,
        subtitle: String,
        url: URL,
        sizeBytes: Int64,
        itemCount: Int,
        lastModifiedDate: Date? = nil,
        inactiveDays: Int? = nil,
        riskLevel: RiskLevel,
        deleteContentsOnly: Bool,
        canAddToCollector: Bool = true,
        toolchainTag: String,
        rebuildHint: String,
        projectName: String? = nil,
        recommendedCommand: DeveloperCLICommand? = nil
    ) {
        self.id = id
        self.category = category
        self.groupID = groupID
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.lastModifiedDate = lastModifiedDate
        self.inactiveDays = inactiveDays
        self.riskLevel = riskLevel
        self.deleteContentsOnly = deleteContentsOnly
        self.canAddToCollector = canAddToCollector
        self.toolchainTag = toolchainTag
        self.rebuildHint = rebuildHint
        self.projectName = projectName
        self.recommendedCommand = recommendedCommand
    }
}

public struct DeveloperCleanGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let category: DeveloperCleanCategory
    public let title: String
    public let description: String
    public let toolchainTag: String
    public let items: [DeveloperCleanItem]
    public let recommendedCommand: DeveloperCLICommand?

    public var totalBytes: Int64 {
        items.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var safeBytes: Int64 {
        items.filter { $0.riskLevel == .safe && $0.canAddToCollector }
            .reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var selectableItems: [DeveloperCleanItem] {
        items.filter { $0.canAddToCollector && $0.riskLevel != .protected }
    }

    public var highestRisk: RiskLevel {
        if items.contains(where: { $0.riskLevel == .protected }) { return .protected }
        if items.contains(where: { $0.riskLevel == .review }) { return .review }
        return .safe
    }

    public init(
        id: String,
        category: DeveloperCleanCategory,
        title: String,
        description: String,
        toolchainTag: String,
        items: [DeveloperCleanItem],
        recommendedCommand: DeveloperCLICommand? = nil
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.description = description
        self.toolchainTag = toolchainTag
        self.items = items
        self.recommendedCommand = recommendedCommand
    }
}

public struct DeveloperScanProgress: Equatable, Sendable {
    public let phase: String
    public let currentPath: String
    public let discoveredCount: Int
    public let discoveredBytes: Int64

    public init(phase: String, currentPath: String, discoveredCount: Int, discoveredBytes: Int64) {
        self.phase = phase
        self.currentPath = currentPath
        self.discoveredCount = discoveredCount
        self.discoveredBytes = discoveredBytes
    }
}

public struct DeveloperScanResult: Sendable {
    public let groups: [DeveloperCleanGroup]
    public let projectArtifacts: [DeveloperCleanItem]
    public let scannedWorkspaceRoots: [URL]
    public let scannedAt: Date

    public var allItems: [DeveloperCleanItem] {
        groups.flatMap { $0.items } + projectArtifacts
    }

    public var totalReclaimableBytes: Int64 {
        allItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var totalSafeBytes: Int64 {
        allItems.filter { $0.riskLevel == .safe && $0.canAddToCollector }
            .reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var totalProjectArtifactsBytes: Int64 {
        projectArtifacts.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var totalContainersAndAIBytes: Int64 {
        groups.filter { $0.category == .containersAndAI }
            .reduce(Int64(0)) { $0 + $1.totalBytes }
    }

    public func bytes(for category: DeveloperCleanCategory) -> Int64 {
        if category == .projectArtifacts {
            return totalProjectArtifactsBytes
        }
        return groups.filter { $0.category == category }
            .reduce(Int64(0)) { $0 + $1.totalBytes }
    }

    public func itemCount(for category: DeveloperCleanCategory) -> Int {
        if category == .projectArtifacts {
            return projectArtifacts.count
        }
        return groups.filter { $0.category == category }
            .reduce(0) { $0 + $1.items.count }
    }

    public init(
        groups: [DeveloperCleanGroup],
        projectArtifacts: [DeveloperCleanItem],
        scannedWorkspaceRoots: [URL],
        scannedAt: Date = Date()
    ) {
        self.groups = groups
        self.projectArtifacts = projectArtifacts
        self.scannedWorkspaceRoots = scannedWorkspaceRoots
        self.scannedAt = scannedAt
    }
}
