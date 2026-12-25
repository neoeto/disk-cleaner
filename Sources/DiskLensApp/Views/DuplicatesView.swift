import AppKit
import DiskCore
import SwiftUI

struct DuplicatesView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var expandedGroupIDs: Set<String> = []

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            DuplicatesHeaderBar(
                rootPath: viewModel.duplicateRootURL.path,
                minBytes: viewModel.duplicateMinBytes,
                isScanning: viewModel.isScanningDuplicates,
                onSelectMinBytes: { viewModel.duplicateMinBytes = $0 },
                onChooseFolder: { viewModel.chooseDuplicateFolderAndScan() },
                onCancel: { viewModel.cancelDuplicateScan() },
                onStartScan: { viewModel.startDuplicateScan() }
            )
            .equatable()
            GlassDivider()

            if viewModel.isScanningDuplicates {
                DuplicatesScanningView(
                    progressStore: viewModel.duplicateProgressStore,
                    onCancel: { viewModel.cancelDuplicateScan() }
                )
            } else if let err = viewModel.duplicateError {
                errorView(err)
            } else if viewModel.duplicateGroups.isEmpty {
                emptyView
            } else {
                resultsView
            }
        }
        .background(Color.clear)
    }

    private var resultsView: some View {
        let totalReclaimable = viewModel.duplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Summary Strip
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发现 \(viewModel.duplicateGroups.count) 组完全一致的重复文件")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("每组保留 1 份，最多可释放 \(ByteFormatting.format(totalReclaimable))（已自动排除硬链接与云端占位文件）")
                            .font(NativeTheme.monospacedDigit(size: 11.5))
                            .foregroundColor(NativeTheme.secondaryText)
                    }
                    Spacer()
                    Button("智能保留一份（勾选其余副本）") {
                        viewModel.selectRedundantDuplicatesKeepOne()
                    }
                    .buttonStyle(PrimaryAccentButtonStyle())
                }
                .styleACard(padding: 11)

                ForEach(viewModel.duplicateGroups) { group in
                    duplicateGroupCard(group)
                }
            }
            .padding(12)
        }
    }

    private func duplicateGroupCard(_ group: DuplicateGroup) -> some View {
        let isExpanded = expandedGroupIDs.contains(group.id) || viewModel.duplicateGroups.count <= 8
        let representativeName = group.files.first?.name ?? "重复文件"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let firstURL = group.files.first?.url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: firstURL.path))
                        .resizable()
                        .frame(width: 24, height: 24)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(representativeName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text("\(group.files.count) 份副本")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(NativeTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(NativeTheme.accentSoft))
                    }
                    Text("单份 \(ByteFormatting.format(group.fileSizeBytes)) · 可释放 \(ByteFormatting.format(group.reclaimableBytes)) · SHA-256 已校验")
                        .font(NativeTheme.monospacedDigit(size: 11))
                        .foregroundColor(NativeTheme.secondaryText)
                }

                Spacer()

                if viewModel.duplicateGroups.count > 8 {
                    Button(action: { toggleExpand(group.id) }) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(NativeTheme.secondaryText)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }

            if isExpanded {
                GlassDivider()
                VStack(spacing: 4) {
                    ForEach(group.files) { entry in
                        duplicateFileRow(entry)
                    }
                }
            }
        }
        .styleACard(padding: 11)
    }

    private func duplicateFileRow(_ entry: DuplicateFileEntry) -> some View {
        let checked = viewModel.isDuplicateCollected(entry)
        return HStack(spacing: 10) {
            Button(action: { viewModel.toggleCollectDuplicate(entry) }) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15))
                    .foregroundColor(checked ? NativeTheme.accent : NativeTheme.tertiaryText)
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(entry.url.path)
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if entry.isRecommendedToKeep {
                        Text("建议保留")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(NativeTheme.safeGreen)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(NativeTheme.safeGreenBg))
                    }
                }
                Text("修改时间：\(Self.dateFormatter.string(from: entry.modificationDate))")
                    .font(.system(size: 10.5))
                    .foregroundColor(NativeTheme.tertiaryText)
            }

            Spacer()

            Button(action: { viewModel.inspectWithAI(duplicate: entry) }) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.accent)
            }
            .buttonStyle(PlainButtonStyle())
            .help("AI 解读此路径与删除建议")

            Button(action: { QuickLookController.shared.preview(url: entry.url) }) {
                Image(systemName: "eye")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .help("快速预览")

            Button(action: { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .help("在 Finder 中显示")
        }
        .padding(.vertical, 3)
    }

    private func errorView(_ msg: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundColor(NativeTheme.warnAmber)
            Text("查重未能完成")
                .font(.system(size: 14.5, weight: .semibold))
            Text(msg)
                .font(.system(size: 12))
                .foregroundColor(NativeTheme.secondaryText)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "doc.on.doc")
                .font(.system(size: 36, weight: .light))
                .foregroundColor(NativeTheme.accent)
            Text(viewModel.hasCompletedDuplicateScan ? "未发现重复文件" : "三段式极速重复文件查重")
                .font(.system(size: 15, weight: .semibold))
            Text("依次按体积分组、首尾 4 KB 校验与全量 SHA-256 精确比对，避免无谓全盘读 I/O")
                .font(.system(size: 12))
                .foregroundColor(NativeTheme.secondaryText)
            Button("开始扫描主目录 (~)") {
                viewModel.startDuplicateScan()
            }
            .buttonStyle(PrimaryAccentButtonStyle())
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toggleExpand(_ id: String) {
        if expandedGroupIDs.contains(id) {
            expandedGroupIDs.remove(id)
        } else {
            expandedGroupIDs.insert(id)
        }
    }
}

