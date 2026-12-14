import Darwin
import DiskCore
import Foundation

public struct DeletionTarget: Sendable {
    public let url: URL
    public let displayName: String
    public let estimatedBytes: Int64
    public let deleteContentsOnly: Bool

    public init(
        url: URL,
        displayName: String,
        estimatedBytes: Int64,
        deleteContentsOnly: Bool = false
    ) {
        self.url = url
        self.displayName = displayName
        self.estimatedBytes = estimatedBytes
        self.deleteContentsOnly = deleteContentsOnly
    }
}

public enum DeletionPhase: Sendable, Equatable {
    case preparing
    case deleting
}

public struct DeletionProgress: Sendable, Equatable {
    public let phase: DeletionPhase
    public let mode: DeletionMode
    public let completedItems: Int
    public let totalItems: Int
    public let completedUnits: Int
    public let totalUnits: Int
    public let isFileGranularity: Bool
    public let currentItemName: String
    public let currentItemDetail: String
    public let bytesFreedSoFar: Int64
    public let totalEstimatedBytes: Int64

    public init(
        phase: DeletionPhase = .deleting,
        mode: DeletionMode = .trash,
        completedItems: Int,
        totalItems: Int,
        completedUnits: Int? = nil,
        totalUnits: Int? = nil,
        isFileGranularity: Bool = false,
        currentItemName: String,
        currentItemDetail: String = "",
        bytesFreedSoFar: Int64,
        totalEstimatedBytes: Int64
    ) {
        self.phase = phase
        self.mode = mode
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.completedUnits = completedUnits ?? completedItems
        self.totalUnits = totalUnits ?? totalItems
        self.isFileGranularity = isFileGranularity
        self.currentItemName = currentItemName
        self.currentItemDetail = currentItemDetail
        self.bytesFreedSoFar = bytesFreedSoFar
        self.totalEstimatedBytes = totalEstimatedBytes
    }

    public var fraction: Double {
        if phase == .preparing {
            return 0
        }
        if totalUnits > 0 {
            return min(1.0, max(0.0, Double(completedUnits) / Double(totalUnits)))
        }
        guard totalItems > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedItems) / Double(totalItems)))
    }
}

public struct DeletionSummary: Sendable {
    public let totalBytesFreed: Int64
    public let succeededCount: Int
    public let failedItems: [(name: String, reason: String)]
    public let cancelled: Bool
    public let succeededPaths: [String]
    public let succeededContentDirectoryPaths: [String]
    public let deletedFileCount: Int

    public init(
        totalBytesFreed: Int64,
        succeededCount: Int,
        failedItems: [(name: String, reason: String)],
        cancelled: Bool = false,
        succeededPaths: [String] = [],
        succeededContentDirectoryPaths: [String] = [],
        deletedFileCount: Int = 0
    ) {
        self.totalBytesFreed = totalBytesFreed
        self.succeededCount = succeededCount
        self.failedItems = failedItems
        self.cancelled = cancelled
        self.succeededPaths = succeededPaths
        self.succeededContentDirectoryPaths = succeededContentDirectoryPaths
        self.deletedFileCount = deletedFileCount
    }
}

public final class SafeDeletionService: @unchecked Sendable {
    private final class ProgressThrottle {
        private let minInterval: CFAbsoluteTime
        private let onProgress: (@Sendable (DeletionProgress) -> Void)?
        private var lastReportTime: CFAbsoluteTime = 0

        init(minInterval: CFAbsoluteTime = 0.05, onProgress: (@Sendable (DeletionProgress) -> Void)?) {
            self.minInterval = minInterval
            self.onProgress = onProgress
        }

        func emit(_ progress: DeletionProgress, force: Bool = false) {
            guard let onProgress else { return }
            let now = CFAbsoluteTimeGetCurrent()
            if force || (now - lastReportTime >= minInterval) {
                lastReportTime = now
                onProgress(progress)
            }
        }
    }

    private final class DeletionHardLinkTracker {
        private struct Key: Hashable {
            let dev: Int32
            let inode: UInt64
        }

        private var seen = Set<Key>()

        func shouldCount(dev: dev_t, inode: UInt64, linkCount: UInt32) -> Bool {
            if linkCount <= 1 && seen.isEmpty {
                return true
            }
            let key = Key(dev: Int32(dev), inode: inode)
            if seen.contains(key) {
                return false
            }
            if linkCount > 1 {
                seen.insert(key)
            }
            return true
        }
    }

    private struct RecursiveRemoveResult {
        var deletedFiles: Int = 0
        var freedBytes: Int64 = 0
        var firstError: String?
        var cancelled: Bool = false
        var deletedPaths: [String] = []
    }

    private struct TrashChildPlan {
        let url: URL
        let bytes: Int64
    }

    private enum TrashTargetPlan {
        case single(DeletionTarget)
        case directoryContents(target: DeletionTarget, children: [TrashChildPlan]?, preflightError: String?)
    }

    private let safetyGuard: PathSafetyGuard
    private let auditStore: AuditLogStore
    private let progressReportInterval: CFAbsoluteTime
    private let trashItemHandler: @Sendable (URL) throws -> Void

