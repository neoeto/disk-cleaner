import CleanerKit
import DiskCore
import SwiftUI

private func formatCount(_ value: Int) -> String {
    NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
}

struct CollectorBarView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isHoveringSummary = false

    private var canExpandBasket: Bool {
        !viewModel.collectorItems.isEmpty && !viewModel.isCleaning
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.isCollectorDrawerExpanded && canExpandBasket {
                CollectorDrawerView(viewModel: viewModel)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            GlassDivider()
            HStack(spacing: 12) {
                summarySection

                Spacer()

                if canExpandBasket {
                    Button(action: toggleDrawer) {
                        HStack(spacing: 4) {
                            Image(systemName: viewModel.isCollectorDrawerExpanded ? "chevron.down" : "chevron.up")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(viewModel.isCollectorDrawerExpanded ? "收起清单" : "查看清单")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(viewModel.isCollectorDrawerExpanded ? NativeTheme.accent : Color.clear, lineWidth: 1.3)
                    )
                    .help(viewModel.isCollectorDrawerExpanded ? "收起待清理篮子清单" : "展开查看待清理篮子中的所有项目")

                    Button("清空") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.clearCollector()
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                Button(viewModel.isCleaning ? "查看进度" : "移至废纸篓...") {
                    viewModel.showCleanConfirmation = true
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                .disabled(!viewModel.isCleaning && viewModel.collectorItems.isEmpty)
                .opacity((!viewModel.isCleaning && viewModel.collectorItems.isEmpty) ? 0.5 : 1.0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(GlassSurfaceBackground(role: .footerBar))
        }
    }

    @ViewBuilder
    private var summarySection: some View {
        let content = HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.accentSoft)
                    .frame(width: 32, height: 32)
                if viewModel.isCleaning {
                    ProgressView()
                        .scaleEffect(0.6)
                } else {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(NativeTheme.accent)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                if viewModel.isCleaning {
                    CollectorBarDeletionStatusView(progressStore: viewModel.deletionProgressStore)
                } else if viewModel.collectorItems.isEmpty {
                    Text("待清理篮子为空")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("在空间分析、智能清理、开发者清理、重复文件或应用管理中勾选项目，默认先移至废纸篓")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                } else {
                    HStack(spacing: 6) {
                        Text("已选 \(viewModel.collectorItems.count) 项")
                            .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("·")
                            .foregroundColor(NativeTheme.tertiaryText)
                        Text("预计释放 \(ByteFormatting.format(viewModel.collectorTotalBytes))")
                            .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                            .foregroundColor(NativeTheme.accent)
                        Image(systemName: viewModel.isCollectorDrawerExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(NativeTheme.secondaryText)
                            .padding(.leading, 2)
                    }
                    Text("默认移至废纸篓，清理后仍可在 Finder 还原")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
            }
        }

        if canExpandBasket {
            Button(action: toggleDrawer) {
                content
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isHoveringSummary ? NativeTheme.glassSubSurface : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .padding(.horizontal, -6)
            .padding(.vertical, -3)
            .onHover { hovering in
                isHoveringSummary = hovering
            }
            .help(viewModel.isCollectorDrawerExpanded ? "点击收起待清理篮子清单" : "点击查看待清理篮子清单")
        } else {
            content
        }
    }

    private func toggleDrawer() {
        withAnimation(.easeInOut(duration: 0.2)) {
            viewModel.toggleCollectorDrawer()
        }
    }
}

private struct CollectorBarDeletionStatusView: View {
    @ObservedObject var progressStore: DeletionProgressStore

    var body: some View {
        if let p = progressStore.progress {
            HStack(spacing: 6) {
                Text(barProgressTitle(for: p))
                    .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                    .foregroundColor(NativeTheme.accent)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text("·")
                    .foregroundColor(NativeTheme.tertiaryText)
                Text(p.currentItemName.isEmpty ? "准备中..." : p.currentItemName)
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(spacing: 8) {
                if p.phase == .deleting {
                    ProgressView(value: p.fraction)
                        .progressViewStyle(LinearProgressViewStyle())
                        .frame(width: 88)
                }
                Text(barBytesSummary(for: p))
                    .font(NativeTheme.monospacedDigit(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .lineLimit(1)
            }
        } else {
            Text("正在准备清理...")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(NativeTheme.primaryText)
                .lineLimit(1)
            Text("请稍候")
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.tertiaryText)
                .lineLimit(1)
        }
    }

    private func barProgressTitle(for progress: DeletionProgress) -> String {
        if progress.phase == .preparing {
            return "正在统计文件..."
        }
        if progress.isFileGranularity && progress.totalUnits > 0 {
            return "正在彻底删除 (\(formatCount(progress.completedUnits))/\(formatCount(progress.totalUnits)) 个文件 · \(Int(progress.fraction * 100))%)"
        }
        return "正在清理 (\(formatCount(progress.completedUnits))/\(formatCount(progress.totalUnits)) 项 · \(Int(progress.fraction * 100))%)"
    }

    private func barBytesSummary(for progress: DeletionProgress) -> String {
        if progress.totalEstimatedBytes > 0 {
            let total = max(progress.totalEstimatedBytes, progress.bytesFreedSoFar)
            return "已释放 \(ByteFormatting.format(progress.bytesFreedSoFar)) / \(ByteFormatting.format(total))"
        }
        return "已释放 \(ByteFormatting.format(progress.bytesFreedSoFar))"
    }
}

struct CleanConfirmationSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var permanentDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if viewModel.isCleaning {
                CleaningProgressSheetView(
                    progressStore: viewModel.deletionProgressStore,
                    permanentDelete: permanentDelete,
                    fallbackItemCount: max(1, viewModel.collectorItems.count),
                    fallbackFirstItemName: viewModel.collectorItems.first?.displayName ?? "",
                    fallbackTotalBytes: viewModel.collectorTotalBytes,
                    onCancel: { viewModel.cancelClean() }
                )
            } else if let completedSummary = viewModel.deletionCompletedSummary {
                completedBody(summary: completedSummary)
            } else {
                confirmationBody
            }
        }
        .padding(16)
        .frame(width: 480)
        .background(GlassSurfaceBackground(role: .modalSheet))
        .background(GlassSheetWindowConfigurator())
    }

    private func completedBody(summary: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38))
                .foregroundColor(NativeTheme.safeGreen)

            Text(summary)
                .font(NativeTheme.monospacedDigit(size: 14, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
                .multilineTextAlignment(.center)

            Button("完成") {
                viewModel.showCleanConfirmation = false
            }
            .buttonStyle(PrimaryAccentButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    private var confirmationBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("确认清理所选项目")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("共 \(viewModel.collectorItems.count) 项 · 预计释放 \(ByteFormatting.format(viewModel.collectorTotalBytes))")
                        .font(NativeTheme.monospacedDigit(size: 12, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Spacer()
            }

            GlassDivider()

            if viewModel.collectorItems.contains(where: { $0.isRunningAppWarning }) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundColor(NativeTheme.warnAmber)
                    Text("所选项目中包含当前正在运行的应用或数据，建议先退出对应应用后再执行清理。")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.primaryText)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(NativeTheme.warnAmberBg)
                )
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(viewModel.collectorItems) { item in
                        HStack(spacing: 10) {
                            Text(item.riskLevel.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(NativeTheme.riskColor(item.riskLevel))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(NativeTheme.riskBackground(item.riskLevel))
                                )

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.displayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text(item.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundColor(NativeTheme.tertiaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Button(action: { viewModel.inspectWithAI(collectorItem: item) }) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(NativeTheme.accent)
                            }
                            .buttonStyle(PlainButtonStyle())
                            .help("收起弹窗并在 AI 面板核对此项作用与风险")

                            Text(ByteFormatting.format(item.sizeBytes))
                                .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                                .foregroundColor(NativeTheme.primaryText)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .frame(maxHeight: 240)

            Divider()

            Toggle(isOn: $permanentDelete) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("彻底删除（跳过废纸篓，立即释放空间）")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(permanentDelete ? NativeTheme.dangerRed : NativeTheme.primaryText)
                    Text("开启后文件将无法从废纸篓恢复；默认关闭以确保安全。")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
            }
            .toggleStyle(CheckboxToggleStyle())

            HStack {
                Spacer()
                Button("取消") {
                    viewModel.showCleanConfirmation = false
                }
                .buttonStyle(SecondaryButtonStyle())

                Button(permanentDelete ? "确认彻底删除" : "移至废纸篓") {
                    viewModel.executeClean(permanent: permanentDelete)
                }
                .buttonStyle(PrimaryAccentButtonStyle(destructive: permanentDelete))
                .disabled(viewModel.isCleaning)
            }
        }
    }
}

private struct CleaningProgressSheetView: View {
    @ObservedObject var progressStore: DeletionProgressStore
    let permanentDelete: Bool
    let fallbackItemCount: Int
    let fallbackFirstItemName: String
    let fallbackTotalBytes: Int64
    let onCancel: () -> Void

    var body: some View {
        let progress = progressStore.progress ?? DeletionProgress(
            phase: permanentDelete ? .preparing : .deleting,
            mode: permanentDelete ? .permanent : .trash,
            completedItems: 0,
            totalItems: fallbackItemCount,
            completedUnits: 0,
            totalUnits: permanentDelete ? 0 : fallbackItemCount,
            isFileGranularity: permanentDelete,
            currentItemName: fallbackFirstItemName,
            bytesFreedSoFar: 0,
            totalEstimatedBytes: fallbackTotalBytes
        )

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(progress.mode == .permanent ? "正在彻底删除所选项目..." : "正在移至废纸篓...")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text(progress.phase == .preparing ? "正在统计待清理文件数量与空间大小..." : "请勿关闭应用，正在安全处理文件系统操作")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if progress.phase == .preparing {
                    ProgressView()
                        .progressViewStyle(LinearProgressViewStyle())

                    HStack {
                        Text(progress.totalUnits > 0
                             ? "已统计 \(formatCount(progress.totalUnits)) \(progress.isFileGranularity ? "个文件" : "项")..."
                             : "正在统计中...")
                            .font(NativeTheme.monospacedDigit(size: 12, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Spacer()
                        if progress.totalEstimatedBytes > 0 {
                            Text("预计释放 \(ByteFormatting.format(progress.totalEstimatedBytes))")
                                .font(NativeTheme.monospacedDigit(size: 12, weight: .medium))
                                .foregroundColor(NativeTheme.accent)
                        }
                    }
                } else {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(LinearProgressViewStyle())

                    HStack {
                        Text(sheetUnitSummary(for: progress))
                            .font(NativeTheme.monospacedDigit(size: 12, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Spacer()
                        Text("已释放 \(ByteFormatting.format(progress.bytesFreedSoFar)) / \(ByteFormatting.format(max(progress.totalEstimatedBytes, progress.bytesFreedSoFar)))")
                            .font(NativeTheme.monospacedDigit(size: 12, weight: .medium))
                            .foregroundColor(NativeTheme.accent)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(sheetCurrentCardLabel(for: progress))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(NativeTheme.tertiaryText)
                    Spacer()
                    if progress.totalItems > 1 && progress.phase == .deleting {
                        Text("所选项目 \(min(progress.completedItems + 1, progress.totalItems)) / \(progress.totalItems)")
                            .font(NativeTheme.monospacedDigit(size: 10.5))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                }
                Text(progress.currentItemName.isEmpty ? "准备中..." : progress.currentItemName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !progress.currentItemDetail.isEmpty {
                    Text(progress.currentItemDetail)
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.glassSubSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(NativeTheme.glassBorder, lineWidth: 1)
            )

            HStack {
                Spacer()
                Button("停止清理", action: onCancel)
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func sheetUnitSummary(for progress: DeletionProgress) -> String {
        if progress.isFileGranularity && progress.totalUnits > 0 {
            return "已删除 \(formatCount(progress.completedUnits)) / \(formatCount(progress.totalUnits)) 个文件（\(Int(progress.fraction * 100))%）"
        }
        return "已处理 \(formatCount(progress.completedUnits)) / \(formatCount(progress.totalUnits)) 项（\(Int(progress.fraction * 100))%）"
    }

    private func sheetCurrentCardLabel(for progress: DeletionProgress) -> String {
        if progress.phase == .preparing {
            return "正在扫描"
        }
        return progress.isFileGranularity ? "当前正在删除文件" : "当前正在处理"
    }
}
