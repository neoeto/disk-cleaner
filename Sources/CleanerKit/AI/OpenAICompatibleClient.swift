import CFNetwork
import Foundation

public final class OpenAICompatibleClient: @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Parses an optional HTTP/HTTPS proxy URL (e.g. `http://proxy.example.com:8080` or `127.0.0.1:7890`)
    /// into a CFNetwork `connectionProxyDictionary`.
    public static func proxyDictionary(from rawProxyURL: String?) throws -> [AnyHashable: Any]? {
        guard let raw = rawProxyURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        let normalized = raw.contains("://") ? raw : "http://\(raw)"
        guard let components = URLComponents(string: normalized),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = components.host, !host.isEmpty else {
            throw AIError.invalidProxyURL(raw)
        }

        let port = components.port ?? (scheme == "https" ? 443 : 80)
        guard port > 0 && port <= 65535 else {
            throw AIError.invalidProxyURL(raw)
        }

        return [
            kCFNetworkProxiesHTTPEnable as String: 1,
            kCFNetworkProxiesHTTPProxy as String: host,
            kCFNetworkProxiesHTTPPort as String: port,
            kCFNetworkProxiesHTTPSEnable as String: 1,
            kCFNetworkProxiesHTTPSProxy as String: host,
            kCFNetworkProxiesHTTPSPort as String: port
        ]
    }

    /// Normalizes a user-provided Base URL into an OpenAI-compatible `/chat/completions` endpoint.
    public static func chatCompletionsURL(from rawBaseURL: String) throws -> URL {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              components.host?.isEmpty == false else {
            throw AIError.invalidBaseURL(rawBaseURL)
        }

        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }

        if path.lowercased().hasSuffix("/chat/completions") {
            components.path = path
        } else if path.isEmpty {
            components.path = "/v1/chat/completions"
        } else {
            components.path = path + "/chat/completions"
        }

        guard let finalURL = components.url else {
            throw AIError.invalidBaseURL(rawBaseURL)
        }
        return finalURL
    }

    // MARK: - Structured File Analysis
    public func analyze(
        context: FileContextSnapshot,
        configuration: AIConfiguration,
        apiKey: String?
    ) async throws -> AIFileAnalysis {
        let endpoint = try validateAndBuildEndpoint(configuration: configuration, apiKey: apiKey)

        let systemPrompt = """
        你是 DiskLens（macOS 磁盘空间分析与安全清理助手）内置的资深 macOS 系统与开发工具顾问。
        你的职责是根据脱敏后的文件路径、体积、目录结构元数据，向普通及进阶 macOS 用户清晰解释该文件或文件夹的作用，并给出审慎、负责任的删除建议。

        严格规则：
        1. 你只会看到脱敏后的路径和浅层元数据，绝不要臆测具体文件内容；遇到不确定的第三方或个人目录，诚实说明并给出 "caution_review" 或 "keep_recommended"。
        2. 任何位于 /System、/usr、/bin、/sbin、/Library/Apple、~/Library/Keychains、~/Library/Application Support/MobileSync 或本地安全护栏标记为 protected 的路径，recommendation 必须为 "protected_do_not_delete"。
        3. 始终使用简洁自然的简体中文回答，避免冗长重复；字符串内如需引号请使用中文引号「」，不要在 JSON 字符串中直接换行。
        4. 请只返回一个合法且完整的 JSON 对象（不要包含 Markdown 代码块、解释性前后缀或额外字段），严格遵守以下字段与长度规范：
        {
          "summary": "一句话核心结论（15-40字，简洁直白）",
          "purpose": "清晰解释该文件/文件夹的作用与生成原因（50-140字，2-3句话）",
          "belongsTo": "简洁的归属软件、开发工具或 macOS 系统模块名称（不超过30字）",
          "recommendation": "safe_to_delete | caution_review | keep_recommended | protected_do_not_delete",
          "deletionImpact": "删除后的具体影响：是否会自动重建、会不会影响配置/数据/登录态（40-120字）",
          "precautions": ["删除前注意事项1（不超过40字）", "注意事项2"],
          "suggestedAlternative": "可选：更安全或更精准的清理方式/命令（无则为 null）"
        }
        """

        let userPrompt = """
        请分析以下 macOS 路径并严格按 JSON 格式返回作用说明与删除建议：

        \(context.formattedPromptPayload())
        """

        let messages: [ChatMessageDTO] = [
            .init(role: "system", content: systemPrompt),
            .init(role: "user", content: userPrompt)
        ]

        let (activeSession, ownsSession) = try makeRequestSession(
            configuration: configuration,
            freshConnection: false,
            timeout: configuration.timeoutSeconds
        )
        defer {
            if ownsSession {
                activeSession.finishTasksAndInvalidate()
            }
        }

        // First request with `response_format: { "type": "json_object" }`.
        // If an older OpenAI-compatible proxy or local server rejects `response_format` with HTTP 400/422,
        // automatically retry once without `response_format`.
        let data: Data
        do {
            let structuredBody = ChatCompletionRequest(
                model: configuration.trimmedModel,
                messages: messages,
                temperature: 0.2,
                max_tokens: 2048,
                stream: false,
                response_format: .jsonObject
            )
            let request = try buildURLRequest(
                url: endpoint,
                body: structuredBody,
                apiKey: apiKey,
                timeout: configuration.timeoutSeconds
            )
            let (respData, response) = try await fetchData(
                for: request,
                using: activeSession,
                proxyURL: configuration.trimmedProxyURL
            )
            try validateHTTPResponse(response: response, data: respData)
            data = respData
        } catch let AIError.httpError(code, _) where code == 400 || code == 422 {
            let fallbackBody = ChatCompletionRequest(
                model: configuration.trimmedModel,
                messages: messages,
                temperature: 0.2,
                max_tokens: 2048,
                stream: false,
                response_format: nil
            )
            let fallbackRequest = try buildURLRequest(
                url: endpoint,
                body: fallbackBody,
                apiKey: apiKey,
                timeout: configuration.timeoutSeconds
            )
            let (respData, response) = try await fetchData(
                for: fallbackRequest,
                using: activeSession,
                proxyURL: configuration.trimmedProxyURL
            )
            try validateHTTPResponse(response: response, data: respData)
            data = respData
        }

        let completion = try Self.extractCompletion(from: data)
        return Self.parseStructuredAnalysis(
            rawContent: completion.content,
            modelName: configuration.trimmedModel,
            wasTruncated: completion.wasTruncated
        )
    }

    // MARK: - Streaming Follow-up Chat (macOS 11.0+ Compatible)
    public func streamChat(
        context: FileContextSnapshot,
        analysis: AIFileAnalysis?,
        history: [AIChatMessage],
        question: String,
        configuration: AIConfiguration,
        apiKey: String?
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let endpoint: URL
            do {
                endpoint = try validateAndBuildEndpoint(configuration: configuration, apiKey: apiKey)
            } catch {
                continuation.finish(throwing: error)
                return
            }

            var messages: [ChatMessageDTO] = []
            var systemContext = """
            你是 DiskLens 的 macOS 文件清理顾问。用户正在查看以下路径（已脱敏，仅含元数据），并针对清理风险、作用或恢复方式继续向你追问。
            请使用简洁、准确、条理清晰的简体中文回答，必要时给出具体的 macOS 操作建议或命令。
            切记：绝不可建议用户删除系统受保护路径（如 /System、~/Library/Keychains 或本地安全护栏标记为 protected 的目录）。

            当前目标上下文：
            \(context.formattedPromptPayload())
            """

            if let analysis = analysis {
                systemContext += """

                此前已给出的解读摘要：
                - 结论：\(analysis.recommendation.displayName)（\(analysis.summary)）
                - 作用：\(analysis.purpose)
                - 归属：\(analysis.belongsTo)
                - 删除影响：\(analysis.deletionImpact)
                """
            }

            messages.append(.init(role: "system", content: systemContext))

            // Keep recent conversation turns to control token usage
            for msg in history.suffix(12) {
                let text = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                messages.append(.init(role: msg.role.rawValue, content: text))
            }
            messages.append(.init(role: "user", content: question))

            let requestBody = ChatCompletionRequest(
                model: configuration.trimmedModel,
                messages: messages,
                temperature: 0.3,
                max_tokens: 1600,
                stream: true,
                response_format: nil
            )

            let request: URLRequest
            do {
                request = try buildURLRequest(
                    url: endpoint,
                    body: requestBody,
                    apiKey: apiKey,
                    timeout: max(configuration.timeoutSeconds, 60)
                )
            } catch {
                continuation.finish(throwing: error)
                return
            }

            let delegate = SSEStreamDelegate(
                continuation: continuation,
                endpoint: endpoint,
                proxyURL: configuration.trimmedProxyURL
            )
            let streamConfig: URLSessionConfiguration
            do {
                streamConfig = try buildSessionConfiguration(
                    proxyURL: configuration.trimmedProxyURL,
                    freshConnection: false,
                    timeout: max(configuration.timeoutSeconds, 60)
                )
            } catch {
                continuation.finish(throwing: error)
                return
            }
            let streamSession = URLSession(configuration: streamConfig, delegate: delegate, delegateQueue: nil)
            let task = streamSession.dataTask(with: request)
            delegate.attach(session: streamSession, task: task)

            continuation.onTermination = { _ in
                delegate.cancel()
            }

            task.resume()
        }
    }

    // MARK: - Connection Test
    public func testConnection(
        configuration: AIConfiguration,
        apiKey: String?
    ) async throws -> AIConnectionTestResult {
        let endpoint = try validateAndBuildEndpoint(configuration: configuration, apiKey: apiKey)

        let requestBody = ChatCompletionRequest(
            model: configuration.trimmedModel,
            messages: [
                .init(role: "user", content: "Reply with OK")
            ],
            temperature: 0.0,
            max_tokens: 16,
            stream: false,
            response_format: nil
        )

        let testTimeout: TimeInterval = 30
        let request = try buildURLRequest(
            url: endpoint,
            body: requestBody,
            apiKey: apiKey,
            timeout: testTimeout
        )

        // Always use a fresh ephemeral session for connection tests to avoid stale pooled connections after VPN/Wi-Fi changes
        let (activeSession, ownsSession) = try makeRequestSession(
            configuration: configuration,
            freshConnection: true,
            timeout: testTimeout
        )
        defer {
            if ownsSession {
                activeSession.finishTasksAndInvalidate()
            }
        }

        let start = Date()
        let (data, response) = try await fetchData(
            for: request,
            using: activeSession,
            proxyURL: configuration.trimmedProxyURL
        )
        try validateHTTPResponse(response: response, data: data)

        let content = try Self.extractMessageContent(from: data, allowReasoningFallback: true)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
        let preview = content.isEmpty ? "OK" : String(content.prefix(40))
        return AIConnectionTestResult(latencyMs: latencyMs, modelReplyPreview: preview)
    }

    // MARK: - Helpers
    private func buildSessionConfiguration(
        proxyURL: String?,
        freshConnection: Bool,
        timeout: TimeInterval
    ) throws -> URLSessionConfiguration {
        let proxyDict = try Self.proxyDictionary(from: proxyURL)
        let existingProtocols = session.configuration.protocolClasses

        let cfg: URLSessionConfiguration
        if freshConnection {
            cfg = .ephemeral
            if let protocols = existingProtocols, !protocols.isEmpty {
                cfg.protocolClasses = protocols
            }
            cfg.urlCache = nil
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        } else {
            cfg = (session.configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        }

        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = max(timeout * 2, 60)
        if let proxyDict = proxyDict {
            cfg.connectionProxyDictionary = proxyDict
        }
        return cfg
    }

    private func makeRequestSession(
        configuration: AIConfiguration,
        freshConnection: Bool,
        timeout: TimeInterval
    ) throws -> (session: URLSession, ownsSession: Bool) {
        let hasCustomProxy = (configuration.trimmedProxyURL != nil)
        guard freshConnection || hasCustomProxy else {
            return (session, false)
        }
        let cfg = try buildSessionConfiguration(
            proxyURL: configuration.trimmedProxyURL,
            freshConnection: freshConnection,
            timeout: timeout
        )
        return (URLSession(configuration: cfg), true)
    }

    private func validateAndBuildEndpoint(configuration: AIConfiguration, apiKey: String?) throws -> URL {
        guard !configuration.trimmedBaseURL.isEmpty, !configuration.trimmedModel.isEmpty else {
            throw AIError.missingConfiguration
        }
        let cleanedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if configuration.provider.requiresAPIKey && cleanedKey.isEmpty {
            throw AIError.missingAPIKey(configuration.provider.displayName)
        }
        return try Self.chatCompletionsURL(from: configuration.trimmedBaseURL)
    }

    private func buildURLRequest(
        url: URL,
        body: ChatCompletionRequest,
        apiKey: String?,
        timeout: TimeInterval
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(body.stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        request.setValue("DiskLens", forHTTPHeaderField: "User-Agent")

        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func validateHTTPResponse(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw AIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = Self.extractErrorDetail(from: data)
            throw AIError.httpError(http.statusCode, detail)
        }
    }

    private func fetchData(
        for request: URLRequest,
        using activeSession: URLSession,
        proxyURL: String?
    ) async throws -> (Data, URLResponse) {
        let endpoint = request.url
        let taskHolder = DataTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = activeSession.dataTask(with: request) { data, response, error in
                    if let error = error {
                        let nsErr = error as NSError
                        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                            continuation.resume(throwing: AIError.cancelled)
                        } else {
                            continuation.resume(throwing: Self.formatNetworkError(nsErr, endpoint: endpoint, proxyURL: proxyURL))
                        }
                        return
                    }
                    guard let data = data, let response = response else {
                        continuation.resume(throwing: AIError.invalidResponse)
                        return
                    }
                    continuation.resume(returning: (data, response))
                }
                taskHolder.set(task)
                task.resume()
            }
        } onCancel: {
            taskHolder.cancel()
        }
    }

    public static func formatNetworkError(_ error: NSError, endpoint: URL?, proxyURL: String?) -> AIError {
        let urlPart = endpoint.map { "请求地址：\($0.absoluteString)" } ?? ""
        let proxyPart = proxyURL.map { "，代理：\($0)" } ?? "（未配置自定义代理，跟随系统网络）"

        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorTimedOut:
                let hint = proxyURL == nil
                    ? "请求超时（code -1001）。\(urlPart)\(proxyPart)。若处于公司内网或 VPN 环境，请在下方填写 HTTP 代理地址，或检查模型名称与服务端是否拥堵。"
                    : "请求超时（code -1001）。\(urlPart)\(proxyPart)。请检查代理地址是否可达、或确认模型服务是否正常响应。"
                return .networkError(hint)
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return .networkError("无法解析域名（code \(error.code)）。\(urlPart)\(proxyPart)。")
            case NSURLErrorCannotConnectToHost:
                return .networkError("无法连接到目标主机或代理服务器（code \(error.code)）。\(urlPart)\(proxyPart)。")
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
                return .networkError("TLS/SSL 握手失败（code \(error.code)）。\(urlPart)\(proxyPart)。")
            default:
                break
            }
        }
        return .networkError("\(error.localizedDescription)（code \(error.code)）。\(urlPart)\(proxyPart)")
    }

    // MARK: - Response Parsing
    public struct ExtractedCompletion: Equatable, Sendable {
        public let content: String
        public let finishReason: String?

        public var wasTruncated: Bool {
            finishReason?.lowercased() == "length"
        }

        public init(content: String, finishReason: String?) {
            self.content = content
            self.finishReason = finishReason
        }
    }

    public static func extractCompletion(from data: Data, allowReasoningFallback: Bool = false) throws -> ExtractedCompletion {
        struct ResponseDTO: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                    let reasoning_content: String?
                }
                let message: Message?
                let finish_reason: String?
            }
            let choices: [Choice]?
        }

        let decoded: ResponseDTO
        do {
            decoded = try JSONDecoder().decode(ResponseDTO.self, from: data)
        } catch {
            throw AIError.decodingFailed("响应 JSON 结构不匹配")
        }

        let firstChoice = decoded.choices?.first
        let finishReason = firstChoice?.finish_reason

        if let content = firstChoice?.message?.content,
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ExtractedCompletion(content: content, finishReason: finishReason)
        }
        if allowReasoningFallback,
           let reasoning = firstChoice?.message?.reasoning_content,
           !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ExtractedCompletion(content: reasoning, finishReason: finishReason)
        }
        throw AIError.invalidResponse
    }

    public static func extractMessageContent(from data: Data, allowReasoningFallback: Bool = false) throws -> String {
        try extractCompletion(from: data, allowReasoningFallback: allowReasoningFallback).content
    }

    public static func extractErrorDetail(from data: Data) -> String {
        struct ErrorEnvelope: Decodable {
            struct APIErrorBody: Decodable {
                let message: String?
            }
            let error: APIErrorBody?
            let message: String?
        }

        if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
            if let msg = envelope.error?.message, !msg.isEmpty {
                return String(msg.prefix(200))
            }
            if let msg = envelope.message, !msg.isEmpty {
                return String(msg.prefix(200))
            }
        }
        if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return String(raw.prefix(160))
        }
        return ""
    }

    public static func parseStructuredAnalysis(
        rawContent: String,
        modelName: String,
        wasTruncated: Bool = false
    ) -> AIFileAnalysis {
        AIResponseParser.parse(
            rawContent: rawContent,
            modelName: modelName,
            wasTruncated: wasTruncated
        )
    }

    public static func parseSSELine(_ line: String) -> SSEEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            return .done
        }
        guard let data = payload.data(using: .utf8) else { return nil }

        struct StreamChunkDTO: Decodable {
            struct Choice: Decodable {
                struct Delta: Decodable {
                    let content: String?
                }
                let delta: Delta?
            }
            let choices: [Choice]?
        }

        if let chunk = try? JSONDecoder().decode(StreamChunkDTO.self, from: data),
           let delta = chunk.choices?.first?.delta?.content,
           !delta.isEmpty {
            return .delta(delta)
        }
        return nil
    }
}