    public convenience init(
        safetyGuard: PathSafetyGuard = PathSafetyGuard(),
        auditStore: AuditLogStore = AuditLogStore()
    ) {
        self.init(
            safetyGuard: safetyGuard,
            auditStore: auditStore,
            progressReportInterval: 0.05,
            trashItemHandler: { url in
                var trashedURL: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
            }
        )
    }

    internal init(
        safetyGuard: PathSafetyGuard = PathSafetyGuard(),
        auditStore: AuditLogStore = AuditLogStore(),
        progressReportInterval: CFAbsoluteTime = 0.05,
        trashItemHandler: @escaping @Sendable (URL) throws -> Void = { url in
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
        }
    ) {
        self.safetyGuard = safetyGuard
        self.auditStore = auditStore
        self.progressReportInterval = progressReportInterval
        self.trashItemHandler = trashItemHandler
    }

    public func delete(
        targets: [DeletionTarget],
        mode: DeletionMode,
        sizeMetric: SizeMetric = .allocated,
        isCancelled: (@Sendable () -> Bool)? = nil,
        onProgress: (@Sendable (DeletionProgress) -> Void)? = nil
    ) -> DeletionSummary {
        switch mode {
        case .permanent:
            return deletePermanently(
                targets: targets,
                sizeMetric: sizeMetric,
                isCancelled: isCancelled,
                onProgress: onProgress
            )
        case .trash:
            return moveTargetsToTrash(
                targets: targets,
                sizeMetric: sizeMetric,
                isCancelled: isCancelled,
                onProgress: onProgress
            )
        }
    }

    // MARK: - Permanent Deletion (File-Level Progress)

    private func deletePermanently(
        targets: [DeletionTarget],
        sizeMetric: SizeMetric,
        isCancelled: (@Sendable () -> Bool)?,
        onProgress: (@Sendable (DeletionProgress) -> Void)?
    ) -> DeletionSummary {
        let totalCount = targets.count
        let initialEstimated = targets.reduce(Int64(0)) { $0 + $1.estimatedBytes }
        let prepareInterval = progressReportInterval > 0 ? max(0.08, progressReportInterval) : 0
        let prepareThrottle = ProgressThrottle(minInterval: prepareInterval, onProgress: onProgress)
        let deleteThrottle = ProgressThrottle(minInterval: progressReportInterval, onProgress: onProgress)

        prepareThrottle.emit(
            DeletionProgress(
                phase: .preparing,
                mode: .permanent,
                completedItems: 0,
                totalItems: totalCount,
                completedUnits: 0,
                totalUnits: 0,
                isFileGranularity: true,
                currentItemName: "正在统计待删除文件...",
                currentItemDetail: "",
                bytesFreedSoFar: 0,
                totalEstimatedBytes: initialEstimated
            ),
            force: true
        )

        // Phase 1: Pre-count total files & bytes
        let countTracker = DeletionHardLinkTracker()
        var preCountFiles = 0
        var preCountBytes: Int64 = 0
        var cancelledInPrepare = false

        for target in targets {
            if isCancelled?() == true {
                cancelledInPrepare = true
                break
            }

            if target.deleteContentsOnly {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue,
                      let children = try? FileManager.default.contentsOfDirectory(
                          at: target.url,
                          includingPropertiesForKeys: nil,
                          options: []
                      ) else {
                    continue
                }

                for child in children {
                    if isCancelled?() == true {
                        cancelledInPrepare = true
                        break
                    }
                    guard case .success(let validatedChild) = safetyGuard.canDelete(url: child) else {
                        continue
                    }
                    var st = stat()
                    guard lstat(validatedChild.path, &st) == 0 else { continue }
                    if (st.st_mode & S_IFMT) == S_IFDIR {
                        let (_, _, cancelled) = countDirectoryTree(
                            dirPath: validatedChild.path,
                            sizeMetric: sizeMetric,
                            hardLinkTracker: countTracker,
                            isCancelled: isCancelled
                        ) { entryName, files, bytes in
                            preCountFiles += files
                            preCountBytes += bytes
                            prepareThrottle.emit(
                                DeletionProgress(
                                    phase: .preparing,
                                    mode: .permanent,
                                    completedItems: 0,
                                    totalItems: totalCount,
                                    completedUnits: 0,
                                    totalUnits: preCountFiles,
                                    isFileGranularity: true,
                                    currentItemName: entryName,
                                    currentItemDetail: target.displayName,
                                    bytesFreedSoFar: 0,
                                    totalEstimatedBytes: max(initialEstimated, preCountBytes)
                                )
                            )
                        }
                        if cancelled {
                            cancelledInPrepare = true
                            break
                        }
                    } else {
                        let fileBytes = measureFileBytes(
                            statBuf: st,
                            sizeMetric: sizeMetric,
                            hardLinkTracker: countTracker
                        )
                        preCountFiles += 1
                        preCountBytes += fileBytes
                        prepareThrottle.emit(
                            DeletionProgress(
                                phase: .preparing,
                                mode: .permanent,
                                completedItems: 0,
                                totalItems: totalCount,
                                completedUnits: 0,
                                totalUnits: preCountFiles,
                                isFileGranularity: true,
                                currentItemName: child.lastPathComponent,
                                currentItemDetail: target.displayName,
                                bytesFreedSoFar: 0,
                                totalEstimatedBytes: max(initialEstimated, preCountBytes)
                            )
                        )
                    }
                }
            } else {
                guard case .success(let validatedURL) = safetyGuard.canDelete(url: target.url) else {
                    continue
                }
                var st = stat()
                guard lstat(validatedURL.path, &st) == 0 else { continue }
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    let (_, _, cancelled) = countDirectoryTree(
                        dirPath: validatedURL.path,
                        sizeMetric: sizeMetric,
                        hardLinkTracker: countTracker,
                        isCancelled: isCancelled
                    ) { entryName, files, bytes in
                        preCountFiles += files
                        preCountBytes += bytes
                        prepareThrottle.emit(
                            DeletionProgress(
                                phase: .preparing,
                                mode: .permanent,
                                completedItems: 0,
                                totalItems: totalCount,
                                completedUnits: 0,
                                totalUnits: preCountFiles,
                                isFileGranularity: true,
                                currentItemName: entryName,
                                currentItemDetail: target.displayName,
                                bytesFreedSoFar: 0,
                                totalEstimatedBytes: max(initialEstimated, preCountBytes)
                            )
                        )
                    }
                    if cancelled {
                        cancelledInPrepare = true
                        break
                    }
                } else {
                    let fileBytes = measureFileBytes(
                        statBuf: st,
                        sizeMetric: sizeMetric,
                        hardLinkTracker: countTracker
                    )
                    preCountFiles += 1
                    preCountBytes += fileBytes
                    prepareThrottle.emit(
                        DeletionProgress(
                            phase: .preparing,
                            mode: .permanent,
                            completedItems: 0,
                            totalItems: totalCount,
                            completedUnits: 0,
                            totalUnits: preCountFiles,
                            isFileGranularity: true,
                            currentItemName: target.displayName,
                            currentItemDetail: "",
                            bytesFreedSoFar: 0,
                            totalEstimatedBytes: max(initialEstimated, preCountBytes)
                        )
                    )
                }
            }

            if cancelledInPrepare {
                break
            }
        }

