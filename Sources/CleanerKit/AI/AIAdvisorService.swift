import DiskCore
import Foundation

public final class AIAdvisorService: @unchecked Sendable {
    public let contextCollector: FileContextCollector
    public let knowledgeBase: LocalDirectoryKnowledgeBase
    public let client: OpenAICompatibleClient
    public let keyStorage: AIKeyStorage

    private let cacheLock = NSLock()
    private var cache: [String: AIFileAnalysis] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 100

    public init(
        contextCollector: FileContextCollector = FileContextCollector(),
        knowledgeBase: LocalDirectoryKnowledgeBase = LocalDirectoryKnowledgeBase(),
        client: OpenAICompatibleClient = OpenAICompatibleClient(),
        keyStorage: AIKeyStorage = AIKeychainStore()
    ) {
        self.contextCollector = contextCollector
        self.knowledgeBase = knowledgeBase
        self.client = client
        self.keyStorage = keyStorage
    }

    /// Synchronous instant lookup from the built-in local macOS directory knowledge base.
    public func localLookup(for context: FileContextSnapshot) -> AIFileAnalysis? {
        guard let result = knowledgeBase.lookup(context: context) else {
            return nil
        }
        return enforceSafetyGuard(on: result, risk: context.safetyRisk)
    }

    /// Calls the configured AI model for structured explanation and deletion advice.
    public func analyze(
        context: FileContextSnapshot,
        configuration: AIConfiguration,
        apiKeyOverride: String? = nil,
        forceRefresh: Bool = false
    ) async throws -> AIFileAnalysis {
        let key = resolvedAPIKey(for: configuration.provider, override: apiKeyOverride)
        let cacheKey = makeCacheKey(context: context, configuration: configuration)

        if !forceRefresh, let cached = loadFromCache(key: cacheKey) {
            return cached
        }

        let raw = try await client.analyze(
            context: context,
            configuration: configuration,
            apiKey: key
        )
        let safeAnalysis = enforceSafetyGuard(on: raw, risk: context.safetyRisk)
        storeInCache(key: cacheKey, analysis: safeAnalysis)
        return safeAnalysis
    }

    /// Streams a multi-turn follow-up reply about the currently inspected path.
    public func streamFollowUp(
        context: FileContextSnapshot,
        analysis: AIFileAnalysis?,
        history: [AIChatMessage],
        question: String,
        configuration: AIConfiguration,
        apiKeyOverride: String? = nil
    ) -> AsyncThrowingStream<String, Error> {
        let key = resolvedAPIKey(for: configuration.provider, override: apiKeyOverride)
        return client.streamChat(
            context: context,
            analysis: analysis,
            history: history,
            question: question,
            configuration: configuration,
            apiKey: key
        )
    }

    public func testConnection(
        configuration: AIConfiguration,
        apiKeyOverride: String? = nil
    ) async throws -> AIConnectionTestResult {
        let key = resolvedAPIKey(for: configuration.provider, override: apiKeyOverride)
        return try await client.testConnection(configuration: configuration, apiKey: key)
    }

    public func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        cacheOrder.removeAll()
        cacheLock.unlock()
    }

    /// Hard guardrail: even if an LLM hallucinates "safe_to_delete", protected paths can never be recommended for deletion.
    public func enforceSafetyGuard(on analysis: AIFileAnalysis, risk: RiskLevel) -> AIFileAnalysis {
        guard risk == .protected else { return analysis }

        var precautions = analysis.precautions
        let guardNotice = "DiskLens 安全护栏已锁定此路径，禁止加入待清理篮子。"
        if !precautions.contains(guardNotice) {
            precautions.insert(guardNotice, at: 0)
        }

        let impact: String
        if analysis.recommendation == .protectedDoNotDelete {
            impact = analysis.deletionImpact
        } else {
            impact = "该路径受 macOS 系统保护或属于核心目录，删除可能导致系统异常或关键个人数据不可逆丢失。"
        }

        return AIFileAnalysis(
            summary: analysis.recommendation == .protectedDoNotDelete
                ? analysis.summary
                : "受系统安全护栏保护的关键路径，禁止删除。",
            purpose: analysis.purpose,
            belongsTo: analysis.belongsTo,
            recommendation: .protectedDoNotDelete,
            deletionImpact: impact,
            precautions: precautions,
            suggestedAlternative: analysis.suggestedAlternative,
            source: analysis.source,
            modelName: analysis.modelName,
            analyzedAt: analysis.analyzedAt,
            parseQuality: analysis.parseQuality,
            wasTruncated: analysis.wasTruncated
        )
    }

    private func resolvedAPIKey(for provider: AIProviderPreset, override: String?) -> String? {
        if let override = override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return keyStorage.loadKey(forAccount: provider.keychainAccount)
    }

    private func makeCacheKey(context: FileContextSnapshot, configuration: AIConfiguration) -> String {
        "\(context.sanitizedPath)|\(context.sizeBytes)|\(context.source.rawValue)|\(configuration.trimmedBaseURL)|\(configuration.trimmedModel)"
    }

    private func loadFromCache(key: String) -> AIFileAnalysis? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cache[key]
    }

    private func storeInCache(key: String, analysis: AIFileAnalysis) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if cache[key] == nil {
            cacheOrder.append(key)
        }
        cache[key] = analysis
        while cacheOrder.count > maxCacheEntries {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }
}
