import DiskCore
import Foundation

public struct FileContextCollector: Sendable {
    private let safetyGuard: PathSafetyGuard
    private let sanitizer: PathPrivacySanitizer
    private let maxTopChildren: Int

    public init(
        safetyGuard: PathSafetyGuard = PathSafetyGuard(),
        sanitizer: PathPrivacySanitizer = PathPrivacySanitizer(),
        maxTopChildren: Int = 15
    ) {
        self.safetyGuard = safetyGuard
        self.sanitizer = sanitizer
        self.maxTopChildren = maxTopChildren
    }

    /// Collects sanitized metadata directly from an in-memory `FileTreeSnapshot` (zero disk I/O).
    public func collect(
        from snapshot: FileTreeSnapshot,
        nodeID: NodeID,
        metric: SizeMetric = .allocated,
        source: AIContextSource = .spaceAnalyzer,
        extraHint: String? = nil
    ) -> FileContextSnapshot? {
        guard let node = snapshot.node(for: nodeID) else { return nil }
        let url = snapshot.url(for: nodeID)
        let risk = safetyGuard.classify(url: url)
        let sanitizedPath = sanitizer.sanitize(url: url)

        let topChildren: [FileChildSummary]
        if node.isDirectory {
            let children = snapshot.children(of: nodeID, sortedBy: metric)
            topChildren = children.prefix(maxTopChildren).map { child in
                FileChildSummary(
                    name: child.name,
                    sizeBytes: child.size(using: metric),
                    isDirectory: child.isDirectory
                )
            }
        } else {
            topChildren = []
        }

        let modDate = node.modificationDate > 0 ? Date(timeIntervalSince1970: node.modificationDate) : nil
        let accDate = node.accessDate > 0 ? Date(timeIntervalSince1970: node.accessDate) : nil

        return FileContextSnapshot(
            sanitizedPath: sanitizedPath,
            name: node.name,
            isDirectory: node.isDirectory,
            isPackage: node.isPackage,
            isSymlink: node.isSymlink,
            sizeBytes: node.size(using: metric),
            fileCount: node.isDirectory ? Int(node.fileCount) : 1,
            childCount: node.isDirectory ? Int(node.childCount) : 0,
            modificationDate: modDate,
            accessDate: accDate,
            safetyRisk: risk,
            source: source,
            inferredAppName: nil,
            extraHint: extraHint.map { sanitizer.sanitizeText($0) },
            topChildren: topChildren
        )
    }

    /// Collects sanitized shallow metadata for a URL (never reads file contents).
    public func collect(
        url: URL,
        knownSizeBytes: Int64? = nil,
        source: AIContextSource,
        inferredAppName: String? = nil,
        extraHint: String? = nil
    ) -> FileContextSnapshot {
        let stdURL = url.standardizedFileURL
        let risk = safetyGuard.classify(url: stdURL)
        let sanitizedPath = sanitizer.sanitize(url: stdURL)
        let name = stdURL.lastPathComponent.isEmpty ? stdURL.path : stdURL.lastPathComponent

        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .contentAccessDateKey
        ]

        let values = try? stdURL.resourceValues(forKeys: keys)
        let isDirectory = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let isSymlink = values?.isSymbolicLink ?? false
        let measuredSingleSize = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        let sizeBytes = knownSizeBytes ?? measuredSingleSize

        var topChildren: [FileChildSummary] = []
        var childCount: Int?

        if isDirectory && !isSymlink {
            let childKeys: [URLResourceKey] = [
                .isDirectoryKey,
                .totalFileAllocatedSizeKey,
                .fileSizeKey
            ]
            if let urls = try? FileManager.default.contentsOfDirectory(
                at: stdURL,
                includingPropertiesForKeys: childKeys,
                options: [.skipsPackageDescendants]
            ) {
                childCount = urls.count
                // Bound work on massive flat directories by capping metadata inspection
                let sample = urls.prefix(200)
                var summaries: [FileChildSummary] = []
                summaries.reserveCapacity(sample.count)
                for childURL in sample {
                    let cVals = try? childURL.resourceValues(forKeys: Set(childKeys))
                    let childIsDir = cVals?.isDirectory ?? false
                    let childSize = Int64(cVals?.totalFileAllocatedSize ?? cVals?.fileSize ?? 0)
                    summaries.append(FileChildSummary(
                        name: childURL.lastPathComponent,
                        sizeBytes: childSize,
                        isDirectory: childIsDir
                    ))
                }
                summaries.sort { lhs, rhs in
                    if lhs.sizeBytes != rhs.sizeBytes {
                        return lhs.sizeBytes > rhs.sizeBytes
                    }
                    if lhs.isDirectory != rhs.isDirectory {
                        return lhs.isDirectory && !rhs.isDirectory
                    }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                topChildren = Array(summaries.prefix(maxTopChildren))
            }
        }

        return FileContextSnapshot(
            sanitizedPath: sanitizedPath,
            name: name,
            isDirectory: isDirectory,
            isPackage: isPackage,
            isSymlink: isSymlink,
            sizeBytes: sizeBytes,
            fileCount: isDirectory ? nil : 1,
            childCount: childCount,
            modificationDate: values?.contentModificationDate,
            accessDate: values?.contentAccessDate,
            safetyRisk: risk,
            source: source,
            inferredAppName: inferredAppName,
            extraHint: extraHint.map { sanitizer.sanitizeText($0) },
            topChildren: topChildren
        )
    }
}