        if cancelledInPrepare {
            return DeletionSummary(
                totalBytesFreed: 0,
                succeededCount: 0,
                failedItems: [],
                cancelled: true,
                succeededPaths: [],
                succeededContentDirectoryPaths: [],
                deletedFileCount: 0
            )
        }

        // Phase 2: Post-order recursive deletion with live file-level stats
        let initialTotalBytes = preCountBytes > 0 ? preCountBytes : initialEstimated
        let deleteTracker = DeletionHardLinkTracker()
        var freedTotal: Int64 = 0
        var completedFiles = 0
        var succeeded = 0
        var failures: [(String, String)] = []
        var wasCancelled = false
        var succeededPaths: [String] = []
        var succeededContentDirs: [String] = []

        func makeProgress(
            completedItems: Int,
            currentName: String,
            currentDetail: String
        ) -> DeletionProgress {
            DeletionProgress(
                phase: .deleting,
                mode: .permanent,
                completedItems: completedItems,
                totalItems: totalCount,
                completedUnits: completedFiles,
                totalUnits: max(preCountFiles, completedFiles),
                isFileGranularity: true,
                currentItemName: currentName,
                currentItemDetail: currentDetail,
                bytesFreedSoFar: freedTotal,
                totalEstimatedBytes: max(initialTotalBytes, freedTotal)
            )
        }

        deleteThrottle.emit(
            makeProgress(
                completedItems: 0,
                currentName: targets.first?.displayName ?? "",
                currentDetail: ""
            ),
            force: true
        )

