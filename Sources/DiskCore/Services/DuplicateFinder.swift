import CryptoKit
import Darwin
import Foundation

public enum DuplicateScanStage: String, Sendable {
    case scanningFiles
    case hashingPartial
    case hashingFull
    case completed

    public var displayName: String {
        switch self {
        case .scanningFiles: return "扫描文件并按体积分组..."
        case .hashingPartial: return "快速首尾校验 (4 KB + 4 KB)..."
        case .hashingFull: return "SHA-256 精确内容比对..."
        case .completed: return "比对完成"
        }
    }
}

public struct DuplicateScanProgress: Sendable {
    public let stage: DuplicateScanStage
    public let processedCount: Int
    public let totalCandidates: Int
    public let groupsFound: Int
    public let reclaimableBytes: Int64

    public init(
        stage: DuplicateScanStage,
        processedCount: Int,
        totalCandidates: Int,
        groupsFound: Int,
        reclaimableBytes: Int64
    ) {
        self.stage = stage
        self.processedCount = processedCount
        self.totalCandidates = totalCandidates
        self.groupsFound = groupsFound
        self.reclaimableBytes = reclaimableBytes
    }
}

public struct DuplicateFileEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let sizeBytes: Int64
    public let modificationDate: Date
    public let isRecommendedToKeep: Bool

    public init(
        url: URL,
        name: String,
        sizeBytes: Int64,
        modificationDate: Date,
        isRecommendedToKeep: Bool
    ) {
        self.id = url.path
        self.url = url
        self.name = name
        self.sizeBytes = sizeBytes
        self.modificationDate = modificationDate
        self.isRecommendedToKeep = isRecommendedToKeep
    }
}

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileSizeBytes: Int64
    public let files: [DuplicateFileEntry]
    public let reclaimableBytes: Int64

    public init(
        id: String,
        fileSizeBytes: Int64,
        files: [DuplicateFileEntry]
    ) {
        self.id = id
        self.fileSizeBytes = fileSizeBytes
        self.files = files
        self.reclaimableBytes = fileSizeBytes * Int64(max(0, files.count - 1))
    }
}

public final class DuplicateFinder: @unchecked Sendable {
    private struct CandidateFile {
        let url: URL
        let name: String
        let sizeBytes: Int64
        let modificationDate: TimeInterval
    }

    private struct InodeKey: Hashable {
        let dev: Int32
        let inode: UInt64
    }

    public init() {}

