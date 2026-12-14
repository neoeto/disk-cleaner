import Darwin
import Foundation

public struct FirmlinkFilter: Sendable {
    public let scanningRootVolume: Bool
    public let rootDev: dev_t
    public let dataVolumeDev: dev_t?

    /// Virtual or duplicate system volume mount points skipped when scanning `/`
    /// to prevent double-counting macOS 11+ APFS Data/System firmlinks or crossing into /Volumes.
    private static let skippedRootPrefixes: Set<String> = [
        "/dev",
        "/Volumes",
        "/net",
        "/home",
        "/.vol",
        "/System/Volumes/Data",
        "/System/Volumes/VM",
        "/System/Volumes/Preboot",
        "/System/Volumes/Update",
        "/System/Volumes/xarts",
        "/System/Volumes/iSCPreboot",
        "/System/Volumes/Hardware",
        "/System/Volumes/BaseSystem",
        "/System/Volumes/Recovery"
    ]

    public init(rootPath: String) {
        let normalized = (rootPath as NSString).standardizingPath
        self.scanningRootVolume = (normalized == "/")

        var rootStat = stat()
        if lstat(normalized, &rootStat) == 0 {
            self.rootDev = rootStat.st_dev
        } else {
            self.rootDev = 0
        }

        if self.scanningRootVolume {
            var dataStat = stat()
            if lstat("/System/Volumes/Data", &dataStat) == 0 {
                self.dataVolumeDev = dataStat.st_dev
            } else {
                self.dataVolumeDev = nil
            }
        } else {
            self.dataVolumeDev = nil
        }
    }

    public func shouldSkipDirectory(path: String, dev: dev_t) -> Bool {
        if scanningRootVolume {
            if Self.skippedRootPrefixes.contains(path) {
                return true
            }
            if dev != 0 && rootDev != 0 {
                if dev != rootDev && dev != dataVolumeDev {
                    return true
                }
            }
        } else if dev != 0 && rootDev != 0 {
            if dev != rootDev {
                return true
            }
        }
        return false
    }
}