private struct DuplicatesHeaderBar: View, Equatable {
    let rootPath: String
    let minBytes: Int64
    let isScanning: Bool
    let onSelectMinBytes: (Int64) -> Void
    let onChooseFolder: () -> Void
    let onCancel: () -> Void
    let onStartScan: () -> Void

    static func == (lhs: DuplicatesHeaderBar, rhs: DuplicatesHeaderBar) -> Bool {
        lhs.rootPath == rhs.rootPath
            && lhs.minBytes == rhs.minBytes
            && lhs.isScanning == rhs.isScanning
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("重复文件查重")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(rootPath)
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: 260, alignment: .leading)

            Spacer()

            Picker("", selection: Binding(get: { minBytes }, set: onSelectMinBytes)) {
                Text("> 1 MB").tag(Int64(1_000_000))
                Text("> 10 MB").tag(Int64(10_000_000))
                Text("> 50 MB").tag(Int64(50_000_000))
            }
            .labelsHidden()
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 204)

            Button("选择目录...", action: onChooseFolder)
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
                .disabled(isScanning)

            if isScanning {
                Button("取消", action: onCancel)
                    .buttonStyle(SecondaryButtonStyle())
                    .fixedSize()
            } else {
                Button("开始查重", action: onStartScan)
                    .buttonStyle(PrimaryAccentButtonStyle())
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(GlassSurfaceBackground(role: .headerBar))
    }
}

private struct DuplicatesScanningView: View {
    @ObservedObject var progressStore: DuplicateProgressStore
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            VStack(spacing: 10) {
                ProgressView()
                Text(progressStore.progress?.stage.displayName ?? "正在准备查重...")
                    .font(.system(size: 14.5, weight: .semibold))
                if let p = progressStore.progress, p.totalCandidates > 0 {
                    Text("已处理 \(p.processedCount) / \(p.totalCandidates) 个候选文件")
                        .font(NativeTheme.monospacedDigit(size: 12))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Button("取消", action: onCancel)
                    .buttonStyle(SecondaryButtonStyle())
            }
            .styleACard(padding: 20)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
