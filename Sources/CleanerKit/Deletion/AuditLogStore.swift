import Foundation

public enum DeletionMode: String, Codable, Sendable {
    case trash
    case permanent

    public var displayName: String {
        switch self {
        case .trash: return "移至废纸篓"
        case .permanent: return "彻底删除"
        }
    }
}

public struct AuditLogEntry: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let path: String
    public let displayName: String
    public let bytesFreed: Int64
    public let mode: DeletionMode
    public let succeeded: Bool
    public let errorMessage: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        path: String,
        displayName: String,
        bytesFreed: Int64,
        mode: DeletionMode,
        succeeded: Bool,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.path = path
        self.displayName = displayName
        self.bytesFreed = bytesFreed
        self.mode = mode
        self.succeeded = succeeded
        self.errorMessage = errorMessage
    }
}

public final class AuditLogStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL = AuditLogStore.defaultFileURL()) {
        self.fileURL = fileURL
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("DiskLens/audit.jsonl")
    }

    public func append(_ entry: AuditLogEntry) {
        lock.lock()
        defer { lock.unlock() }

        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let data = try? encoder.encode(entry),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")

        guard let lineData = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: fileURL.path),
           let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { handle.closeFile() }
            handle.seekToEndOfFile()
            handle.write(lineData)
        } else {
            try? lineData.write(to: fileURL, options: .atomic)
        }
    }

    public func loadAll() -> [AuditLogEntry] {
        lock.lock()
        defer { lock.unlock() }

        guard let data = try? Data(contentsOf: fileURL),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }

        let entries: [AuditLogEntry] = content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line in
                guard let lineData = String(line).data(using: .utf8) else { return nil }
                return try? decoder.decode(AuditLogEntry.self, from: lineData)
            }
        return entries.reversed()
    }
}
