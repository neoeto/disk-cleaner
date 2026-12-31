import Foundation

public enum AIProviderPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case openAI
    case deepSeek
    case qwen
    case siliconFlow
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .qwen: return "通义千问"
        case .siliconFlow: return "硅基流动"
        case .ollama: return "本地 Ollama"
        case .custom: return "自定义兼容"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .siliconFlow: return "https://api.siliconflow.cn/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .deepSeek: return "deepseek-chat"
        case .qwen: return "qwen-plus"
        case .siliconFlow: return "Qwen/Qwen2.5-7B-Instruct"
        case .ollama: return "qwen2.5:7b"
        case .custom: return ""
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .ollama, .custom:
            return false
        case .openAI, .deepSeek, .qwen, .siliconFlow:
            return true
        }
    }

    public var keychainAccount: String {
        "apiKey.\(rawValue)"
    }
}

public struct AIConfiguration: Codable, Equatable, Sendable {
    public var provider: AIProviderPreset
    public var baseURL: String
    public var model: String
    public var proxyURL: String?
    public var timeoutSeconds: TimeInterval

    public init(
        provider: AIProviderPreset = .deepSeek,
        baseURL: String? = nil,
        model: String? = nil,
        proxyURL: String? = nil,
        timeoutSeconds: TimeInterval = 45
    ) {
        self.provider = provider
        self.baseURL = baseURL ?? provider.defaultBaseURL
        self.model = model ?? provider.defaultModel
        self.proxyURL = proxyURL
        self.timeoutSeconds = timeoutSeconds
    }

    public var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var trimmedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var trimmedProxyURL: String? {
        guard let raw = proxyURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    public func isReady(hasAPIKey: Bool) -> Bool {
        guard !trimmedBaseURL.isEmpty, !trimmedModel.isEmpty else { return false }
        if provider.requiresAPIKey {
            return hasAPIKey
        }
        return true
    }
}

public enum AIContextSource: String, Codable, Sendable {
    case spaceAnalyzer
    case smartClean
    case developerClean
    case largeFiles
    case duplicates
    case installedApp
    case orphanLeftover
    case collector

    public var displayName: String {
        switch self {
        case .spaceAnalyzer: return "空间分析"
        case .smartClean: return "智能清理"
        case .developerClean: return "开发者清理"
        case .largeFiles: return "大文件与旧文件"
        case .duplicates: return "重复文件"
        case .installedApp: return "已安装应用"
        case .orphanLeftover: return "孤儿残留"
        case .collector: return "待清理篮子"
        }
    }
}

public struct FileChildSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(name):\(isDirectory):\(sizeBytes)" }
    public let name: String
    public let sizeBytes: Int64
    public let isDirectory: Bool

    public init(name: String, sizeBytes: Int64, isDirectory: Bool) {
        self.name = name
        self.sizeBytes = sizeBytes
        self.isDirectory = isDirectory
    }
}

public struct FileContextSnapshot: Codable, Equatable, Sendable {
    public let sanitizedPath: String
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymlink: Bool
    public let sizeBytes: Int64
    public let fileCount: Int?
    public let childCount: Int?
    public let modificationDate: Date?
    public let accessDate: Date?
    public let safetyRisk: RiskLevel
    public let source: AIContextSource
    public let inferredAppName: String?
    public let extraHint: String?
    public let topChildren: [FileChildSummary]

    public init(
        sanitizedPath: String,
        name: String,
        isDirectory: Bool,
        isPackage: Bool = false,
        isSymlink: Bool = false,
        sizeBytes: Int64,
        fileCount: Int? = nil,
        childCount: Int? = nil,
        modificationDate: Date? = nil,
        accessDate: Date? = nil,
        safetyRisk: RiskLevel,
        source: AIContextSource,
        inferredAppName: String? = nil,
        extraHint: String? = nil,
        topChildren: [FileChildSummary] = []
    ) {
        self.sanitizedPath = sanitizedPath
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isSymlink = isSymlink
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.childCount = childCount
        self.modificationDate = modificationDate
        self.accessDate = accessDate
        self.safetyRisk = safetyRisk
        self.source = source
        self.inferredAppName = inferredAppName
        self.extraHint = extraHint
        self.topChildren = topChildren
    }

    public var itemTypeDescription: String {
        if isSymlink { return "符号链接" }
        if isPackage { return "应用/软件包 (.app / Bundle)" }
        return isDirectory ? "文件夹" : "文件"
    }