        for (index, target) in targets.enumerated() {
            if isCancelled?() == true {
                wasCancelled = true
                break
            }

            if target.deleteContentsOnly {
                let outcome = deleteDirectoryContentsPermanently(
                    target: target,
                    sizeMetric: sizeMetric,
                    hardLinkTracker: deleteTracker,
                    isCancelled: isCancelled,
                    onBeforeDeleteFile: { fileName, detail in
                        deleteThrottle.emit(
                            makeProgress(
                                completedItems: index,
                                currentName: fileName,
                                currentDetail: detail
                            )
                        )
                    },
                    onFileDeleted: { fileName, detail, fileBytes in
                        completedFiles += 1
                        freedTotal += fileBytes
                        deleteThrottle.emit(
                            makeProgress(
                                completedItems: index,
                                currentName: fileName,
                                currentDetail: detail
                            )
                        )
                    }
                )
                succeededPaths.append(contentsOf: outcome.deletedPaths)
                if outcome.cancelled {
                    wasCancelled = true
                    break
                }
                if outcome.error == nil {
                    succeeded += 1
                    succeededContentDirs.append(target.url.standardizedFileURL.path)
                } else if let err = outcome.error {
                    failures.append((target.displayName, err))
                }
            } else {
                switch safetyGuard.canDelete(url: target.url) {
                case .failure(let safetyErr):
                    let entry = AuditLogEntry(
                        path: target.url.path,
                        displayName: target.displayName,
                        bytesFreed: 0,
                        mode: .permanent,
                        succeeded: false,
                        errorMessage: safetyErr.localizedDescription
                    )
                    auditStore.append(entry)
                    failures.append((target.displayName, safetyErr.localizedDescription))

                case .success(let validatedURL):
                    var st = stat()
                    if lstat(validatedURL.path, &st) != 0 {
                        let msg = String(cString: strerror(errno))
                        let entry = AuditLogEntry(
                            path: validatedURL.path,
                            displayName: target.displayName,
                            bytesFreed: 0,
                            mode: .permanent,
                            succeeded: false,
                            errorMessage: msg
                        )
                        auditStore.append(entry)
                        failures.append((target.displayName, msg))
                    } else if (st.st_mode & S_IFMT) == S_IFDIR {
                        let dirResult = removeDirectoryRecursively(
                            dirPath: validatedURL.path,
                            relativePrefix: target.displayName,
                            removeSelf: true,
                            sizeMetric: sizeMetric,
                            hardLinkTracker: deleteTracker,
                            isCancelled: isCancelled,
                            onBeforeDeleteFile: { fileName, detail in
                                deleteThrottle.emit(
                                    makeProgress(
                                        completedItems: index,
                                        currentName: fileName,
                                        currentDetail: detail
                                    )
                                )
                            },
                            onFileDeleted: { fileName, detail, fileBytes in
                                completedFiles += 1
                                freedTotal += fileBytes
                                deleteThrottle.emit(
                                    makeProgress(
                                        completedItems: index,
                                        currentName: fileName,
                                        currentDetail: detail
                                    )
                                )
                            }
                        )

                        if dirResult.cancelled {
                            wasCancelled = true
                            succeededPaths.append(contentsOf: dirResult.deletedPaths)
                            auditStore.append(AuditLogEntry(
                                path: validatedURL.path,
                                displayName: target.displayName,
                                bytesFreed: dirResult.freedBytes,
                                mode: .permanent,
                                succeeded: false,
                                errorMessage: "用户中途取消"
                            ))
                            break
                        } else if let err = dirResult.firstError {
                            succeededPaths.append(contentsOf: dirResult.deletedPaths)
                            auditStore.append(AuditLogEntry(
                                path: validatedURL.path,
                                displayName: target.displayName,
                                bytesFreed: dirResult.freedBytes,
                                mode: .permanent,
                                succeeded: dirResult.deletedFiles > 0,
                                errorMessage: err
                            ))
                            failures.append((target.displayName, err))
                        } else {
                            succeeded += 1
                            let stdTarget = target.url.standardizedFileURL.path
                            succeededPaths.append(stdTarget)
                            if validatedURL.path != stdTarget {
                                succeededPaths.append(validatedURL.path)
                            }
                            auditStore.append(AuditLogEntry(
                                path: validatedURL.path,
                                displayName: target.displayName,
                                bytesFreed: dirResult.freedBytes,
                                mode: .permanent,
                                succeeded: true
                            ))
                        }
                    } else {
                        let fileBytes = measureFileBytes(
                            statBuf: st,
                            sizeMetric: sizeMetric,
                            hardLinkTracker: deleteTracker
                        )
                        deleteThrottle.emit(
                            makeProgress(
                                completedItems: index,
                                currentName: target.displayName,
                                currentDetail: ""
                            ),
                            force: index == 0 && completedFiles == 0
                        )

                        if unlink(validatedURL.path) == 0 {
                            completedFiles += 1
                            freedTotal += fileBytes
                            succeeded += 1
                            let stdTarget = target.url.standardizedFileURL.path
                            succeededPaths.append(stdTarget)
                            if validatedURL.path != stdTarget {
                                succeededPaths.append(validatedURL.path)
                            }
                            auditStore.append(AuditLogEntry(
                                path: validatedURL.path,
                                displayName: target.displayName,
                                bytesFreed: fileBytes,
                                mode: .permanent,
                                succeeded: true
                            ))
                        } else {
                            let msg = String(cString: strerror(errno))
                            auditStore.append(AuditLogEntry(
                                path: validatedURL.path,
                                displayName: target.displayName,
                                bytesFreed: 0,
                                mode: .permanent,
                                succeeded: false,
                                errorMessage: msg
                            ))
                            failures.append((target.displayName, msg))
                        }
                    }
                }
            }

            deleteThrottle.emit(
                makeProgress(
                    completedItems: index + 1,
                    currentName: target.displayName,
                    currentDetail: ""
                ),
                force: true
            )
        }

