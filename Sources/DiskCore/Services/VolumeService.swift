import Foundation

public final class VolumeService {
    public init() {}

    public func listMountedVolumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityForOpportunisticUsageKey,
            .volumeIsRootFileSystemKey,
            .volumeIsRemovableKey,
            .volumeIsInternalKey,
            .volumeLocalizedFormatDescriptionKey
        ]

        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        let volumes: [VolumeInfo] = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                return nil
            }
            let total = Int64(values.volumeTotalCapacity ?? 0)
            guard total > 0 else { return nil }

            let available = Int64(values.volumeAvailableCapacity ?? 0)
            let important = values.volumeAvailableCapacityForImportantUsage ?? available
            let opportunistic = values.volumeAvailableCapacityForOpportunisticUsage ?? available
            let isRoot = values.volumeIsRootFileSystem ?? (url.path == "/")
            let isRemovable = values.volumeIsRemovable ?? false
            let isInternal = values.volumeIsInternal ?? !isRemovable
            let name = values.volumeName ?? url.lastPathComponent
            let fsType = values.volumeLocalizedFormatDescription ?? "APFS"

            return VolumeInfo(
                id: url.path,
                name: name.isEmpty ? "Macintosh HD" : name,
                mountURL: url,
                totalBytes: total,
                availableBytes: available,
                importantAvailableBytes: important,
                opportunisticAvailableBytes: opportunistic,
                isRoot: isRoot,
                isRemovable: isRemovable,
                isInternal: isInternal,
                fileSystemType: fsType
            )
        }

        return volumes.sorted { lhs, rhs in
            if lhs.isRoot != rhs.isRoot { return lhs.isRoot }
            if lhs.isInternal != rhs.isInternal { return lhs.isInternal }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}
