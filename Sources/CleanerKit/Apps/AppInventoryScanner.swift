import DiskCore
import Foundation

public final class AppInventoryScanner: @unchecked Sendable {
    private let applicationsDirectories: [URL]
    private let systemApplicationsDirectories: [URL]
    private let homeURL: URL
    private let orphanMinimumBytes: Int64
    private let fastScanner = FastScanner()

    private static let safeOrphanAllowPrefixes: [String] = [
        "com.apple.",
        "apple.",
        "group.com.apple.",
        "com.google.keystone",
        "org.swift."
    ]

    public init(
        applicationsDirectories: [URL]? = nil,
        systemApplicationsDirectories: [URL]? = nil,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        orphanMinimumBytes: Int64 = 512 * 1024
    ) {
        self.homeURL = homeDirectoryURL
        self.orphanMinimumBytes = max(0, orphanMinimumBytes)
        self.applicationsDirectories = applicationsDirectories ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            homeDirectoryURL.appendingPathComponent("Applications", isDirectory: true)
        ]
        self.systemApplicationsDirectories = systemApplicationsDirectories ?? [
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
        ]
    }

    public func scan(runningBundleIDs: Set<String> = []) async -> AppInventoryResult {
        let runningLower = Set(runningBundleIDs.map { $0.lowercased() })

        // 1. Discover user-facing .app bundles
        let appURLs = discoverAppBundles(in: applicationsDirectories, includeUtilitiesSubdir: true)
        var installedApps: [InstalledAppRecord] = []
        var knownBundleIDs = Set<String>(["com.disklens.app"])
        runningLower.forEach { knownBundleIDs.insert($0) }

        for bundleURL in appURLs {
            guard let info = readBundleMetadata(at: bundleURL) else { continue }
            let bundleIDLower = info.bundleIdentifier.lowercased()
            if !bundleIDLower.isEmpty {
                knownBundleIDs.insert(bundleIDLower)
            }

            let appBytes = await measureSize(at: bundleURL)
            let associated = await collectAssociatedItems(appName: info.name, bundleID: info.bundleIdentifier)
            let isProtected = bundleIDLower.hasPrefix("com.apple.") || bundleURL.path.hasPrefix("/System/")
            let isRunning = !bundleIDLower.isEmpty && runningLower.contains(bundleIDLower)

            installedApps.append(InstalledAppRecord(
                name: info.name,
                bundleIdentifier: info.bundleIdentifier.isEmpty ? bundleURL.deletingPathExtension().lastPathComponent : info.bundleIdentifier,
                version: info.version,
                bundleURL: bundleURL,
                appBundleBytes: appBytes,
                associatedItems: associated,
                lastUsedDate: readLastUsedDate(at: bundleURL),
                isRunning: isRunning,
                isProtectedSystemApp: isProtected
            ))
        }

        // Collect system app bundle IDs so they are never flagged as orphans
        let sysAppURLs = discoverAppBundles(in: systemApplicationsDirectories, includeUtilitiesSubdir: true)
        for sysURL in sysAppURLs {
            if let meta = readBundleMetadata(at: sysURL), !meta.bundleIdentifier.isEmpty {
                knownBundleIDs.insert(meta.bundleIdentifier.lowercased())
            }
        }

        // 2. Discover orphan leftovers in ~/Library
        let orphans = await scanOrphanLeftovers(knownBundleIDs: knownBundleIDs)

        let sortedApps = installedApps.sorted { $0.totalBytes > $1.totalBytes }
        let sortedOrphans = orphans.sorted { $0.totalBytes > $1.totalBytes }

        return AppInventoryResult(installedApps: sortedApps, orphanLeftovers: sortedOrphans)
    }

    // MARK: - Bundle Discovery & Metadata
    private struct BundleMetadata {
        let name: String
        let bundleIdentifier: String
        let version: String
    }

    private func discoverAppBundles(in roots: [URL], includeUtilitiesSubdir: Bool) -> [URL] {
        var found: [URL] = []
        var seenPaths = Set<String>()
        let fm = FileManager.default

        func scanDir(_ dir: URL, recurseUtilities: Bool) {
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    let stdPath = entry.standardizedFileURL.path
                    if seenPaths.insert(stdPath).inserted {
                        found.append(entry)
                    }
                } else if recurseUtilities && entry.lastPathComponent == "Utilities" {
                    let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir {
                        scanDir(entry, recurseUtilities: false)
                    }
                }
            }
        }

        for root in roots {
            scanDir(root, recurseUtilities: includeUtilitiesSubdir)
        }
        return found
    }

    private func readBundleMetadata(at bundleURL: URL) -> BundleMetadata? {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        let fallbackName = bundleURL.deletingPathExtension().lastPathComponent

        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return BundleMetadata(name: fallbackName, bundleIdentifier: "", version: "")
        }

        let bundleID = (dict["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = (dict["CFBundleDisplayName"] as? String)
            ?? (dict["CFBundleName"] as? String)
            ?? fallbackName
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = (dict["CFBundleShortVersionString"] as? String)
            ?? (dict["CFBundleVersion"] as? String)
            ?? ""

        return BundleMetadata(
            name: cleanName.isEmpty ? fallbackName : cleanName,
            bundleIdentifier: bundleID,
            version: version
        )
    }

    private func readLastUsedDate(at url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey])
        return values?.contentAccessDate ?? values?.contentModificationDate
    }

    // MARK: - Associated Library Data
    private func collectAssociatedItems(appName: String, bundleID: String) async -> [AppAssociatedItem] {
        let library = homeURL.appendingPathComponent("Library", isDirectory: true)
        var candidatePaths: [(AppAssociationKind, URL)] = []

        if !bundleID.isEmpty {
            candidatePaths.append((.applicationSupport, library.appendingPathComponent("Application Support/\(bundleID)")))
            candidatePaths.append((.caches, library.appendingPathComponent("Caches/\(bundleID)")))
            candidatePaths.append((.preferences, library.appendingPathComponent("Preferences/\(bundleID).plist")))
            candidatePaths.append((.containers, library.appendingPathComponent("Containers/\(bundleID)")))
            candidatePaths.append((.savedState, library.appendingPathComponent("Saved Application State/\(bundleID).savedState")))
            candidatePaths.append((.httpStorages, library.appendingPathComponent("HTTPStorages/\(bundleID)")))
            candidatePaths.append((.webKit, library.appendingPathComponent("WebKit/\(bundleID)")))
            candidatePaths.append((.logs, library.appendingPathComponent("Logs/\(bundleID)")))
            candidatePaths.append((.launchAgents, library.appendingPathComponent("LaunchAgents/\(bundleID).plist")))

            // Check matching LaunchAgents prefixed with `<bundleID>.`
            let launchDir = library.appendingPathComponent("LaunchAgents", isDirectory: true)
            if let agents = try? FileManager.default.contentsOfDirectory(at: launchDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                let prefix = bundleID.lowercased() + "."
                for agent in agents where agent.lastPathComponent.lowercased().hasPrefix(prefix) {
                    candidatePaths.append((.launchAgents, agent))
                }
            }
        }

        if !appName.isEmpty {
            candidatePaths.append((.applicationSupport, library.appendingPathComponent("Application Support/\(appName)")))
            candidatePaths.append((.caches, library.appendingPathComponent("Caches/\(appName)")))
            candidatePaths.append((.logs, library.appendingPathComponent("Logs/\(appName)")))
        }

        var seenCanonical = Set<String>()
        var items: [AppAssociatedItem] = []

        for (kind, url) in candidatePaths {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let canonical = PathSafetyGuard.resolveCanonicalPath(url.path) ?? url.standardizedFileURL.path
            guard seenCanonical.insert(canonical).inserted else { continue }

            let bytes = await measureSize(at: url)
            if bytes > 0 {
                items.append(AppAssociatedItem(
                    kind: kind,
                    name: url.lastPathComponent,
                    url: url,
                    sizeBytes: bytes
                ))
            }
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - Orphan Leftovers
    private func scanOrphanLeftovers(knownBundleIDs: Set<String>) async -> [OrphanLeftoverGroup] {
        let library = homeURL.appendingPathComponent("Library", isDirectory: true)
        let locations: [(kind: AppAssociationKind, dir: URL, stripSuffix: String?)] = [
            (.applicationSupport, library.appendingPathComponent("Application Support", isDirectory: true), nil),
            (.caches, library.appendingPathComponent("Caches", isDirectory: true), nil),
            (.containers, library.appendingPathComponent("Containers", isDirectory: true), nil),
            (.savedState, library.appendingPathComponent("Saved Application State", isDirectory: true), ".savedState"),
            (.httpStorages, library.appendingPathComponent("HTTPStorages", isDirectory: true), nil),
            (.webKit, library.appendingPathComponent("WebKit", isDirectory: true), nil),
            (.preferences, library.appendingPathComponent("Preferences", isDirectory: true), ".plist")
        ]

        var grouped: [String: [AppAssociatedItem]] = [:]
        let fm = FileManager.default

        for location in locations {
            guard let entries = try? fm.contentsOfDirectory(
                at: location.dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                let rawName = entry.lastPathComponent
                let candidateID = extractBundleIdentifier(from: rawName, stripSuffix: location.stripSuffix)
                guard let bundleID = candidateID else { continue }

                if isKnownOrAllowedBundleID(bundleID, knownBundleIDs: knownBundleIDs) {
                    continue
                }

                let size = await measureSize(at: entry)
                guard size > 0 else { continue }

                let item = AppAssociatedItem(
                    kind: location.kind,
                    name: rawName,
                    url: entry,
                    sizeBytes: size
                )
                grouped[bundleID, default: []].append(item)
            }
        }

        var groups: [OrphanLeftoverGroup] = []
        for (bundleID, items) in grouped {
            let total = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
            guard total >= orphanMinimumBytes else { continue }
            let sortedItems = items.sorted { $0.sizeBytes > $1.sizeBytes }
            groups.append(OrphanLeftoverGroup(
                bundleIdentifier: bundleID,
                inferredAppName: inferDisplayName(from: bundleID),
                items: sortedItems
            ))
        }

        return groups
    }

    private func extractBundleIdentifier(from name: String, stripSuffix: String?) -> String? {
        var trimmed = name
        if let suffix = stripSuffix {
            guard trimmed.lowercased().hasSuffix(suffix.lowercased()) else { return nil }
            trimmed = String(trimmed.dropLast(suffix.count))
        }
        let lower = trimmed.lowercased()
        let parts = lower.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }

        // Require reverse-DNS characters and non-empty segments
        for part in parts {
            guard !part.isEmpty else { return nil }
            for scalar in part.unicodeScalars {
                let valid = (scalar >= "a" && scalar <= "z")
                    || (scalar >= "0" && scalar <= "9")
                    || scalar == "-" || scalar == "_"
                if !valid { return nil }
            }
        }
        return lower
    }

    private func isKnownOrAllowedBundleID(_ candidate: String, knownBundleIDs: Set<String>) -> Bool {
        for prefix in Self.safeOrphanAllowPrefixes {
            if candidate.hasPrefix(prefix) { return true }
        }
        if knownBundleIDs.contains(candidate) {
            return true
        }
        // Match helpers/extensions of installed apps (e.g. com.vendor.app.helper when com.vendor.app is installed)
        for known in knownBundleIDs where !known.isEmpty {
            if candidate.hasPrefix(known + ".") {
                return true
            }
        }
        return false
    }

    private func inferDisplayName(from bundleID: String) -> String {
        let genericSuffixes: Set<String> = ["app", "mac", "macos", "desktop", "client", "helper"]
        let parts = bundleID.split(separator: ".").map(String.init)
        var chosen = parts.last ?? bundleID
        if parts.count >= 2 && genericSuffixes.contains(chosen.lowercased()) {
            chosen = parts[parts.count - 2]
        }
        return chosen.prefix(1).uppercased() + chosen.dropFirst()
    }

    private func measureSize(at url: URL) async -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return 0
        }
        if isDir.boolValue {
            guard let snapshot = try? await fastScanner.scan(rootURL: url),
                  let root = snapshot.rootNode else {
                return 0
            }
            return root.allocatedSize
        } else {
            let values = try? url.resourceValues(forKeys: [.fileAllocatedSizeKey, .totalFileSizeKey])
            return Int64(values?.fileAllocatedSize ?? values?.totalFileSize ?? 0)
        }
    }
}
