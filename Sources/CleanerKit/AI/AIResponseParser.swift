import Foundation

/// Resilient multi-stage parser that converts LLM outputs into structured `AIFileAnalysis`.
///
/// Pipeline:
/// 0. Clean `<think>` blocks, BOM, and Markdown code fences (including unclosed fences).
/// 1. Extract a balanced JSON object and decode strictly via `JSONSerialization`.
/// 2. Repair malformed or truncated JSON (unescaped newlines, trailing commas, unclosed strings/brackets)
///    and re-decode via `JSONSerialization`.
/// 3. Lenient field-by-field recovery (JSON key boundaries or Chinese labeled sections).
/// 4. Safe prose fallback that guarantees raw JSON syntax is never leaked into the UI.
public enum AIResponseParser {
    private static let recognizedJSONKeys: Set<String> = [
        "summary",
        "purpose",
        "belongsTo",
        "belongs_to",
        "recommendation",
        "deletionImpact",
        "deletion_impact",
        "precautions",
        "suggestedAlternative",
        "suggested_alternative"
    ]

    private static let wrapperKeys: [String] = [
        "analysis",
        "result",
        "data",
        "response",
        "output"
    ]

    public static func parse(
        rawContent: String,
        modelName: String,
        wasTruncated: Bool = false
    ) -> AIFileAnalysis {
        let cleaned = cleanRawOutput(rawContent)

        // Stage 1: Balanced JSON object extraction + strict parse
        if let object = parseStrictBalancedJSON(from: cleaned) {
            return buildAnalysis(
                from: object,
                modelName: modelName,
                parseQuality: wasTruncated ? .repairedPartial : .structured,
                wasTruncated: wasTruncated,
                lastTruncatedField: nil
            )
        }

        // Stage 2: Repair malformed / truncated JSON + parse
        if let repaired = repairAndParseJSON(from: cleaned) {
            let truncated = wasTruncated || repaired.didRepairTruncation
            return buildAnalysis(
                from: repaired.object,
                modelName: modelName,
                parseQuality: .repairedPartial,
                wasTruncated: truncated,
                lastTruncatedField: repaired.truncatedFieldName
            )
        }

        // Stage 3A: Lenient JSON key-boundary extraction (handles unescaped inner quotes etc.)
        if let extracted = extractFieldsByJSONKeyBoundaries(from: cleaned) {
            let truncated = wasTruncated || !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("}")
            return buildAnalysis(
                from: extracted,
                modelName: modelName,
                parseQuality: .repairedPartial,
                wasTruncated: truncated,
                lastTruncatedField: nil
            )
        }

        // Stage 3B: Structured Chinese / Markdown labeled prose extraction
        if let labeled = extractFieldsFromLabeledProse(from: cleaned) {
            return buildAnalysis(
                from: labeled,
                modelName: modelName,
                parseQuality: .repairedPartial,
                wasTruncated: wasTruncated,
                lastTruncatedField: nil
            )
        }

        // Stage 4: Safe fallback (never expose raw JSON syntax to the UI)
        return buildSafeFallback(
            from: cleaned,
            modelName: modelName,
            wasTruncated: wasTruncated
        )
    }

