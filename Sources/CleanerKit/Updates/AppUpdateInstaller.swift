import CryptoKit
import Foundation

public enum UpdateInstallStage: Sendable {
    case downloading(progress: Double)
    case verifyingChecksum
    case extracting
    case installing
}

public enum UpdateInstallResult: Sendable {
    case readyToTerminateForRelaunch
    case savedToDownloads(URL)
}

public final class AppUpdateInstaller: @unchecked Sendable {
    private let updateService: UpdateService

    public init(updateService: UpdateService = UpdateService()) {
        self.updateService = updateService
    }

    public func downloadAndInstall(
        release: ReleaseUpdateInfo,
        currentBundleURL: URL = Bundle.main.bundleURL,
        onStageChange: @escaping @Sendable (UpdateInstallStage) -> Void
    ) async throws -> UpdateInstallResult {
        let canSelfReplace = Self.isWritableAppBundle(currentBundleURL)
        let selectedAsset: ReleaseAsset? = canSelfReplace
            ? (release.zipAsset ?? release.dmgAsset)
            : (release.dmgAsset ?? release.zipAsset)

        guard let asset = selectedAsset else {
            throw UpdateError.downloadFailed("此版本未附带可下载的安装包附件")
        }

        // 1. Download asset with progress (macOS 11 compatible URLSessionDownloadDelegate)
        onStageChange(.downloading(progress: 0))
        let downloadedTempURL = try await downloadFile(from: asset.downloadURL) { progress in
            onStageChange(.downloading(progress: progress))
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let stagedArchive = workDir.appendingPathComponent(asset.name)
        if FileManager.default.fileExists(atPath: stagedArchive.path) {
            try? FileManager.default.removeItem(at: stagedArchive)
        }
        try FileManager.default.moveItem(at: downloadedTempURL, to: stagedArchive)

        // 2. Verify SHA-256 if SHA256SUMS.txt exists
        if let checksumAsset = release.checksumAsset {
            onStageChange(.verifyingChecksum)
            if let sumsText = try? await updateService.fetchText(from: checksumAsset.downloadURL),
               let expectedHash = UpdateService.parseExpectedSHA256(forFileName: asset.name, from: sumsText) {
                let actualHash = try Self.computeFileSHA256(url: stagedArchive)
                guard actualHash == expectedHash else {
                    try? FileManager.default.removeItem(at: workDir)
                    throw UpdateError.checksumMismatch
                }
            }
        }

        // 3. If running inside a writable .app bundle and we have a .zip, extract and schedule atomic replacement
        if canSelfReplace && asset.name.lowercased().hasSuffix(".zip") {
            onStageChange(.extracting)
            let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
            try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

            let dittoStatus = try runProcess("/usr/bin/ditto", args: ["-xk", stagedArchive.path, extractDir.path])
            guard dittoStatus == 0 else {
                try? FileManager.default.removeItem(at: workDir)
                throw UpdateError.extractionFailed("ditto 退出码 \(dittoStatus)")
            }

            guard let newAppURL = Self.findAppBundle(in: extractDir) else {
                try? FileManager.default.removeItem(at: workDir)
                throw UpdateError.extractionFailed("压缩包中未找到 .app 应用")
            }

            let verifyStatus = try runProcess("/usr/bin/codesign", args: ["--verify", "--deep", "--strict", newAppURL.path])
            guard verifyStatus == 0 else {
                try? FileManager.default.removeItem(at: workDir)
                throw UpdateError.installFailed("新版本应用签名校验失败")
            }

            _ = try? runProcess("/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", newAppURL.path])

            onStageChange(.installing)
            try scheduleAtomicReplaceAndRelaunch(
                newAppURL: newAppURL,
                targetAppURL: currentBundleURL,
                workDir: workDir
            )
            return .readyToTerminateForRelaunch
        }

        // 4. Fallback: Move DMG/ZIP into ~/Downloads so user can open/install manually
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        var destURL = downloadsDir.appendingPathComponent(asset.name)
        if FileManager.default.fileExists(atPath: destURL.path) {
            let base = destURL.deletingPathExtension().lastPathComponent
            let ext = destURL.pathExtension
            destURL = downloadsDir.appendingPathComponent("\(base)-\(release.tagName).\(ext)")
        }
        try FileManager.default.moveItem(at: stagedArchive, to: destURL)
        try? FileManager.default.removeItem(at: workDir)
        return .savedToDownloads(destURL)
    }

    private static func isWritableAppBundle(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "app" else { return false }
        let parent = url.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: parent.path)
    }

    private static func findAppBundle(in dir: URL) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }
        return entries.first { $0.pathExtension.lowercased() == "app" }
    }

    private func scheduleAtomicReplaceAndRelaunch(
        newAppURL: URL,
        targetAppURL: URL,
        workDir: URL
    ) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let backupName = "DiskLens-backup-\(Int(Date().timeIntervalSince1970)).app"
        let trashDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        let backupURL = trashDir.appendingPathComponent(backupName)
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("disklens-relaunch-\(UUID().uuidString).sh")

        let script = """
        #!/bin/sh
        PID=\(pid)
        TRIES=0
        while kill -0 "$PID" 2>/dev/null && [ $TRIES -lt 60 ]; do
          sleep 0.25
          TRIES=$((TRIES + 1))
        done
        if [ -e \(shellQuote(targetAppURL.path)) ]; then
          mv \(shellQuote(targetAppURL.path)) \(shellQuote(backupURL.path)) || exit 1
        fi
        mv \(shellQuote(newAppURL.path)) \(shellQuote(targetAppURL.path)) || {
          if [ -e \(shellQuote(backupURL.path)) ]; then
            mv \(shellQuote(backupURL.path)) \(shellQuote(targetAppURL.path)) || true
          fi
          exit 1
        }
        open -n \(shellQuote(targetAppURL.path))
        rm -rf \(shellQuote(workDir.path))
        rm -f \(shellQuote(scriptURL.path))
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [scriptURL.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private func runProcess(_ executable: String, args: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private static func computeFileSHA256(url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 64 * 1024
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func downloadFile(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let delegate = DownloadProgressDelegate(onProgress: onProgress, continuation: continuation)
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            delegate.session = session
            var request = URLRequest(url: url)
            request.setValue("DiskLens", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate {
        private let onProgress: @Sendable (Double) -> Void
        private var continuation: CheckedContinuation<URL, Error>?
        private let lock = NSLock()
        var session: URLSession?

        init(onProgress: @escaping @Sendable (Double) -> Void, continuation: CheckedContinuation<URL, Error>) {
            self.onProgress = onProgress
            self.continuation = continuation
        }

        private func finish(with result: Result<URL, Error>) {
            lock.lock()
            let cont = continuation
            continuation = nil
            let sess = session
            session = nil
            lock.unlock()

            sess?.finishTasksAndInvalidate()
            cont?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            guard totalBytesExpectedToWrite > 0 else { return }
            let pct = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            onProgress(pct)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                finish(with: .failure(UpdateError.httpError(http.statusCode)))
                return
            }

            // Copy out before URLSession deletes `location` upon return
            let stableTemp = FileManager.default.temporaryDirectory
                .appendingPathComponent("disklens-dl-\(UUID().uuidString)")
            do {
                try FileManager.default.copyItem(at: location, to: stableTemp)
                finish(with: .success(stableTemp))
            } catch {
                finish(with: .failure(UpdateError.downloadFailed(error.localizedDescription)))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error = error {
                finish(with: .failure(UpdateError.downloadFailed(error.localizedDescription)))
            }
        }
    }
}
