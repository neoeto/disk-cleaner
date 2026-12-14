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

public struct DeletionProgress: Sendable, Equatable {
    public let completedItems: Int
    public let totalItems: Int
    public let currentItemName: String
    public let bytesFreedSoFar: Int64
    public let totalEstimatedBytes: Int64

    public init(
        completedItems: Int,
        totalItems: Int,
        currentItemName: String,
        bytesFreedSoFar: Int64,
        totalEstimatedBytes: Int64
    ) {
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.currentItemName = currentItemName
        self.bytesFreedSoFar = bytesFreedSoFar
        self.totalEstimatedBytes = totalEstimatedBytes
    }

    public var fraction: Double {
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

    public init(
        totalBytesFreed: Int64,
        succeededCount: Int,
        failedItems: [(name: String, reason: String)],
        cancelled: Bool = false,
        succeededPaths: [String] = [],
        succeededContentDirectoryPaths: [String] = []
    ) {
        self.totalBytesFreed = totalBytesFreed
        self.succeededCount = succeededCount
        self.failedItems = failedItems
        self.cancelled = cancelled
        self.succeededPaths = succeededPaths
        self.succeededContentDirectoryPaths = succeededContentDirectoryPaths
    }
}

public final class SafeDeletionService: @unchecked Sendable {
    private let safetyGuard: PathSafetyGuard
    private let auditStore: AuditLogStore

    public init(
        safetyGuard: PathSafetyGuard = PathSafetyGuard(),
        auditStore: AuditLogStore = AuditLogStore()
    ) {
        self.safetyGuard = safetyGuard
        self.auditStore = auditStore
    }

    public func delete(
        targets: [DeletionTarget],
        mode: DeletionMode,
        isCancelled: (@Sendable () -> Bool)? = nil,
        onProgress: (@Sendable (DeletionProgress) -> Void)? = nil
    ) -> DeletionSummary {
        var freedTotal: Int64 = 0
        var succeeded = 0
        var failures: [(String, String)] = []
        var wasCancelled = false
        var succeededPaths: [String] = []
        var succeededContentDirs: [String] = []

        let totalCount = targets.count
        let totalEstimated = targets.reduce(Int64(0)) { $0 + $1.estimatedBytes }

        for (index, target) in targets.enumerated() {
            if isCancelled?() == true {
                wasCancelled = true
                break
            }

            onProgress?(DeletionProgress(
                completedItems: index,
                totalItems: totalCount,
                currentItemName: target.displayName,
                bytesFreedSoFar: freedTotal,
                totalEstimatedBytes: totalEstimated
            ))

            if target.deleteContentsOnly {
                let result = deleteDirectoryContents(
                    target: target,
                    targetIndex: index,
                    totalTargets: totalCount,
                    freedBefore: freedTotal,
                    totalEstimated: totalEstimated,
                    mode: mode,
                    isCancelled: isCancelled,
                    onProgress: onProgress
                )
                freedTotal += result.freed
                succeededPaths.append(contentsOf: result.deletedChildPaths)
                if result.cancelled {
                    wasCancelled = true
                    break
                }
                if result.error == nil {
                    succeeded += 1
                    succeededContentDirs.append(target.url.standardizedFileURL.path)
                } else if let err = result.error {
                    failures.append((target.displayName, err))
                }
            } else {
                let result = deleteSingleURL(
                    url: target.url,
                    displayName: target.displayName,
                    estimatedBytes: target.estimatedBytes,
                    mode: mode
                )
                if result.succeeded {
                    freedTotal += result.bytesFreed
                    succeeded += 1
                    succeededPaths.append(target.url.standardizedFileURL.path)
                    if result.path != target.url.standardizedFileURL.path {
                        succeededPaths.append(result.path)
                    }
                } else {
                    failures.append((target.displayName, result.errorMessage ?? "未知错误"))
                }
            }

            onProgress?(DeletionProgress(
                completedItems: index + 1,
                totalItems: totalCount,
                currentItemName: target.displayName,
                bytesFreedSoFar: freedTotal,
                totalEstimatedBytes: totalEstimated
            ))
        }

        return DeletionSummary(
            totalBytesFreed: freedTotal,
            succeededCount: succeeded,
            failedItems: failures,
            cancelled: wasCancelled,
            succeededPaths: succeededPaths,
            succeededContentDirectoryPaths: succeededContentDirs
        )
    }

