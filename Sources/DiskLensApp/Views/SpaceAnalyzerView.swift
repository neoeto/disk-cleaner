import DiskCore
import SwiftUI

struct SpaceAnalyzerView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            analyzerControlBar
            GlassDivider()

            if viewModel.isScanning {
                scanningStateView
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

    private var analyzerControlBar: some View {
        HStack(spacing: 10) {
            // Back button + Breadcrumbs
            Button(action: { viewModel.drillUp() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(viewModel.snapshot == nil || viewModel.focusedNodeID == 0)
            .opacity((viewModel.snapshot == nil || viewModel.focusedNodeID == 0) ? 0.4 : 1.0)

            breadcrumbBar

            Spacer()

            // Size metric toggle
            Picker("", selection: $viewModel.sizeMetric) {
                ForEach(SizeMetric.allCases, id: \.self) { metric in
                    Text(metric.displayName).tag(metric)
                }
            }
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 150)

            // Sunburst <-> Treemap segmented switcher
            Picker("", selection: $viewModel.vizMode) {
                ForEach(VisualizationMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 156)

            Button("选择目录...") {
                viewModel.chooseCustomFolderAndScan()
            }
            .buttonStyle(SecondaryButtonStyle())

            Button(action: { viewModel.startScan() }) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                    Text(viewModel.snapshot == nil ? "开始扫描" : "重扫")
                }
            }
            .buttonStyle(PrimaryAccentButtonStyle())
            .disabled(viewModel.isScanning)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let snapshot = viewModel.snapshot {
                    let chain = snapshot.ancestors(of: viewModel.focusedNodeID)
                    ForEach(Array(chain.enumerated()), id: \.offset) { index, nodeID in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(NativeTheme.tertiaryText)
                        }
                        let name = snapshot.node(for: nodeID)?.name ?? ""
                        let isLast = (index == chain.count - 1)
                        Button(action: { viewModel.jumpToAncestor(nodeID) }) {
                            Text(name)
                                .font(.system(size: 12.5, weight: isLast ? .semibold : .regular))
                                .foregroundColor(isLast ? NativeTheme.primaryText : NativeTheme.secondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(isLast ? NativeTheme.accentSoft : Color.clear)
                                )
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                } else {
                    Text(viewModel.selectedScanURL.path)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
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

                SpaceChartRepresentable(
                    mode: viewModel.vizMode,
                    snapshot: snapshot,
                    focusedNodeID: viewModel.focusedNodeID,
                    sizeMetric: viewModel.sizeMetric,
                    hoveredNodeID: viewModel.hoveredNodeID,
                    glassAppearance: viewModel.glassAppearance,
                    onHover: { id in viewModel.hoveredNodeID = id },
                    onDrillDown: { id in viewModel.drillDown(to: id) },
                    onDrillUp: { viewModel.drillUp() },
                    onShowInFinder: { id in viewModel.showInFinder(nodeID: id) },
                    onQuickLook: { id in viewModel.quickLook(nodeID: id) },
                    onAddToCollector: { id in viewModel.toggleCollector(nodeID: id) }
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
            .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)

            // Right Virtualized File OutlineView
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    let focusedName = snapshot.node(for: viewModel.focusedNodeID)?.name ?? "目录"
                    let childCount = snapshot.node(for: viewModel.focusedNodeID)?.childCount ?? 0
                    Text("\(focusedName) · 子项明细 (\(childCount))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Spacer()
                    Text("双击下钻 · 空格快速预览")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
                .padding(.horizontal, 4)

                GlassDivider()

                FileOutlineView(
                    snapshot: snapshot,
                    focusedNodeID: viewModel.focusedNodeID,
                    sizeMetric: viewModel.sizeMetric,
                    hoveredNodeID: viewModel.hoveredNodeID,
                    collectedIDs: viewModel.collectedIDs,
                    onHover: { id in viewModel.hoveredNodeID = id },
                    onDrillDown: { id in viewModel.drillDown(to: id) },
                    onToggleCollect: { id in viewModel.toggleCollector(nodeID: id) },
                    onShowInFinder: { id in viewModel.showInFinder(nodeID: id) },
                    onQuickLook: { id in viewModel.quickLook(nodeID: id) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .styleACard(padding: 10)
            .padding([.top, .bottom, .trailing], 10)
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var scanningStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            VStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle())
                Text("正在高速扫描磁盘空间...")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)

                if let prog = viewModel.scanProgress {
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

                Button("取消扫描") {
                    viewModel.cancelScan()
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 4)
            }
            .styleACard(padding: 20)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
