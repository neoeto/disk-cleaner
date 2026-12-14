import Foundation

public struct ReleaseAsset: Codable, Hashable, Sendable {
    public let name: String
    public let downloadURL: URL
    public let sizeBytes: Int64

    public init(name: String, downloadURL: URL, sizeBytes: Int64) {
        self.name = name
        self.downloadURL = downloadURL
        self.sizeBytes = max(0, sizeBytes)
    }
}

public struct ReleaseUpdateInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let tagName: String
    public let version: SemanticVersion
    public let title: String
    public let releaseNotes: String
    public let publishedAt: Date?
    public let htmlURL: URL
    public let zipAsset: ReleaseAsset?
    public let dmgAsset: ReleaseAsset?
    public let checksumAsset: ReleaseAsset?

    public init(
        tagName: String,
        version: SemanticVersion,
        title: String,
        releaseNotes: String,
        publishedAt: Date?,
        htmlURL: URL,
        zipAsset: ReleaseAsset?,
        dmgAsset: ReleaseAsset?,
        checksumAsset: ReleaseAsset?
    ) {
        self.id = tagName
        self.tagName = tagName
        self.version = version
        self.title = title
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.zipAsset = zipAsset
        self.dmgAsset = dmgAsset
        self.checksumAsset = checksumAsset
    }
}

public enum UpdateCheckOutcome: Sendable, Equatable {
    case upToDate(currentVersion: String)
    case updateAvailable(ReleaseUpdateInfo)
}

public enum UpdateError: Error, LocalizedError, Equatable {
    case invalidResponse
    case httpError(Int)
    case noReleasesFound
    case invalidVersionTag(String)
    case checksumMismatch
    case downloadFailed(String)
    case extractionFailed(String)
    case installFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "服务器返回了无效的响应格式"
        case .httpError(let code):
            return "检查更新失败（HTTP \(code)）"
        case .noReleasesFound:
            return "仓库暂未发布任何 Release 版本"
        case .invalidVersionTag(let tag):
            return "无法解析版本号标签：\(tag)"
        case .checksumMismatch:
            return "安装包 SHA-256 校验未通过，已中止更新"
        case .downloadFailed(let msg):
            return "下载更新失败：\(msg)"
        case .extractionFailed(let msg):
            return "解压更新包失败：\(msg)"
        case .installFailed(let msg):
            return "安装更新失败：\(msg)"
        }
    }
}
