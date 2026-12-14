import Foundation

public enum CleanCategoryID: String, CaseIterable, Codable, Sendable {
    case appAndBrowserCaches
    case logsAndReports
    case mailAndMessaging
    case trashAndOldInstallers
    case advancedDeveloper

    public var title: String {
        switch self {
        case .appAndBrowserCaches: return "应用与浏览器缓存"
        case .logsAndReports: return "系统日志与错误报告"
        case .mailAndMessaging: return "邮件与通讯软件缓存"
        case .trashAndOldInstallers: return "废纸篓与过期安装包"
        case .advancedDeveloper: return "进阶清理（开发者缓存）"
        }
    }

    public var description: String {
        switch self {
        case .appAndBrowserCaches:
            return "浏览器网页缓存与常见应用临时缓存，清理后需要时会自动重建。"
        case .logsAndReports:
            return "应用运行日志与崩溃诊断记录，可放心释放空间。"
        case .mailAndMessaging:
            return "邮件附件下载缓存及常见通讯/媒体应用缓存（不触碰聊天记录与个人数据库）。"
        case .trashAndOldInstallers:
            return "当前废纸篓内容以及下载文件夹中超过 30 天的 .dmg / .pkg 安装包。"
        case .advancedDeveloper:
            return "Xcode 编译缓存、包管理器缓存等开发资产，普通用户可保持默认折叠。"
        }
    }
}

public struct CleanCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let category: CleanCategoryID
    public let title: String
    public let subtitle: String
    public let url: URL
    public let sizeBytes: Int64
    public let itemCount: Int
    public let riskLevel: RiskLevel
    public let deleteContentsOnly: Bool

    public init(
        id: String,
        category: CleanCategoryID,
        title: String,
        subtitle: String,
        url: URL,
        sizeBytes: Int64,
        itemCount: Int,
        riskLevel: RiskLevel,
        deleteContentsOnly: Bool
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.riskLevel = riskLevel
        self.deleteContentsOnly = deleteContentsOnly
    }
}
