import Foundation

public struct PermissionService: Sendable {
    public init() {}

    public var fullDiskAccessSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    }

    public var settingsAppDisplayName: String {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 13 {
            return "系统设置"
        }
        return "系统偏好设置"
    }

    public var settingsNavigationHint: String {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 13 {
            return "前往「系统设置 → 隐私与安全性 → 完全磁盘访问权限」，开启 DiskLens 开关"
        }
        return "前往「系统偏好设置 → 安全性与隐私 → 隐私 → 完全磁盘访问权限」，解锁后勾选 DiskLens"
    }

    /// Checks whether the process currently holds Full Disk Access by probing
    /// TCC-protected user/system locations without mutating anything.
    public func hasFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let testPaths = [
            home.appendingPathComponent("Library/Safari/Bookmarks.plist").path,
            home.appendingPathComponent("Library/Mail").path,
            "/Library/Application Support/com.apple.TCC/TCC.db"
        ]

        var sawProtectedLocation = false
        for path in testPaths {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
                sawProtectedLocation = true
                if isDir.boolValue {
                    if (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil {
                        return true
                    }
                } else {
                    if FileManager.default.isReadableFile(atPath: path),
                       let handle = FileHandle(forReadingAtPath: path) {
                        handle.closeFile()
                        return true
                    }
                }
            }
        }

        // If none of the probe files exist, fall back to checking ~/Library/Cookies
        if !sawProtectedLocation {
            let cookies = home.appendingPathComponent("Library/Cookies").path
            return (try? FileManager.default.contentsOfDirectory(atPath: cookies)) != nil
        }
        return false
    }
}