    // MARK: - Stage 0: Output Preprocessing
    static func cleanRawOutput(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip paired <think>...</think> and <thought>...</thought> blocks
        text = stripTagBlock(from: text, openTag: "<think>", closeTag: "</think>")
        text = stripTagBlock(from: text, openTag: "<thought>", closeTag: "</thought>")

        // Handle orphaned closing </think> (when provider omitted opening tag)
        if let closeRange = text.range(of: "</think>", options: .caseInsensitive) {
            text = String(text[closeRange.upperBound...])
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip Markdown fenced code block (supports both closed and truncated unclosed fences)
        if let extractedFence = extractFromCodeFenceIfPresent(text) {
            text = extractedFence
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripTagBlock(from input: String, openTag: String, closeTag: String) -> String {
        var text = input
        while let openRange = text.range(of: openTag, options: .caseInsensitive) {
            if let closeRange = text.range(of: closeTag, options: .caseInsensitive, range: openRange.upperBound..<text.endIndex) {
                text.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
            } else {
                // Unclosed <think> block: if JSON appears after it we keep nothing inside think
                text.removeSubrange(openRange.lowerBound..<text.endIndex)
                break
            }
        }
        return text
    }

    private static func extractFromCodeFenceIfPresent(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let openFence = trimmed.range(of: "```") else { return nil }

        // Only treat as a wrapper fence if it starts at the beginning or contains a JSON object
        let afterFence = trimmed[openFence.upperBound...]
        let bodyStart: String.Index
        if let newlineIdx = afterFence.firstIndex(of: "\n") {
            bodyStart = trimmed.index(after: newlineIdx)
        } else if let braceIdx = afterFence.firstIndex(of: "{") {
            bodyStart = braceIdx
        } else {
            return nil
        }

        let remaining = trimmed[bodyStart...]
        let extracted: String
        if let closeFence = remaining.range(of: "```", options: .backwards) {
            extracted = String(remaining[..<closeFence.lowerBound])
        } else {
            // Unclosed fence (commonly happens when output is truncated mid-JSON)
            extracted = String(remaining)
        }

        let cleanedExtracted = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
        if openFence.lowerBound == trimmed.startIndex || cleanedExtracted.hasPrefix("{") {
            return cleanedExtracted
        }
        return nil
    }

    // MARK: - Stage 1: Balanced JSON Object Extraction
    private static func parseStrictBalancedJSON(from text: String) -> [String: Any]? {
        let candidates = extractBalancedJSONObjects(from: text)
        for candidate in candidates {
            if let data = candidate.data(using: .utf8),
               let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let unwrapped = unwrapIfRecognized(rawObj) {
                return unwrapped
            }
        }
        return nil
    }

    private static func extractBalancedJSONObjects(from text: String) -> [String] {
        var results: [String] = []
        var depth = 0
        var inString = false
        var escaped = false
        var startIndex: String.Index?

        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    if depth == 0 {
                        startIndex = idx
                    }
                    depth += 1
                } else if ch == "}" {
                    if depth > 0 {
                        depth -= 1
                        if depth == 0, let start = startIndex {
                            results.append(String(text[start...idx]))
                            startIndex = nil
                        }
                    }
                }
            }
            idx = text.index(after: idx)
        }

        return results
    }

    // MARK: - Stage 2: Malformed / Truncated JSON Repair
    private struct RepairedJSONResult {
        let object: [String: Any]
        let didRepairTruncation: Bool
        let truncatedFieldName: String?
    }

    private static func repairAndParseJSON(from text: String) -> RepairedJSONResult? {
        guard let firstBrace = text.firstIndex(of: "{") else { return nil }
        let slice = String(text[firstBrace...]).trimmingCharacters(in: .whitespacesAndNewlines)

        let sanitized = removeTrailingCommas(escapeControlCharsInsideStrings(slice))

        // First try sanitized string directly (covers unescaped newlines / trailing commas without truncation)
        if let data = sanitized.data(using: .utf8),
           let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let unwrapped = unwrapIfRecognized(rawObj) {
            return RepairedJSONResult(object: unwrapped, didRepairTruncation: false, truncatedFieldName: nil)
        }

        // Next try stack-based truncation auto-closure
        let closure = autoCloseTruncatedJSON(sanitized)
        let finalCandidate = removeTrailingCommas(closure.repaired)

        if let data = finalCandidate.data(using: .utf8),
           let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let unwrapped = unwrapIfRecognized(rawObj) {
            return RepairedJSONResult(
                object: unwrapped,
                didRepairTruncation: closure.didRepairTruncation,
                truncatedFieldName: closure.truncatedFieldName
            )
        }

        return nil
    }

    /// Escapes raw newlines, carriage returns, and tabs appearing inside JSON double-quoted strings.
    private static func escapeControlCharsInsideStrings(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count + 16)
        var inString = false
        var escaped = false

