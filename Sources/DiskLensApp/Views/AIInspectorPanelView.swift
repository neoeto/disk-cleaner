import AppKit
import CleanerKit
import DiskCore
import SwiftUI

/// Isolated host so opening/closing, resizing, or streaming tokens inside the AI Inspector never invalidates `MainWindowView`.
struct AIInspectorHostView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var aiViewModel: AIAdvisorViewModel
    let maxAllowedWidth: CGFloat
    let isOverlay: Bool

    private var effectiveWidth: CGFloat {
        min(maxAllowedWidth, max(AIAdvisorViewModel.minPanelWidth, aiViewModel.preferredPanelWidth))
    }

    var body: some View {
        if aiViewModel.isPanelVisible {
            ZStack(alignment: .leading) {
                AIInspectorPanelView(
                    viewModel: viewModel,
                    aiViewModel: aiViewModel,
                    isOverlay: isOverlay
                )
                .frame(width: effectiveWidth)
                .frame(maxHeight: .infinity)

                AIInspectorResizeHandle(
                    currentWidth: effectiveWidth,
                    minWidth: AIAdvisorViewModel.minPanelWidth,
                    maxWidth: maxAllowedWidth,
                    onResize: { newWidth in
                        aiViewModel.updatePanelWidth(newWidth, maxAllowed: maxAllowedWidth)
                    },
                    onResetWidth: {
                        aiViewModel.resetPanelWidth()
                    }
                )
            }
            .frame(width: effectiveWidth)
            .frame(maxHeight: .infinity)
            .shadow(
                color: isOverlay ? Color.black.opacity(0.22) : Color.clear,
                radius: isOverlay ? 14 : 0,
                x: isOverlay ? -4 : 0,
                y: 0
            )
            .transition(.move(edge: .trailing))
        }
    }
}

private struct AIInspectorResizeHandle: View {
    let currentWidth: CGFloat
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let onResize: (CGFloat) -> Void
    let onResetWidth: () -> Void

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var dragStartWidth: CGFloat?

    var body: some View {
        ZStack(alignment: .leading) {
            // Invisible 8pt drag hit target
            Color.clear
                .frame(width: 8)
                .contentShape(Rectangle())

            // Visible 1pt/2pt divider line along left edge
            Rectangle()
                .fill(isDragging || isHovering ? NativeTheme.accent.opacity(0.85) : NativeTheme.glassHairline)
                .frame(width: isDragging || isHovering ? 2 : 1)

            // Subtle grabber pill on hover or drag
            if isHovering || isDragging {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(NativeTheme.accent)
                    .frame(width: 3.5, height: 32)
                    .offset(x: 1.5)
            }
        }
        .frame(width: 8)
        .frame(maxHeight: .infinity)
        .background(HorizontalResizeCursorView())
        .onHover { hovering in
            isHovering = hovering
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = currentWidth
                        isDragging = true
                    }
                    let base = dragStartWidth ?? currentWidth
                    // Dragging left (negative x) widens the right-side panel
                    let proposed = base - value.translation.width
                    let clamped = min(maxWidth, max(minWidth, proposed))
                    onResize(clamped)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    isDragging = false
                }
        )
        .onTapGesture(count: 2) {
            onResetWidth()
        }
        .help("左右拖动调整 AI 面板宽度（双击恢复默认宽度）")
    }
}

private struct HorizontalResizeCursorView: NSViewRepresentable {
    func makeNSView(context: Context) -> CursorNSView {
        CursorNSView()
    }

    func updateNSView(_ nsView: CursorNSView, context: Context) {}

    final class CursorNSView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }
    }
}

