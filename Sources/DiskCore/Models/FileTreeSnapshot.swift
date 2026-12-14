import Darwin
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

    public func nodeID(forPath targetPath: String) -> NodeID? {
        guard rootNode != nil else { return nil }
        let stdTarget = URL(fileURLWithPath: targetPath).standardizedFileURL.path
        let stdRoot = rootURL.standardizedFileURL.path
        let canonicalRoot = Self.resolveCanonicalPath(stdRoot) ?? stdRoot
        let canonicalTarget = Self.resolveCanonicalPath(stdTarget) ?? stdTarget

        let relativePath: String
        if stdTarget == stdRoot || canonicalTarget == canonicalRoot {
            return 0
        } else if stdTarget.hasPrefix(stdRoot == "/" ? "/" : stdRoot + "/") {
            let dropCount = stdRoot == "/" ? 1 : stdRoot.count + 1
            relativePath = String(stdTarget.dropFirst(dropCount))
        } else if canonicalTarget.hasPrefix(canonicalRoot == "/" ? "/" : canonicalRoot + "/") {
            let dropCount = canonicalRoot == "/" ? 1 : canonicalRoot.count + 1
            relativePath = String(canonicalTarget.dropFirst(dropCount))
        } else {
            return nil
        }

        let components = relativePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var currentID: NodeID = 0
        for comp in components {
            let kids = children(of: currentID)
            guard let match = kids.first(where: { $0.name == comp }) else {
                return nil
            }
            currentID = match.id
        }
        return currentID
    }

    /// Returns a new snapshot with `deletedPaths` (and their subtrees) and contents of
    /// `deletedContentDirectoryPaths` removed, with sizes and file counts rolled up bottom-up.
    public func pruning(
        deletedPaths: Set<String>,
        deletedContentDirectoryPaths: Set<String> = []
    ) -> FileTreeSnapshot {
        guard !nodes.isEmpty, (!deletedPaths.isEmpty || !deletedContentDirectoryPaths.isEmpty) else {
            return self
        }

        let normalizedDeleted = Self.expandPathVariants(deletedPaths)
        let normalizedContentDirs = Self.expandPathVariants(deletedContentDirectoryPaths)

        let stdRoot = rootURL.standardizedFileURL.path
        let canonicalRoot = Self.resolveCanonicalPath(stdRoot) ?? stdRoot

        final class PrunedNode {
            let source: FileNode
            var allocatedSize: Int64
            var logicalSize: Int64
            var fileCount: Int32
            var children: [PrunedNode] = []

            init(source: FileNode) {
                self.source = source
                self.allocatedSize = source.allocatedSize
                self.logicalSize = source.logicalSize
                self.fileCount = source.fileCount
            }
        }

        var dirCount = 0
        var fileCountTotal = 0

        func buildPruned(nodeID: NodeID, relPath: String) -> PrunedNode? {
            guard let old = node(for: nodeID) else { return nil }

            let stdPath = relPath.isEmpty ? stdRoot : (stdRoot == "/" ? "/" + relPath : stdRoot + "/" + relPath)
            let canPath = relPath.isEmpty ? canonicalRoot : (canonicalRoot == "/" ? "/" + relPath : canonicalRoot + "/" + relPath)

            // Never prune root itself, only non-root nodes
            if nodeID != 0 && (normalizedDeleted.contains(stdPath) || normalizedDeleted.contains(canPath)) {
                return nil
            }

            let pruned = PrunedNode(source: old)
            if !old.isDirectory {
                if !old.isSymlink {
                    fileCountTotal += 1
                }
                return pruned
            }

            dirCount += 1

            // If this directory's contents were emptied, keep directory as empty
            if normalizedContentDirs.contains(stdPath) || normalizedContentDirs.contains(canPath) {
                pruned.allocatedSize = 0
                pruned.logicalSize = 0
                pruned.fileCount = 0
                pruned.children = []
                return pruned
            }

            let start = Int(old.childStart)
            let end = start + Int(old.childCount)
            var keptChildren: [PrunedNode] = []
            if old.childCount > 0 && start >= 0 && end <= childIndices.count {
                keptChildren.reserveCapacity(Int(old.childCount))
                for idx in start..<end {
                    let cid = childIndices[idx]
                    guard let childNode = node(for: cid) else { continue }
                    let childRel = relPath.isEmpty ? childNode.name : relPath + "/" + childNode.name
                    if let kept = buildPruned(nodeID: cid, relPath: childRel) {
                        keptChildren.append(kept)
                    }
                }
            }

            var sumAlloc: Int64 = 0
            var sumLogical: Int64 = 0
            var sumFiles: Int32 = 0
            for child in keptChildren {
                sumAlloc += child.allocatedSize
                sumLogical += child.logicalSize
                sumFiles += child.source.isDirectory ? child.fileCount : (child.source.isSymlink ? 0 : 1)
            }

            keptChildren.sort {
                if $0.allocatedSize != $1.allocatedSize {
                    return $0.allocatedSize > $1.allocatedSize
                }
                return $0.logicalSize > $1.logicalSize
            }

            pruned.children = keptChildren
            pruned.allocatedSize = sumAlloc
            pruned.logicalSize = sumLogical
            pruned.fileCount = sumFiles
            return pruned
        }

        // Helper on PrunedNode to get file count contribution
        guard let rootPruned = buildPruned(nodeID: 0, relPath: "") else {
            return self
        }

        var flatNodes: [FileNode] = []
        var flatChildIndices: [NodeID] = []
        flatNodes.reserveCapacity(nodes.count)

        struct BFSItem {
            let pruned: PrunedNode
            let id: NodeID
            let parentID: NodeID
        }

        var nextID: NodeID = 1
        var queue: [BFSItem] = [BFSItem(pruned: rootPruned, id: 0, parentID: -1)]
        var cursor = 0

        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            let p = current.pruned
            let old = p.source

            let childStart = Int32(flatChildIndices.count)
            let childCount = Int32(p.children.count)

            for child in p.children {
                let cid = nextID
                nextID += 1
                flatChildIndices.append(cid)
                queue.append(BFSItem(pruned: child, id: cid, parentID: current.id))
            }

            flatNodes.append(FileNode(
                id: current.id,
                parentID: current.parentID,
                name: old.name,
                allocatedSize: p.allocatedSize,
                logicalSize: p.logicalSize,
                fileCount: p.fileCount,
                childStart: childStart,
                childCount: childCount,
                modificationDate: old.modificationDate,
                accessDate: old.accessDate,
                isDirectory: old.isDirectory,
                isSymlink: old.isSymlink,
                isDataless: old.isDataless,
                isPackage: old.isPackage
            ))
        }

        return FileTreeSnapshot(
            rootURL: rootURL,
            scannedAt: Date(),
            duration: duration,
            nodes: flatNodes,
            childIndices: flatChildIndices,
            totalFiles: fileCountTotal,
            totalDirectories: max(1, dirCount),
            skippedPermissionCount: skippedPermissionCount
        )
    }

    private static func expandPathVariants(_ paths: Set<String>) -> Set<String> {
        var out = Set<String>()
        for path in paths {
            let std = URL(fileURLWithPath: path).standardizedFileURL.path
            out.insert(std)
            if let canonical = resolveCanonicalPath(std) {
                out.insert(canonical)
            } else {
                // Also resolve parent directory + lastPathComponent if item was already removed from disk
                let url = URL(fileURLWithPath: std)
                if let parentCan = resolveCanonicalPath(url.deletingLastPathComponent().path) {
                    let joined = parentCan == "/" ? "/" + url.lastPathComponent : parentCan + "/" + url.lastPathComponent
                    out.insert(joined)
                }
            }
        }
        return out
    }

    private static func resolveCanonicalPath(_ path: String) -> String? {
        guard let cStr = realpath(path, nil) else { return nil }
        defer { free(cStr) }
        return String(cString: cStr)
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

private extension FileTreeSnapshot {
    // Kept internal for clean fileCount rollup in PrunedNode
}
