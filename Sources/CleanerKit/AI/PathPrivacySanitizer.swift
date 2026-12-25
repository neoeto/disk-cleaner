import Foundation

public struct PathPrivacySanitizer: Sendable {
    private let homePath: String
    private let canonicalHomePath: String?

    public init(homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homePath = homeDirectoryURL.standardizedFileURL.path
        self.canonicalHomePath = PathSafetyGuard.resolveCanonicalPath(self.homePath)
    }

    /// Replaces the current user's home directory with `~` and masks other `/Users/<name>/` segments.
    public func sanitize(path: String) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path

        if let replaced = replaceHomePrefix(in: standardized, prefix: homePath) {
            return replaced
        }
        if let canonical = canonicalHomePath,
           let replaced = replaceHomePrefix(in: standardized, prefix: canonical) {
            return replaced
        }

        // Mask any other /Users/<username> path segment so usernames never leave the device
        return maskGenericUsersPrefix(in: standardized)
    }

    public func sanitize(url: URL) -> String {
        sanitize(path: url.standardizedFileURL.path)
    }

    /// Sanitizes any occurrences of the current user's home directory inside free-form hint text.
    public func sanitizeText(_ text: String) -> String {
        var result = text
        if !homePath.isEmpty && homePath != "/" {
            result = result.replacingOccurrences(of: homePath, with: "~")
        }
        if let canonical = canonicalHomePath, !canonical.isEmpty, canonical != "/", canonical != homePath {
            result = result.replacingOccurrences(of: canonical, with: "~")
        }
        return result
    }

    private func replaceHomePrefix(in path: String, prefix: String) -> String? {
        guard !prefix.isEmpty, prefix != "/" else { return nil }
        if path == prefix {
            return "~"
        }
        let slashPrefix = prefix.hasSuffix("/") ? prefix : prefix + "/"
        if path.hasPrefix(slashPrefix) {
            return "~/" + String(path.dropFirst(slashPrefix.count))
        }
        return nil
    }

    private func maskGenericUsersPrefix(in path: String) -> String {
        let prefixes = ["/Users/", "/private/Users/"]
        for prefix in prefixes {
            guard path.hasPrefix(prefix) else { continue }
            let rest = path.dropFirst(prefix.count)
            guard !rest.isEmpty else { return path }

            let components = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = components.first, !first.isEmpty else { return path }
            let username = String(first)
            // Keep macOS Shared directory literal since it is non-personal
            if username == "Shared" {
                return path
            }
            if components.count > 1 {
                return "/Users/<user>/" + String(components[1])
            } else {
                return "/Users/<user>"
            }
        }
        return path
    }
}
