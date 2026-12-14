import Foundation

public enum AppAssociationKind: String, Codable, Sendable {
    case applicationSupport
    case caches
    case preferences
    case containers
    case groupContainers
    case savedState
    case httpStorages
    case webKit
    case logs
    case launchAgents

    public var displayName: String {
        switch self {
        case .applicationSupport: return "应用支持数据"
        case .caches: return "应用缓存"
        case .preferences: return "偏好设置"
        case .containers: return "沙盒容器"
        case .groupContainers: return "共享容器"
        case .savedState: return "窗口状态"
        case .httpStorages: return "网络存储"
        case .webKit: return "网页数据"
        case .logs: return "运行日志"
        case .launchAgents: return "启动代理"
        }
    }
}

public struct AppAssociatedItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: AppAssociationKind
    public let name: String
    public let url: URL
    public let sizeBytes: Int64

    public init(
        id: String? = nil,
        kind: AppAssociationKind,
        name: String,
        url: URL,
        sizeBytes: Int64
    ) {
        self.id = id ?? url.path
        self.kind = kind
        self.name = name
        self.url = url
        self.sizeBytes = max(0, sizeBytes)
    }
}

public struct InstalledAppRecord: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let bundleIdentifier: String
    public let version: String
    public let bundleURL: URL
    public let appBundleBytes: Int64
    public let associatedItems: [AppAssociatedItem]
    public let lastUsedDate: Date?
    public let isRunning: Bool
    public let isProtectedSystemApp: Bool

    public init(
        id: String? = nil,
        name: String,
        bundleIdentifier: String,
        version: String,
        bundleURL: URL,
        appBundleBytes: Int64,
        associatedItems: [AppAssociatedItem],
        lastUsedDate: Date?,
        isRunning: Bool,
        isProtectedSystemApp: Bool
    ) {
        self.id = id ?? bundleURL.path
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.bundleURL = bundleURL
        self.appBundleBytes = max(0, appBundleBytes)
        self.associatedItems = associatedItems
        self.lastUsedDate = lastUsedDate
        self.isRunning = isRunning
        self.isProtectedSystemApp = isProtectedSystemApp
    }

    public var associatedBytes: Int64 {
        associatedItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var totalBytes: Int64 {
        appBundleBytes + associatedBytes
    }
}

public struct OrphanLeftoverGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let bundleIdentifier: String
    public let inferredAppName: String
    public let items: [AppAssociatedItem]
    public let totalBytes: Int64

    public init(
        bundleIdentifier: String,
        inferredAppName: String,
        items: [AppAssociatedItem]
    ) {
        self.id = bundleIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.inferredAppName = inferredAppName
        self.items = items
        self.totalBytes = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }
}

public struct AppInventoryResult: Sendable {
    public let installedApps: [InstalledAppRecord]
    public let orphanLeftovers: [OrphanLeftoverGroup]

    public init(installedApps: [InstalledAppRecord], orphanLeftovers: [OrphanLeftoverGroup]) {
        self.installedApps = installedApps
        self.orphanLeftovers = orphanLeftovers
    }
}