public enum SSEEvent: Equatable, Sendable {
    case delta(String)
    case done
}

// MARK: - Internal Request DTOs & macOS 11 Streaming Support
private struct ChatMessageDTO: Encodable {
    let role: String
    let content: String
}

private struct ResponseFormatDTO: Encodable {
    let type: String

    static let jsonObject = ResponseFormatDTO(type: "json_object")
}

private struct ChatCompletionRequest: Encodable {
    let model: String
    let messages: [ChatMessageDTO]
    let temperature: Double
    let max_tokens: Int
    let stream: Bool
    let response_format: ResponseFormatDTO?
}

private final class DataTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    func set(_ task: URLSessionDataTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let activeTask = task
        lock.unlock()
        activeTask?.cancel()
    }
}

private final class SSEStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private let endpoint: URL
    private let proxyURL: String?
    private weak var session: URLSession?
    private weak var task: URLSessionDataTask?
    private var lineBuffer = Data()
    private var errorBodyBuffer = Data()
    private var httpStatusCode: Int = 200
    private var finished = false

    init(
        continuation: AsyncThrowingStream<String, Error>.Continuation,
        endpoint: URL,
        proxyURL: String?
    ) {
        self.continuation = continuation
        self.endpoint = endpoint
        self.proxyURL = proxyURL
    }

    func attach(session: URLSession, task: URLSessionDataTask) {
        lock.lock()
        self.session = session
        self.task = task
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let activeTask = task
        let activeSession = session
        finished = true
        lock.unlock()
        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse {
            lock.lock()
            httpStatusCode = http.statusCode
            lock.unlock()
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        let status = httpStatusCode
        if !(200..<300).contains(status) {
            errorBodyBuffer.append(data)
            lock.unlock()
            return
        }

        lineBuffer.append(data)
        let lines = drainCompleteLines()
        lock.unlock()

        for line in lines {
            if let event = OpenAICompatibleClient.parseSSELine(line) {
                switch event {
                case .delta(let text):
                    continuation.yield(text)
                case .done:
                    finishStream(with: nil)
                    return
                }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let alreadyFinished = finished
        let status = httpStatusCode
        let errData = errorBodyBuffer
        let remaining = lineBuffer
        lineBuffer.removeAll()
        lock.unlock()

        if alreadyFinished {
            session.finishTasksAndInvalidate()
            return
        }

        if let error = error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                finishStream(with: AIError.cancelled)
            } else {
                finishStream(with: OpenAICompatibleClient.formatNetworkError(nsErr, endpoint: endpoint, proxyURL: proxyURL))
            }
            return
        }

        if !(200..<300).contains(status) {
            let detail = OpenAICompatibleClient.extractErrorDetail(from: errData)
            finishStream(with: AIError.httpError(status, detail))
            return
        }

        // Flush any trailing line without newline
        if let tail = String(data: remaining, encoding: .utf8), !tail.isEmpty {
            if let event = OpenAICompatibleClient.parseSSELine(tail),
               case .delta(let text) = event {
                continuation.yield(text)
            } else if let fallback = try? OpenAICompatibleClient.extractMessageContent(from: remaining) {
                // Handle servers that ignore `stream: true` and return a full JSON object
                continuation.yield(fallback)
            }
        }

        finishStream(with: nil)
    }

    private func drainCompleteLines() -> [String] {
        var out: [String] = []
        let newline: UInt8 = 0x0A
        while let idx = lineBuffer.firstIndex(of: newline) {
            let slice = lineBuffer.subdata(in: lineBuffer.startIndex..<idx)
            lineBuffer.removeSubrange(lineBuffer.startIndex...idx)
            if let line = String(data: slice, encoding: .utf8) {
                out.append(line)
            }
        }
        return out
    }

    private func finishStream(with error: Error?) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let activeSession = session
        lock.unlock()

        if let error = error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
        activeSession?.finishTasksAndInvalidate()
    }
}
