import Foundation
import Security

public protocol AIKeyStorage: Sendable {
    func loadKey(forAccount account: String) -> String?
    func saveKey(_ key: String, forAccount account: String) throws
    func deleteKey(forAccount account: String) throws
}

public enum AIKeychainError: Error, LocalizedError, Equatable {
    case unhandledStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unhandledStatus(let status):
            return "钥匙串操作失败 (OSStatus: \(status))"
        }
    }
}

public final class AIKeychainStore: AIKeyStorage, @unchecked Sendable {
    private let service: String

    public init(service: String = "com.disklens.ai") {
        self.service = service
    }

    public func loadKey(forAccount account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func saveKey(_ key: String, forAccount account: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteKey(forAccount: account)
            return
        }

        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let existingStatus = SecItemCopyMatching(query as CFDictionary, nil)
        if existingStatus == errSecSuccess {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data
            ]
            let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw AIKeychainError.unhandledStatus(updateStatus)
            }
        } else if existingStatus == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw AIKeychainError.unhandledStatus(addStatus)
            }
        } else {
            throw AIKeychainError.unhandledStatus(existingStatus)
        }
    }

    public func deleteKey(forAccount account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AIKeychainError.unhandledStatus(status)
        }
    }
}

public final class InMemoryKeyStorage: AIKeyStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var store: [String: String] = [:]

    public init(initial: [String: String] = [:]) {
        self.store = initial
    }

    public func loadKey(forAccount account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let val = store[account]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (val?.isEmpty == false) ? val : nil
    }

    public func saveKey(_ key: String, forAccount account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            store.removeValue(forKey: account)
        } else {
            store[account] = trimmed
        }
    }

    public func deleteKey(forAccount account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        store.removeValue(forKey: account)
    }
}
