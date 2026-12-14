import Foundation

public struct VolumeInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let mountURL: URL
    public let totalBytes: Int64
    public let availableBytes: Int64
    public let importantAvailableBytes: Int64
    public let opportunisticAvailableBytes: Int64
    public let purgeableBytes: Int64
    public let usedBytes: Int64
    public let isRoot: Bool
    public let isRemovable: Bool
    public let isInternal: Bool
    public let fileSystemType: String

    public init(
        id: String,
        name: String,
        mountURL: URL,
        totalBytes: Int64,
        availableBytes: Int64,
        importantAvailableBytes: Int64,
        opportunisticAvailableBytes: Int64,
        isRoot: Bool,
        isRemovable: Bool,
        isInternal: Bool,
        fileSystemType: String
    ) {
        self.id = id
        self.name = name
        self.mountURL = mountURL
        self.totalBytes = max(0, totalBytes)
        self.availableBytes = max(0, availableBytes)
        self.importantAvailableBytes = max(0, importantAvailableBytes)
        self.opportunisticAvailableBytes = max(0, opportunisticAvailableBytes)
        self.purgeableBytes = max(0, importantAvailableBytes - availableBytes)
        self.usedBytes = max(0, totalBytes - availableBytes)
        self.isRoot = isRoot
        self.isRemovable = isRemovable
        self.isInternal = isInternal
        self.fileSystemType = fileSystemType
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }
}
