import CleanerKit
import XCTest

private final class MockURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class UpdateServiceTests: XCTestCase {
    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(SemanticVersion("v0.1.0"), SemanticVersion(major: 0, minor: 1, patch: 0))
        XCTAssertEqual(SemanticVersion("1.2"), SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("invalid"))

        XCTAssertTrue(SemanticVersion("v0.2.0")! > SemanticVersion("0.1.0")!)
        XCTAssertTrue(SemanticVersion("0.10.0")! > SemanticVersion("0.2.0")!)
        XCTAssertTrue(SemanticVersion("1.0.0")! > SemanticVersion("1.0.0-beta.1")!)
        XCTAssertFalse(SemanticVersion("v0.1.0")! > SemanticVersion("0.1.0")!)
    }

    func testParseReleaseJSONAndSHA256Sums() throws {
        let json = """
        {
          "tag_name": "v0.2.0",
          "name": "DiskLens v0.2.0",
          "body": "新增自动更新功能",
          "html_url": "https://github.com/neoeto/disk-cleaner/releases/tag/v0.2.0",
          "published_at": "2026-12-14T10:00:00Z",
          "assets": [
            {
              "name": "DiskLens-0.2.0.dmg",
              "browser_download_url": "https://github.com/neoeto/disk-cleaner/releases/download/v0.2.0/DiskLens-0.2.0.dmg",
              "size": 2500000
            },
            {
              "name": "DiskLens-0.2.0.zip",
              "browser_download_url": "https://github.com/neoeto/disk-cleaner/releases/download/v0.2.0/DiskLens-0.2.0.zip",
              "size": 2400000
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/neoeto/disk-cleaner/releases/download/v0.2.0/SHA256SUMS.txt",
              "size": 180
            }
          ]
        }
        """.data(using: .utf8)!

        let info = try UpdateService.parseReleaseJSON(json)
        XCTAssertEqual(info.tagName, "v0.2.0")
        XCTAssertEqual(info.version, SemanticVersion("0.2.0"))
        XCTAssertEqual(info.zipAsset?.name, "DiskLens-0.2.0.zip")
        XCTAssertEqual(info.dmgAsset?.name, "DiskLens-0.2.0.dmg")
        XCTAssertEqual(info.checksumAsset?.name, "SHA256SUMS.txt")
        XCTAssertNotNil(info.publishedAt)

        let expectedHash = String(repeating: "a", count: 64)
        let otherHash = String(repeating: "b", count: 64)
        let sumsText = """
        \(otherHash)  DiskLens-0.2.0.dmg
        \(expectedHash)  DiskLens-0.2.0.zip
        """
        XCTAssertEqual(
            UpdateService.parseExpectedSHA256(forFileName: "DiskLens-0.2.0.zip", from: sumsText),
            expectedHash
        )
    }

    func testCheckForUpdatesOutcomes() async throws {
        let service = UpdateService(owner: "neoeto", repo: "disk-cleaner", session: makeMockSession())
        XCTAssertEqual(
            service.latestReleaseAPIURL.absoluteString,
            "https://api.github.com/repos/neoeto/disk-cleaner/releases/latest"
        )

        let payload = """
        {
          "tag_name": "v0.2.0",
          "name": "DiskLens v0.2.0",
          "body": "Release notes",
          "html_url": "https://github.com/neoeto/disk-cleaner/releases/tag/v0.2.0",
          "published_at": "2026-12-14T10:00:00Z",
          "assets": []
        }
        """.data(using: .utf8)!

        MockURLProtocol.requestHandler = { req in
            XCTAssertEqual(req.url?.absoluteString, "https://api.github.com/repos/neoeto/disk-cleaner/releases/latest")
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, payload)
        }

        // 1. Newer release available
        let newerOutcome = try await service.checkForUpdates(currentVersion: "0.1.0")
        guard case .updateAvailable(let info) = newerOutcome else {
            return XCTFail("Expected .updateAvailable")
        }
        XCTAssertEqual(info.tagName, "v0.2.0")

        // 2. Already up to date
        let sameOutcome = try await service.checkForUpdates(currentVersion: "0.2.0")
        XCTAssertEqual(sameOutcome, .upToDate(currentVersion: "0.2.0"))

        // 3. 404 when no releases exist yet
        MockURLProtocol.requestHandler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        }
        do {
            _ = try await service.checkForUpdates(currentVersion: "0.1.0")
            XCTFail("Expected noReleasesFound error on HTTP 404")
        } catch let err as UpdateError {
            XCTAssertEqual(err, .noReleasesFound)
        }
    }
}
