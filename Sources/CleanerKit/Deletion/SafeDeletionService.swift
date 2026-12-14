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

public struct DeletionSummary: Sendable {
    public let totalBytesFreed: Int64
    public let succeededCount: Int
    public let failedItems: [(name: String, reason: String)]

    public init(
        totalBytesFreed: Int64,
        succeededCount: Int,
        failedItems: [(name: String, reason: String)]
    ) {
        self.totalBytesFreed = totalBytesFreed
        self.succeededCount = succeededCount
        self.failedItems = failedItems
    }
}

public final class SafeDeletionService {
    private let safetyGuard: PathSafetyGuard
    private let auditStore: AuditLogStore

    public init(
        safetyGuard: PathSafetyGuard = PathSafetyGuard(),
        auditStore: AuditLogStore = AuditLogStore()
    ) {
        self.safetyGuard = safetyGuard
        self.auditStore = auditStore
    }

    public func delete(targets: [DeletionTarget], mode: DeletionMode) -> DeletionSummary {
        var freedTotal: Int64 = 0
        var succeeded = 0
        var failures: [(String, String)] = []

        for target in targets {
            if target.deleteContentsOnly {
                let result = deleteDirectoryContents(target: target, mode: mode)
                freedTotal += result.freed
                if result.error == nil {
                    succeeded += 1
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
                } else {
                    failures.append((target.displayName, result.errorMessage ?? "未知错误"))
                }
            }
        }

        return DeletionSummary(
            totalBytesFreed: freedTotal,
            succeededCount: succeeded,
            failedItems: failures
        )
    }

    private func deleteDirectoryContents(target: DeletionTarget, mode: DeletionMode) -> (freed: Int64, error: String?) {
        // Ensure the parent container itself exists and is a directory
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
            return (0, "目录不存在")
        }

        guard let children = try? FileManager.default.contentsOfDirectory(
            at: target.url,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return (0, "无法读取目录内容（请检查访问权限）")
        }

        var hadError: String?
        var anySucceeded = false

        for child in children {
            let outcome = deleteSingleURL(
                url: child,
                displayName: "\(target.displayName)/\(child.lastPathComponent)",
                estimatedBytes: 0,
                mode: mode,
                recordAudit: false
            )
            if outcome.succeeded {
                anySucceeded = true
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
            succeeded: hadError == nil || anySucceeded,
            errorMessage: hadError
        )
        auditStore.append(entry)

        return (freed, hadError)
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
