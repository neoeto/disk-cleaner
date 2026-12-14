import Darwin
import Foundation

public enum FastScannerError: Error, LocalizedError {
    case cannotOpenRoot(String, Int32)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .cannotOpenRoot(let path, let code):
            return "无法打开目录 \(path)（错误码 \(code)）"
        case .cancelled:
            return "扫描已取消"
        }
    }
}

public final class FastScanner: @unchecked Sendable {
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "fcpbundle", "photoslibrary",
        "rtfd", "pkg", "kext", "plugin", "xcodeproj", "xcworkspace", "playground"
    ]

    private final class MutableNode {
        let name: String
        var allocatedSize: Int64
        var logicalSize: Int64
        var fileCount: Int32 = 0
        var modificationDate: TimeInterval
        var accessDate: TimeInterval
        let isDirectory: Bool
        let isSymlink: Bool
        let isDataless: Bool
        let isPackage: Bool
        var children: [MutableNode] = []

        init(
            name: String,
            allocatedSize: Int64 = 0,
            logicalSize: Int64 = 0,
            modificationDate: TimeInterval = 0,
            accessDate: TimeInterval = 0,
            isDirectory: Bool,
            isSymlink: Bool = false,
            isDataless: Bool = false,
            isPackage: Bool = false
        ) {
            self.name = name
            self.allocatedSize = allocatedSize
            self.logicalSize = logicalSize
            self.modificationDate = modificationDate
            self.accessDate = accessDate
            self.isDirectory = isDirectory
            self.isSymlink = isSymlink
            self.isDataless = isDataless
            self.isPackage = isPackage
        }
    }

    private final class ProgressState: @unchecked Sendable {
        private let lock = NSLock()
        private var scannedBytes: Int64 = 0
        private var scannedFiles: Int = 0
        private var scannedDirectories: Int = 0
        private var skippedPermissions: Int = 0
        private var lastReportTime: CFAbsoluteTime = 0
        private let reportHandler: @Sendable (ScanProgress) -> Void

        init(reportHandler: @escaping @Sendable (ScanProgress) -> Void) {
            self.reportHandler = reportHandler
        }

        func add(bytes: Int64, files: Int, dirs: Int, skipped: Int, currentPath: String, force: Bool = false) {
            var snapshot: ScanProgress?
            lock.lock()
            scannedBytes += bytes
            scannedFiles += files
            scannedDirectories += dirs
            skippedPermissions += skipped
            let now = CFAbsoluteTimeGetCurrent()
            if force || (now - lastReportTime >= 0.15) {
                lastReportTime = now
                snapshot = ScanProgress(
                    scannedBytes: scannedBytes,
                    scannedFiles: scannedFiles,
                    scannedDirectories: scannedDirectories,
                    currentPath: currentPath
                )
            }
            lock.unlock()

            if let snapshot = snapshot {
                reportHandler(snapshot)
            }
        }

        func totals() -> (files: Int, dirs: Int, skipped: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (scannedFiles, scannedDirectories, skippedPermissions)
        }
    }

    private final class WorkQueue: @unchecked Sendable {
        private let condition = NSCondition()
        private var stack: [(MutableNode, String)]
        private var activeWorkers = 0
        private let cancellation: ScanCancellationToken

        init(root: MutableNode, rootPath: String, cancellation: ScanCancellationToken) {
            self.stack = [(root, rootPath)]
            self.cancellation = cancellation
        }

        func popOrWait() -> (MutableNode, String)? {
            condition.lock()
            defer { condition.unlock() }
            while stack.isEmpty && activeWorkers > 0 && !cancellation.isCancelled {
                condition.wait()
            }
            if cancellation.isCancelled || (stack.isEmpty && activeWorkers == 0) {
                return nil
            }
            let item = stack.removeLast()
            activeWorkers += 1
            return item
        }

        func finishItem(subdirectories: [(MutableNode, String)]) {
            condition.lock()
            if !cancellation.isCancelled && !subdirectories.isEmpty {
                // Push in reverse so earlier subdirectories are popped first
                for sub in subdirectories.reversed() {
                    stack.append(sub)
                }
            }
            activeWorkers -= 1
            condition.broadcast()
            condition.unlock()
        }
    }

    public init() {}

    public func scan(
        rootURL: URL,
        cancellation: ScanCancellationToken = ScanCancellationToken(),
        onProgress: @escaping @Sendable (ScanProgress) -> Void = { _ in }
    ) async throws -> FileTreeSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let snapshot = try self.performScan(
                        rootURL: rootURL,
                        cancellation: cancellation,
                        onProgress: onProgress
                    )
                    continuation.resume(returning: snapshot)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func performScan(
        rootURL: URL,
        cancellation: ScanCancellationToken,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) throws -> FileTreeSnapshot {
        let startTime = CFAbsoluteTimeGetCurrent()
        let standardizedRoot = rootURL.standardizedFileURL
        let rootPath = standardizedRoot.path

        // Verify root directory can be opened before spawning workers
        let testFd = open(rootPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if testFd < 0 {
            throw FastScannerError.cannotOpenRoot(rootPath, errno)
        }
        close(testFd)

        if cancellation.isCancelled {
            throw FastScannerError.cancelled
        }

        let rootName = rootPath == "/" ? "Macintosh HD" : standardizedRoot.lastPathComponent
        var rootStat = stat()
        let rootMod: TimeInterval
        if lstat(rootPath, &rootStat) == 0 {
            rootMod = TimeInterval(rootStat.st_mtimespec.tv_sec)
        } else {
            rootMod = Date().timeIntervalSince1970
        }

        let rootMutable = MutableNode(
            name: rootName,
            modificationDate: rootMod,
            accessDate: rootMod,
            isDirectory: true
        )

        let firmlinkFilter = FirmlinkFilter(rootPath: rootPath)
        let hardLinkTracker = HardLinkTracker()
        let progressState = ProgressState(reportHandler: onProgress)
        let workQueue = WorkQueue(root: rootMutable, rootPath: rootPath, cancellation: cancellation)

        let workerCount = min(6, max(2, ProcessInfo.processInfo.activeProcessorCount))
        let group = DispatchGroup()
        let workerQueue = DispatchQueue(label: "com.disklens.fastscanner.workers", qos: .userInitiated, attributes: .concurrent)

        for _ in 0..<workerCount {
            group.enter()
            workerQueue.async {
                defer { group.leave() }
                let bufferSize = 64 * 1024
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: MemoryLayout<UInt64>.alignment)
                defer { buffer.deallocate() }

                while let (dirNode, dirPath) = workQueue.popOrWait() {
                    let subdirs = self.scanDirectory(
                        dirNode: dirNode,
                        dirPath: dirPath,
                        buffer: buffer,
                        bufferSize: bufferSize,
                        firmlinkFilter: firmlinkFilter,
                        hardLinkTracker: hardLinkTracker,
                        progressState: progressState,
                        cancellation: cancellation
                    )
                    workQueue.finishItem(subdirectories: subdirs)
                }
            }
        }

        group.wait()

        if cancellation.isCancelled {
            throw FastScannerError.cancelled
        }

        let totals = progressState.totals()
        progressState.add(bytes: 0, files: 0, dirs: 0, skipped: 0, currentPath: rootPath, force: true)

        let (nodes, childIndices) = Self.flattenArena(root: rootMutable)
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime

        return FileTreeSnapshot(
            rootURL: standardizedRoot,
            scannedAt: Date(),
            duration: elapsed,
            nodes: nodes,
            childIndices: childIndices,
            totalFiles: totals.files,
            totalDirectories: totals.dirs + 1,
            skippedPermissionCount: totals.skipped
        )
    }

    private func scanDirectory(
        dirNode: MutableNode,
        dirPath: String,
        buffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        firmlinkFilter: FirmlinkFilter,
        hardLinkTracker: HardLinkTracker,
        progressState: ProgressState,
        cancellation: ScanCancellationToken
    ) -> [(MutableNode, String)] {
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd < 0 {
            let err = errno
            if err == EACCES || err == EPERM {
                progressState.add(bytes: 0, files: 0, dirs: 0, skipped: 1, currentPath: dirPath)
            }
            return []
        }
        defer { close(fd) }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS)
            | UInt32(ATTR_CMN_NAME)
            | UInt32(ATTR_CMN_DEVID)
            | UInt32(ATTR_CMN_OBJTYPE)
            | UInt32(ATTR_CMN_MODTIME)
            | UInt32(ATTR_CMN_ACCTIME)
            | UInt32(ATTR_CMN_FLAGS)
            | UInt32(ATTR_CMN_FILEID)
            | UInt32(ATTR_CMN_ERROR)
        attrList.fileattr = UInt32(ATTR_FILE_LINKCOUNT)
            | UInt32(ATTR_FILE_TOTALSIZE)
            | UInt32(ATTR_FILE_ALLOCSIZE)

        var subdirs: [(MutableNode, String)] = []
        var children: [MutableNode] = []
        var batchBytes: Int64 = 0
        var batchFiles = 0
        var batchDirs = 0
        var batchSkipped = 0

        let pathPrefix = dirPath == "/" ? "/" : dirPath + "/"

        while !cancellation.isCancelled {
            let count = getattrlistbulk(fd, &attrList, buffer, bufferSize, UInt64(FSOPT_NOFOLLOW))
            if count <= 0 {
                if count < 0 {
                    let err = errno
                    if err == EACCES || err == EPERM {
                        batchSkipped += 1
                    }
                }
                break
            }

            var entryPtr = buffer
            for _ in 0..<count {
                let entryLen = entryPtr.loadUnaligned(as: UInt32.self)
                if entryLen == 0 { break }
                let nextEntryPtr = entryPtr.advanced(by: Int(entryLen))
                defer { entryPtr = nextEntryPtr }

                var cursor = entryPtr.advanced(by: MemoryLayout<UInt32>.size)

                // ATTR_CMN_RETURNED_ATTRS is always packed first right after entry length.
                let returned = cursor.loadUnaligned(as: attribute_set_t.self)
                cursor = cursor.advanced(by: MemoryLayout<attribute_set_t>.size)

                var name = ""
                if (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0 {
                    let nameRef = cursor.loadUnaligned(as: attrreference_t.self)
                    let strPtr = cursor.advanced(by: Int(nameRef.attr_dataoffset))
                    let rawBytes = UnsafeRawBufferPointer(start: strPtr, count: Int(nameRef.attr_length))
                    if let nullIndex = rawBytes.firstIndex(of: 0) {
                        name = String(decoding: rawBytes[..<nullIndex], as: UTF8.self)
                    } else {
                        name = String(decoding: rawBytes, as: UTF8.self)
                    }
                    cursor = cursor.advanced(by: MemoryLayout<attrreference_t>.size)
                }

                var dev: dev_t = 0
                if (returned.commonattr & UInt32(ATTR_CMN_DEVID)) != 0 {
                    dev = cursor.loadUnaligned(as: dev_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<dev_t>.size)
                }

                var objType: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                    objType = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                }

                var modTime: TimeInterval = 0
                if (returned.commonattr & UInt32(ATTR_CMN_MODTIME)) != 0 {
                    let ts = cursor.loadUnaligned(as: timespec.self)
                    modTime = TimeInterval(ts.tv_sec)
                    cursor = cursor.advanced(by: MemoryLayout<timespec>.size)
                }

                var accTime: TimeInterval = 0
                if (returned.commonattr & UInt32(ATTR_CMN_ACCTIME)) != 0 {
                    let ts = cursor.loadUnaligned(as: timespec.self)
                    accTime = TimeInterval(ts.tv_sec)
                    cursor = cursor.advanced(by: MemoryLayout<timespec>.size)
                }

                var flags: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FLAGS)) != 0 {
                    flags = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                }

                var fileID: UInt64 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FILEID)) != 0 {
                    fileID = cursor.loadUnaligned(as: UInt64.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt64>.size)
                }

                var itemError: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_ERROR)) != 0 {
                    itemError = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                }

                if itemError != 0 || name.isEmpty || name == "." || name == ".." {
                    continue
                }

                var linkCount: UInt32 = 1
                if (returned.fileattr & UInt32(ATTR_FILE_LINKCOUNT)) != 0 {
                    linkCount = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                }

                var totalSize: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_TOTALSIZE)) != 0 {
                    totalSize = cursor.loadUnaligned(as: Int64.self)
                    cursor = cursor.advanced(by: MemoryLayout<Int64>.size)
                }

                var allocSize: Int64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                    allocSize = cursor.loadUnaligned(as: Int64.self)
                    cursor = cursor.advanced(by: MemoryLayout<Int64>.size)
                }

                let childPath = pathPrefix + name
                let isDir = (objType == UInt32(VDIR.rawValue))
                let isSymlink = (objType == UInt32(VLNK.rawValue))
                let isDataless = (flags & UInt32(SF_DATALESS)) != 0

                if isDir {
                    if firmlinkFilter.shouldSkipDirectory(path: childPath, dev: dev) {
                        continue
                    }
                    let ext = (name as NSString).pathExtension.lowercased()
                    let isPackage = !ext.isEmpty && Self.packageExtensions.contains(ext)
                    let subNode = MutableNode(
                        name: name,
                        modificationDate: modTime,
                        accessDate: accTime,
                        isDirectory: true,
                        isSymlink: false,
                        isDataless: isDataless,
                        isPackage: isPackage
                    )
                    children.append(subNode)
                    subdirs.append((subNode, childPath))
                    batchDirs += 1
                } else if isSymlink {
                    let symNode = MutableNode(
                        name: name,
                        allocatedSize: 0,
                        logicalSize: 0,
                        modificationDate: modTime,
                        accessDate: accTime,
                        isDirectory: false,
                        isSymlink: true,
                        isDataless: false,
                        isPackage: false
                    )
                    children.append(symNode)
                } else {
                    var effAlloc = isDataless ? 0 : max(0, allocSize)
                    var effLogical = max(0, totalSize)

                    if linkCount > 1 && !hardLinkTracker.shouldCount(dev: dev, inode: fileID, linkCount: linkCount) {
                        effAlloc = 0
                        effLogical = 0
                    }

                    let fileNode = MutableNode(
                        name: name,
                        allocatedSize: effAlloc,
                        logicalSize: effLogical,
                        modificationDate: modTime,
                        accessDate: accTime,
                        isDirectory: false,
                        isSymlink: false,
                        isDataless: isDataless,
                        isPackage: false
                    )
                    children.append(fileNode)
                    batchBytes += effAlloc
                    batchFiles += 1
                }
            }
        }

        dirNode.children = children
        progressState.add(
            bytes: batchBytes,
            files: batchFiles,
            dirs: batchDirs,
            skipped: batchSkipped,
            currentPath: dirPath
        )
        return subdirs
    }

    private static func flattenArena(root: MutableNode) -> ([FileNode], [NodeID]) {
        // Bottom-up iterative roll-up of sizes and file counts
        struct RollupStats {
            let alloc: Int64
            let logical: Int64
            let files: Int32
        }

        @discardableResult
        func rollUp(_ node: MutableNode) -> RollupStats {
            if !node.isDirectory {
                return RollupStats(
                    alloc: node.allocatedSize,
                    logical: node.logicalSize,
                    files: node.isSymlink ? 0 : 1
                )
            }
            var totalAlloc: Int64 = 0
            var totalLogical: Int64 = 0
            var totalFiles: Int32 = 0
            for child in node.children {
                let stats = rollUp(child)
                totalAlloc += stats.alloc
                totalLogical += stats.logical
                totalFiles += stats.files
            }
            node.children.sort {
                if $0.allocatedSize != $1.allocatedSize {
                    return $0.allocatedSize > $1.allocatedSize
                }
                return $0.logicalSize > $1.logicalSize
            }
            node.allocatedSize = totalAlloc
            node.logicalSize = totalLogical
            node.fileCount = totalFiles
            return RollupStats(alloc: totalAlloc, logical: totalLogical, files: totalFiles)
        }

        _ = rollUp(root)

        // Breadth-first allocation so children of a parent are stored contiguously in `nodes`
        var flatNodes: [FileNode] = []
        var childIndices: [NodeID] = []

        struct QueueItem {
            let mutable: MutableNode
            let id: NodeID
            let parentID: NodeID
        }

        var nextID: NodeID = 1
        var queue: [QueueItem] = [QueueItem(mutable: root, id: 0, parentID: -1)]
        var cursor = 0

        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            let m = current.mutable

            let childStart = Int32(childIndices.count)
            let childCount = Int32(m.children.count)

            for child in m.children {
                let childID = nextID
                nextID += 1
                childIndices.append(childID)
                queue.append(QueueItem(mutable: child, id: childID, parentID: current.id))
            }

            let fileNode = FileNode(
                id: current.id,
                parentID: current.parentID,
                name: m.name,
                allocatedSize: m.allocatedSize,
                logicalSize: m.logicalSize,
                fileCount: m.fileCount,
                childStart: childStart,
                childCount: childCount,
                modificationDate: m.modificationDate,
                accessDate: m.accessDate,
                isDirectory: m.isDirectory,
                isSymlink: m.isSymlink,
                isDataless: m.isDataless,
                isPackage: m.isPackage
            )
            flatNodes.append(fileNode)
        }

        return (flatNodes, childIndices)
    }
}
