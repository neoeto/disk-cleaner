import AppKit
import CleanerKit
import DiskCore
import SwiftUI

struct AppsManagerView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var expandedAppIDs: Set<String> = []
    @State private var expandedOrphanIDs: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            GlassDivider()

            if viewModel.isScanningApps {
                VStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                    Text("正在清点已安装应用与关联残留数据...")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if viewModel.appsSubTab == .installed {
                    installedAppsContent
                } else {
                    orphanLeftoversContent
                }
            }
        }
        .background(Color.clear)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            AppsSubTabPicker(
                selection: viewModel.appsSubTab,
                installedCount: viewModel.installedApps.count,
                leftoversCount: viewModel.orphanLeftovers.count,
                onSelect: { viewModel.appsSubTab = $0 }
            )
            .equatable()

            // macOS 11-compatible search box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.tertiaryText)
                TextField("搜索应用名称或 Bundle ID...", text: $viewModel.appSearchQuery)
                    .textFieldStyle(PlainTextFieldStyle())
                    .font(.system(size: 12.5))
                if !viewModel.appSearchQuery.isEmpty {
                    Button(action: { viewModel.appSearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(NativeTheme.glassSubSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(NativeTheme.glassBorder, lineWidth: 1)
            )
            .frame(maxWidth: 280)

            Spacer()

            if viewModel.appsSubTab == .installed {
                AppsSortOrderPicker(
                    selection: viewModel.appSortOrder,
                    onSelect: { viewModel.appSortOrder = $0 }
                )
                .equatable()
            }

            if viewModel.hasCompletedAppsScan {
                Button(action: { viewModel.scanApps() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("重新扫描")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
                .disabled(viewModel.isScanningApps)
            } else {
                Button(action: { viewModel.scanApps() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                        Text("开始扫描")
                    }
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                .fixedSize()
                .disabled(viewModel.isScanningApps)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    // MARK: - Installed Apps
    private var installedAppsContent: some View {
        let apps = viewModel.filteredInstalledApps()
        return Group {
            if !viewModel.hasCompletedAppsScan {
                emptyPlaceholder(
                    icon: "square.grid.2x2",
                    title: "应用卸载与关联残留扫描",
                    subtitle: "统计每个已安装应用的真实总占盘（本体 + 缓存/配置/容器），并自动排查已卸载软件的孤儿残留",
                    showScanButton: true
                )
            } else if apps.isEmpty {
                emptyPlaceholder(
                    icon: "square.grid.2x2",
                    title: viewModel.installedApps.isEmpty ? "未扫描到应用" : "没有匹配搜索条件的应用",
                    subtitle: nil,
                    showScanButton: viewModel.installedApps.isEmpty
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(apps) { app in
                            installedAppCard(app)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func installedAppCard(_ app: InstalledAppRecord) -> some View {
        let isExpanded = expandedAppIDs.contains(app.id)
        let isFullCollected = viewModel.isFullAppCollected(app)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundleURL.path))
                    .resizable()
                    .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(app.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                            .lineLimit(1)

                        if !app.version.isEmpty {
                            Text("v\(app.version)")
                                .font(.system(size: 11))
                                .foregroundColor(NativeTheme.tertiaryText)
                        }

                        if app.isRunning {
                            Text("运行中")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(NativeTheme.safeGreen)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(NativeTheme.safeGreenBg)
                                )
                        }

                        if app.isProtectedSystemApp {
                            Text("系统保护")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(NativeTheme.dangerRed)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(NativeTheme.dangerRedBg)
                                )
                        }
                    }

                    Text("本体 \(ByteFormatting.format(app.appBundleBytes)) · 关联数据 \(ByteFormatting.format(app.associatedBytes)) · \(app.bundleIdentifier)")
                        .font(NativeTheme.monospacedDigit(size: 11))
                        .foregroundColor(NativeTheme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Text(ByteFormatting.format(app.totalBytes))
                    .font(NativeTheme.monospacedDigit(size: 13.5, weight: .bold))
                    .foregroundColor(NativeTheme.primaryText)
                    .frame(width: 86, alignment: .trailing)

                if !app.isProtectedSystemApp {
                    Button(isFullCollected ? "已选卸载" : "完整卸载") {
                        viewModel.toggleCollectFullApp(app)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(isFullCollected ? NativeTheme.accent : Color.clear, lineWidth: 1.5)
                    )
                }

                if !app.associatedItems.isEmpty {
                    Button(action: { toggleExpandApp(app.id) }) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(NativeTheme.secondaryText)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }

            if isExpanded && !app.associatedItems.isEmpty {
                GlassDivider()
                VStack(spacing: 4) {
                    ForEach(app.associatedItems) { item in
                        associatedItemRow(
                            item: item,
                            isChecked: viewModel.isAppAssociatedItemCollected(item),
                            onToggle: { viewModel.toggleCollectAppItem(app: app, item: item) },
                            onInspectAI: { viewModel.inspectWithAI(app: app, item: item) }
                        )
                    }
                }
                .padding(.leading, 8)
            }
        }
        .styleACard(padding: 11)
    }

    // MARK: - Orphan Leftovers
    private var orphanLeftoversContent: some View {
        let groups = viewModel.filteredOrphanLeftovers()
        return Group {
            if !viewModel.hasCompletedAppsScan {
                emptyPlaceholder(
                    icon: "square.grid.2x2",
                    title: "尚未扫描应用与残留文件",
                    subtitle: "点击下方按钮扫描 ~/Library 中的应用支持目录、缓存与容器，识别已卸载软件遗留的孤儿数据",
                    showScanButton: true
                )
            } else if groups.isEmpty {
                emptyPlaceholder(
                    icon: "checkmark.circle",
                    title: viewModel.orphanLeftovers.isEmpty ? "未发现已卸载应用的残留文件" : "没有匹配搜索条件的残留项",
                    subtitle: nil,
                    showScanButton: false
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle")
                                .foregroundColor(NativeTheme.warnAmber)
                            Text("以下数据属于未在「应用程序」中找到本体的软件残留。建议先点击右侧按钮在 Finder 核对后再移至废纸篓。")
                                .font(.system(size: 12))
                                .foregroundColor(NativeTheme.secondaryText)
                            Spacer()
                        }
                        .styleACard(padding: 10)

                        ForEach(groups) { group in
                            orphanGroupCard(group)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func orphanGroupCard(_ group: OrphanLeftoverGroup) -> some View {
        let isExpanded = expandedOrphanIDs.contains(group.id)
        let isCollected = viewModel.isOrphanGroupCollected(group)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: { viewModel.toggleCollectOrphanGroup(group) }) {
                    Image(systemName: isCollected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 16))
                        .foregroundColor(isCollected ? NativeTheme.accent : NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.inferredAppName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("残留 \(group.items.count) 项")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(NativeTheme.warnAmber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(NativeTheme.warnAmberBg)
                            )
                    }
                    Text(group.bundleIdentifier)
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }

                Spacer()

                Button(action: { viewModel.inspectWithAI(orphanGroup: group) }) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12))
                        .foregroundColor(NativeTheme.accent)
                }
                .buttonStyle(PlainButtonStyle())
                .help("AI 识别该残留归属软件与删除建议")

                Text(ByteFormatting.format(group.totalBytes))
                    .font(NativeTheme.monospacedDigit(size: 13.5, weight: .bold))
                    .foregroundColor(NativeTheme.primaryText)

                Button(action: { toggleExpandOrphan(group.id) }) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PlainButtonStyle())
            }

            if isExpanded {
                GlassDivider()
                VStack(spacing: 4) {
                    ForEach(group.items) { item in
                        associatedItemRow(
                            item: item,
                            isChecked: viewModel.collectedIDs.contains("orphan:\(item.url.path)"),
                            onToggle: nil,
                            onInspectAI: { viewModel.inspectWithAI(orphanItem: item, group: group) }
                        )
                    }
                }
                .padding(.leading, 8)
            }
        }
        .styleACard(padding: 11)
    }

    private func associatedItemRow(
        item: AppAssociatedItem,
        isChecked: Bool,
        onToggle: (() -> Void)?,
        onInspectAI: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            if let onToggle = onToggle {
                Button(action: onToggle) {
                    Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundColor(isChecked ? NativeTheme.accent : NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
            }

            Text(item.kind.displayName)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(NativeTheme.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(NativeTheme.glassSubSurface))

            Text(item.url.path)
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Button(action: onInspectAI) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.accent)
            }
            .buttonStyle(PlainButtonStyle())
            .help("AI 解读此关联目录与删除建议")

            Button(action: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .help("在 Finder 中显示")

            Text(ByteFormatting.format(item.sizeBytes))
                .font(NativeTheme.monospacedDigit(size: 12, weight: .medium))
                .foregroundColor(NativeTheme.primaryText)
                .frame(width: 78, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }

    private func emptyPlaceholder(icon: String, title: String, subtitle: String?, showScanButton: Bool) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 36, weight: .light))
                .foregroundColor(showScanButton ? NativeTheme.accent : NativeTheme.tertiaryText)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            if showScanButton {
                Button("开始扫描应用与残留") {
                    viewModel.scanApps()
                }
                .buttonStyle(PrimaryAccentButtonStyle())
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toggleExpandApp(_ id: String) {
        if expandedAppIDs.contains(id) {
            expandedAppIDs.remove(id)
        } else {
            expandedAppIDs.insert(id)
        }
    }

    private func toggleExpandOrphan(_ id: String) {
        if expandedOrphanIDs.contains(id) {
            expandedOrphanIDs.remove(id)
        } else {
            expandedOrphanIDs.insert(id)
        }
    }
}

private struct AppsSubTabPicker: View, Equatable {
    let selection: AppsSubTab
    let installedCount: Int
    let leftoversCount: Int
    let onSelect: (AppsSubTab) -> Void

    static func == (lhs: AppsSubTabPicker, rhs: AppsSubTabPicker) -> Bool {
        lhs.selection == rhs.selection
            && lhs.installedCount == rhs.installedCount
            && lhs.leftoversCount == rhs.leftoversCount
    }

    var body: some View {
        Picker("", selection: Binding(get: { selection }, set: onSelect)) {
            Text("已安装应用 (\(installedCount))").tag(AppsSubTab.installed)
            Text("孤儿残留 (\(leftoversCount))").tag(AppsSubTab.leftovers)
        }
        .labelsHidden()
        .pickerStyle(SegmentedPickerStyle())
        .frame(width: 254)
    }
}

private struct AppsSortOrderPicker: View, Equatable {
    let selection: AppSortOrder
    let onSelect: (AppSortOrder) -> Void

    static func == (lhs: AppsSortOrderPicker, rhs: AppsSortOrderPicker) -> Bool {
        lhs.selection == rhs.selection
    }

    var body: some View {
        Picker("", selection: Binding(get: { selection }, set: onSelect)) {
            ForEach(AppSortOrder.allCases) { order in
                Text(order.title).tag(order)
            }
        }
        .labelsHidden()
        .pickerStyle(SegmentedPickerStyle())
        .frame(width: 142)
    }
}
