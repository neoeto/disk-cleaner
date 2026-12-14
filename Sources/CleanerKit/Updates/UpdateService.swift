import Foundation

public final class UpdateService: @unchecked Sendable {
    public let owner: String
    public let repo: String
    private let session: URLSession

    public init(
        owner: String = "neoeto",
        repo: String = "disk-cleaner",
        session: URLSession = .shared
    ) {
        self.owner = owner
        self.repo = repo
        self.session = session
    }

    public var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
    }

    public var releasesPageURL: URL {
        URL(string: "https://github.com/\(owner)/\(repo)/releases")!
    }

    public func checkForUpdates(currentVersion: String) async throws -> UpdateCheckOutcome {
        guard let currentSemVer = SemanticVersion(currentVersion) else {
            throw UpdateError.invalidVersionTag(currentVersion)
        }

        var request = URLRequest(url: latestReleaseAPIURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("DiskLens/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await fetchData(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }

        if http.statusCode == 404 {
            throw UpdateError.noReleasesFound
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UpdateError.httpError(http.statusCode)
        }

        let latest = try Self.parseReleaseJSON(data)
        if latest.version > currentSemVer {
            return .updateAvailable(latest)
        } else {
            return .upToDate(currentVersion: currentVersion)
        }
    }

    public func fetchText(from url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.setValue("DiskLens", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await fetchData(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw UpdateError.invalidResponse
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw UpdateError.invalidResponse
        }
        return text
    }

    // macOS 11.0-safe async wrapper around URLSession.dataTask
    private func fetchData(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let data = data, let response = response else {
                    continuation.resume(throwing: UpdateError.invalidResponse)
                    return
                }
                continuation.resume(returning: (data, response))
            }
            task.resume()
        }
    }

    // MARK: - Parsing Helpers
    private struct GitHubReleaseDTO: Decodable {
        struct AssetDTO: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64
        }

        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let published_at: String?
        let assets: [AssetDTO]
    }

    public static func parseReleaseJSON(_ data: Data) throws -> ReleaseUpdateInfo {
        let dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        guard let version = SemanticVersion(dto.tag_name) else {
            throw UpdateError.invalidVersionTag(dto.tag_name)
        }
        guard let htmlURL = URL(string: dto.html_url) else {
            throw UpdateError.invalidResponse
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()
        let publishedAt = dto.published_at.flatMap { iso.date(from: $0) ?? isoFallback.date(from: $0) }

        var zipAsset: ReleaseAsset?
        var dmgAsset: ReleaseAsset?
        var checksumAsset: ReleaseAsset?

        for asset in dto.assets {
            guard let url = URL(string: asset.browser_download_url) else { continue }
            let item = ReleaseAsset(name: asset.name, downloadURL: url, sizeBytes: asset.size)
            let lower = asset.name.lowercased()
            if lower.hasSuffix(".zip") && zipAsset == nil {
                zipAsset = item
            } else if lower.hasSuffix(".dmg") && dmgAsset == nil {
                dmgAsset = item
            } else if lower == "sha256sums.txt" || lower.contains("sha256") {
                checksumAsset = item
            }
        }

        let title = (dto.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ReleaseUpdateInfo(
            tagName: dto.tag_name,
            version: version,
            title: title.isEmpty ? "DiskLens \(dto.tag_name)" : title,
            releaseNotes: dto.body ?? "",
            publishedAt: publishedAt,
            htmlURL: htmlURL,
            zipAsset: zipAsset,
            dmgAsset: dmgAsset,
            checksumAsset: checksumAsset
        )
    }

    public static func parseExpectedSHA256(forFileName fileName: String, from sumsText: String) -> String? {
        for rawLine in sumsText.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Standard shasum format: "<64-hex>  <filename>" or "<64-hex> *<filename>"
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            var namePart = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if namePart.hasPrefix("*") {
                namePart.removeFirst()
            }
            let baseName = URL(fileURLWithPath: namePart).lastPathComponent
            if baseName == fileName && hash.count == 64 {
                return hash
            }
        }
        return nil
    }
}