struct AIInspectorPanelView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var aiViewModel: AIAdvisorViewModel
    var isOverlay: Bool = false
    @State private var showSanitizedPayload = false
    @State private var copiedFeedback = false

    var body: some View {
        VStack(spacing: 0) {
            panelHeader
            GlassDivider()

            if let target = aiViewModel.currentTarget {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 10) {
                            targetSummaryCard(target)
                            analysisSection(target)
                            privacyContextDisclosure(target.context)
                            conversationSection(target)
                            Color.clear
                                .frame(height: 1)
                                .id("ai_chat_bottom")
                        }
                        .padding(11)
                    }
                    .onChange(of: aiViewModel.messages.count) { _ in
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("ai_chat_bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: aiViewModel.messages.last?.content.count ?? 0) { _ in
                        if aiViewModel.isStreamingReply {
                            proxy.scrollTo("ai_chat_bottom", anchor: .bottom)
                        }
                    }
                }

                GlassDivider()
                followUpComposer
            } else {
                emptyInspectorState
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassSurfaceBackground(role: isOverlay ? .overlayDrawer : .sidebar))
        .clipped()
    }

    // MARK: - Top Header
    private var panelHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(NativeTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text("AI 文件顾问")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Text(aiViewModel.isAIConfigured
                     ? "\(aiViewModel.providerPreset.displayName) · \(aiViewModel.model)"
                     : "本地知识库模式（未配置 AI）")
                    .font(.system(size: 10))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                if aiViewModel.currentTarget != nil {
                    Button(action: { aiViewModel.reanalyzeCurrentTarget() }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(NativeTheme.secondaryText)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(aiViewModel.isAnalyzing)
                    .help("重新分析此路径")
                }

                Button(action: { aiViewModel.onOpenAISettings?() }) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(PlainButtonStyle())
                .help("配置 AI 模型与 API Key")

                Button(action: { aiViewModel.closePanel() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(PlainButtonStyle())
                .help("关闭 AI 顾问面板")
            }
            .fixedSize()
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    // MARK: - Target Summary Card
    private func targetSummaryCard(_ target: AIInspectionTarget) -> some View {
        let isCollected = viewModel.isInspectionTargetCollected(target)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: target.url.path))
                    .resizable()
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(target.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(target.context.sanitizedPath)
                        .font(.system(size: 10.5))
                        .foregroundColor(NativeTheme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()
            }

            HStack(spacing: 6) {
                Text(ByteFormatting.format(target.sizeBytes))
                    .font(NativeTheme.monospacedDigit(size: 11.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )

                Text(target.context.itemTypeDescription)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(NativeTheme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )

                if let count = target.context.childCount, target.context.isDirectory {
                    Text("\(count) 项")
                        .font(NativeTheme.monospacedDigit(size: 10.5))
                        .foregroundColor(NativeTheme.tertiaryText)
                }

                Spacer()

                Button(action: { QuickLookController.shared.preview(url: target.url) }) {
                    Image(systemName: "eye")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("快速预览 (Quick Look)")

                Button(action: { NSWorkspace.shared.activateFileViewerSelecting([target.url]) }) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("在 Finder 中显示")
            }

            if target.canBeCollected {
                Button(action: { viewModel.toggleCollectInspectionTarget(target) }) {
                    HStack(spacing: 6) {
                        Image(systemName: isCollected ? "checkmark.circle.fill" : "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(isCollected ? "已加入待清理篮子（点击移出）" : "加入待清理篮子（先移至废纸篓）")
                            .font(.system(size: 11.5, weight: .semibold))
                        Spacer()
                    }
                    .foregroundColor(isCollected ? NativeTheme.accent : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isCollected ? NativeTheme.accentSoft : NativeTheme.accent)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isCollected ? NativeTheme.accent.opacity(0.6) : Color.white.opacity(0.2), lineWidth: 1)
                    )
                }
                .buttonStyle(PlainButtonStyle())
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.dangerRed)
                    Text("受系统安全护栏保护，禁止加入待清理篮子")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(NativeTheme.dangerRed)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(NativeTheme.dangerRedBg)
                )
            }
        }
        .styleACard(padding: 10)
    }

    // MARK: - Structured Analysis Section
    @ViewBuilder
    private func analysisSection(_ target: AIInspectionTarget) -> some View {
        if aiViewModel.isAnalyzing {
            HStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(0.65)
                Text("AI 正在深度分析目录作用与清理风险...")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(NativeTheme.accent)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.accentSoft)
            )
        }

        if let error = aiViewModel.analysisError {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.warnAmber)
                    Text("AI 深度分析未能完成")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Spacer()
                }
                Text(error)
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.secondaryText)
                HStack(spacing: 8) {
                    Button("重试") {
                        aiViewModel.reanalyzeCurrentTarget()
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button("检查 AI 配置") {
                        aiViewModel.onOpenAISettings?()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.warnAmberBg)
            )
        }

        if let analysis = aiViewModel.activeAnalysis {
            structuredAnalysisCard(analysis)
        } else if !aiViewModel.isAnalyzing {
            unmatchedLocalNoticeCard
        }

        if !aiViewModel.isAIConfigured {
            configureAIBannerCard
        }
    }

    private func structuredAnalysisCard(_ analysis: AIFileAnalysis) -> some View {
        let badgeColor = recommendationColor(analysis.recommendation)
        let badgeBg = recommendationBg(analysis.recommendation)

        return VStack(alignment: .leading, spacing: 10) {
            // 1. Header badges + Copy button
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: recommendationIcon(analysis.recommendation))
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(analysis.recommendation.displayName)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(badgeColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(badgeBg)
                )

                Text(analysis.source.displayName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(NativeTheme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )

                Spacer()

                Button(action: {
                    aiViewModel.copyToPasteboard(formattedCopySummary(for: analysis))
                    copiedFeedback = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copiedFeedback = false
                    }
                }) {
                    Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundColor(copiedFeedback ? NativeTheme.safeGreen : NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("复制完整结构化解读")
            }

            // 2. Headline Summary + Action Hint
            VStack(alignment: .leading, spacing: 4) {
                Text(analysis.summary)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(analysis.recommendation.shortActionHint)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(badgeColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 3. Ownership metadata row
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "app.badge")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(NativeTheme.secondaryText)
                    .padding(.top, 1.5)
                Text("归属来源")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .fixedSize()
                Text(analysis.belongsTo)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(NativeTheme.glassSubSurface.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(NativeTheme.glassBorder, lineWidth: 0.7)
            )

            // 4. Optional truncation / fallback notice banner
            if analysis.wasTruncated || analysis.parseQuality != .structured {
                parseQualityNoticeBanner(analysis)
            }

            GlassDivider()

            // 5. Purpose block
            VStack(alignment: .leading, spacing: 4) {
                Label("作用说明", systemImage: "info.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(NativeTheme.secondaryText)
                MarkdownMessageView(
                    markdown: analysis.purpose,
                    baseFontSize: 11.5,
                    textColor: NativeTheme.primaryText
                )
            }

            // 6. Deletion Impact callout with risk-colored accent bar
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(badgeColor)
                    .frame(width: 2.5)

                VStack(alignment: .leading, spacing: 4) {
                    Label("删除后的影响", systemImage: "exclamationmark.bubble")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(badgeColor)
                    MarkdownMessageView(
                        markdown: analysis.deletionImpact,
                        baseFontSize: 11.5,
                        textColor: NativeTheme.primaryText
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(badgeBg.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(badgeColor.opacity(0.22), lineWidth: 0.8)
            )

            // 7. Precautions checklist
            if !analysis.precautions.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("删除前注意事项", systemImage: "shield.lefthalf.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NativeTheme.secondaryText)

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(analysis.precautions.enumerated()), id: \.offset) { idx, note in
                            HStack(alignment: .top, spacing: 6) {
                                Text("\(idx + 1).")
                                    .font(NativeTheme.monospacedDigit(size: 10.5, weight: .semibold))
                                    .foregroundColor(badgeColor)
                                    .frame(minWidth: 14, alignment: .trailing)
                                MarkdownInlineText(rawText: note, fontSize: 11.5)
                                    .lineSpacing(1.5)
                            }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(NativeTheme.glassSubSurface.opacity(0.6))
                    )
                }
            }

            // 8. Safer alternative callout
            if let alt = analysis.suggestedAlternative, !alt.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("更安全的替代方案", systemImage: "lightbulb")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NativeTheme.accent)
                    MarkdownMessageView(
                        markdown: alt,
                        baseFontSize: 11.5,
                        textColor: NativeTheme.primaryText
                    )
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(NativeTheme.accentSoft.opacity(0.7))
                )
            }
        }
        .styleACard(padding: 11)
    }

    private func parseQualityNoticeBanner(_ analysis: AIFileAnalysis) -> some View {
        let message: String
        if analysis.parseQuality == .repairedPartial || analysis.wasTruncated {
            message = "部分内容受模型长度限制被截断，已自动还原可用字段"
        } else {
            message = "模型未按标准结构返回，已按安全文本模式展示"
        }

        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10.5))
                .foregroundColor(NativeTheme.warnAmber)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundColor(NativeTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("重新生成") {
                aiViewModel.reanalyzeCurrentTarget()
            }
            .buttonStyle(PlainButtonStyle())
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(NativeTheme.accent)
            .disabled(aiViewModel.isAnalyzing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(NativeTheme.warnAmberBg.opacity(0.85))
        )
    }

    private func formattedCopySummary(for analysis: AIFileAnalysis) -> String {
        var lines: [String] = [
            "【\(analysis.recommendation.displayName)】\(analysis.summary)",
            "归属来源：\(analysis.belongsTo)",
            "作用说明：\(analysis.purpose)",
            "删除影响：\(analysis.deletionImpact)"
        ]
        if !analysis.precautions.isEmpty {
            let items = analysis.precautions.enumerated().map { "\($0.offset + 1). \($0.element)" }
            lines.append("注意事项：\n" + items.joined(separator: "\n"))
        }
        if let alt = analysis.suggestedAlternative, !alt.isEmpty {
            lines.append("替代方案：\(alt)")
        }
        return lines.joined(separator: "\n")
    }

    private var unmatchedLocalNoticeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.folder")
                    .foregroundColor(NativeTheme.secondaryText)
                Text("本地知识库未收录此特定路径")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
            }
            Text("该路径属于自定义目录或特定应用子路径，配置 AI 模型后可结合子项结构为你深度解读其用途并给出清理建议。")
                .font(.system(size: 11.5))
                .foregroundColor(NativeTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .styleACard(padding: 11)
    }

    private var configureAIBannerCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundColor(NativeTheme.accent)
                Text("开启 AI 深度解读与多轮追问")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
            }
            Text("支持 OpenAI、DeepSeek、通义千问、硅基流动或完全离线的本地 Ollama。API Key 仅保存在本机 macOS 钥匙串。")
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button("前往偏好设置配置 AI") {
                aiViewModel.onOpenAISettings?()
            }
            .buttonStyle(PrimaryAccentButtonStyle())
        }
        .styleACard(padding: 11)
    }

    // MARK: - Privacy Transparency Disclosure
    private func privacyContextDisclosure(_ context: FileContextSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { showSanitizedPayload.toggle() }) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(NativeTheme.safeGreen)
                    Text("隐私保护：仅发送脱敏路径与元数据（查看详情）")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                    Spacer()
                    Image(systemName: showSanitizedPayload ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
            }
            .buttonStyle(PlainButtonStyle())

            if showSanitizedPayload {
                Text(context.formattedPromptPayload())
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(NativeTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )
            }
        }
        .styleACard(padding: 9, cornerRadius: 9)
    }

    // MARK: - Follow-up Conversation
    private func conversationSection(_ target: AIInspectionTarget) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("继续追问")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                if !aiViewModel.messages.isEmpty {
                    Button("清空对话") {
                        aiViewModel.clearConversation()
                    }
                    .buttonStyle(PlainButtonStyle())
                    .font(.system(size: 10.5))
                    .foregroundColor(NativeTheme.tertiaryText)
                }
            }

            if aiViewModel.messages.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(aiViewModel.quickPrompts, id: \.self) { prompt in
                        Button(action: { aiViewModel.sendFollowUp(prompt) }) {
                            HStack(spacing: 6) {
                                Image(systemName: "text.bubble")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(NativeTheme.accent)
                                Text(prompt)
                                    .font(.system(size: 11))
                                    .foregroundColor(NativeTheme.primaryText)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(NativeTheme.tertiaryText)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(NativeTheme.glassSubSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(NativeTheme.glassBorder, lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(PlainButtonStyle())
                        .disabled(!aiViewModel.isAIConfigured || aiViewModel.isStreamingReply)
                        .opacity(aiViewModel.isAIConfigured ? 1.0 : 0.55)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(aiViewModel.messages) { msg in
                        chatBubble(msg)
                    }
                }
            }

            if let chatErr = aiViewModel.chatError {
                Text(chatErr)
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.dangerRed)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(NativeTheme.dangerRedBg)
                    )
            }
        }
    }

    private func chatBubble(_ msg: AIChatMessage) -> some View {
        let isUser = (msg.role == .user)
        return HStack {
            if isUser { Spacer(minLength: 28) }
            VStack(alignment: .leading, spacing: 4) {
                if msg.content.isEmpty && msg.isStreaming {
                    HStack(spacing: 6) {
                        ProgressView()
                            .scaleEffect(0.55)
                        Text("思考中...")
                            .font(.system(size: 11))
                            .foregroundColor(NativeTheme.secondaryText)
                    }
                } else if isUser {
                    Text(msg.content)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    MarkdownMessageView(
                        markdown: msg.content,
                        baseFontSize: 11.5,
                        textColor: NativeTheme.primaryText
                    )
                }

                if !isUser && !msg.isStreaming && !msg.content.isEmpty {
                    HStack {
                        Spacer()
                        Button(action: { aiViewModel.copyToPasteboard(msg.content) }) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10))
                                .foregroundColor(NativeTheme.tertiaryText)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("复制此回答")
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isUser ? NativeTheme.accent : NativeTheme.glassSubSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isUser ? Color.clear : NativeTheme.glassBorder, lineWidth: 0.8)
            )
            if !isUser { Spacer(minLength: 16) }
        }
    }

    // MARK: - Follow-up Input Composer
    private var followUpComposer: some View {
        HStack(spacing: 7) {
            TextField(
                aiViewModel.isAIConfigured ? "输入关于此文件/目录的追问..." : "配置 AI 后可在此追问...",
                text: $aiViewModel.draftQuestion,
                onCommit: {
                    aiViewModel.sendFollowUp()
                }
            )
            .textFieldStyle(PlainTextFieldStyle())
            .font(.system(size: 12))
            .disabled(!aiViewModel.isAIConfigured || aiViewModel.isStreamingReply)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(NativeTheme.glassSubSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(NativeTheme.glassBorder, lineWidth: 1)
            )

            if aiViewModel.isStreamingReply {
                Button(action: { aiViewModel.stopStreaming() }) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(NativeTheme.dangerRed)
                }
                .buttonStyle(PlainButtonStyle())
                .help("停止生成")
            } else {
                let canSend = aiViewModel.isAIConfigured
                    && !aiViewModel.draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: { aiViewModel.sendFollowUp() }) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(canSend ? NativeTheme.accent : NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(!canSend)
                .help("发送追问")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    // MARK: - Empty State
    private var emptyInspectorState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 32, weight: .light))
                .foregroundColor(NativeTheme.accent)
            Text("选择一个文件或文件夹开始解读")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
            Text("在空间分析、智能清理、大文件、重复文件或应用残留中点击任意项旁的 ✨ 图标（或右键菜单），即可查看目录作用、删除风险与多轮问答。")
                .font(.system(size: 11.5))
                .foregroundColor(NativeTheme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)

            if !aiViewModel.isAIConfigured {
                Button("配置 AI 模型") {
                    aiViewModel.onOpenAISettings?()
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                .padding(.top, 4)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Recommendation Visual Mapping
    private func recommendationColor(_ rec: AIAdviceRecommendation) -> Color {
        switch rec {
        case .safeToDelete: return NativeTheme.safeGreen
        case .cautionReview: return NativeTheme.warnAmber
        case .keepRecommended: return NativeTheme.accent
        case .protectedDoNotDelete: return NativeTheme.dangerRed
        }
    }

    private func recommendationBg(_ rec: AIAdviceRecommendation) -> Color {
        switch rec {
        case .safeToDelete: return NativeTheme.safeGreenBg
        case .cautionReview: return NativeTheme.warnAmberBg
        case .keepRecommended: return NativeTheme.accentSoft
        case .protectedDoNotDelete: return NativeTheme.dangerRedBg
        }
    }

    private func recommendationIcon(_ rec: AIAdviceRecommendation) -> String {
        switch rec {
        case .safeToDelete: return "checkmark.shield.fill"
        case .cautionReview: return "exclamationmark.triangle.fill"
        case .keepRecommended: return "bookmark.fill"
        case .protectedDoNotDelete: return "lock.shield.fill"
        }
    }
}
