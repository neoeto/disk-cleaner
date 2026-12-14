import Foundation

public typealias NodeID = Int32

public enum SizeMetric: String, CaseIterable, Sendable {
    case allocated
    case logical

    public var displayName: String {
        switch self {
        case .allocated: return "实际占盘"
        case .logical: return "文件大小"
        }
    }
}

public struct FileNode: Sendable, Hashable {
    public let id: NodeID
    public let parentID: NodeID
    public let name: String
    public let allocatedSize: Int64
    public let logicalSize: Int64
    public let fileCount: Int32
    public let childStart: Int32
    public let childCount: Int32
    public let modificationDate: TimeInterval
    public let accessDate: TimeInterval
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let isDataless: Bool
    public let isPackage: Bool

    public init(
        id: NodeID,
        parentID: NodeID,
        name: String,
        allocatedSize: Int64,
        logicalSize: Int64,
        fileCount: Int32,
        childStart: Int32,
        childCount: Int32,
        modificationDate: TimeInterval,
        accessDate: TimeInterval,
        isDirectory: Bool,
        isSymlink: Bool,
        isDataless: Bool,
        isPackage: Bool
    ) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.allocatedSize = allocatedSize
        self.logicalSize = logicalSize
        self.fileCount = fileCount
        self.childStart = childStart
        self.childCount = childCount
        self.modificationDate = modificationDate
        self.accessDate = accessDate
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.isDataless = isDataless
        self.isPackage = isPackage
    }

    public func size(using metric: SizeMetric) -> Int64 {
        switch metric {
        case .allocated: return allocatedSize
        case .logical: return logicalSize
        }
    }
}
