import CleanerKit
import DiskCore
import Foundation
import XCTest

private final class AIMockURLProtocol: URLProtocol {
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
            if !data.isEmpty {
                // Deliver in small chunks to exercise incremental SSE buffering as well
                let chunkSize = max(1, min(64, data.count))
                var offset = 0
                while offset < data.count {
                    let end = min(offset + chunkSize, data.count)
                    client?.urlProtocol(self, didLoad: data.subdata(in: offset..<end))
                    offset = end
                }
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class AIAdvisorTests: XCTestCase {
    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AIMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    // MARK: - 1. Path Privacy Sanitizer
    func testPathPrivacySanitizerMasksHomeAndOtherUsers() {
        let fakeHome = URL(fileURLWithPath: "/Users/alice")
        let sanitizer = PathPrivacySanitizer(homeDirectoryURL: fakeHome)

        XCTAssertEqual(sanitizer.sanitize(path: "/Users/alice"), "~")
        XCTAssertEqual(
            sanitizer.sanitize(path: "/Users/alice/Library/Caches/com.example.app"),
            "~/Library/Caches/com.example.app"
        )
        XCTAssertEqual(
            sanitizer.sanitize(path: "/Users/bob/Documents/secret.pdf"),
            "/Users/<user>/Documents/secret.pdf"
        )
        XCTAssertEqual(
            sanitizer.sanitize(path: "/Users/Shared/Relocated Items"),
            "/Users/Shared/Relocated Items"
        )
        XCTAssertEqual(
            sanitizer.sanitize(path: "/System/Library/CoreServices"),
            "/System/Library/CoreServices"
        )
        XCTAssertEqual(
            sanitizer.sanitizeText("Located at /Users/alice/Downloads/app.dmg"),
            "Located at ~/Downloads/app.dmg"
        )
    }

    // MARK: - 2. Local Knowledge Base
    func testLocalKnowledgeBaseRecognizesCommonMacOSDirectories() {
        let kb = LocalDirectoryKnowledgeBase()

        let derivedData = FileContextSnapshot(
            sanitizedPath: "~/Library/Developer/Xcode/DerivedData/MyApp-abc",
            name: "MyApp-abc",
            isDirectory: true,
            sizeBytes: 3_500_000_000,
            safetyRisk: .safe,
            source: .spaceAnalyzer
        )
        let ddResult = kb.lookup(context: derivedData)
        XCTAssertNotNil(ddResult)
        XCTAssertEqual(ddResult?.recommendation, .safeToDelete)
        XCTAssertEqual(ddResult?.source, .localKnowledgeBase)
        XCTAssertTrue(ddResult?.belongsTo.contains("Xcode") == true)

        let nodeModules = FileContextSnapshot(
            sanitizedPath: "~/Projects/demo/node_modules",
            name: "node_modules",
            isDirectory: true,
            sizeBytes: 800_000_000,
            safetyRisk: .review,
            source: .spaceAnalyzer
        )
        let nmResult = kb.lookup(context: nodeModules)
        XCTAssertEqual(nmResult?.recommendation, .safeToDelete)

        let gitDir = FileContextSnapshot(
            sanitizedPath: "~/Projects/demo/.git",
            name: ".git",
            isDirectory: true,
            sizeBytes: 400_000_000,
            safetyRisk: .review,
            source: .spaceAnalyzer
        )
        XCTAssertEqual(kb.lookup(context: gitDir)?.recommendation, .keepRecommended)

        let keychains = FileContextSnapshot(
            sanitizedPath: "~/Library/Keychains",
            name: "Keychains",
            isDirectory: true,
            sizeBytes: 12_000_000,
            safetyRisk: .protected,
            source: .spaceAnalyzer
        )
        XCTAssertEqual(kb.lookup(context: keychains)?.recommendation, .protectedDoNotDelete)

        let unknownCustom = FileContextSnapshot(
            sanitizedPath: "~/MyCustomStuff/RandomFolder",
            name: "RandomFolder",
            isDirectory: true,
            sizeBytes: 50_000_000,
            safetyRisk: .review,
            source: .spaceAnalyzer
        )
        XCTAssertNil(kb.lookup(context: unknownCustom))
    }

    // MARK: - 3. Context Collector (Shallow Metadata Only, Sanitized)
    func testFileContextCollectorCollectsShallowMetadataAndSanitizes() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("disklens-ai-test-\(UUID().uuidString)")
        let targetDir = tempHome.appendingPathComponent("Library/Caches/com.test.demo")
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempHome) }

        let fileA = targetDir.appendingPathComponent("small.bin")
        let fileB = targetDir.appendingPathComponent("large.bin")
        try Data(repeating: 0x41, count: 128).write(to: fileA)
        try Data(repeating: 0x42, count: 4096).write(to: fileB)

