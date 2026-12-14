import Foundation

public final class FileTreeSnapshot: @unchecked Sendable {
    public let rootURL: URL
    public let scannedAt: Date
    public let duration: TimeInterval
    public let nodes: [FileNode]
    public let childIndices: [NodeID]
    public let totalFiles: Int
    public let totalDirectories: Int
    public let skippedPermissionCount: Int

    public init(
        rootURL: URL,
        scannedAt: Date,
        duration: TimeInterval,
        nodes: [FileNode],
        childIndices: [NodeID],
        totalFiles: Int,
        totalDirectories: Int,
        skippedPermissionCount: Int
    ) {
        self.rootURL = rootURL
        self.scannedAt = scannedAt
        self.duration = duration
        self.nodes = nodes
        self.childIndices = childIndices
        self.totalFiles = totalFiles
        self.totalDirectories = totalDirectories
        self.skippedPermissionCount = skippedPermissionCount
    }

    public var rootNode: FileNode? {
        node(for: 0)
    }

    public func node(for id: NodeID) -> FileNode? {
        let index = Int(id)
        guard index >= 0 && index < nodes.count else { return nil }
        return nodes[index]
    }

    public func children(of id: NodeID, sortedBy metric: SizeMetric = .allocated) -> [FileNode] {
        guard let parent = node(for: id), parent.childCount > 0 else { return [] }
        let start = Int(parent.childStart)
        let end = start + Int(parent.childCount)
        guard start >= 0 && end <= childIndices.count else { return [] }

        var result: [FileNode] = []
        result.reserveCapacity(Int(parent.childCount))
        for i in start..<end {
            let childID = childIndices[i]
            if let child = node(for: childID) {
                result.append(child)
            }
        }
        if metric == .logical {
            result.sort { $0.logicalSize > $1.logicalSize }
        }
        return result
    }

    public func url(for id: NodeID) -> URL {
        guard let target = node(for: id) else { return rootURL }
        if target.parentID < 0 { return rootURL }

        var components: [String] = []
        var cursor: FileNode? = target
        while let current = cursor, current.parentID >= 0 {
            components.append(current.name)
            cursor = node(for: current.parentID)
        }

        var url = rootURL
        for component in components.reversed() {
            url.appendPathComponent(component, isDirectory: false)
        }
        return url
    }

    public func ancestors(of id: NodeID) -> [NodeID] {
        var chain: [NodeID] = []
        var cursor: NodeID = id
        while let current = node(for: cursor) {
            chain.append(current.id)
            if current.parentID < 0 { break }
            cursor = current.parentID
        }
        return chain.reversed()
    }

    /// Returns the top-level branch index (0..5+) under `focusedRootID` for consistent coloring.
    public func branchIndex(of id: NodeID, relativeTo focusedRootID: NodeID = 0) -> Int {
        guard id != focusedRootID else { return 0 }
        var cursorID = id
        var lastBeforeFocus = id
        while let current = node(for: cursorID), current.parentID >= 0 {
            if current.parentID == focusedRootID {
                lastBeforeFocus = current.id
                break
            }
            cursorID = current.parentID
        }
        let topChildren = children(of: focusedRootID)
        if let idx = topChildren.firstIndex(where: { $0.id == lastBeforeFocus }) {
            return idx
        }
        return 0
    }

    public func topLargeFiles(
        limit: Int = 200,
        minBytes: Int64 = 100_000_000,
        metric: SizeMetric = .allocated
    ) -> [FileNode] {
        guard limit > 0 else { return [] }
        let matches = nodes.filter { node in
            !node.isDirectory && !node.isSymlink && !node.isDataless && node.size(using: metric) >= minBytes
        }
        let sorted = matches.sorted { $0.size(using: metric) > $1.size(using: metric) }
        if sorted.count <= limit { return sorted }
        return Array(sorted.prefix(limit))
    }
}
