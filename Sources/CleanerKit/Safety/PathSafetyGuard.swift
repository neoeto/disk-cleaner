import Darwin
import Foundation

public enum RiskLevel: String, Codable, Sendable {
    case safe
    case review
    case protected

    public var displayName: String {
        switch self {
        case .safe: return "安全清理"
        case .review: return "建议确认"
        case .protected: return "受保护"
        }
    }
}

public enum SafetyError: Error, LocalizedError, Equatable {
    case protectedPath(String)
    case missingPath(String)
    case symlinkEscape(String)

    public var errorDescription: String? {
        switch self {
        case .protectedPath(let path):
            return "受保护路径禁止删除：\(path)"
        case .missingPath(let path):
            return "路径不存在：\(path)"
        case .symlinkEscape(let path):
            return "检测到符号链接指向受保护目录：\(path)"
        }
    }
}

public struct PathSafetyGuard: Sendable {
    private static let systemProtectedExactOrPrefix: [String] = [
        "/System",
        "/usr",
        "/bin",
        "/sbin",
        "/Library/Apple",
        "/private/var/db",
        "/private/var/protected"
    ]

    private static let exactProtectedRoots: Set<String> = [
        "/",
        "/Applications",
        "/Library",
        "/Users",
        "/Volumes",
        "/private",
        "/private/var",
        "/private/tmp",
        "/tmp"
    ]

    private let homePath: String
    private let protectedHomeRoots: Set<String>
    private let protectedHomePrefixes: [String]
    private let safeCachePrefixes: [String]

    public init(homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let resolvedHome = Self.resolveCanonicalPath(homeDirectoryURL.path) ?? homeDirectoryURL.standardizedFileURL.path
        self.homePath = resolvedHome

        let topUserDirs = [
            resolvedHome,
            resolvedHome + "/Applications",
            resolvedHome + "/Library",
            resolvedHome + "/Library/Caches",
            resolvedHome + "/Library/Logs",
            resolvedHome + "/Library/Application Support",
            resolvedHome + "/Desktop",
            resolvedHome + "/Documents",
            resolvedHome + "/Downloads",
            resolvedHome + "/Movies",
            resolvedHome + "/Music",
            resolvedHome + "/Pictures",
            resolvedHome + "/.Trash"
        ]
        self.protectedHomeRoots = Set(topUserDirs)

        self.protectedHomePrefixes = [
            resolvedHome + "/Library/Keychains",
            resolvedHome + "/Library/Application Support/MobileSync"
        ]

        self.safeCachePrefixes = [
            resolvedHome + "/Library/Caches/",
            resolvedHome + "/Library/Logs/",
            resolvedHome + "/Library/Developer/Xcode/DerivedData/",
            resolvedHome + "/Library/Developer/CoreSimulator/Caches/",
            resolvedHome + "/Library/Developer/Xcode/UserData/Previews/",
            resolvedHome + "/.npm/_cacache/",
            resolvedHome + "/.cargo/registry/cache/",
            resolvedHome + "/.gradle/caches/"
        ]
    }

    public func classify(url: URL) -> RiskLevel {
        let rawPath = url.standardizedFileURL.path

        if Self.exactProtectedRoots.contains(rawPath) || protectedHomeRoots.contains(rawPath) {
            return .protected
        }

        // Check symlink target if this URL is itself a symlink or contains symlinks
        if let resolved = Self.resolveCanonicalPath(rawPath) {
            if isProtectedCanonicalPath(resolved) {
                return .protected
            }
            for safePrefix in safeCachePrefixes {
                if resolved.hasPrefix(safePrefix) {
                    return .safe
                }
            }
            return .review
        } else {
            // If path doesn't exist yet (or is broken symlink), check parent canonical path + component
            if let parentResolved = Self.resolveParentAndAppend(rawPath) {
                if isProtectedCanonicalPath(parentResolved) {
                    return .protected
                }
                for safePrefix in safeCachePrefixes {
                    if parentResolved.hasPrefix(safePrefix) {
                        return .safe
                    }
                }
            } else if isProtectedCanonicalPath(rawPath) {
                return .protected
            }
            return .review
        }
    }

    public func canDelete(url: URL) -> Result<URL, SafetyError> {
        let rawPath = url.standardizedFileURL.path

        if Self.exactProtectedRoots.contains(rawPath) || protectedHomeRoots.contains(rawPath) {
            return .failure(.protectedPath(rawPath))
        }

        // Check if symlink itself points to a protected destination
        var st = stat()
        let exists = (lstat(rawPath, &st) == 0)
        if !exists {
            return .failure(.missingPath(rawPath))
        }

        let isSymlink = (st.st_mode & S_IFMT) == S_IFLNK
        if isSymlink {
            if let resolvedTarget = Self.resolveCanonicalPath(rawPath), isProtectedCanonicalPath(resolvedTarget) {
                return .failure(.symlinkEscape(rawPath))
            }
            // Deleting a non-escaping symlink itself is fine as long as its parent isn't protected root
            if let parentResolved = Self.resolveParentAndAppend(rawPath), isProtectedCanonicalPath(parentResolved) {
                return .failure(.protectedPath(rawPath))
            }
            return .success(url.standardizedFileURL)
        }

        guard let canonical = Self.resolveCanonicalPath(rawPath) else {
            return .failure(.missingPath(rawPath))
        }

        if isProtectedCanonicalPath(canonical) {
            return .failure(.protectedPath(rawPath))
        }

        return .success(URL(fileURLWithPath: canonical))
    }

    private func isProtectedCanonicalPath(_ path: String) -> Bool {
        if Self.exactProtectedRoots.contains(path) || protectedHomeRoots.contains(path) {
            return true
        }
        for prefix in Self.systemProtectedExactOrPrefix {
            if path == prefix || path.hasPrefix(prefix + "/") {
                return true
            }
        }
        for prefix in protectedHomePrefixes {
            if path == prefix || path.hasPrefix(prefix + "/") {
                return true
            }
        }
        return false
    }

    public static func resolveCanonicalPath(_ path: String) -> String? {
        guard let cString = realpath(path, nil) else { return nil }
        defer { free(cString) }
        return String(cString: cString)
    }

    private static func resolveParentAndAppend(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let parentPath = url.deletingLastPathComponent().path
        guard let resolvedParent = resolveCanonicalPath(parentPath) else { return nil }
        return URL(fileURLWithPath: resolvedParent).appendingPathComponent(url.lastPathComponent).path
    }
}