        return DeletionSummary(
            totalBytesFreed: freedTotal,
            succeededCount: succeeded,
            failedItems: failures,
            cancelled: wasCancelled,
            succeededPaths: succeededPaths,
            succeededContentDirectoryPaths: succeededContentDirs,
            deletedFileCount: completedFiles
        )
    }

    private func deleteDirectoryContentsPermanently(
        target: DeletionTarget,
        sizeMetric: SizeMetric,
        hardLinkTracker: DeletionHardLinkTracker,
        isCancelled: (@Sendable () -> Bool)?,
        onBeforeDeleteFile: (_ fileName: String, _ detail: String) -> Void,
        onFileDeleted: (_ fileName: String, _ detail: String, _ fileBytes: Int64) -> Void
    ) -> (freed: Int64, error: String?, cancelled: Bool, deletedPaths: [String]) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
            auditStore.append(AuditLogEntry(
                path: target.url.path,
                displayName: target.displayName,
                bytesFreed: 0,
                mode: .permanent,
                succeeded: false,
                errorMessage: "目录不存在"
            ))
            return (0, "目录不存在", false, [])
        }

        guard let children = try? FileManager.default.contentsOfDirectory(
            at: target.url,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            auditStore.append(AuditLogEntry(
                path: target.url.path,
                displayName: target.displayName,
                bytesFreed: 0,
                mode: .permanent,
                succeeded: false,
                errorMessage: "无法读取目录内容（请检查访问权限）"
            ))
            return (0, "无法读取目录内容（请检查访问权限）", false, [])
        }

        var hadError: String?
        var anySucceeded = false
        var cancelled = false
        var targetFreed: Int64 = 0
        var deletedPaths: [String] = []

        for child in children {
            if isCancelled?() == true {
                cancelled = true
                break
            }

            let childName = child.lastPathComponent
            let detailPrefix = "\(target.displayName)/\(childName)"

            switch safetyGuard.canDelete(url: child) {
            case .failure(let safetyErr):
                if hadError == nil { hadError = safetyErr.localizedDescription }

            case .success(let validatedChild):
                var st = stat()
                if lstat(validatedChild.path, &st) != 0 {
                    let msg = String(cString: strerror(errno))
                    if hadError == nil { hadError = msg }
                    continue
                }

                if (st.st_mode & S_IFMT) == S_IFDIR {
                    let dirResult = removeDirectoryRecursively(
                        dirPath: validatedChild.path,
                        relativePrefix: detailPrefix,
                        removeSelf: true,
                        sizeMetric: sizeMetric,
                        hardLinkTracker: hardLinkTracker,
                        isCancelled: isCancelled,
                        onBeforeDeleteFile: onBeforeDeleteFile,
                        onFileDeleted: onFileDeleted
                    )
                    targetFreed += dirResult.freedBytes
                    if dirResult.deletedFiles > 0 { anySucceeded = true }

                    if dirResult.cancelled {
                        cancelled = true
                        deletedPaths.append(contentsOf: dirResult.deletedPaths)
                        break
                    } else if let err = dirResult.firstError {
                        if hadError == nil { hadError = err }
                        deletedPaths.append(contentsOf: dirResult.deletedPaths)
                    } else {
                        anySucceeded = true
                        appendPathVariants(
                            callerURL: target.url.appendingPathComponent(childName),
                            childURL: child,
                            validatedPath: validatedChild.path,
                            into: &deletedPaths
                        )
                    }
                } else {
                    let fileBytes = measureFileBytes(
                        statBuf: st,
                        sizeMetric: sizeMetric,
                        hardLinkTracker: hardLinkTracker
                    )
                    onBeforeDeleteFile(childName, detailPrefix)
                    if unlink(validatedChild.path) == 0 {
                        anySucceeded = true
                        targetFreed += fileBytes
                        onFileDeleted(childName, detailPrefix, fileBytes)
                        appendPathVariants(
                            callerURL: target.url.appendingPathComponent(childName),
                            childURL: child,
                            validatedPath: validatedChild.path,
                            into: &deletedPaths
                        )
                    } else {
                        let msg = String(cString: strerror(errno))
                        if hadError == nil { hadError = msg }
                    }
                }
            }

            if cancelled { break }
        }

        auditStore.append(AuditLogEntry(
            path: target.url.path,
            displayName: target.displayName,
            bytesFreed: targetFreed,
            mode: .permanent,
            succeeded: (hadError == nil || anySucceeded) && !cancelled,
            errorMessage: cancelled ? "用户中途取消" : hadError
        ))

        return (targetFreed, hadError, cancelled, deletedPaths)
    }

    private func removeDirectoryRecursively(
        dirPath: String,
        relativePrefix: String,
        removeSelf: Bool,
        sizeMetric: SizeMetric,
        hardLinkTracker: DeletionHardLinkTracker,
        isCancelled: (@Sendable () -> Bool)?,
        onBeforeDeleteFile: (_ fileName: String, _ detail: String) -> Void,
        onFileDeleted: (_ fileName: String, _ detail: String, _ fileBytes: Int64) -> Void
    ) -> RecursiveRemoveResult {
        var result = RecursiveRemoveResult()

        guard let dir = opendir(dirPath) else {
            result.firstError = String(cString: strerror(errno))
            return result
        }

        let pathPrefix = dirPath == "/" ? "/" : dirPath + "/"

        while let entry = readdir(dir) {
            if isCancelled?() == true {
                result.cancelled = true
                break
            }

            let entryName = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if entryName == "." || entryName == ".." || entryName.isEmpty {
                continue
            }

            let childPath = pathPrefix + entryName
            let childRel = relativePrefix.isEmpty ? entryName : "\(relativePrefix)/\(entryName)"

            var st = stat()
            if lstat(childPath, &st) != 0 {
                let err = errno
                if err != ENOENT {
                    if result.firstError == nil {
                        result.firstError = String(cString: strerror(err))
                    }
                }
                continue
            }

            if (st.st_mode & S_IFMT) == S_IFDIR {
                let sub = removeDirectoryRecursively(
                    dirPath: childPath,
                    relativePrefix: childRel,
                    removeSelf: true,
                    sizeMetric: sizeMetric,
                    hardLinkTracker: hardLinkTracker,
                    isCancelled: isCancelled,
                    onBeforeDeleteFile: onBeforeDeleteFile,
                    onFileDeleted: onFileDeleted
                )
                result.deletedFiles += sub.deletedFiles
                result.freedBytes += sub.freedBytes
                if result.firstError == nil { result.firstError = sub.firstError }
                result.deletedPaths.append(contentsOf: sub.deletedPaths)
                if sub.cancelled {
                    result.cancelled = true
                    break
                }
            } else {
                let fileBytes = measureFileBytes(
                    statBuf: st,
                    sizeMetric: sizeMetric,
                    hardLinkTracker: hardLinkTracker
                )
                onBeforeDeleteFile(entryName, childRel)
                if unlink(childPath) == 0 {
                    result.deletedFiles += 1
                    result.freedBytes += fileBytes
                    result.deletedPaths.append(childPath)
                    onFileDeleted(entryName, childRel, fileBytes)
                } else {
                    let msg = String(cString: strerror(errno))
                    if result.firstError == nil {
                        result.firstError = msg
                    }
                }
            }
        }

        closedir(dir)

        if !result.cancelled && result.firstError == nil && removeSelf {
            if rmdir(dirPath) != 0 {
                let msg = String(cString: strerror(errno))
                if result.firstError == nil {
                    result.firstError = msg
                }
            }
        }

        return result
    }

    // MARK: - Trash Mode (Preserves Directory Structure + Real-Time Child Stats)

    private func moveTargetsToTrash(
        targets: [DeletionTarget],
        sizeMetric: SizeMetric,
        isCancelled: (@Sendable () -> Bool)?,
        onProgress: (@Sendable (DeletionProgress) -> Void)?
    ) -> DeletionSummary {
        let totalCount = targets.count
        let initialEstimated = targets.reduce(Int64(0)) { $0 + $1.estimatedBytes }
        let hasContentDirs = targets.contains { $0.deleteContentsOnly }
        let throttle = ProgressThrottle(minInterval: progressReportInterval, onProgress: onProgress)

        var plans: [TrashTargetPlan] = []
        plans.reserveCapacity(targets.count)
        var totalUnits = 0
        var plannedTotalBytes: Int64 = 0
        var cancelledInPrepare = false

        if hasContentDirs {
            throttle.emit(
                DeletionProgress(
                    phase: .preparing,
                    mode: .trash,
                    completedItems: 0,
                    totalItems: totalCount,
                    completedUnits: 0,
                    totalUnits: 0,
                    isFileGranularity: false,
                    currentItemName: "正在准备待清理项目...",
                    currentItemDetail: "",
                    bytesFreedSoFar: 0,
                    totalEstimatedBytes: initialEstimated
                ),
                force: true
            )
        }

        let measureTracker = DeletionHardLinkTracker()

        for target in targets {
            if isCancelled?() == true {
                cancelledInPrepare = true
                break
            }

            if target.deleteContentsOnly {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
                    plans.append(.directoryContents(target: target, children: nil, preflightError: "目录不存在"))
                    totalUnits += 1
                    plannedTotalBytes += target.estimatedBytes
                    continue
                }
                guard let children = try? FileManager.default.contentsOfDirectory(
                    at: target.url,
                    includingPropertiesForKeys: nil,
                    options: []
                ) else {
                    plans.append(.directoryContents(target: target, children: nil, preflightError: "无法读取目录内容（请检查访问权限）"))
                    totalUnits += 1
                    plannedTotalBytes += target.estimatedBytes
                    continue
                }

                var childPlans: [TrashChildPlan] = []
                childPlans.reserveCapacity(children.count)
                var measuredDirBytes: Int64 = 0

                for child in children {
                    if isCancelled?() == true {
                        cancelledInPrepare = true
                        break
                    }
                    var childBytes: Int64 = 0
                    var st = stat()
                    if lstat(child.path, &st) == 0 {
                        if (st.st_mode & S_IFMT) == S_IFDIR {
                            let (_, bytes, cancelled) = countDirectoryTree(
                                dirPath: child.path,
                                sizeMetric: sizeMetric,
                                hardLinkTracker: measureTracker,
                                isCancelled: isCancelled,
                                onDiscover: nil
                            )
                            if cancelled {
                                cancelledInPrepare = true
                                break
                            }
                            childBytes = bytes
                        } else {
                            childBytes = measureFileBytes(
                                statBuf: st,
                                sizeMetric: sizeMetric,
                                hardLinkTracker: measureTracker
                            )
                        }
                    }
                    childPlans.append(TrashChildPlan(url: child, bytes: childBytes))
                    measuredDirBytes += childBytes
                }

                if cancelledInPrepare { break }
                plans.append(.directoryContents(target: target, children: childPlans, preflightError: nil))
                totalUnits += childPlans.count
                plannedTotalBytes += measuredDirBytes > 0 ? measuredDirBytes : target.estimatedBytes
            } else {
                plans.append(.single(target))
                totalUnits += 1
                plannedTotalBytes += target.estimatedBytes
            }
        }

        if cancelledInPrepare {
            return DeletionSummary(
                totalBytesFreed: 0,
                succeededCount: 0,
                failedItems: [],
                cancelled: true,
                succeededPaths: [],
                succeededContentDirectoryPaths: [],
                deletedFileCount: 0
            )
        }

        let effectiveTotalBytes = max(initialEstimated, plannedTotalBytes)
        var freedTotal: Int64 = 0
        var completedUnits = 0
        var succeeded = 0
        var failures: [(String, String)] = []
        var wasCancelled = false
        var succeededPaths: [String] = []
        var succeededContentDirs: [String] = []

        func makeTrashProgress(
            completedItems: Int,
            currentName: String,
            currentDetail: String
        ) -> DeletionProgress {
            DeletionProgress(
                phase: .deleting,
                mode: .trash,
                completedItems: completedItems,
                totalItems: totalCount,
                completedUnits: completedUnits,
                totalUnits: max(totalUnits, completedUnits),
                isFileGranularity: false,
                currentItemName: currentName,
                currentItemDetail: currentDetail,
                bytesFreedSoFar: freedTotal,
                totalEstimatedBytes: max(effectiveTotalBytes, freedTotal)
            )
        }

        throttle.emit(
            makeTrashProgress(
                completedItems: 0,
                currentName: targets.first?.displayName ?? "",
                currentDetail: ""
            ),
            force: true
        )

        for (index, plan) in plans.enumerated() {
            if isCancelled?() == true {
                wasCancelled = true
                break
            }

            switch plan {
            case .single(let target):
                throttle.emit(
                    makeTrashProgress(
                        completedItems: index,
                        currentName: target.displayName,
                        currentDetail: ""
                    )
                )

                let entry = trashSingleURL(
                    url: target.url,
                    displayName: target.displayName,
                    estimatedBytes: target.estimatedBytes,
                    recordAudit: true
                )
                completedUnits += 1
                if entry.succeeded {
                    freedTotal += entry.bytesFreed
                    succeeded += 1
                    let stdPath = target.url.standardizedFileURL.path
                    succeededPaths.append(stdPath)
                    if entry.path != stdPath {
                        succeededPaths.append(entry.path)
                    }
                } else {
                    failures.append((target.displayName, entry.errorMessage ?? "未知错误"))
                }

                throttle.emit(
                    makeTrashProgress(
                        completedItems: index + 1,
                        currentName: target.displayName,
                        currentDetail: ""
                    ),
                    force: true
                )

            case .directoryContents(let target, let childPlans, let preflightError):
                if let preflightError {
                    completedUnits += 1
                    auditStore.append(AuditLogEntry(
                        path: target.url.path,
                        displayName: target.displayName,
                        bytesFreed: 0,
                        mode: .trash,
                        succeeded: false,
                        errorMessage: preflightError
                    ))
                    failures.append((target.displayName, preflightError))
                    throttle.emit(
                        makeTrashProgress(
                            completedItems: index + 1,
                            currentName: target.displayName,
                            currentDetail: ""
                        ),
                        force: true
                    )
                    continue
                }

                let children = childPlans ?? []
                var hadError: String?
                var anySucceeded = false
                var targetFreed: Int64 = 0

                for child in children {
                    if isCancelled?() == true {
                        wasCancelled = true
                        break
                    }

                    let childName = child.url.lastPathComponent
                    throttle.emit(
                        makeTrashProgress(
                            completedItems: index,
                            currentName: childName,
                            currentDetail: target.displayName
                        )
                    )

                    let outcome = trashSingleURL(
                        url: child.url,
                        displayName: "\(target.displayName)/\(childName)",
                        estimatedBytes: child.bytes,
                        recordAudit: false
                    )
                    completedUnits += 1
                    if outcome.succeeded {
                        anySucceeded = true
                        targetFreed += child.bytes
                        freedTotal += child.bytes
                        appendPathVariants(
                            callerURL: target.url.appendingPathComponent(childName),
                            childURL: child.url,
                            validatedPath: outcome.path,
                            into: &succeededPaths
                        )
                        throttle.emit(
                            makeTrashProgress(
                                completedItems: index,
                                currentName: childName,
                                currentDetail: target.displayName
                            )
                        )
                    } else if hadError == nil {
                        hadError = outcome.errorMessage
                    }
                }

                let recordedFreed = anySucceeded ? max(targetFreed, target.estimatedBytes > 0 && targetFreed == 0 ? target.estimatedBytes : targetFreed) : 0
                if anySucceeded && targetFreed == 0 && target.estimatedBytes > 0 {
                    freedTotal += target.estimatedBytes
                }

                auditStore.append(AuditLogEntry(
                    path: target.url.path,
                    displayName: target.displayName,
                    bytesFreed: recordedFreed,
                    mode: .trash,
                    succeeded: (hadError == nil || anySucceeded) && !wasCancelled,
                    errorMessage: wasCancelled ? "用户中途取消" : hadError
                ))

                if wasCancelled {
                    break
                }

                if hadError == nil {
                    succeeded += 1
                    succeededContentDirs.append(target.url.standardizedFileURL.path)
                } else if let err = hadError {
                    failures.append((target.displayName, err))
                }

                throttle.emit(
                    makeTrashProgress(
                        completedItems: index + 1,
                        currentName: target.displayName,
                        currentDetail: ""
                    ),
                    force: true
                )
            }
        }

        return DeletionSummary(
            totalBytesFreed: freedTotal,
            succeededCount: succeeded,
            failedItems: failures,
            cancelled: wasCancelled,
            succeededPaths: succeededPaths,
            succeededContentDirectoryPaths: succeededContentDirs,
            deletedFileCount: completedUnits
        )
    }

    private func trashSingleURL(
        url: URL,
        displayName: String,
        estimatedBytes: Int64,
        recordAudit: Bool
    ) -> AuditLogEntry {
        let validation = safetyGuard.canDelete(url: url)
        switch validation {
        case .failure(let safetyErr):
            let entry = AuditLogEntry(
                path: url.path,
                displayName: displayName,
                bytesFreed: 0,
                mode: .trash,
                succeeded: false,
                errorMessage: safetyErr.localizedDescription
            )
            if recordAudit { auditStore.append(entry) }
            return entry

        case .success(let validatedURL):
            do {
                try trashItemHandler(validatedURL)
                let entry = AuditLogEntry(
                    path: validatedURL.path,
                    displayName: displayName,
                    bytesFreed: estimatedBytes,
                    mode: .trash,
                    succeeded: true
                )
                if recordAudit { auditStore.append(entry) }
                return entry
            } catch {
                let entry = AuditLogEntry(
                    path: validatedURL.path,
                    displayName: displayName,
                    bytesFreed: 0,
                    mode: .trash,
                    succeeded: false,
                    errorMessage: error.localizedDescription
                )
                if recordAudit { auditStore.append(entry) }
                return entry
            }
        }
    }

    // MARK: - POSIX Tree Counting & Byte Measurement Helpers

    private func countDirectoryTree(
        dirPath: String,
        sizeMetric: SizeMetric,
        hardLinkTracker: DeletionHardLinkTracker,
        isCancelled: (@Sendable () -> Bool)?,
        onDiscover: ((_ entryName: String, _ addedFiles: Int, _ addedBytes: Int64) -> Void)?
    ) -> (files: Int, bytes: Int64, cancelled: Bool) {
        guard let dir = opendir(dirPath) else {
            return (0, 0, false)
        }
        defer { closedir(dir) }

        let pathPrefix = dirPath == "/" ? "/" : dirPath + "/"
        var totalFiles = 0
        var totalBytes: Int64 = 0

        while let entry = readdir(dir) {
            if isCancelled?() == true {
                return (totalFiles, totalBytes, true)
            }

            let entryName = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if entryName == "." || entryName == ".." || entryName.isEmpty {
                continue
            }

            let childPath = pathPrefix + entryName
            var st = stat()
            guard lstat(childPath, &st) == 0 else { continue }

            if (st.st_mode & S_IFMT) == S_IFDIR {
                let sub = countDirectoryTree(
                    dirPath: childPath,
                    sizeMetric: sizeMetric,
                    hardLinkTracker: hardLinkTracker,
                    isCancelled: isCancelled,
                    onDiscover: onDiscover
                )
                totalFiles += sub.files
                totalBytes += sub.bytes
                if sub.cancelled {
                    return (totalFiles, totalBytes, true)
                }
            } else {
                let fileBytes = measureFileBytes(
                    statBuf: st,
                    sizeMetric: sizeMetric,
                    hardLinkTracker: hardLinkTracker
                )
                totalFiles += 1
                totalBytes += fileBytes
                onDiscover?(entryName, 1, fileBytes)
            }
        }

        return (totalFiles, totalBytes, false)
    }

    private func measureFileBytes(
        statBuf: stat,
        sizeMetric: SizeMetric,
        hardLinkTracker: DeletionHardLinkTracker
    ) -> Int64 {
        let fmt = statBuf.st_mode & S_IFMT
        if fmt == S_IFLNK || fmt == S_IFDIR {
            return 0
        }
        guard hardLinkTracker.shouldCount(
            dev: statBuf.st_dev,
            inode: UInt64(statBuf.st_ino),
            linkCount: UInt32(statBuf.st_nlink)
        ) else {
            return 0
        }
        switch sizeMetric {
        case .allocated:
            if (statBuf.st_flags & UInt32(SF_DATALESS)) != 0 {
                return 0
            }
            return max(0, Int64(statBuf.st_blocks) * 512)
        case .logical:
            return max(0, Int64(statBuf.st_size))
        }
    }

    private func appendPathVariants(
        callerURL: URL,
        childURL: URL,
        validatedPath: String,
        into paths: inout [String]
    ) {
        let callerPath = callerURL.standardizedFileURL.path
        paths.append(callerPath)
        let childStd = childURL.standardizedFileURL.path
        if childStd != callerPath {
            paths.append(childStd)
        }
        if validatedPath != callerPath && validatedPath != childStd {
            paths.append(validatedPath)
        }
    }
}
