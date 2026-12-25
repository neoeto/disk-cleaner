import AppKit
import CleanerKit
import SwiftUI

/// Native macOS 11+ Markdown renderer for AI responses (headings, GFM tables, fenced code blocks,
/// bullet & ordered lists, blockquotes, horizontal rules, and inline bold/italic/code/links).
struct MarkdownMessageView: View {
    let markdown: String
    var baseFontSize: CGFloat = 11.5
    var textColor: Color = NativeTheme.primaryText

    var body: some View {
        let blocks = MarkdownParser.parseBlocks(markdown)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let inlines):
            MarkdownInlineText(
                inlines: inlines,
                fontSize: headingFontSize(for: level),
                baseWeight: .semibold,
                textColor: textColor
            )
            .padding(.top, level <= 2 ? 3 : 1)

        case .paragraph(let inlines):
            MarkdownInlineText(
                inlines: inlines,
                fontSize: baseFontSize,
                baseWeight: .regular,
                textColor: textColor
            )
            .lineSpacing(2.5)

        case .codeBlock(let language, let code):
            MarkdownCodeBlockView(language: language, code: code)

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, itemInlines in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.system(size: baseFontSize, weight: .bold))
                            .foregroundColor(NativeTheme.accent)
                        MarkdownInlineText(
                            inlines: itemInlines,
                            fontSize: baseFontSize,
                            baseWeight: .regular,
                            textColor: textColor
                        )
                        .lineSpacing(2)
                    }
                }
            }
            .padding(.leading, 2)

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text(item.number)
                            .font(NativeTheme.monospacedDigit(size: baseFontSize - 0.5, weight: .semibold))
                            .foregroundColor(NativeTheme.accent)
                            .frame(minWidth: 18, alignment: .trailing)
                        MarkdownInlineText(
                            inlines: item.inlines,
                            fontSize: baseFontSize,
                            baseWeight: .regular,
                            textColor: textColor
                        )
                        .lineSpacing(2)
                    }
                }
            }

        case .blockquote(let inlines):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(NativeTheme.accent.opacity(0.65))
                    .frame(width: 2.5)
                MarkdownInlineText(
                    inlines: inlines,
                    fontSize: baseFontSize,
                    baseWeight: .regular,
                    textColor: NativeTheme.secondaryText
                )
                .lineSpacing(2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 2)
            .padding(.leading, 2)

        case .table(let headers, let rows):
            MarkdownTableView(
                headers: headers,
                rows: rows,
                fontSize: max(10.5, baseFontSize - 0.5)
            )

        case .horizontalRule:
            GlassDivider()
                .padding(.vertical, 2)
        }
    }

    private func headingFontSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return baseFontSize + 3.0
        case 2: return baseFontSize + 2.0
        case 3: return baseFontSize + 1.0
        default: return baseFontSize + 0.5
        }
    }
}

/// Renders inline Markdown spans (`**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, `[link](url)`).
struct MarkdownInlineText: View {
    let inlines: [MarkdownInline]
    var fontSize: CGFloat = 11.5
    var baseWeight: Font.Weight = .regular
    var textColor: Color = NativeTheme.primaryText

    init(
        inlines: [MarkdownInline],
        fontSize: CGFloat = 11.5,
        baseWeight: Font.Weight = .regular,
        textColor: Color = NativeTheme.primaryText
    ) {
        self.inlines = inlines
        self.fontSize = fontSize
        self.baseWeight = baseWeight
        self.textColor = textColor
    }

    init(
        rawText: String,
        fontSize: CGFloat = 11.5,
        baseWeight: Font.Weight = .regular,
        textColor: Color = NativeTheme.primaryText
    ) {
        self.inlines = MarkdownParser.parseInlines(rawText)
        self.fontSize = fontSize
        self.baseWeight = baseWeight
        self.textColor = textColor
    }

    var body: some View {
        buildCombinedText()
            .fixedSize(horizontal: false, vertical: true)
    }

    private func buildCombinedText() -> Text {
        guard !inlines.isEmpty else { return Text("") }
        return inlines.reduce(Text("")) { partial, span in
            partial + styledText(for: span)
        }
    }

    private func styledText(for span: MarkdownInline) -> Text {
        switch span {
        case .text(let value):
            return Text(value)
                .font(.system(size: fontSize, weight: baseWeight))
                .foregroundColor(textColor)

        case .bold(let value):
            return Text(value)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundColor(textColor)

        case .italic(let value):
            return Text(value)
                .font(.system(size: fontSize, weight: baseWeight))
                .italic()
                .foregroundColor(textColor)

        case .boldItalic(let value):
            return Text(value)
                .font(.system(size: fontSize, weight: .semibold))
                .italic()
                .foregroundColor(textColor)

        case .code(let value):
            return Text(" \(value) ")
                .font(.system(size: max(10, fontSize - 0.5), weight: .medium, design: .monospaced))
                .foregroundColor(NativeTheme.accent)

        case .strikethrough(let value):
            return Text(value)
                .font(.system(size: fontSize, weight: baseWeight))
                .strikethrough()
                .foregroundColor(NativeTheme.tertiaryText)

        case .link(let label, _):
            return Text(label)
                .font(.system(size: fontSize, weight: .medium))
                .underline()
                .foregroundColor(NativeTheme.accent)
        }
    }
}

private struct MarkdownCodeBlockView: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text((language?.isEmpty == false ? language! : "code").lowercased())
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(NativeTheme.tertiaryText)
                Spacer()
                Button(action: copyCode) {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5))
                        Text(copied ? "已复制" : "复制")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundColor(copied ? NativeTheme.safeGreen : NativeTheme.secondaryText)
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(NativeTheme.glassSubSurface)

            GlassDivider()

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(NativeTheme.primaryText)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(8)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(NativeTheme.glassSubSurface.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(NativeTheme.glassBorder, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func copyCode() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(code, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            copied = false
        }
    }
}

private struct MarkdownTableView: View {
    let headers: [[MarkdownInline]]
    let rows: [[[MarkdownInline]]]
    let fontSize: CGFloat

    var body: some View {
        let colCount = max(1, headers.count)
        let columnWidth: CGFloat = colCount <= 2 ? 150 : 124

        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                // Header Row
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { colIdx in
                        MarkdownInlineText(
                            inlines: headers[colIdx],
                            fontSize: fontSize,
                            baseWeight: .semibold,
                            textColor: NativeTheme.primaryText
                        )
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .frame(width: columnWidth, alignment: .leading)

                        if colIdx < colCount - 1 {
                            GlassDivider(vertical: true)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(NativeTheme.accentSoft.opacity(0.55))

                GlassDivider()

                // Body Rows
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, rowCells in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { colIdx in
                            let cellInlines = colIdx < rowCells.count ? rowCells[colIdx] : []
                            MarkdownInlineText(
                                inlines: cellInlines,
                                fontSize: fontSize,
                                baseWeight: .regular,
                                textColor: NativeTheme.primaryText
                            )
                            .lineSpacing(1.5)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .frame(width: columnWidth, alignment: .leading)

                            if colIdx < colCount - 1 {
                                GlassDivider(vertical: true)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .background(rowIdx % 2 == 1 ? NativeTheme.glassSubSurface.opacity(0.45) : Color.clear)

                    if rowIdx < rows.count - 1 {
                        GlassDivider()
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(NativeTheme.glassSubSurface.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(NativeTheme.glassBorder, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