    /// Human-readable preview of the exact sanitized metadata sent to the AI model.
    public func formattedPromptPayload() -> String {
        var lines: [String] = []
        lines.append("路径（已脱敏）: \(sanitizedPath)")
        lines.append("名称: \(name)")
        lines.append("类型: \(itemTypeDescription)")
        lines.append("占用空间: \(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)) (\(sizeBytes) bytes)")
        if let fileCount = fileCount, fileCount > 0 {
            lines.append("包含文件数: \(fileCount)")
        }
        if let childCount = childCount, childCount > 0 {
            lines.append("直接子项数: \(childCount)")
        }

        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate]
        if let mod = modificationDate {
            lines.append("最近修改日期: \(df.string(from: mod))")
        }
        if let acc = accessDate {
            lines.append("最近访问日期: \(df.string(from: acc))")
        }
        lines.append("DiskLens 本地安全护栏分级: \(safetyRisk.rawValue) (\(safetyRisk.displayName))")
        lines.append("入口场景: \(source.displayName)")
        if let app = inferredAppName, !app.isEmpty {
            lines.append("推测关联应用: \(app)")
        }
        if let hint = extraHint, !hint.isEmpty {
            lines.append("补充说明: \(hint)")
        }
        if !topChildren.isEmpty {
            lines.append("主要子项（按体积/目录概览，最多前 \(topChildren.count) 项，不含文件内容）:")
            for child in topChildren {
                let kind = child.isDirectory ? "[目录]" : "[文件]"
                let sizeStr = child.sizeBytes > 0
                    ? ByteCountFormatter.string(fromByteCount: child.sizeBytes, countStyle: .file)
                    : "未知/空"
                lines.append("  - \(kind) \(child.name) (\(sizeStr))")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum AIAdviceRecommendation: String, Codable, Equatable, Sendable {
    case safeToDelete = "safe_to_delete"
    case cautionReview = "caution_review"
    case keepRecommended = "keep_recommended"
    case protectedDoNotDelete = "protected_do_not_delete"

    public var displayName: String {
        switch self {
        case .safeToDelete: return "安全可删"
        case .cautionReview: return "谨慎确认"
        case .keepRecommended: return "建议保留"
        case .protectedDoNotDelete: return "系统受保护"
        }
    }

    public var shortActionHint: String {
        switch self {
        case .safeToDelete: return "通常可安全移至废纸篓释放空间"
        case .cautionReview: return "删除前请确认不再需要其中数据"
        case .keepRecommended: return "建议保留，避免丢失重要数据或配置"
        case .protectedDoNotDelete: return "受系统安全护栏保护，禁止删除"
        }
    }

    public static func fromLooseString(_ raw: String) -> AIAdviceRecommendation {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        if let exact = AIAdviceRecommendation(rawValue: normalized) {
            return exact
        }
        if normalized.contains("protect") || normalized.contains("forbid") || normalized.contains("system") || normalized.contains("禁止") {
            return .protectedDoNotDelete
        }
        if normalized.contains("safe") || normalized.contains("delete") || normalized.contains("clean") || normalized.contains("安全") {
            return .safeToDelete
        }
        if normalized.contains("keep") || normalized.contains("retain") || normalized.contains("保留") {
            return .keepRecommended
        }
        return .cautionReview
    }
}

public enum AIAnalysisSource: String, Codable, Equatable, Sendable {
    case localKnowledgeBase
    case aiModel

    public var displayName: String {
        switch self {
        case .localKnowledgeBase: return "本地知识库"
        case .aiModel: return "AI 深度分析"
        }
    }
}

public enum AIAnalysisParseQuality: String, Codable, Equatable, Sendable {
    /// Complete valid JSON object parsed cleanly.
    case structured
    /// JSON was truncated or slightly malformed, and structured fields were recovered.
    case repairedPartial
    /// Model returned plain prose or unrecoverable text instead of structured JSON.
    case proseFallback
}

public struct AIFileAnalysis: Codable, Equatable, Sendable {
    public let summary: String
    public let purpose: String
    public let belongsTo: String
    public let recommendation: AIAdviceRecommendation
    public let deletionImpact: String
    public let precautions: [String]
    public let suggestedAlternative: String?
    public let source: AIAnalysisSource
    public let modelName: String?
    public let analyzedAt: Date
    public let parseQuality: AIAnalysisParseQuality
    public let wasTruncated: Bool

    public init(
        summary: String,
        purpose: String,
        belongsTo: String,
        recommendation: AIAdviceRecommendation,
        deletionImpact: String,
        precautions: [String],
        suggestedAlternative: String? = nil,
        source: AIAnalysisSource,
        modelName: String? = nil,
        analyzedAt: Date = Date(),
        parseQuality: AIAnalysisParseQuality = .structured,
        wasTruncated: Bool = false
    ) {
        self.summary = summary
        self.purpose = purpose
        self.belongsTo = belongsTo
        self.recommendation = recommendation
        self.deletionImpact = deletionImpact
        self.precautions = precautions
        self.suggestedAlternative = suggestedAlternative
        self.source = source
        self.modelName = modelName
        self.analyzedAt = analyzedAt
        self.parseQuality = parseQuality
        self.wasTruncated = wasTruncated
    }

    private enum CodingKeys: String, CodingKey {
        case summary
        case purpose
        case belongsTo
        case recommendation
        case deletionImpact
        case precautions
        case suggestedAlternative
        case source
        case modelName
        case analyzedAt
        case parseQuality
        case wasTruncated
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        summary = try container.decode(String.self, forKey: .summary)
        purpose = try container.decode(String.self, forKey: .purpose)
        belongsTo = try container.decode(String.self, forKey: .belongsTo)
        recommendation = try container.decode(AIAdviceRecommendation.self, forKey: .recommendation)
        deletionImpact = try container.decode(String.self, forKey: .deletionImpact)
        precautions = try container.decodeIfPresent([String].self, forKey: .precautions) ?? []
        suggestedAlternative = try container.decodeIfPresent(String.self, forKey: .suggestedAlternative)
        source = try container.decode(AIAnalysisSource.self, forKey: .source)
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName)
        analyzedAt = try container.decodeIfPresent(Date.self, forKey: .analyzedAt) ?? Date()
        parseQuality = try container.decodeIfPresent(AIAnalysisParseQuality.self, forKey: .parseQuality) ?? .structured
        wasTruncated = try container.decodeIfPresent(Bool.self, forKey: .wasTruncated) ?? false
    }
}

public enum AIChatRole: String, Codable, Sendable {
    case user
    case assistant
}

public struct AIChatMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let role: AIChatRole
    public var content: String
    public let createdAt: Date
    public var isStreaming: Bool

    public init(
        id: UUID = UUID(),
        role: AIChatRole,
        content: String,
        createdAt: Date = Date(),
        isStreaming: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.isStreaming = isStreaming
    }
}

public struct AIConnectionTestResult: Equatable, Sendable {
    public let latencyMs: Int
    public let modelReplyPreview: String