    private func deleteDirectoryContents(
        target: DeletionTarget,
        targetIndex: Int,
        totalTargets: Int,
        freedBefore: Int64,
        totalEstimated: Int64,
        mode: DeletionMode,
        isCancelled: (@Sendable () -> Bool)?,
        onProgress: (@Sendable (DeletionProgress) -> Void)?
    ) -> (freed: Int64, error: String?, cancelled: Bool, deletedChildPaths: [String]) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
            return (0, "目录不存在", false, [])
        }

        guard let children = try? FileManager.default.contentsOfDirectory(
            at: target.url,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return (0, "无法读取目录内容（请检查访问权限）", false, [])
        }

        var hadError: String?
        var anySucceeded = false
        var lastReportTime = CFAbsoluteTimeGetCurrent()
        var cancelled = false
        var deletedChildren: [String] = []

        for child in children {
            if isCancelled?() == true {
                cancelled = true
                break
            }

            let now = CFAbsoluteTimeGetCurrent()
            if now - lastReportTime >= 0.08 {
                lastReportTime = now
                onProgress?(DeletionProgress(
                    completedItems: targetIndex,
                    totalItems: totalTargets,
                    currentItemName: "\(target.displayName)/\(child.lastPathComponent)",
                    bytesFreedSoFar: freedBefore,
                    totalEstimatedBytes: totalEstimated
                ))
            }

            let outcome = deleteSingleURL(
                url: child,
                displayName: "\(target.displayName)/\(child.lastPathComponent)",
                estimatedBytes: 0,
                mode: mode,
                recordAudit: false
            )
            if outcome.succeeded {
                anySucceeded = true
                let callerPath = target.url.appendingPathComponent(child.lastPathComponent).standardizedFileURL.path
                deletedChildren.append(callerPath)
                let childStd = child.standardizedFileURL.path
                if childStd != callerPath {
                    deletedChildren.append(childStd)
                }
                if outcome.path != callerPath && outcome.path != childStd {
                    deletedChildren.append(outcome.path)
                }
            } else if hadError == nil {
                hadError = outcome.errorMessage
            }
        }

        let freed = anySucceeded ? target.estimatedBytes : 0
        let entry = AuditLogEntry(
            path: target.url.path,
            displayName: target.displayName,
            bytesFreed: freed,
            mode: mode,
            succeeded: (hadError == nil || anySucceeded) && !cancelled,
            errorMessage: cancelled ? "用户中途取消" : hadError
        )
        auditStore.append(entry)

        return (freed, hadError, cancelled, deletedChildren)
    }

    private func deleteSingleURL(
        url: URL,
        displayName: String,
        estimatedBytes: Int64,
        mode: DeletionMode,
        recordAudit: Bool = true
    ) -> AuditLogEntry {
        let validation = safetyGuard.canDelete(url: url)
        switch validation {
        case .failure(let safetyErr):
            let entry = AuditLogEntry(
                path: url.path,
                displayName: displayName,
                bytesFreed: 0,
                mode: mode,
                succeeded: false,
                errorMessage: safetyErr.localizedDescription
            )
            if recordAudit { auditStore.append(entry) }
            return entry

        case .success(let validatedURL):
            do {
                switch mode {
                case .trash:
                    var trashedURL: NSURL?
                    try FileManager.default.trashItem(at: validatedURL, resultingItemURL: &trashedURL)
                case .permanent:
                    try FileManager.default.removeItem(at: validatedURL)
                }

                let entry = AuditLogEntry(
                    path: validatedURL.path,
                    displayName: displayName,
                    bytesFreed: estimatedBytes,
                    mode: mode,
                    succeeded: true
                )
                if recordAudit { auditStore.append(entry) }
                return entry
            } catch {
                let entry = AuditLogEntry(
                    path: validatedURL.path,
                    displayName: displayName,
                    bytesFreed: 0,
                    mode: mode,
                    succeeded: false,
                    errorMessage: error.localizedDescription
                )
                if recordAudit { auditStore.append(entry) }
                return entry
            }
        }
    }
}
