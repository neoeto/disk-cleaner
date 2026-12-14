import Foundation

public struct SemanticVersion: Comparable, Hashable, CustomStringConvertible, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int = 0, patch: Int = 0, prerelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = prerelease
    }

    public init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        // Strip optional build metadata (+...)
        if let plusIdx = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIdx])
        }

        let coreAndPre = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreStr = String(coreAndPre[0])
        let preStr: String? = coreAndPre.count > 1 && !coreAndPre[1].isEmpty ? String(coreAndPre[1]) : nil

        let parts = coreStr.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 && parts.count <= 3 else { return nil }

        guard let maj = Int(parts[0]), maj >= 0,
              let min = Int(parts[1]), min >= 0 else { return nil }
        let pat: Int
        if parts.count == 3 {
            guard let p = Int(parts[2]), p >= 0 else { return nil }
            pat = p
        } else {
            pat = 0
        }

        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = preStr
    }

    public var description: String {
        if let pre = prerelease, !pre.isEmpty {
            return "\(major).\(minor).\(patch)-\(pre)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            // Prerelease is lower precedence than stable release
            return true
        case (nil, _?):
            return false
        case (let lPre?, let rPre?):
            return lPre.compare(rPre, options: .numeric) == .orderedAscending
        }
    }
}