    public init(latencyMs: Int, modelReplyPreview: String) {
        self.latencyMs = latencyMs
        self.modelReplyPreview = modelReplyPreview
    }
}

public enum AIError: Error, LocalizedError, Equatable, Sendable {
    case missingConfiguration
    case missingAPIKey(String)
    case invalidBaseURL(String)
    case invalidProxyURL(String)
    case httpError(Int, String)
    case invalidResponse
    case decodingFailed(String)
    case cancelled
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "请先在「偏好设置 → AI 文件顾问」中填写 Base URL 与模型名称。"
        case .missingAPIKey(let providerName):
            return "尚未配置 \(providerName) 的 API Key，请前往「偏好设置」填写。"
        case .invalidBaseURL(let url):
            return "无效的 API 地址：\(url)"
        case .invalidProxyURL(let proxy):
            return "无效的代理地址：\(proxy)（示例：http://proxy.example.com:8080）"
        case .httpError(let code, let detail):
            switch code {
            case 401:
                return "鉴权失败 (HTTP 401)：请检查 API Key 是否正确或已过期。"
            case 403:
                return "访问被拒绝 (HTTP 403)：当前账号或密钥无权调用该模型。"
            case 404:
                return "接口或模型不存在 (HTTP 404)：请检查 Base URL 与模型名称是否正确。\(detail.isEmpty ? "" : "（\(detail)）")"
            case 429:
                return "请求过于频繁或额度不足 (HTTP 429)：请稍后重试或检查账户余额。"
            default:
                return "AI 服务返回错误 (HTTP \(code))\(detail.isEmpty ? "" : "：\(detail)")"
            }
        case .invalidResponse:
            return "AI 服务返回了无法识别的响应格式。"
        case .decodingFailed(let detail):
            return "解析 AI 响应失败：\(detail)"
        case .cancelled:
            return "已取消 AI 分析。"
        case .networkError(let detail):
            return "网络连接失败：\(detail)"
        }
    }
}
