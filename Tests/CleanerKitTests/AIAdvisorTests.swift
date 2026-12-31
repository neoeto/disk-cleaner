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

    // MARK: - 9. Resilient Structured JSON Parsing, Truncation Repair & Response Format Fallback
    func testTruncatedJSONFromRealScreenshotIsRecoveredStructurally() {
        let truncatedRaw = """
        {"summary":"Chrome 自动更新时遗留的临时签名副本，删除即可释放 11 GB 空间。","purpose":"这是 Google Chrome 在自动更新或重新签名时，于当前用户的临时目录中创建的 Chrome.app 克隆副本，供代码签名与校验使用。每次更新通常会生成一个 code_sign_clone.* 目录，正常结束后会自动清理；当前残留了 5 份（每份约 1.5–2.4 GB），说明有若干次更新被中断、异常退出或清理失败。它们只是应用安装包副本，不包含书签、历史记录、登录态或扩展配置。","belongsTo":"Google Chrome / Google Software Update (macOS 用户临时目录 /var/folders/.../X)","recommendation":"safe_to_delete","deletionImpact":"删除后不会影响 Chrome 的正常使用，书签、密码、扩展、历史记录等配置都存放在 ~/Library/Application Support/Google/Chrome，与这里无关。这些副本属于一次性临时产物
        """

        let parsed = OpenAICompatibleClient.parseStructuredAnalysis(
            rawContent: truncatedRaw,
            modelName: "gpt-4o-mini",
            wasTruncated: true
        )

        XCTAssertEqual(parsed.parseQuality, .repairedPartial)
        XCTAssertTrue(parsed.wasTruncated)
        XCTAssertEqual(parsed.recommendation, .safeToDelete)
        XCTAssertEqual(parsed.summary, "Chrome 自动更新时遗留的临时签名副本，删除即可释放 11 GB 空间。")
        XCTAssertFalse(parsed.summary.contains("{"))
        XCTAssertFalse(parsed.purpose.contains("\"summary\""))
        XCTAssertTrue(parsed.purpose.contains("code_sign_clone.*"))
        XCTAssertEqual(parsed.belongsTo, "Google Chrome / Google Software Update (macOS 用户临时目录 /var/folders/.../X)")
        XCTAssertTrue(parsed.deletionImpact.contains("这些副本属于一次性临时产物"))
        XCTAssertTrue(parsed.deletionImpact.hasSuffix("…"))
    }

    func testTruncatedJSONEdgeCasesMidKeyAfterColonAndUnclosedFence() {
        // Case 1: Truncated mid-key with unclosed ```json fence
        let midKey = """
        ```json
        {"summary":"临时更新缓存，可安全删除。","belongsTo":"Chrome","recommendation":"safe_to_delete","purp
        """
        let r1 = AIResponseParser.parse(rawContent: midKey, modelName: "test-model")
        XCTAssertEqual(r1.parseQuality, .repairedPartial)
        XCTAssertTrue(r1.wasTruncated)
        XCTAssertEqual(r1.summary, "临时更新缓存，可安全删除。")
        XCTAssertEqual(r1.belongsTo, "Chrome")
        XCTAssertEqual(r1.recommendation, .safeToDelete)

        // Case 2: Truncated right after colon
        let afterColon = """
        {"summary":"构建缓存目录","purpose":"存放中间编译产物","recommendation":"safe_to_delete","deletionImpact":
        """
        let r2 = AIResponseParser.parse(rawContent: afterColon, modelName: "test-model")
        XCTAssertEqual(r2.parseQuality, .repairedPartial)
        XCTAssertTrue(r2.wasTruncated)
        XCTAssertEqual(r2.summary, "构建缓存目录")
        XCTAssertEqual(r2.purpose, "存放中间编译产物")
        XCTAssertEqual(r2.recommendation, .safeToDelete)

        // Case 3: Truncated inside precautions array
        let midArray = """
        {"summary":"旧日志文件","purpose":"记录运行日志","belongsTo":"App","recommendation":"safe_to_delete","deletionImpact":"无副作用","precautions":["先关闭应用","确认无需排障
        """
        let r3 = AIResponseParser.parse(rawContent: midArray, modelName: "test-model")
        XCTAssertEqual(r3.parseQuality, .repairedPartial)
        XCTAssertEqual(r3.precautions, ["先关闭应用", "确认无需排障"])
    }

    func testMalformedJSONWithUnescapedNewlinesTrailingCommasAndWrapper() {
        let messy = """
        以下是分析结果：
        {
          "result": {
            "summary": "Xcode 派生数据缓存",
            "purpose": "保存索引与编译产物，
        可随时重新生成。",
            "belongs_to": "Apple Xcode",
            "recommendation": "safe_to_delete",
            "deletion_impact": "下次构建会稍慢，不会影响源码。",
            "precautions": ["先关闭 Xcode",],
            "suggested_alternative": null,
          }
        }
        """

        let parsed = AIResponseParser.parse(rawContent: messy, modelName: "qwen-plus")
        XCTAssertEqual(parsed.recommendation, .safeToDelete)
        XCTAssertEqual(parsed.belongsTo, "Apple Xcode")
        XCTAssertEqual(parsed.summary, "Xcode 派生数据缓存")
        XCTAssertTrue(parsed.purpose.contains("可随时重新生成"))
        XCTAssertEqual(parsed.precautions, ["先关闭 Xcode"])
        XCTAssertNil(parsed.suggestedAlternative)
    }

    func testKeyBoundaryExtractionRecoversJSONWithUnescapedInnerQuotes() {
        let brokenQuotes = """
        {"summary":"用于 "Chrome" 更新的临时目录","purpose":"更新器写入的 "临时" 副本","belongsTo":"Google Chrome","recommendation":"safe_to_delete","deletionImpact":"删除后不影响正常使用","precautions":["先关闭 Chrome"]}
        """

        let parsed = AIResponseParser.parse(rawContent: brokenQuotes, modelName: "local-llm")
        XCTAssertEqual(parsed.parseQuality, .repairedPartial)
        XCTAssertEqual(parsed.recommendation, .safeToDelete)
        XCTAssertEqual(parsed.belongsTo, "Google Chrome")
        XCTAssertFalse(parsed.summary.hasPrefix("{"))
        XCTAssertTrue(parsed.summary.contains("Chrome"))
        XCTAssertEqual(parsed.precautions, ["先关闭 Chrome"])
    }

    func testLabeledChineseProseAndUnrecoverableBrokenJSONNeverLeakRawJSON() {
        // Labeled Chinese prose without JSON
        let chineseLabeled = """
        核心结论：这是浏览器缓存目录，可安全清理。
        作用说明：存放网页静态资源缓存以加速加载。
        归属来源：Safari 浏览器
        清理建议：安全可删
        删除后的影响：不会丢失书签或历史记录，再次访问网页会自动重建。
        注意事项：
        - 建议先关闭浏览器
        """
        let labeled = AIResponseParser.parse(rawContent: chineseLabeled, modelName: "ollama")
        XCTAssertEqual(labeled.parseQuality, .repairedPartial)
        XCTAssertEqual(labeled.recommendation, .safeToDelete)
        XCTAssertEqual(labeled.belongsTo, "Safari 浏览器")
        XCTAssertEqual(labeled.precautions, ["建议先关闭浏览器"])

        // Totally broken JSON fragment with no extractable value must never display raw `{`
        let hopelessJSON = #"{"unknown_key": "value", "broken"#
        let safeFallback = AIResponseParser.parse(rawContent: hopelessJSON, modelName: "ollama")
        XCTAssertEqual(safeFallback.parseQuality, .proseFallback)
        XCTAssertTrue(safeFallback.wasTruncated)
        XCTAssertFalse(safeFallback.summary.contains("{"))
        XCTAssertFalse(safeFallback.purpose.contains("{"))
    }

    private func readRequestBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read > 0 {
                data.append(buffer, count: read)
            } else {
                break
            }
        }
        return data
    }

    func testAnalyzeSendsResponseFormatAndFallsBackOnHTTP400AndDetectsLengthTruncation() async throws {
        let client = OpenAICompatibleClient(session: makeMockSession())
        var attempt = 0

        AIMockURLProtocol.requestHandler = { [self] req in
            attempt += 1
            let bodyData = readRequestBody(req)
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
            XCTAssertEqual(json["max_tokens"] as? Int, 2048)

            if attempt == 1 {
                // First attempt must include response_format: { type: "json_object" }
                let rf = json["response_format"] as? [String: String]
                XCTAssertEqual(rf?["type"], "json_object")
                let errBody = #"{"error":{"message":"response_format is not supported by this model"}}"#.data(using: .utf8)!
                let resp = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
                return (resp, errBody)
            } else {
                // Second attempt retries cleanly without response_format
                XCTAssertNil(json["response_format"])
                let truncatedContent = #"{"summary":"可清理的临时更新副本","purpose":"Chrome 自动更新临时副本","belongsTo":"Google Chrome","recommendation":"safe_to_delete","deletionImpact":"删除不影响使用，属于一次性临时产物"#
                let responseObj: [String: Any] = [
                    "choices": [
                        [
                            "finish_reason": "length",
                            "message": [
                                "content": truncatedContent
                            ]
                        ]
                    ]
                ]
                let data = try JSONSerialization.data(withJSONObject: responseObj)
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, data)
            }
        }

        let context = FileContextSnapshot(
            sanitizedPath: "/var/folders/xx/T/code_sign_clone.abc",
            name: "code_sign_clone.abc",
            isDirectory: true,
            sizeBytes: 2_000_000_000,
            safetyRisk: .review,
            source: .spaceAnalyzer
        )
        let config = AIConfiguration(provider: .custom, baseURL: "http://localhost:8080/v1", model: "local-model")
        let result = try await client.analyze(context: context, configuration: config, apiKey: nil)

        XCTAssertEqual(attempt, 2)
        XCTAssertEqual(result.recommendation, .safeToDelete)
        XCTAssertEqual(result.parseQuality, .repairedPartial)
        XCTAssertTrue(result.wasTruncated)
        XCTAssertEqual(result.summary, "可清理的临时更新副本")
        XCTAssertEqual(result.belongsTo, "Google Chrome")
        XCTAssertTrue(result.deletionImpact.hasSuffix("…"))
    }
}
