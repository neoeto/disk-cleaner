import DiskCore
import SwiftUI

struct SpaceAnalyzerView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            SpaceAnalyzerControlBar(
                canDrillUp: viewModel.snapshot != nil && viewModel.focusedNodeID != 0,
                breadcrumbs: currentBreadcrumbs(),
                fallbackPath: viewModel.selectedScanURL.path,
                hasSnapshot: viewModel.snapshot != nil,
                isScanning: viewModel.isScanning,
                sizeMetric: viewModel.sizeMetric,
                vizMode: viewModel.vizMode,
                onDrillUp: { viewModel.drillUp() },
                onJumpToAncestor: { viewModel.jumpToAncestor($0) },
                onSelectSizeMetric: { viewModel.sizeMetric = $0 },
                onSelectVizMode: { viewModel.vizMode = $0 },
                onChooseFolder: { viewModel.chooseCustomFolderAndScan() },
                onStartScan: { viewModel.startScan() }
            )
            .equatable()
            GlassDivider()

            if viewModel.isScanning {
                SpaceAnalyzerScanningView(
                    progressStore: viewModel.scanProgressStore,
                    onCancel: { viewModel.cancelScan() }
                )
            } else if let err = viewModel.scanError {
                errorStateView(err)
            } else if let snapshot = viewModel.snapshot {
                splitAnalyzerContent(snapshot: snapshot)
            } else {
                emptyStateView
            }
        }
        .background(Color.clear)
    }

    private func currentBreadcrumbs() -> [BreadcrumbEntry] {
        guard let snapshot = viewModel.snapshot else { return [] }
        let chain = snapshot.ancestors(of: viewModel.focusedNodeID)
        return chain.enumerated().map { index, nodeID in
            BreadcrumbEntry(
                id: nodeID,
                name: snapshot.node(for: nodeID)?.name ?? "",
                isLast: index == chain.count - 1
            )
        }
    }

    private func splitAnalyzerContent(snapshot: FileTreeSnapshot) -> some View {
        HSplitView {
            // Left Visualization Card (Sunburst / Treemap)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(viewModel.vizMode == .sunburst ? "空间分布旭日图" : "空间占比矩形树图")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Spacer()
                    Text("悬停预览 · 点击下钻 · 右键更多操作")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }

                SpaceChartHoverHost(
                    hoverStore: viewModel.hoverStateStore,
                    mode: viewModel.vizMode,
                    snapshot: snapshot,
                    focusedNodeID: viewModel.focusedNodeID,
                    sizeMetric: viewModel.sizeMetric,
                    glassAppearance: viewModel.glassAppearance,
                    onDrillDown: { id in viewModel.drillDown(to: id) },
                    onDrillUp: { viewModel.drillUp() },
                    onShowInFinder: { id in viewModel.showInFinder(nodeID: id) },
                    onQuickLook: { id in viewModel.quickLook(nodeID: id) },
                    onAddToCollector: { id in viewModel.toggleCollector(nodeID: id) },
                    onInspectWithAI: { id in viewModel.inspectWithAI(nodeID: id, source: .spaceAnalyzer) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                GlassDivider()

                HStack {
                    let focusedBytes = snapshot.node(for: viewModel.focusedNodeID)?.size(using: viewModel.sizeMetric) ?? 0
                    Text("当前目录：\(ByteFormatting.format(focusedBytes))")
                        .font(NativeTheme.monospacedDigit(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                    Spacer()
                    Text("扫描耗时 \(String(format: "%.2f", snapshot.duration))s · \(snapshot.totalFiles) 个文件")
                        .font(NativeTheme.monospacedDigit(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
            }
            .styleACard(padding: 11)
            .padding(10)
            .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)

            // Right Virtualized File OutlineView
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    let focusedName = snapshot.node(for: viewModel.focusedNodeID)?.name ?? "目录"
                    let childCount = snapshot.node(for: viewModel.focusedNodeID)?.childCount ?? 0
                    Text("\(focusedName) · 子项明细 (\(childCount))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(action: { viewModel.inspectFocusedDirectoryWithAI() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("AI 解读当前目录")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(NativeTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(NativeTheme.accentSoft)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("用 AI 解读当前所在文件夹的作用与删除建议")
                }
                .padding(.horizontal, 4)

                GlassDivider()

                FileOutlineHoverHost(
                    hoverStore: viewModel.hoverStateStore,
                    snapshot: snapshot,
                    focusedNodeID: viewModel.focusedNodeID,
                    sizeMetric: viewModel.sizeMetric,
                    collectedIDs: viewModel.collectedIDs,
                    onDrillDown: { id in viewModel.drillDown(to: id) },
                    onToggleCollect: { id in viewModel.toggleCollector(nodeID: id) },
                    onShowInFinder: { id in viewModel.showInFinder(nodeID: id) },
                    onQuickLook: { id in viewModel.quickLook(nodeID: id) },
                    onInspectWithAI: { id in viewModel.inspectWithAI(nodeID: id, source: .spaceAnalyzer) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .styleACard(padding: 10)
            .padding([.top, .bottom, .trailing], 10)
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func errorStateView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundColor(NativeTheme.warnAmber)
            Text("扫描未能完成")
                .font(.system(size: 15, weight: .semibold))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundColor(NativeTheme.secondaryText)
            Button("重试扫描") {
                viewModel.startScan()
            }
            .buttonStyle(PrimaryAccentButtonStyle())
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "chart.pie")
                .font(.system(size: 38, weight: .light))
                .foregroundColor(NativeTheme.accent)
            Text("选择目录或宗卷开始空间分析")
                .font(.system(size: 16, weight: .semibold))
            Text("支持旭日图与矩形树图实时切换，自动跳过系统保护路径与云端占位文件")
                .font(.system(size: 12.5))
                .foregroundColor(NativeTheme.secondaryText)
            HStack(spacing: 10) {
                Button("扫描主目录 (~)") {
                    viewModel.startScan(url: FileManager.default.homeDirectoryForCurrentUser)
                }
                .buttonStyle(PrimaryAccentButtonStyle())

                Button("选择其他文件夹...") {
                    viewModel.chooseCustomFolderAndScan()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BreadcrumbEntry: Equatable, Identifiable {
    let id: NodeID
    let name: String
    let isLast: Bool
}

private struct SpaceAnalyzerControlBar: View, Equatable {
    let canDrillUp: Bool
    let breadcrumbs: [BreadcrumbEntry]
    let fallbackPath: String
    let hasSnapshot: Bool
    let isScanning: Bool
    let sizeMetric: SizeMetric
    let vizMode: VisualizationMode

    let onDrillUp: () -> Void
    let onJumpToAncestor: (NodeID) -> Void
    let onSelectSizeMetric: (SizeMetric) -> Void
    let onSelectVizMode: (VisualizationMode) -> Void
    let onChooseFolder: () -> Void
    let onStartScan: () -> Void

    static func == (lhs: SpaceAnalyzerControlBar, rhs: SpaceAnalyzerControlBar) -> Bool {
        lhs.canDrillUp == rhs.canDrillUp
            && lhs.breadcrumbs == rhs.breadcrumbs
            && lhs.fallbackPath == rhs.fallbackPath
            && lhs.hasSnapshot == rhs.hasSnapshot
            && lhs.isScanning == rhs.isScanning
            && lhs.sizeMetric == rhs.sizeMetric
            && lhs.vizMode == rhs.vizMode
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onDrillUp) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(!canDrillUp)
            .opacity(canDrillUp ? 1.0 : 0.4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if !breadcrumbs.isEmpty {
                        ForEach(Array(breadcrumbs.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(NativeTheme.tertiaryText)
                            }
                            Button(action: { onJumpToAncestor(entry.id) }) {
                                Text(entry.name)
                                    .font(.system(size: 12.5, weight: entry.isLast ? .semibold : .regular))
                                    .foregroundColor(entry.isLast ? NativeTheme.primaryText : NativeTheme.secondaryText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(entry.isLast ? NativeTheme.accentSoft : Color.clear)
                                    )
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    } else {
                        Text(fallbackPath)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(NativeTheme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

            Picker("", selection: Binding(get: { sizeMetric }, set: onSelectSizeMetric)) {
                ForEach(SizeMetric.allCases, id: \.self) { metric in
                    Text(metric.displayName).tag(metric)
                }
            }
            .labelsHidden()
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 136)

            Picker("", selection: Binding(get: { vizMode }, set: onSelectVizMode)) {
                ForEach(VisualizationMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 142)

            Button("选择目录...", action: onChooseFolder)
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()

            Button(action: onStartScan) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                    Text(hasSnapshot ? "重扫" : "开始扫描")
                }
            }
            .buttonStyle(PrimaryAccentButtonStyle())
            .fixedSize()
            .disabled(isScanning)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(GlassSurfaceBackground(role: .headerBar))
    }
}

private struct SpaceChartHoverHost: View {
    @ObservedObject var hoverStore: HoverStateStore
    let mode: VisualizationMode
    let snapshot: FileTreeSnapshot
    let focusedNodeID: NodeID
    let sizeMetric: SizeMetric
    let glassAppearance: GlassAppearance
    let onDrillDown: (NodeID) -> Void
    let onDrillUp: () -> Void
    let onShowInFinder: (NodeID) -> Void
    let onQuickLook: (NodeID) -> Void
    let onAddToCollector: (NodeID) -> Void
    let onInspectWithAI: (NodeID) -> Void

    var body: some View {
        SpaceChartRepresentable(
            mode: mode,
            snapshot: snapshot,
            focusedNodeID: focusedNodeID,
            sizeMetric: sizeMetric,
            hoveredNodeID: hoverStore.hoveredNodeID,
            glassAppearance: glassAppearance,
            onHover: { id in hoverStore.hoveredNodeID = id },
            onDrillDown: onDrillDown,
            onDrillUp: onDrillUp,
            onShowInFinder: onShowInFinder,
            onQuickLook: onQuickLook,
            onAddToCollector: onAddToCollector,
            onInspectWithAI: onInspectWithAI
        )
    }
}

private struct FileOutlineHoverHost: View {
    @ObservedObject var hoverStore: HoverStateStore
    let snapshot: FileTreeSnapshot
    let focusedNodeID: NodeID
    let sizeMetric: SizeMetric
    let collectedIDs: Set<String>
    let onDrillDown: (NodeID) -> Void
    let onToggleCollect: (NodeID) -> Void
    let onShowInFinder: (NodeID) -> Void
    let onQuickLook: (NodeID) -> Void
    let onInspectWithAI: (NodeID) -> Void

    var body: some View {
        FileOutlineView(
            snapshot: snapshot,
            focusedNodeID: focusedNodeID,
            sizeMetric: sizeMetric,
            hoveredNodeID: hoverStore.hoveredNodeID,
            collectedIDs: collectedIDs,
            onHover: { id in hoverStore.hoveredNodeID = id },
            onDrillDown: onDrillDown,
            onToggleCollect: onToggleCollect,
            onShowInFinder: onShowInFinder,
            onQuickLook: onQuickLook,
            onInspectWithAI: onInspectWithAI
        )
    }
}

private struct SpaceAnalyzerScanningView: View {
    @ObservedObject var progressStore: ScanProgressStore
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            VStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                Text("正在高速扫描磁盘空间...")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)

                if let prog = progressStore.progress {
                    Text("已扫描 \(ByteFormatting.format(prog.scannedBytes)) · \(prog.scannedFiles) 个文件 · \(prog.scannedDirectories) 个文件夹")
                        .font(NativeTheme.monospacedDigit(size: 12.5))
                        .foregroundColor(NativeTheme.secondaryText)
                    Text(prog.currentPath)
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 460)
                }

                Button("取消扫描", action: onCancel)
                    .buttonStyle(SecondaryButtonStyle())
                    .padding(.top, 4)
            }
            .styleACard(padding: 20)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
