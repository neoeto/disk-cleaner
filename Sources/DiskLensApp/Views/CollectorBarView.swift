import CleanerKit
import DiskCore
import SwiftUI

struct CollectorBarView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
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
                    if viewModel.isCleaning, let p = viewModel.deletionProgress {
                        HStack(spacing: 6) {
                            Text("正在清理 (\(p.completedItems)/\(p.totalItems) 项)")
                                .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                                .foregroundColor(NativeTheme.accent)
                            Text("·")
                                .foregroundColor(NativeTheme.tertiaryText)
                            Text(p.currentItemName)
                                .font(.system(size: 12))
                                .foregroundColor(NativeTheme.primaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Text("已释放 \(ByteFormatting.format(p.bytesFreedSoFar))，请稍候...")
                            .font(NativeTheme.monospacedDigit(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    } else if viewModel.collectorItems.isEmpty {
                        Text("待清理篮子为空")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("在空间分析、智能清理、重复文件或应用管理中勾选项目，默认先移至废纸篓")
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
                        }
                        Text("默认移至废纸篓，清理后仍可在 Finder 还原")
                            .font(.system(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                }

                Spacer()

                if !viewModel.collectorItems.isEmpty && !viewModel.isCleaning {
                    Button("清空") {
                        viewModel.clearCollector()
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
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(VisualEffectView(material: .headerView, blendingMode: .withinWindow))
        }
    }
}

struct CleanConfirmationSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var permanentDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if viewModel.isCleaning {
                cleaningProgressBody
            } else if let completedSummary = viewModel.deletionCompletedSummary {
                completedBody(summary: completedSummary)
            } else {
                confirmationBody
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(NativeTheme.card)
    }

    private var cleaningProgressBody: some View {
        let progress = viewModel.deletionProgress ?? DeletionProgress(
            completedItems: 0,
            totalItems: max(1, viewModel.collectorItems.count),
            currentItemName: viewModel.collectorItems.first?.displayName ?? "",
            bytesFreedSoFar: 0,
            totalEstimatedBytes: viewModel.collectorTotalBytes
        )

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(permanentDelete ? "正在彻底删除所选项目..." : "正在移至废纸篓...")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("请勿关闭应用，正在安全处理文件系统操作")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(LinearProgressViewStyle())

                HStack {
                    Text("已完成 \(progress.completedItems) / \(progress.totalItems) 项（\(Int(progress.fraction * 100))%）")
                        .font(NativeTheme.monospacedDigit(size: 12, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Spacer()
                    Text("已释放 \(ByteFormatting.format(progress.bytesFreedSoFar))")
                        .font(NativeTheme.monospacedDigit(size: 12, weight: .medium))
                        .foregroundColor(NativeTheme.accent)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("当前正在处理")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(NativeTheme.tertiaryText)
                Text(progress.currentItemName.isEmpty ? "准备中..." : progress.currentItemName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(NativeTheme.hairline, lineWidth: 1)
            )

            HStack {
                Spacer()
                Button("停止清理") {
                    viewModel.cancelClean()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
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
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("确认清理所选项目")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("共 \(viewModel.collectorItems.count) 项 · 预计释放 \(ByteFormatting.format(viewModel.collectorTotalBytes))")
                        .font(NativeTheme.monospacedDigit(size: 12.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Spacer()
            }

            Divider()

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