        let guardSvc = PathSafetyGuard(homeDirectoryURL: tempHome)
        let sanitizer = PathPrivacySanitizer(homeDirectoryURL: tempHome)
        let collector = FileContextCollector(safetyGuard: guardSvc, sanitizer: sanitizer, maxTopChildren: 5)

        let context = collector.collect(
            url: targetDir,
            knownSizeBytes: 4224,
            source: .smartClean
        )

        XCTAssertEqual(context.sanitizedPath, "~/Library/Caches/com.test.demo")
        XCTAssertTrue(context.isDirectory)
        XCTAssertEqual(context.safetyRisk, .safe)
        XCTAssertEqual(context.childCount, 2)
        XCTAssertEqual(context.topChildren.first?.name, "large.bin")
        XCTAssertFalse(context.formattedPromptPayload().contains(tempHome.path))
    }

    // MARK: - 4. Base URL Normalization & Structured JSON Parsing
    func testChatCompletionsURLNormalization() throws {
        XCTAssertEqual(
            try OpenAICompatibleClient.chatCompletionsURL(from: "https://api.openai.com/v1").absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            try OpenAICompatibleClient.chatCompletionsURL(from: "https://api.deepseek.com").absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )
        XCTAssertEqual(
            try OpenAICompatibleClient.chatCompletionsURL(from: "https://dashscope.aliyuncs.com/compatible-mode/v1/").absoluteString,
            "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
        )
        XCTAssertEqual(
            try OpenAICompatibleClient.chatCompletionsURL(from: "http://localhost:11434/v1/chat/completions").absoluteString,
            "http://localhost:11434/v1/chat/completions"
        )
        XCTAssertThrowsError(try OpenAICompatibleClient.chatCompletionsURL(from: "not-a-url"))
    }

    func testStructuredAnalysisParsingWithFencesAndThinkTags() {
        let raw = """
        <think>Let me analyze this folder carefully.</think>
        ```json
        {
          "summary": "Chrome 浏览器缓存目录，可安全清理。",
          "purpose": "保存网页图片与脚本缓存以加速二次访问。",
          "belongsTo": "Google Chrome",
          "recommendation": "safe_to_delete",
          "deletionImpact": "清理后不会丢失书签或密码，下次打开网页会自动重建缓存。",
          "precautions": ["建议先关闭 Chrome 浏览器"],
          "suggestedAlternative": "可在 Chrome 设置中按时间范围清除缓存"
        }
        ```
        """
        let parsed = OpenAICompatibleClient.parseStructuredAnalysis(rawContent: raw, modelName: "deepseek-chat")
        XCTAssertEqual(parsed.recommendation, .safeToDelete)
        XCTAssertEqual(parsed.belongsTo, "Google Chrome")
        XCTAssertEqual(parsed.precautions, ["建议先关闭 Chrome 浏览器"])
        XCTAssertEqual(parsed.suggestedAlternative, "可在 Chrome 设置中按时间范围清除缓存")
        XCTAssertEqual(parsed.source, .aiModel)
        XCTAssertEqual(parsed.modelName, "deepseek-chat")
    }

    // MARK: - 5. End-to-End Mock Analyze, Cache, Safety Guard Override & HTTP Errors
    func testAdvisorServiceSafetyGuardOverridesHallucinatedDeleteOnProtectedPath() async throws {
        let keyStore = InMemoryKeyStorage(initial: [
            AIProviderPreset.deepSeek.keychainAccount: "sk-test-123"
        ])
        let client = OpenAICompatibleClient(session: makeMockSession())
        let service = AIAdvisorService(client: client, keyStorage: keyStore)

        var callCount = 0
        AIMockURLProtocol.requestHandler = { req in
            callCount += 1
            XCTAssertEqual(req.url?.absoluteString, "https://api.deepseek.com/v1/chat/completions")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-123")

            // Simulate LLM hallucinating "safe_to_delete" on a protected path
            let responseJSON = """
            {
              "choices": [
                {
                  "message": {
                    "content": "{\\"summary\\":\\"看起来可以删\\",\\"purpose\\":\\"钥匙串目录\\",\\"belongsTo\\":\\"macOS\\",\\"recommendation\\":\\"safe_to_delete\\",\\"deletionImpact\\":\\"无影响\\",\\"precautions\\":[]}"
                  }
                }
              ]
            }
            """.data(using: .utf8)!
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, responseJSON)
        }

        let protectedContext = FileContextSnapshot(
            sanitizedPath: "~/Library/Keychains",
            name: "Keychains",
            isDirectory: true,
            sizeBytes: 5_000_000,
            safetyRisk: .protected,
            source: .spaceAnalyzer
        )
        let config = AIConfiguration(provider: .deepSeek)

        let first = try await service.analyze(context: protectedContext, configuration: config)
        // Guardrail MUST force recommendation to protectedDoNotDelete
        XCTAssertEqual(first.recommendation, .protectedDoNotDelete)
        XCTAssertTrue(first.precautions.first?.contains("安全护栏") == true)
        XCTAssertEqual(callCount, 1)

        // Second call hits in-memory cache
        let second = try await service.analyze(context: protectedContext, configuration: config)
        XCTAssertEqual(second.recommendation, .protectedDoNotDelete)
        XCTAssertEqual(callCount, 1)

        // Force refresh bypasses cache
        _ = try await service.analyze(context: protectedContext, configuration: config, forceRefresh: true)
        XCTAssertEqual(callCount, 2)
    }

    func testClientReturnsTypedHTTP401Error() async {
        let client = OpenAICompatibleClient(session: makeMockSession())
        AIMockURLProtocol.requestHandler = { req in
            let body = #"{"error":{"message":"Incorrect API key provided"}}"#.data(using: .utf8)!
            let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (resp, body)
        }

        let config = AIConfiguration(provider: .openAI)
        do {
            _ = try await client.testConnection(configuration: config, apiKey: "sk-bad")
            XCTFail("Expected HTTP 401 error")
        } catch let err as AIError {
            XCTAssertEqual(err, .httpError(401, "Incorrect API key provided"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - 6. SSE Streaming Multi-turn Chat (macOS 11 Delegate Stream)
    func testSSEStreamingFollowUpChat() async throws {
        let client = OpenAICompatibleClient(session: makeMockSession())
        let ssePayload = """
        data: {"choices":[{"delta":{"content":"删除"}}]}

        data: {"choices":[{"delta":{"content":"后不会"}}]}

        data: {"choices":[{"delta":{"content":"丢失个人文件。"}}]}

        data: [DONE]

        """.data(using: .utf8)!

        AIMockURLProtocol.requestHandler = { req in
            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (resp, ssePayload)
        }

        let context = FileContextSnapshot(
            sanitizedPath: "~/Library/Caches/com.example.app",
            name: "com.example.app",
            isDirectory: true,
            sizeBytes: 120_000_000,
            safetyRisk: .safe,
            source: .smartClean
        )
        let config = AIConfiguration(provider: .ollama) // No API key required

        let stream = client.streamChat(
            context: context,
            analysis: nil,
            history: [],
            question: "删掉后会丢数据吗？",
            configuration: config,
            apiKey: nil
        )

        var assembled = ""
        for try await chunk in stream {
            assembled += chunk
        }
        XCTAssertEqual(assembled, "删除后不会丢失个人文件。")
    }

    // MARK: - 7. Markdown Parser (Headings, Tables, Code Blocks, Lists, Inline & Streaming Safety)
    func testMarkdownParserHandlesHeadingsTablesCodeBlocksListsAndInlines() {
        let md = """
        ## 结论：不会影响登录态

        `~/.npm/_cacache` 是**纯粹的内容缓存**，可放心清理。

        ### 具体逐项确认

        | 项目 | 位置 | 是否受影响 |
        |---|---|---|
        | npm 凭据 | `~/.npmrc` | 不受影响 |
        | 依赖包 | `node_modules` | 无影响 |

        - 第一项 *斜体* 说明
        - 第二项 ~~删除线~~ 说明

        1. 先关闭终端
        2. 运行 `npm cache clean --force`

        ```bash
        npm cache clean --force
        ```

        > 提示：清理后仅首次安装稍慢。
        """

        let blocks = MarkdownParser.parseBlocks(md)
        XCTAssertEqual(blocks.count, 8)

        guard case .heading(let h2Level, let h2Inlines) = blocks[0] else {
            return XCTFail("Expected H2 heading at index 0")
        }
        XCTAssertEqual(h2Level, 2)
        XCTAssertEqual(h2Inlines, [.text("结论：不会影响登录态")])

        guard case .paragraph(let pInlines) = blocks[1] else {
            return XCTFail("Expected paragraph at index 1")
        }
        XCTAssertEqual(pInlines, [
            .code("~/.npm/_cacache"),
            .text(" 是"),
            .bold("纯粹的内容缓存"),
            .text("，可放心清理。")
        ])

        guard case .heading(let h3Level, _) = blocks[2] else {
            return XCTFail("Expected H3 heading at index 2")
        }
        XCTAssertEqual(h3Level, 3)

        guard case .table(let headers, let rows) = blocks[3] else {
            return XCTFail("Expected table at index 3")
        }
        XCTAssertEqual(headers.count, 3)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0][1], [.code("~/.npmrc")])

        guard case .bulletList(let bullets) = blocks[4] else {
            return XCTFail("Expected bullet list at index 4")
        }
        XCTAssertEqual(bullets.count, 2)
        XCTAssertTrue(bullets[0].contains(.italic("斜体")))
        XCTAssertTrue(bullets[1].contains(.strikethrough("删除线")))

        guard case .orderedList(let ordered) = blocks[5] else {
            return XCTFail("Expected ordered list at index 5")
        }
        XCTAssertEqual(ordered.count, 2)
        XCTAssertEqual(ordered[1].number, "2.")

        guard case .codeBlock(let lang, let code) = blocks[6] else {
            return XCTFail("Expected code block at index 6")
        }
        XCTAssertEqual(lang, "bash")
        XCTAssertEqual(code, "npm cache clean --force")

        guard case .blockquote(let quoteInlines) = blocks[7] else {
            return XCTFail("Expected blockquote at index 7")
        }
        XCTAssertEqual(quoteInlines, [.text("提示：清理后仅首次安装稍慢。")])
    }

    func testMarkdownParserIsStreamingSafeWithUnclosedDelimiters() {
        let partial = """
        ### 正在输出
        这是**尚未闭合的粗体和 `未闭合代码
        ```zsh
        echo "streaming"
        """
        let blocks = MarkdownParser.parseBlocks(partial)
        XCTAssertEqual(blocks.count, 3)
        if case .codeBlock(let lang, let code) = blocks[2] {
            XCTAssertEqual(lang, "zsh")
            XCTAssertEqual(code, #"echo "streaming""#)
        } else {
            XCTFail("Unclosed fenced code block should still render cleanly during streaming")
        }
    }

    // MARK: - 8. Proxy Parsing, Accept Header, Reasoning Fallback & Timeout Diagnostics
    func testProxyDictionaryParsing() throws {
        XCTAssertNil(try OpenAICompatibleClient.proxyDictionary(from: nil))
        XCTAssertNil(try OpenAICompatibleClient.proxyDictionary(from: "   "))

        let httpProxy = try OpenAICompatibleClient.proxyDictionary(from: "http://proxy.example.com:8080")
        XCTAssertEqual(httpProxy?["HTTPProxy"] as? String, "proxy.example.com")
        XCTAssertEqual(httpProxy?["HTTPPort"] as? Int, 8080)
        XCTAssertEqual(httpProxy?["HTTPSProxy"] as? String, "proxy.example.com")
        XCTAssertEqual(httpProxy?["HTTPSPort"] as? Int, 8080)

        let bareHostPort = try OpenAICompatibleClient.proxyDictionary(from: "127.0.0.1:7890")
        XCTAssertEqual(bareHostPort?["HTTPProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(bareHostPort?["HTTPPort"] as? Int, 7890)

        XCTAssertThrowsError(try OpenAICompatibleClient.proxyDictionary(from: "ftp://bad.proxy:21"))
    }

    func testConnectionTestUsesJSONAcceptAndAcceptsReasoningContentFallback() async throws {
        let client = OpenAICompatibleClient(session: makeMockSession())
        AIMockURLProtocol.requestHandler = { req in
            XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/json")
            let body = """
            {
              "choices": [
                {
                  "message": {
                    "content": "",
                    "reasoning_content": "Thinking about OK"
                  }
                }
              ]
            }
            """.data(using: .utf8)!
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, body)
        }

        let config = AIConfiguration(provider: .deepSeek, baseURL: "https://api.deepseek.com", model: "deepseek-reasoner")
        let result = try await client.testConnection(configuration: config, apiKey: "sk-valid")
        XCTAssertEqual(result.modelReplyPreview, "Thinking about OK")
    }

    func testTimeoutErrorIncludesEndpointAndProxyDiagnostics() {
        let timeoutErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: nil)
        let endpoint = URL(string: "https://api.deepseek.com/v1/chat/completions")!

        let noProxyErr = OpenAICompatibleClient.formatNetworkError(timeoutErr, endpoint: endpoint, proxyURL: nil)
        XCTAssertTrue(noProxyErr.localizedDescription.contains("https://api.deepseek.com/v1/chat/completions"))
        XCTAssertTrue(noProxyErr.localizedDescription.contains("-1001"))
        XCTAssertTrue(noProxyErr.localizedDescription.contains("代理"))

        let withProxyErr = OpenAICompatibleClient.formatNetworkError(
            timeoutErr,
            endpoint: endpoint,
            proxyURL: "http://proxy.example.com:8080"
        )
        XCTAssertTrue(withProxyErr.localizedDescription.contains("http://proxy.example.com:8080"))
    }
}