        for ch in input {
            if inString {
                if escaped {
                    out.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    out.append(ch)
                    escaped = true
                } else if ch == "\"" {
                    out.append(ch)
                    inString = false
                } else if ch == "\n" {
                    out.append("\\n")
                } else if ch == "\r" {
                    out.append("\\r")
                } else if ch == "\t" {
                    out.append("\\t")
                } else {
                    out.append(ch)
                }
            } else {
                out.append(ch)
                if ch == "\"" {
                    inString = true
                }
            }
        }
        return out
    }

    /// Removes trailing commas directly preceding `}` or `]` outside of strings.
    private static func removeTrailingCommas(_ input: String) -> String {
        let chars = Array(input)
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        var inString = false
        var escaped = false
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inString {
                out.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                    out.append(ch)
                } else if ch == "," {
                    // Look ahead past whitespace to see if next significant char is `}` or `]`
                    var j = i + 1
                    while j < chars.count && chars[j].isWhitespace {
                        j += 1
                    }
                    if j < chars.count && (chars[j] == "}" || chars[j] == "]") {
                        // Drop trailing comma
                    } else {
                        out.append(ch)
                    }
                } else {
                    out.append(ch)
                }
            }
            i += 1
        }
        return String(out)
    }

    private struct TruncationClosureResult {
        let repaired: String
        let didRepairTruncation: Bool
        let truncatedFieldName: String?
    }

    /// Auto-closes a truncated JSON object, gracefully handling mid-key, post-colon,
    /// mid-string-value, mid-array, and partial-primitive truncations.
    private static func autoCloseTruncatedJSON(_ input: String) -> TruncationClosureResult {
        var out = ""
        out.reserveCapacity(input.count + 16)

        var stack: [Character] = []
        var inString = false
        var escaped = false

        // Track object key/value position to handle mid-key truncation cleanly
        var expectingKey = false
        var currentStringIsKey = false
        var currentStringStartOffset = 0
        var currentKeyBuffer = ""
        var lastCompletedKey: String?
        var justFinishedObjectKey = false
        var lastSignificantChar: Character?

        for ch in input {
            if inString {
                out.append(ch)
                if escaped {
                    if currentStringIsKey { currentKeyBuffer.append(ch) }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                    if currentStringIsKey {
                        lastCompletedKey = currentKeyBuffer
                        justFinishedObjectKey = true
                    } else {
                        justFinishedObjectKey = false
                    }
                    currentStringIsKey = false
                    lastSignificantChar = "\""
                } else {
                    if currentStringIsKey { currentKeyBuffer.append(ch) }
                }
            } else {
                out.append(ch)
                if ch == "\"" {
                    inString = true
                    currentStringStartOffset = out.count - 1
                    currentStringIsKey = (stack.last == "{" && expectingKey)
                    currentKeyBuffer = ""
                    if currentStringIsKey {
                        expectingKey = false
                    }
                    justFinishedObjectKey = false
                } else if ch == "{" {
                    stack.append("{")
                    expectingKey = true
                    justFinishedObjectKey = false
                    lastSignificantChar = "{"
                } else if ch == "[" {
                    stack.append("[")
                    expectingKey = false
                    justFinishedObjectKey = false
                    lastSignificantChar = "["
                } else if ch == "}" || ch == "]" {
                    if !stack.isEmpty {
                        stack.removeLast()
                    }
                    expectingKey = false
                    justFinishedObjectKey = false
                    lastSignificantChar = ch
                    if stack.isEmpty {
                        // Reached complete balanced root object; ignore trailing noise
                        return TruncationClosureResult(
                            repaired: out,
                            didRepairTruncation: false,
                            truncatedFieldName: nil
                        )
                    }
                } else if ch == ":" {
                    expectingKey = false
                    justFinishedObjectKey = false
                    lastSignificantChar = ":"
                } else if ch == "," {
                    expectingKey = (stack.last == "{")
                    justFinishedObjectKey = false
                    lastSignificantChar = ","
                } else if !ch.isWhitespace {
                    justFinishedObjectKey = false
                    lastSignificantChar = ch
                }
            }
        }

        // If already balanced and closed
        if !inString && stack.isEmpty {
            return TruncationClosureResult(repaired: out, didRepairTruncation: false, truncatedFieldName: nil)
        }

        var truncatedFieldName: String?

        if inString {
            // Drop trailing dangling backslash (e.g. truncated right on `\`)
            if escaped && out.hasSuffix("\\") {
                out.removeLast()
            }

            if currentStringIsKey {
                // Truncated mid-key (e.g. `{"summary":"ok","purp`): remove incomplete key and preceding comma
                let prefixCount = max(0, currentStringStartOffset)
                out = String(out.prefix(prefixCount))
                trimTrailingWhitespaceAndComma(&out)
            } else {
                // Truncated inside a string value or array element
                out.append("\"")
                if stack.count == 1 && stack.last == "{" {
                    truncatedFieldName = lastCompletedKey
                }
            }
        } else {
            trimTrailingWhitespace(&out)

            // Handle partial unquoted primitive token at EOF (e.g. `tru`, `fal`, `nul`, `-`)
            if let last = lastSignificantChar, last != "{", last != "[", last != "}", last != "]", last != ",", last != ":", last != "\"" {
                trimPartialTrailingToken(&out, insideArray: stack.last == "[")
            }

            trimTrailingWhitespace(&out)
            if justFinishedObjectKey {
                // e.g. `{"summary":"ok","purpose"` (key finished, missing `: value`)
                out.append(": null")
            } else if out.hasSuffix(":") {
                // e.g. `{"summary":"ok","purpose":`
                out.append(" null")
            } else if out.hasSuffix(",") {
                out.removeLast()
            }
        }

        // Close all remaining open containers in LIFO order
        for container in stack.reversed() {
            out.append(container == "{" ? "}" : "]")
        }

        return TruncationClosureResult(
            repaired: out,
            didRepairTruncation: true,
            truncatedFieldName: truncatedFieldName
        )
    }

    private static func trimTrailingWhitespace(_ str: inout String) {
        while let last = str.last, last.isWhitespace {
            str.removeLast()
        }
    }

    private static func trimTrailingWhitespaceAndComma(_ str: inout String) {
        trimTrailingWhitespace(&str)
        if str.hasSuffix(",") {
            str.removeLast()
            trimTrailingWhitespace(&str)
        }
    }

    private static func trimPartialTrailingToken(_ str: inout String, insideArray: Bool) {
        // Extract trailing unquoted token up to structural delimiter
        var tokenChars: [Character] = []
        var working = str
        while let last = working.last,
              !last.isWhitespace,
              last != ":", last != ",", last != "[", last != "{" {
            tokenChars.append(last)
            working.removeLast()
        }
        let token = String(tokenChars.reversed())
        // Keep complete valid JSON literals or numbers
        if token == "true" || token == "false" || token == "null" || Double(token) != nil {
            return
        }
        // Otherwise drop the partial token; if after `:`, we'll append `null` next
        str = working
        if insideArray {
            trimTrailingWhitespaceAndComma(&str)
        }
    }

    // MARK: - Stage 3A: Lenient JSON Key-Boundary Extractor
    private static func extractFieldsByJSONKeyBoundaries(from text: String) -> [String: Any]? {
        let pattern = #""(summary|purpose|belongsTo|belongs_to|recommendation|deletionImpact|deletion_impact|precautions|suggestedAlternative|suggested_alternative)"\s*:\s*"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return nil }

        var dict: [String: Any] = [:]
        for (index, match) in matches.enumerated() {
            let key = nsText.substring(with: match.range(at: 1))
            let valueStart = match.range.location + match.range.length
            let valueEnd = (index + 1 < matches.count)
                ? matches[index + 1].range.location
                : nsText.length
            guard valueStart < valueEnd else { continue }

            var rawSlice = nsText.substring(with: NSRange(location: valueStart, length: valueEnd - valueStart))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // Strip trailing delimiter belonging to outer JSON structure
            while rawSlice.hasSuffix(",") || rawSlice.hasSuffix("}") || rawSlice.hasSuffix("\n") || rawSlice.hasSuffix(" ") {
                if rawSlice.hasSuffix(",") {
                    rawSlice.removeLast()
                } else if rawSlice.hasSuffix("}") && !rawSlice.contains("{") {
                    rawSlice.removeLast()
                } else if rawSlice.last?.isWhitespace == true {
                    rawSlice.removeLast()
                } else {
                    break
                }
            }

            if key == "precautions" {
                let items = extractLenientStringArray(from: rawSlice)
                if !items.isEmpty {
                    dict[key] = items
                }
            } else {
                if let value = extractLenientStringValue(from: rawSlice) {
                    dict[key] = value
                }
            }
        }

        guard hasAnyMeaningfulField(dict) else { return nil }
        return dict
    }

    private static func extractLenientStringValue(from raw: String) -> String? {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty || working.lowercased() == "null" {
            return nil
        }
        if working.hasPrefix("\"") {
            working.removeFirst()
        }
        if working.hasSuffix("\"") && !working.hasSuffix("\\\"") {
            working.removeLast()
        }
        let unescaped = unescapeJSONString(working).trimmingCharacters(in: .whitespacesAndNewlines)
        if unescaped.isEmpty || unescaped.lowercased() == "null" {
            return nil
        }
        return unescaped
    }

    private static func extractLenientStringArray(from raw: String) -> [String] {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasPrefix("[") { working.removeFirst() }
        if working.hasSuffix("]") { working.removeLast() }

        // Prefer matching double-quoted elements first
        if let regex = try? NSRegularExpression(pattern: #""((?:\\.|[^"\\])*)""#, options: []) {
            let ns = working as NSString
            let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            let items = matches
                .map { unescapeJSONString(ns.substring(with: $0.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !items.isEmpty {
                return items
            }
        }

        // Fallback: split by comma/newline if truncated before closing quote
        if let single = extractLenientStringValue(from: working) {
            return [single]
        }
        return []
    }

    private static func unescapeJSONString(_ input: String) -> String {
        // Use JSONDecoder on a safely quoted string when possible, fallback to manual unescaping
        var out = ""
        out.reserveCapacity(input.count)
        let chars = Array(input)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                switch next {
                case "n": out.append("\n"); i += 2
                case "r": out.append("\r"); i += 2
                case "t": out.append("\t"); i += 2
                case "\"": out.append("\""); i += 2
                case "\\": out.append("\\"); i += 2
                case "/": out.append("/"); i += 2
                default:
                    out.append(next)
                    i += 2
                }
            } else {
                out.append(ch)
                i += 1
            }
        }
        return out
    }

    // MARK: - Stage 3B: Structured Chinese Labeled Prose Extractor
    private static func extractFieldsFromLabeledProse(from text: String) -> [String: Any]? {
        guard !looksLikeBrokenJSON(text) else { return nil }

        let labelMap: [(prefixes: [String], key: String)] = [
            (["核心结论", "一句话结论", "结论", "摘要"], "summary"),
            (["作用说明", "主要作用", "用途说明", "作用", "用途"], "purpose"),
            (["归属来源", "所属应用", "所属模块", "归属"], "belongsTo"),
            (["清理建议", "删除建议", "风险分级", "建议等级", "建议"], "recommendation"),
            (["删除后的影响", "删除影响", "清理影响", "风险影响"], "deletionImpact"),
            (["删除前注意事项", "注意事项", "注意"], "precautions"),
            (["更安全的替代方案", "替代方案", "安全替代", "清理方式"], "suggestedAlternative")
        ]

        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var sections: [String: [String]] = [:]
        var activeKey: String?

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Strip Markdown heading/bold/bullet decorations for label matching
            let normalized = trimmed
                .replacingOccurrences(of: "^[#>*\\-•\\s]+", with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)

            var matchedLabel = false
            for entry in labelMap {
                for prefix in entry.prefixes {
                    for sep in ["：", ":"] {
                        let token = prefix + sep
                        if normalized.hasPrefix(token) {
                            activeKey = entry.key
                            let rest = String(normalized.dropFirst(token.count))
                                .trimmingCharacters(in: .whitespaces)
                            if !rest.isEmpty {
                                sections[entry.key, default: []].append(rest)
                            }
                            matchedLabel = true
                            break
                        }
                    }
                    if matchedLabel { break }
                }
                if matchedLabel { break }
            }

            if !matchedLabel, let key = activeKey {
                sections[key, default: []].append(trimmed)
            }
        }

        // Require at least 2 distinct structured sections so ordinary prose is not misclassified
        guard sections.count >= 2 else { return nil }

        var dict: [String: Any] = [:]
        for (key, valueLines) in sections {
            if key == "precautions" {
                let items = valueLines
                    .map { $0.replacingOccurrences(of: "^[\\-•*\\d.\\s]+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if !items.isEmpty {
                    dict[key] = items
                }
            } else {
                let joined = valueLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
                    dict[key] = joined
                }
            }
        }

        guard hasAnyMeaningfulField(dict) else { return nil }
        return dict
    }

    // MARK: - Stage 4: Safe Fallback (Never Leak Raw JSON)
    private static func buildSafeFallback(
        from cleaned: String,
        modelName: String,
        wasTruncated: Bool
    ) -> AIFileAnalysis {
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            return AIFileAnalysis(
                summary: "AI 未返回有效分析内容，请重试。",
                purpose: "模型本次返回了空内容，可能是服务繁忙或超时导致。请点击「重新生成」再试一次。",
                belongsTo: "待重新分析",
                recommendation: .cautionReview,
                deletionImpact: "尚未获取到风险评估，暂不建议直接删除。",
                precautions: ["请点击右上角「重新分析」或稍后重试。"],
                suggestedAlternative: nil,
                source: .aiModel,
                modelName: modelName,
                parseQuality: .proseFallback,
                wasTruncated: wasTruncated
            )
        }

        // Absolute guardrail: never dump unparseable raw JSON syntax into the UI
        if looksLikeBrokenJSON(trimmed) {
            return AIFileAnalysis(
                summary: "AI 返回的结构化格式不完整，请点击重新生成。",
                purpose: "模型本次响应因格式异常或长度截断未能完整解析，已自动拦截原始数据。建议点击「重新生成」再次分析。",
                belongsTo: "待重新分析",
                recommendation: .cautionReview,
                deletionImpact: "暂未获取到完整的删除影响说明，建议重新生成后再决定是否清理。",
                precautions: ["建议点击「重新生成」获取完整的结构化分析结果。"],
                suggestedAlternative: nil,
                source: .aiModel,
                modelName: modelName,
                parseQuality: .proseFallback,
                wasTruncated: true
            )
        }

        // Genuine plain natural-language prose fallback
        let firstLine = trimmed
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .replacingOccurrences(of: "^[#>*\\-•\\s]+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "AI 已返回解读结果"

        let summary = firstLine.count > 50 ? String(firstLine.prefix(50)) + "…" : firstLine
        return AIFileAnalysis(
            summary: summary,
            purpose: trimmed,
            belongsTo: "见上方作用说明",
            recommendation: .cautionReview,
            deletionImpact: "模型未返回结构化风险分级，建议结合上方文字说明谨慎判断后再移至废纸篓。",
            precautions: ["建议先在 Finder 或快速预览中核对内容。"],
            suggestedAlternative: nil,
            source: .aiModel,
            modelName: modelName,
            parseQuality: .proseFallback,
            wasTruncated: wasTruncated
        )
    }

    // MARK: - Dictionary -> AIFileAnalysis Mapping
    private static func unwrapIfRecognized(_ object: [String: Any]) -> [String: Any]? {
        if hasAnyMeaningfulField(object) {
            return object
        }
        for wrapperKey in wrapperKeys {
            if let nested = object[wrapperKey] as? [String: Any], hasAnyMeaningfulField(nested) {
                return nested
            }
        }
        return nil
    }

    private static func hasAnyMeaningfulField(_ object: [String: Any]) -> Bool {
        object.keys.contains { recognizedJSONKeys.contains($0) }
    }

    private static func buildAnalysis(
        from object: [String: Any],
        modelName: String,
        parseQuality: AIAnalysisParseQuality,
        wasTruncated: Bool,
        lastTruncatedField: String?
    ) -> AIFileAnalysis {
        var summary = nonEmptyString(object["summary"])
            ?? nonEmptyString(object["purpose"]).map { firstSentence(of: $0, maxLength: 48) }
            ?? "已完成 AI 分析"
        var purpose = nonEmptyString(object["purpose"]) ?? summary
        var belongsTo = nonEmptyString(object["belongsTo"])
            ?? nonEmptyString(object["belongs_to"])
            ?? "未明确归属"
        let recRaw = nonEmptyString(object["recommendation"]) ?? "caution_review"
        let recommendation = AIAdviceRecommendation.fromLooseString(recRaw)
        var deletionImpact = nonEmptyString(object["deletionImpact"])
            ?? nonEmptyString(object["deletion_impact"])
            ?? "删除前建议确认该目录内没有需要保留的个人数据或配置。"

        var precautions: [String] = []
        if let list = object["precautions"] as? [Any] {
            precautions = list.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else if let single = nonEmptyString(object["precautions"]) {
            precautions = single
                .components(separatedBy: CharacterSet(charactersIn: "\n；;"))
                .map { $0.replacingOccurrences(of: "^[\\-•*\\d.\\s]+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        var alternative = nonEmptyString(object["suggestedAlternative"])
            ?? nonEmptyString(object["suggested_alternative"])

        // Append a tidy ellipsis if a specific string field was cut off mid-sentence
        if let cutField = lastTruncatedField {
            switch cutField {
            case "summary":
                summary = appendEllipsisIfIncomplete(summary)
            case "purpose":
                purpose = appendEllipsisIfIncomplete(purpose)
            case "belongsTo", "belongs_to":
                belongsTo = appendEllipsisIfIncomplete(belongsTo)
            case "deletionImpact", "deletion_impact":
                deletionImpact = appendEllipsisIfIncomplete(deletionImpact)
            case "suggestedAlternative", "suggested_alternative":
                if let alt = alternative {
                    alternative = appendEllipsisIfIncomplete(alt)
                }
            default:
                break
            }
        }

        return AIFileAnalysis(
            summary: summary,
            purpose: purpose,
            belongsTo: belongsTo,
            recommendation: recommendation,
            deletionImpact: deletionImpact,
            precautions: precautions,
            suggestedAlternative: alternative,
            source: .aiModel,
            modelName: modelName,
            parseQuality: parseQuality,
            wasTruncated: wasTruncated
        )
    }

    private static func appendEllipsisIfIncomplete(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        let terminalPunctuation: Set<Character> = ["。", "！", "？", ".", "!", "?", "）", ")", "」", "”", "…"]
        return terminalPunctuation.contains(last) ? trimmed : trimmed + "…"
    }

    private static func firstSentence(of text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let stopIdx = trimmed.firstIndex(where: { $0 == "。" || $0 == "\n" }) {
            let sentence = String(trimmed[...stopIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.count <= maxLength {
                return sentence
            }
        }
        return trimmed.count > maxLength ? String(trimmed.prefix(maxLength)) + "…" : trimmed
    }

    private static func looksLikeBrokenJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[{") {
            return true
        }
        let jsonKeyMarkers = [
            "\"summary\"",
            "\"purpose\"",
            "\"belongsTo\"",
            "\"belongs_to\"",
            "\"recommendation\"",
            "\"deletionImpact\"",
            "\"deletion_impact\""
        ]
        let markerHits = jsonKeyMarkers.filter { trimmed.contains($0) }.count
        return markerHits >= 2
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "null" || trimmed == "无" {
            return nil
        }
        return trimmed
    }
}