    public func findDuplicates(
        in rootURL: URL,
        minFileBytes: Int64 = 1_000_000,
        cancellation: ScanCancellationToken = ScanCancellationToken(),
        onProgress: @escaping @Sendable (DuplicateScanProgress) -> Void = { _ in }
    ) async throws -> [DuplicateGroup] {
        onProgress(DuplicateScanProgress(
            stage: .scanningFiles,
            processedCount: 0,
            totalCandidates: 0,
            groupsFound: 0,
            reclaimableBytes: 0
        ))

        let snapshot = try await FastScanner().scan(rootURL: rootURL, cancellation: cancellation)
        if cancellation.isCancelled {
            throw FastScannerError.cancelled
        }

        // Stage 1: Group regular non-dataless files by logical size
        var sizeBuckets: [Int64: [CandidateFile]] = [:]
        for node in snapshot.nodes {
            guard !node.isDirectory,
                  !node.isSymlink,
                  !node.isDataless,
                  node.logicalSize >= minFileBytes else { continue }

            let fileURL = snapshot.url(for: node.id)
            sizeBuckets[node.logicalSize, default: []].append(CandidateFile(
                url: fileURL,
                name: node.name,
                sizeBytes: node.logicalSize,
                modificationDate: node.modificationDate
            ))
        }

        // Filter to buckets with >= 2 distinct physical inodes (never mistake hard links for duplicates)
        var partialCandidates: [CandidateFile] = []
        for (_, bucket) in sizeBuckets where bucket.count >= 2 {
            var seenInodes = Set<InodeKey>()
            var uniqueFiles: [CandidateFile] = []
            for file in bucket {
                var st = stat()
                if lstat(file.url.path, &st) == 0 {
                    let key = InodeKey(dev: Int32(st.st_dev), inode: st.st_ino)
                    if seenInodes.insert(key).inserted {
                        uniqueFiles.append(file)
                    }
                }
            }
            if uniqueFiles.count >= 2 {
                partialCandidates.append(contentsOf: uniqueFiles)
            }
        }

        // Stage 2: Partial hash (size + head 4 KB + tail 4 KB)
        var partialBuckets: [String: [CandidateFile]] = [:]
        let totalPartial = partialCandidates.count
        for (idx, candidate) in partialCandidates.enumerated() {
            if cancellation.isCancelled {
                throw FastScannerError.cancelled
            }
            if let partialDigest = Self.computePartialHash(url: candidate.url, fileSize: candidate.sizeBytes) {
                let key = "\(candidate.sizeBytes):\(partialDigest)"
                partialBuckets[key, default: []].append(candidate)
            }
            if idx % 20 == 0 || idx == totalPartial - 1 {
                onProgress(DuplicateScanProgress(
                    stage: .hashingPartial,
                    processedCount: idx + 1,
                    totalCandidates: totalPartial,
                    groupsFound: 0,
                    reclaimableBytes: 0
                ))
            }
        }

        var fullCandidates: [CandidateFile] = []
        for (_, bucket) in partialBuckets where bucket.count >= 2 {
            fullCandidates.append(contentsOf: bucket)
        }

        // Stage 3: Streaming full SHA-256 confirmation
        var fullBuckets: [String: [CandidateFile]] = [:]
        let totalFull = fullCandidates.count
        for (idx, candidate) in fullCandidates.enumerated() {
            if cancellation.isCancelled {
                throw FastScannerError.cancelled
            }
            if let fullDigest = Self.computeFullSHA256(url: candidate.url) {
                fullBuckets[fullDigest, default: []].append(candidate)
            }
            if idx % 5 == 0 || idx == totalFull - 1 {
                onProgress(DuplicateScanProgress(
                    stage: .hashingFull,
                    processedCount: idx + 1,
                    totalCandidates: totalFull,
                    groupsFound: 0,
                    reclaimableBytes: 0
                ))
            }
        }

        var groups: [DuplicateGroup] = []
        for (digest, bucket) in fullBuckets where bucket.count >= 2 {
            let sortedFiles = bucket.sorted { lhs, rhs in
                if lhs.modificationDate != rhs.modificationDate {
                    return lhs.modificationDate < rhs.modificationDate
                }
                return lhs.url.path.count < rhs.url.path.count
            }
            let entries = sortedFiles.enumerated().map { index, item in
                DuplicateFileEntry(
                    url: item.url,
                    name: item.name,
                    sizeBytes: item.sizeBytes,
                    modificationDate: Date(timeIntervalSince1970: item.modificationDate),
                    isRecommendedToKeep: index == 0
                )
            }
            groups.append(DuplicateGroup(
                id: digest,
                fileSizeBytes: sortedFiles[0].sizeBytes,
                files: entries
            ))
        }

        groups.sort { $0.reclaimableBytes > $1.reclaimableBytes }

        let totalReclaimable = groups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        onProgress(DuplicateScanProgress(
            stage: .completed,
            processedCount: totalFull,
            totalCandidates: totalFull,
            groupsFound: groups.count,
            reclaimableBytes: totalReclaimable
        ))

        return groups
    }

    private static func computePartialHash(url: URL, fileSize: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        var sizeLE = fileSize.littleEndian
        withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

        let chunkSize = 4096
        do {
            if let headData = try handle.read(upToCount: chunkSize), !headData.isEmpty {
                hasher.update(data: headData)
            }
            if fileSize > Int64(chunkSize) {
                let tailOffset = UInt64(max(0, fileSize - Int64(chunkSize)))
                try handle.seek(toOffset: tailOffset)
                if let tailData = try handle.read(upToCount: chunkSize), !tailData.isEmpty {
                    hasher.update(data: tailData)
                }
            }
        } catch {
            return nil
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func computeFullSHA256(url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        let bufferSize = 64 * 1024
        do {
            while let chunk = try handle.read(upToCount: bufferSize), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
