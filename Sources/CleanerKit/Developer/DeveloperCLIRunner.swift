import Foundation

public enum DeveloperCLIRunnerError: Error, LocalizedError, Equatable, Sendable {
    case executableNotFound(String)
    case timedOut(Int)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let tool):
            return "未在本机找到可执行文件 `\(tool)`，请确认该开发工具已安装或在终端手动执行。"
        case .timedOut(let seconds):
            return "命令执行超过 \(seconds) 秒已自动中止。"
        case .launchFailed(let reason):
            return "无法启动命令：\(reason)"
        }
    }
}

/// Strictly allowlisted runner for safe, non-destructive developer cache cleanup commands.
/// Never invokes a shell (`/bin/sh -c`) with arbitrary strings.
public final class DeveloperCLIRunner: @unchecked Sendable {
    private let homeURL: URL
    private let timeoutSeconds: TimeInterval

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        timeoutSeconds: TimeInterval = 120
    ) {
        self.homeURL = homeDirectoryURL
        self.timeoutSeconds = max(5, timeoutSeconds)
    }

    public func run(commandID: DeveloperCLICommandID) async throws -> DeveloperCLIRunResult {
        let spec = commandSpec(for: commandID)
        guard let executableURL = resolveExecutable(spec.binaryName, extraCandidates: spec.candidatePaths) else {
            throw DeveloperCLIRunnerError.executableNotFound(spec.binaryName)
        }

        let start = CFAbsoluteTimeGetCurrent()
        let timeout = timeoutSeconds

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executableURL
                process.arguments = spec.arguments
                process.environment = self.sanitizedEnvironment()

                let outputPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = outputPipe

                let finishLock = NSLock()
                var didResume = false
                var timedOut = false

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    finishLock.lock()
                    let alreadyDone = didResume
                    if !alreadyDone {
                        timedOut = true
                    }
                    finishLock.unlock()

                    if !alreadyDone && process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                do {
                    try process.run()
                } catch {
                    timer.cancel()
                    finishLock.lock()
                    if !didResume {
                        didResume = true
                        finishLock.unlock()
                        continuation.resume(throwing: DeveloperCLIRunnerError.launchFailed(error.localizedDescription))
                    } else {
                        finishLock.unlock()
                    }
                    return
                }

                let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()

                let elapsed = CFAbsoluteTimeGetCurrent() - start
                let rawText = String(data: data, encoding: .utf8) ?? ""
                let trimmed = Self.truncateOutput(rawText.trimmingCharacters(in: .whitespacesAndNewlines))

                finishLock.lock()
                let wasTimedOut = timedOut
                guard !didResume else {
                    finishLock.unlock()
                    return
                }
                didResume = true
                finishLock.unlock()

                if wasTimedOut {
                    continuation.resume(throwing: DeveloperCLIRunnerError.timedOut(Int(timeout)))
                    return
                }

                let result = DeveloperCLIRunResult(
                    commandID: commandID,
                    displayCommand: spec.displayCommand,
                    succeeded: process.terminationStatus == 0,
                    exitCode: process.terminationStatus,
                    output: trimmed.isEmpty
                        ? (process.terminationStatus == 0 ? "命令执行成功（无额外输出）。" : "命令退出码：\(process.terminationStatus)")
                        : trimmed,
                    durationSeconds: elapsed
                )
                continuation.resume(returning: result)
            }
        }
    }

    private struct CommandSpec {
        let binaryName: String
        let candidatePaths: [String]
        let arguments: [String]
        let displayCommand: String
    }

    private func commandSpec(for id: DeveloperCLICommandID) -> CommandSpec {
        let home = homeURL.path
        switch id {
        case .xcrunDeleteUnavailableSimulators:
            return CommandSpec(
                binaryName: "xcrun",
                candidatePaths: ["/usr/bin/xcrun"],
                arguments: ["simctl", "delete", "unavailable"],
                displayCommand: "xcrun simctl delete unavailable"
            )
        case .brewCleanup:
            return CommandSpec(
                binaryName: "brew",
                candidatePaths: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"],
                arguments: ["cleanup", "-s"],
                displayCommand: "brew cleanup -s"
            )
        case .pnpmStorePrune:
            return CommandSpec(
                binaryName: "pnpm",
                candidatePaths: [
                    "/opt/homebrew/bin/pnpm",
                    "/usr/local/bin/pnpm",
                    "\(home)/Library/pnpm/pnpm",
                    "\(home)/.local/share/pnpm/pnpm",
                    "\(home)/.volta/bin/pnpm",
                    "\(home)/.asdf/shims/pnpm",
                    "\(home)/.mise/shims/pnpm"
                ],
                arguments: ["store", "prune"],
                displayCommand: "pnpm store prune"
            )
        case .npmCacheClean:
            return CommandSpec(
                binaryName: "npm",
                candidatePaths: [
                    "/opt/homebrew/bin/npm",
                    "/usr/local/bin/npm",
                    "\(home)/.volta/bin/npm",
                    "\(home)/.asdf/shims/npm",
                    "\(home)/.mise/shims/npm"
                ],
                arguments: ["cache", "clean", "--force"],
                displayCommand: "npm cache clean --force"
            )
        case .goCleanCache:
            return CommandSpec(
                binaryName: "go",
                candidatePaths: [
                    "/opt/homebrew/bin/go",
                    "/usr/local/go/bin/go",
                    "/usr/local/bin/go",
                    "\(home)/.asdf/shims/go",
                    "\(home)/.mise/shims/go"
                ],
                arguments: ["clean", "-cache"],
                displayCommand: "go clean -cache"
            )
        }
    }

    private func resolveExecutable(_ binaryName: String, extraCandidates: [String]) -> URL? {
        let fm = FileManager.default
        for path in extraCandidates {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }

        // Check standard PATH directories from current process environment
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in envPath.split(separator: ":") {
            let candidate = "\(dir)/\(binaryName)"
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }

        // Check nvm latest installed version if relevant for node tools
        if binaryName == "npm" || binaryName == "pnpm" {
            let nvmVersions = homeURL.appendingPathComponent(".nvm/versions/node")
            if let versions = try? fm.contentsOfDirectory(at: nvmVersions, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for dir in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                    let candidate = dir.appendingPathComponent("bin/\(binaryName)").path
                    if fm.isExecutableFile(atPath: candidate) {
                        return URL(fileURLWithPath: candidate)
                    }
                }
            }
        }

        return nil
    }

    private func sanitizedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/local/go/bin",
            "\(homeURL.path)/Library/pnpm",
            "\(homeURL.path)/.volta/bin",
            "\(homeURL.path)/.local/bin",
            "/usr/bin",
            "/bin"
        ]
        let existing = env["PATH"] ?? ""
        let combined = (extraPaths + existing.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { acc, item in
                if !item.isEmpty && !acc.contains(item) {
                    acc.append(item)
                }
            }
        env["PATH"] = combined.joined(separator: ":")
        env["HOME"] = homeURL.path
        env["NO_COLOR"] = "1"
        return env
    }

    private static func truncateOutput(_ text: String, maxChars: Int = 4000) -> String {
        guard text.count > maxChars else { return text }
        let suffix = text.suffix(maxChars)
        return "...（前文已截断）...\n" + String(suffix)
    }
}
