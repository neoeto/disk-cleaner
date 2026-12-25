import Foundation

public enum MarkdownInline: Equatable, Sendable {
    case text(String)
    case bold(String)
    case italic(String)
    case boldItalic(String)
    case code(String)
    case strikethrough(String)
    case link(label: String, url: String)
}

public struct MarkdownOrderedItem: Equatable, Sendable {
    public let number: String
    public let inlines: [MarkdownInline]

    public init(number: String, inlines: [MarkdownInline]) {
        self.number = number
        self.inlines = inlines
    }
}

public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, inlines: [MarkdownInline])
    case paragraph([MarkdownInline])
    case codeBlock(language: String?, code: String)
    case bulletList([[MarkdownInline]])
    case orderedList([MarkdownOrderedItem])
    case blockquote([MarkdownInline])
    case table(headers: [[MarkdownInline]], rows: [[[MarkdownInline]]])
    case horizontalRule
}

/// Lightweight, zero-dependency, streaming-safe Markdown parser supporting headings,
/// GFM tables, fenced code blocks, lists, blockquotes, horizontal rules, and inline styles.
public enum MarkdownParser {
    public static func parseBlocks(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~), streaming-safe if closing fence not arrived yet
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                let langRaw = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let language = langRaw.isEmpty ? nil : langRaw
                idx += 1
                var codeLines: [String] = []
                while idx < lines.count {
                    let candidate = lines[idx]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        idx += 1
                        break
                    }
                    codeLines.append(candidate)
                    idx += 1
                }
                blocks.append(.codeBlock(language: language, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                blocks.append(.horizontalRule)
                idx += 1
                continue
            }

            // 3. ATX Heading (# to ####)
            if let (level, headingText) = parseHeading(trimmed) {
                blocks.append(.heading(level: level, inlines: parseInlines(headingText)))
                idx += 1
                continue
            }

            // 4. GFM Table (header row + separator row like |---|---|)
            if idx + 1 < lines.count,
               isTableRow(trimmed),
               isTableSeparator(lines[idx + 1].trimmingCharacters(in: .whitespaces)) {
                let headerCells = splitTableCells(trimmed).map { parseInlines($0) }
                idx += 2
                var dataRows: [[[MarkdownInline]]] = []
                while idx < lines.count {
                    let rowTrimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !isTableRow(rowTrimmed) {
                        break
                    }
                    let rawCells = splitTableCells(rowTrimmed)
                    var normalizedCells = rawCells.map { parseInlines($0) }
                    while normalizedCells.count < headerCells.count {
                        normalizedCells.append([])
                    }
                    if normalizedCells.count > headerCells.count && !headerCells.isEmpty {
                        normalizedCells = Array(normalizedCells.prefix(headerCells.count))
                    }
                    dataRows.append(normalizedCells)
                    idx += 1
                }
                blocks.append(.table(headers: headerCells, rows: dataRows))
                continue
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while idx < lines.count {
                    let qTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    var content = String(qTrim.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    idx += 1
                }
                blocks.append(.blockquote(parseInlines(quoteLines.joined(separator: "\n"))))
                continue
            }

            // 6. Unordered bullet list (- / * / + / •)
            if let firstBullet = parseBulletItem(trimmed) {
                var items: [[MarkdownInline]] = [parseInlines(firstBullet)]
                idx += 1
                while idx < lines.count {
                    let nextTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    if let itemText = parseBulletItem(nextTrim) {
                        items.append(parseInlines(itemText))
                        idx += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items))
                continue
            }

            // 7. Ordered list (1. / 2. / ...)
            if let firstOrdered = parseOrderedItem(trimmed) {
                var items: [MarkdownOrderedItem] = [
                    MarkdownOrderedItem(number: firstOrdered.number, inlines: parseInlines(firstOrdered.text))
                ]
                idx += 1
                while idx < lines.count {
                    let nextTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    if let nextOrdered = parseOrderedItem(nextTrim) {
                        items.append(MarkdownOrderedItem(number: nextOrdered.number, inlines: parseInlines(nextOrdered.text)))
                        idx += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(items))
                continue
            }

            // 8. Paragraph: collect until next blank line or structural block start
            var paraLines: [String] = [trimmed]
            idx += 1
            while idx < lines.count {
                let nextLine = lines[idx]
                let nextTrim = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty
                    || nextTrim.hasPrefix("```")
                    || nextTrim.hasPrefix("~~~")
                    || nextTrim.hasPrefix(">")
                    || isHorizontalRule(nextTrim)
                    || parseHeading(nextTrim) != nil
                    || parseBulletItem(nextTrim) != nil
                    || parseOrderedItem(nextTrim) != nil
                    || (idx + 1 < lines.count && isTableRow(nextTrim) && isTableSeparator(lines[idx + 1].trimmingCharacters(in: .whitespaces))) {
                    break
                }
                paraLines.append(nextTrim)
                idx += 1
            }
            blocks.append(.paragraph(parseInlines(paraLines.joined(separator: "\n"))))
        }

        return blocks
    }

    // MARK: - Inline Parser
    public static func parseInlines(_ input: String) -> [MarkdownInline] {
        var result: [MarkdownInline] = []
        var buffer = ""
        let chars = Array(input)
        var i = 0

        func flushBuffer() {
            if !buffer.isEmpty {
                result.append(.text(buffer))
                buffer = ""
            }
        }

        while i < chars.count {
            let ch = chars[i]

            // 1. Inline code: `...`
            if ch == "`" {
                if let closeIdx = findChar("`", in: chars, from: i + 1) {
                    let content = String(chars[(i + 1)..<closeIdx])
                    if !content.isEmpty {
                        flushBuffer()
                        result.append(.code(content))
                        i = closeIdx + 1
                        continue
                    }
                }
            }

            // 2. Bold + Italic: ***...***
            if ch == "*", i + 2 < chars.count, chars[i + 1] == "*", chars[i + 2] == "*" {
                if let closeIdx = findSequence(["*", "*", "*"], in: chars, from: i + 3) {
                    let content = String(chars[(i + 3)..<closeIdx])
                    if !content.isEmpty {
                        flushBuffer()
                        result.append(.boldItalic(content))
                        i = closeIdx + 3
                        continue
                    }
                }
            }

            // 3. Bold: **...** or __...__
            if (ch == "*" || ch == "_"), i + 1 < chars.count, chars[i + 1] == ch {
                if let closeIdx = findSequence([ch, ch], in: chars, from: i + 2) {
                    let content = String(chars[(i + 2)..<closeIdx])
                    if !content.isEmpty {
                        flushBuffer()
                        result.append(.bold(content))
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // 4. Strikethrough: ~~...~~
            if ch == "~", i + 1 < chars.count, chars[i + 1] == "~" {
                if let closeIdx = findSequence(["~", "~"], in: chars, from: i + 2) {
                    let content = String(chars[(i + 2)..<closeIdx])
                    if !content.isEmpty {
                        flushBuffer()
                        result.append(.strikethrough(content))
                        i = closeIdx + 2
                        continue
                    }
                }
            }

            // 5. Link: [label](url)
            if ch == "[" {
                if let closeBracket = findChar("]", in: chars, from: i + 1),
                   closeBracket + 1 < chars.count,
                   chars[closeBracket + 1] == "(",
                   let closeParen = findChar(")", in: chars, from: closeBracket + 2) {
                    let label = String(chars[(i + 1)..<closeBracket])
                    let url = String(chars[(closeBracket + 2)..<closeParen])
                    if !label.isEmpty && !url.isEmpty {
                        flushBuffer()
                        result.append(.link(label: label, url: url))
                        i = closeParen + 1
                        continue
                    }
                }
            }

            // 6. Italic: *...* (avoid matching standalone bullet/multiplication spaces)
            if ch == "*", i + 1 < chars.count, chars[i + 1] != " ", chars[i + 1] != "*" {
                if let closeIdx = findChar("*", in: chars, from: i + 1),
                   closeIdx > i + 1,
                   chars[closeIdx - 1] != " " {
                    let content = String(chars[(i + 1)..<closeIdx])
                    flushBuffer()
                    result.append(.italic(content))
                    i = closeIdx + 1
                    continue
                }
            }

            buffer.append(ch)
            i += 1
        }

        flushBuffer()
        return result
    }

    // MARK: - Block Helpers
    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" {
                hashes += 1
            } else {
                break
            }
        }
        guard hashes >= 1 && hashes <= 6 else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy({ $0 == "-" })
            || stripped.allSatisfy({ $0 == "*" })
            || stripped.allSatisfy({ $0 == "_" })
    }

    private static func isTableRow(_ trimmed: String) -> Bool {
        trimmed.contains("|") && trimmed.filter({ $0 == "|" }).count >= 2
    }

    private static func isTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let cells = splitTableCells(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let s = cell.trimmingCharacters(in: .whitespaces)
            guard s.count >= 1 else { return false }
            let core = s.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|") { working.removeLast() }
        return working.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }

    private static func parseBulletItem(_ trimmed: String) -> String? {
        for prefix in ["- ", "* ", "+ ", "• "] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func parseOrderedItem(_ trimmed: String) -> (number: String, text: String)? {
        var digits = ""
        for ch in trimmed {
            if ch.isNumber {
                digits.append(ch)
            } else {
                break
            }
        }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        let text = String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        return (digits + ".", text)
    }

    private static func findChar(_ target: Character, in chars: [Character], from start: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == target { return i }
            i += 1
        }
        return nil
    }

    private static func findSequence(_ seq: [Character], in chars: [Character], from start: Int) -> Int? {
        let len = seq.count
        guard len > 0 else { return nil }
        var i = start
        while i + len <= chars.count {
            var matched = true
            for offset in 0..<len {
                if chars[i + offset] != seq[offset] {
                    matched = false
                    break
                }
            }
            if matched { return i }
            i += 1
        }
        return nil
    }
}
