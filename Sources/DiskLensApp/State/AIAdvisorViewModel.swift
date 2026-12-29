import AppKit
import CleanerKit
import DiskCore
import Foundation

struct AIInspectionTarget: Identifiable, Equatable {
    let id: String
    let collectorID: String
    let url: URL
    let displayName: String
    let subtitle: String
    let sizeBytes: Int64
    let riskLevel: RiskLevel
    let deleteContentsOnly: Bool
    let isRunningAppWarning: Bool
    let context: FileContextSnapshot

    var canBeCollected: Bool {
        riskLevel != .protected
    }
}

@MainActor
final class AIAdvisorViewModel: ObservableObject {
    // MARK: - Panel & Inspection State
    @Published var isPanelVisible: Bool = false
    @Published var preferredPanelWidth: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(preferredPanelWidth), forKey: Self.panelWidthKey)
        }
    }
    @Published var currentTarget: AIInspectionTarget?
    @Published var localAnalysis: AIFileAnalysis?
    @Published var aiAnalysis: AIFileAnalysis?
    @Published var isAnalyzing: Bool = false
    @Published var analysisError: String?

    // MARK: - Follow-up Conversation State
    @Published var messages: [AIChatMessage] = []
    @Published var draftQuestion: String = ""
    @Published var isStreamingReply: Bool = false
    @Published var chatError: String?

    // MARK: - Configuration State
    @Published var providerPreset: AIProviderPreset {
        didSet {
            UserDefaults.standard.set(providerPreset.rawValue, forKey: Self.providerKey)
            loadPerProviderSettings(for: providerPreset)
            clearConnectionTestFeedback()
        }
    }
    @Published var baseURL: String = "" {
        didSet {
            guard !isLoadingPreset else { return }
            UserDefaults.standard.set(baseURL, forKey: Self.baseURLKey(for: providerPreset))
            clearConnectionTestFeedback()
        }
    }
    @Published var model: String = "" {
        didSet {
            guard !isLoadingPreset else { return }
            UserDefaults.standard.set(model, forKey: Self.modelKey(for: providerPreset))
            clearConnectionTestFeedback()
        }
    }
    @Published var proxyURL: String = "" {
        didSet {
            UserDefaults.standard.set(proxyURL, forKey: Self.proxyURLKey)
            clearConnectionTestFeedback()
        }
    }
    @Published var apiKeyInput: String = ""
    @Published var hasSavedAPIKey: Bool = false
    @Published var isTestingConnection: Bool = false
    @Published var connectionTestMessage: String?
    @Published var connectionTestSucceeded: Bool = false
    @Published var keySaveFeedback: String?

    /// Invoked when the user clicks "前往配置 AI" inside the inspector panel.
    var onOpenAISettings: (() -> Void)?

    private let service: AIAdvisorService
    private var isLoadingPreset = false
    private var analyzeTask: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?

    static let defaultPanelWidth: CGFloat = 348
    static let minPanelWidth: CGFloat = 280
    static let maxPanelWidth: CGFloat = 720

    private static let panelWidthKey = "DiskLens.AI.panelWidth"
    private static let providerKey = "DiskLens.AI.providerPreset"
    private static let proxyURLKey = "DiskLens.AI.proxyURL"
    private static func baseURLKey(for preset: AIProviderPreset) -> String {
        "DiskLens.AI.baseURL.\(preset.rawValue)"
    }
    private static func modelKey(for preset: AIProviderPreset) -> String {
        "DiskLens.AI.model.\(preset.rawValue)"
    }

    init(service: AIAdvisorService = AIAdvisorService()) {
        self.service = service
        let savedWidth = UserDefaults.standard.double(forKey: Self.panelWidthKey)
        if savedWidth >= Double(Self.minPanelWidth) && savedWidth <= Double(Self.maxPanelWidth) {
            self.preferredPanelWidth = CGFloat(savedWidth)
        } else {
            self.preferredPanelWidth = Self.defaultPanelWidth
        }
        if let raw = UserDefaults.standard.string(forKey: Self.providerKey),
           let savedPreset = AIProviderPreset(rawValue: raw) {
            self.providerPreset = savedPreset
        } else {
            self.providerPreset = .deepSeek
        }
        self.proxyURL = UserDefaults.standard.string(forKey: Self.proxyURLKey) ?? ""
        loadPerProviderSettings(for: providerPreset)
    }

    func updatePanelWidth(_ width: CGFloat, maxAllowed: CGFloat) {
        let upper = max(Self.minPanelWidth, min(Self.maxPanelWidth, maxAllowed))
        let clamped = min(upper, max(Self.minPanelWidth, round(width)))
        if abs(preferredPanelWidth - clamped) >= 1 {
            preferredPanelWidth = clamped
        }
    }

    func resetPanelWidth() {
        preferredPanelWidth = Self.defaultPanelWidth
    }

    var configuration: AIConfiguration {
        AIConfiguration(
            provider: providerPreset,
            baseURL: baseURL,
            model: model,
            proxyURL: proxyURL
        )
    }

    var resolvedEndpointPreview: String? {
        try? OpenAICompatibleClient.chatCompletionsURL(from: baseURL).absoluteString
    }

    var isAIConfigured: Bool {
        let effectiveHasKey = hasSavedAPIKey || !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return configuration.isReady(hasAPIKey: effectiveHasKey)
    }

    var activeAnalysis: AIFileAnalysis? {
        aiAnalysis ?? localAnalysis
    }

    var quickPrompts: [String] {
        guard let target = currentTarget else { return [] }
        if target.riskLevel == .protected {
            return [
                "这个系统目录为什么不能删？",
                "有哪些安全的方式释放相关空间？",
                "怎么判断里面有没有可以清理的子项？"
            ]
        }
        if target.context.isDirectory {
            return [
                "删掉后应用会自动重建吗？",
                "会影响软件登录态或本地配置吗？",
                "有没有更精准的瘦身方法？"
            ]
        } else {
            return [
                "这个文件删掉后会有什么影响？",
                "如何确认它是否仍被应用依赖？",
                "移至废纸篓后如何安全验证？"
            ]
        }
    }

    // MARK: - Settings Persistence
    private func loadPerProviderSettings(for preset: AIProviderPreset) {
        isLoadingPreset = true
        defer { isLoadingPreset = false }

        let savedURL = UserDefaults.standard.string(forKey: Self.baseURLKey(for: preset))
        let savedModel = UserDefaults.standard.string(forKey: Self.modelKey(for: preset))

        baseURL = (savedURL?.isEmpty == false) ? savedURL! : preset.defaultBaseURL
        model = (savedModel?.isEmpty == false) ? savedModel! : preset.defaultModel

        if let storedKey = service.keyStorage.loadKey(forAccount: preset.keychainAccount) {
            apiKeyInput = storedKey
            hasSavedAPIKey = true
        } else {
            apiKeyInput = ""
            hasSavedAPIKey = false
        }
        keySaveFeedback = nil
    }

    func saveAPIKeyToKeychain() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try service.keyStorage.saveKey(trimmed, forAccount: providerPreset.keychainAccount)
            hasSavedAPIKey = !trimmed.isEmpty
            keySaveFeedback = trimmed.isEmpty ? "已从钥匙串移除 API Key" : "API Key 已安全保存至 macOS 钥匙串"
            clearConnectionTestFeedback()
        } catch {
            keySaveFeedback = error.localizedDescription
        }
    }

    func clearAPIKeyFromKeychain() {
        apiKeyInput = ""
        saveAPIKeyToKeychain()
    }

    func resetCurrentPresetDefaults() {
        baseURL = providerPreset.defaultBaseURL
        model = providerPreset.defaultModel
        clearConnectionTestFeedback()
    }

    func testConnection() {
        guard !isTestingConnection else { return }
        // Persist latest key input before testing
        let trimmedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            try? service.keyStorage.saveKey(trimmedKey, forAccount: providerPreset.keychainAccount)
            hasSavedAPIKey = true
        }

        let config = configuration
        isTestingConnection = true
        connectionTestMessage = "正在测试连接..."
        connectionTestSucceeded = false

        Task {
            do {
                let result = try await service.testConnection(
                    configuration: config,
                    apiKeyOverride: trimmedKey.isEmpty ? nil : trimmedKey
                )
                self.isTestingConnection = false
                self.connectionTestSucceeded = true
                self.connectionTestMessage = "连接成功（响应 \(result.latencyMs) ms）"
            } catch {
                self.isTestingConnection = false
                self.connectionTestSucceeded = false
                self.connectionTestMessage = error.localizedDescription
            }
        }
    }

    private func clearConnectionTestFeedback() {
        connectionTestMessage = nil
        connectionTestSucceeded = false
    }

    // MARK: - Inspection Lifecycle
    func openPanel() {
        isPanelVisible = true
    }

    func closePanel() {
        stopAllTasks()
        isPanelVisible = false
    }

    func togglePanel() {
        if isPanelVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    func inspect(target: AIInspectionTarget, forceRefresh: Bool = false) {
        let isSameTarget = (currentTarget?.id == target.id && currentTarget?.sizeBytes == target.sizeBytes)
        stopAllTasks()

        isPanelVisible = true
        currentTarget = target
        analysisError = nil
        chatError = nil

        if !isSameTarget {
            messages.removeAll()
            draftQuestion = ""
            aiAnalysis = nil
        }

        // 1. Instant local knowledge base lookup (zero latency, offline-safe)
        localAnalysis = service.localLookup(for: target.context)

        // 2. If AI is configured, run structured deep analysis asynchronously
        guard isAIConfigured else {
            isAnalyzing = false
            return
        }

        runDeepAnalysis(for: target, forceRefresh: forceRefresh)
    }

    func reanalyzeCurrentTarget() {
        guard let target = currentTarget else { return }
        guard isAIConfigured else {
            onOpenAISettings?()
            return
        }
        runDeepAnalysis(for: target, forceRefresh: true)
    }

    private func runDeepAnalysis(for target: AIInspectionTarget, forceRefresh: Bool) {
        analyzeTask?.cancel()
        isAnalyzing = true
        analysisError = nil

        let config = configuration
        let keyOverride = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)

        analyzeTask = Task {
            do {
                let result = try await service.analyze(
                    context: target.context,
                    configuration: config,
                    apiKeyOverride: keyOverride.isEmpty ? nil : keyOverride,
                    forceRefresh: forceRefresh
                )
                guard !Task.isCancelled, self.currentTarget?.id == target.id else { return }
                self.aiAnalysis = result
                self.isAnalyzing = false
            } catch is CancellationError {
                self.isAnalyzing = false
            } catch AIError.cancelled {
                self.isAnalyzing = false
            } catch {
                guard !Task.isCancelled, self.currentTarget?.id == target.id else { return }
                self.analysisError = error.localizedDescription
                self.isAnalyzing = false
            }
        }
    }

    // MARK: - Follow-up Multi-turn Chat
    func sendFollowUp(_ customQuestion: String? = nil) {
        let raw = customQuestion ?? draftQuestion
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let target = currentTarget, !isStreamingReply else { return }

        guard isAIConfigured else {
            chatError = "请先在「偏好设置 → AI 文件顾问」中配置模型后再进行多轮追问。"
            return
        }

        if customQuestion == nil {
            draftQuestion = ""
        }
        chatError = nil

        let priorHistory = messages.filter { !$0.isStreaming }
        let userMsg = AIChatMessage(role: .user, content: question)
        let assistantMsg = AIChatMessage(role: .assistant, content: "", isStreaming: true)
        messages.append(userMsg)
        messages.append(assistantMsg)
        let assistantID = assistantMsg.id

        isStreamingReply = true
        let config = configuration
        let keyOverride = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentAnalysis = activeAnalysis

        chatTask?.cancel()
        chatTask = Task {
            do {
                let stream = service.streamFollowUp(
                    context: target.context,
                    analysis: currentAnalysis,
                    history: priorHistory,
                    question: question,
                    configuration: config,
                    apiKeyOverride: keyOverride.isEmpty ? nil : keyOverride
                )

                var buffer = ""
                var lastFlush = Date()

                for try await delta in stream {
                    if Task.isCancelled { break }
                    buffer += delta
                    let now = Date()
                    if now.timeIntervalSince(lastFlush) >= 0.04 || buffer.count >= 16 {
                        self.appendAssistantDelta(buffer, messageID: assistantID)
                        buffer = ""
                        lastFlush = now
                    }
                }

                if !buffer.isEmpty {
                    self.appendAssistantDelta(buffer, messageID: assistantID)
                }
                self.finishAssistantMessage(messageID: assistantID)
                self.isStreamingReply = false
            } catch is CancellationError {
                self.finishAssistantMessage(messageID: assistantID)
                self.isStreamingReply = false
            } catch AIError.cancelled {
                self.finishAssistantMessage(messageID: assistantID)
                self.isStreamingReply = false
            } catch {
                self.finishAssistantMessage(messageID: assistantID, removeIfEmpty: true)
                self.chatError = error.localizedDescription
                self.isStreamingReply = false
            }
        }
    }

    func stopStreaming() {
        chatTask?.cancel()
        chatTask = nil
        isStreamingReply = false
        for idx in messages.indices where messages[idx].isStreaming {
            messages[idx].isStreaming = false
        }
    }

    func clearConversation() {
        stopStreaming()
        messages.removeAll()
        chatError = nil
    }

    func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private func appendAssistantDelta(_ delta: String, messageID: UUID) {
        guard let idx = messages.lastIndex(where: { $0.id == messageID }) else { return }
        messages[idx].content += delta
    }

    private func finishAssistantMessage(messageID: UUID, removeIfEmpty: Bool = false) {
        guard let idx = messages.lastIndex(where: { $0.id == messageID }) else { return }
        messages[idx].isStreaming = false
        if removeIfEmpty && messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.remove(at: idx)
        }
    }

    private func stopAllTasks() {
        analyzeTask?.cancel()
        analyzeTask = nil
        chatTask?.cancel()
        chatTask = nil
        isAnalyzing = false
        isStreamingReply = false
    }

    // MARK: - Context Collector Convenience
    func buildTarget(
        from snapshot: FileTreeSnapshot,
        nodeID: NodeID,
        metric: SizeMetric,
        source: AIContextSource
    ) -> AIInspectionTarget? {
        guard let node = snapshot.node(for: nodeID),
              let context = service.contextCollector.collect(
                from: snapshot,
                nodeID: nodeID,
                metric: metric,
                source: source
              ) else {
            return nil
        }
        let url = snapshot.url(for: nodeID)
        return AIInspectionTarget(
            id: "node:\(url.standardizedFileURL.path)",
            collectorID: "node:\(nodeID)",
            url: url,
            displayName: node.name,
            subtitle: url.path,
            sizeBytes: node.size(using: metric),
            riskLevel: context.safetyRisk,
            deleteContentsOnly: false,
            isRunningAppWarning: false,
            context: context
        )
    }

    func buildTarget(
        url: URL,
        collectorID: String,
        displayName: String,
        subtitle: String,
        sizeBytes: Int64,
        deleteContentsOnly: Bool,
        isRunningAppWarning: Bool = false,
        source: AIContextSource,
        inferredAppName: String? = nil,
        extraHint: String? = nil
    ) -> AIInspectionTarget {
        let context = service.contextCollector.collect(
            url: url,
            knownSizeBytes: sizeBytes,
            source: source,
            inferredAppName: inferredAppName,
            extraHint: extraHint
        )
        return AIInspectionTarget(
            id: "\(source.rawValue):\(url.standardizedFileURL.path)",
            collectorID: collectorID,
            url: url,
            displayName: displayName,
            subtitle: subtitle,
            sizeBytes: sizeBytes,
            riskLevel: context.safetyRisk,
            deleteContentsOnly: deleteContentsOnly,
            isRunningAppWarning: isRunningAppWarning,
            context: context
        )
    }
}
