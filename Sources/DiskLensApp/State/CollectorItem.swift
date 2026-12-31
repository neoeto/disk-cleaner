import CleanerKit
import Foundation

enum CollectorSource: String, CaseIterable, Hashable, Identifiable {
    case spaceAnalyzer
    case smartClean
    case developerClean
    case largeFiles
    case duplicates
    case apps
    case orphanLeftover
    case aiAdvisor

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .spaceAnalyzer: return "空间分析"
        case .smartClean: return "智能清理"
        case .developerClean: return "开发者清理"
        case .largeFiles: return "大文件"
        case .duplicates: return "重复文件"
        case .apps: return "应用管理"
        case .orphanLeftover: return "孤儿残留"
        case .aiAdvisor: return "AI 顾问"
        }
    }

    init(aiContextSource: AIContextSource) {
        switch aiContextSource {
        case .spaceAnalyzer: self = .spaceAnalyzer
        case .smartClean: self = .smartClean
        case .developerClean: self = .developerClean
        case .largeFiles: self = .largeFiles
        case .duplicates: self = .duplicates
        case .installedApp: self = .apps
        case .orphanLeftover: self = .orphanLeftover
        case .collector: self = .aiAdvisor
        }
    }
}

struct CollectorItem: Identifiable, Hashable {
    let id: String
    let displayName: String
    let subtitle: String
    let url: URL
    let sizeBytes: Int64
    let riskLevel: RiskLevel
    let deleteContentsOnly: Bool
    let isRunningAppWarning: Bool
    let source: CollectorSource

    init(
        id: String,
        displayName: String,
        subtitle: String,
        url: URL,
        sizeBytes: Int64,
        riskLevel: RiskLevel,
        deleteContentsOnly: Bool,
        isRunningAppWarning: Bool = false,
        source: CollectorSource = .spaceAnalyzer
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.url = url
        self.sizeBytes = sizeBytes
        self.riskLevel = riskLevel
        self.deleteContentsOnly = deleteContentsOnly
        self.isRunningAppWarning = isRunningAppWarning
        self.source = source
    }
}
