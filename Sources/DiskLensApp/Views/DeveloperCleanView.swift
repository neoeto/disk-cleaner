import AppKit
import CleanerKit
import DiskCore
import SwiftUI

struct DeveloperCleanView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var collapsedGroupIDs: Set<String> = []
    @State private var isProjectSectionCollapsed: Bool = false

    private static let devPurple = Color(red: 0.49, green: 0.36, blue: 0.96)
    private static let devPurpleBg = Color(red: 0.49, green: 0.36, blue: 0.96).opacity(0.15)

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            GlassDivider()

            if viewModel.developerScanResult != nil && !viewModel.isScanningDeveloper {
                categoryFilterBar
                GlassDivider()
            }

            if viewModel.isScanningDeveloper {
                DeveloperScanningView(
                    progressStore: viewModel.developerProgressStore,
                    onCancel: { viewModel.cancelDeveloperScan() }
                )
            } else if let err = viewModel.developerError {
                errorView(err)
            } else if let result = viewModel.developerScanResult {
                resultsContent(result)
            } else {
                emptyInitialView
            }
        }
        .background(Color.clear)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("开发者清理")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("DEV MODE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Self.devPurple)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Self.devPurpleBg)
                        )
                }
                Text("精细管理 Xcode、包管理器缓存、休眠代码库构建产物与本地 AI 模型，高风险虚拟磁盘自动防误删")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Search box (macOS 11 compatible)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundColor(NativeTheme.tertiaryText)
                TextField("搜索工具链、项目或路径...", text: $viewModel.developerSearchQuery)
                    .textFieldStyle(PlainTextFieldStyle())
                    .font(.system(size: 12))
                if !viewModel.developerSearchQuery.isEmpty {
                    Button(action: { viewModel.developerSearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(NativeTheme.glassSubSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(NativeTheme.glassBorder, lineWidth: 1)
            )
            .frame(maxWidth: 210)

            if let result = viewModel.developerScanResult, result.totalSafeBytes > 0, !viewModel.isScanningDeveloper {
                Button("一键勾选安全项") {
                    viewModel.selectAllSafeDeveloperItems()
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
                .help("将全部标记为「安全清理」的开发者缓存加入待清理篮子（不含项目构建产物与容器/AI模型）")
            }

            if viewModel.isScanningDeveloper {
                Button("取消扫描") {
                    viewModel.cancelDeveloperScan()
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
            } else if viewModel.developerScanResult == nil {
                Button(action: { viewModel.startDeveloperScan() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                        Text("开始扫描")
                    }
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                .fixedSize()
            } else {
                Button(action: { viewModel.startDeveloperScan() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("重新扫描")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    // MARK: - Category Filter Bar

    private var categoryFilterBar: some View {
        let result = viewModel.developerScanResult
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(DeveloperFilterTab.allCases) { tab in
                    let isSelected = viewModel.developerFilterTab == tab
                    let bytes: Int64 = {
                        guard let result else { return 0 }
                        if let cat = tab.category {
                            return result.bytes(for: cat)
                        }
                        return result.totalReclaimableBytes
                    }()

                    Button(action: { viewModel.developerFilterTab = tab }) {
                        HStack(spacing: 5) {
                            if let cat = tab.category {
                                Image(systemName: cat.systemImage)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            Text(tab.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            if bytes > 0 {
                                Text(ByteFormatting.format(bytes))
                                    .font(NativeTheme.monospacedDigit(size: 10.5, weight: .semibold))
                                    .opacity(isSelected ? 0.92 : 0.78)
                            }
                        }
                        .foregroundColor(isSelected ? .white : NativeTheme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? NativeTheme.accent : NativeTheme.glassSubSurface)
                        )
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.clear : NativeTheme.glassBorder, lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    // MARK: - Results Content

    private func resultsContent(_ result: DeveloperScanResult) -> some View {
        let visibleGroups = viewModel.filteredDeveloperGroups()
        let showProjectsSection = (viewModel.developerFilterTab == .all || viewModel.developerFilterTab == .projectArtifacts)
        let filteredArtifacts = showProjectsSection ? viewModel.filteredProjectArtifacts() : []
        let hasAnyVisible = !visibleGroups.isEmpty || (showProjectsSection && (!filteredArtifacts.isEmpty || viewModel.developerFilterTab == .projectArtifacts))

        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                summaryKPIStrip(result)

                if showProjectsSection {
                    projectArtifactsSection(
                        allArtifactsCount: result.projectArtifacts.count,
                        filteredArtifacts: filteredArtifacts
                    )
                }

                if !visibleGroups.isEmpty {
                    ForEach(visibleGroups) { group in
                        developerGroupCard(group)
                    }
                }

                if !hasAnyVisible {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 28, weight: .light))
                            .foregroundColor(NativeTheme.safeGreen)
                        Text(viewModel.developerSearchQuery.isEmpty ? "该分类下未发现可清理的开发者资产" : "没有匹配当前搜索条件的项目")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .styleACard(padding: 12)
                }
            }
            .padding(12)
        }
    }

    private func summaryKPIStrip(_ result: DeveloperScanResult) -> some View {
        HStack(spacing: 9) {
            kpiCard(
                title: "发现开发者资产",
                value: ByteFormatting.format(result.totalReclaimableBytes),
                detail: "共 \(result.allItems.count) 项",
                accent: NativeTheme.accent
            )
            kpiCard(
                title: "安全可一键释放",
                value: ByteFormatting.format(result.totalSafeBytes),
                detail: "自动重建无副作用",
                accent: NativeTheme.safeGreen
            )
            kpiCard(
                title: "代码库构建产物",
                value: ByteFormatting.format(result.totalProjectArtifactsBytes),
                detail: "\(result.projectArtifacts.count) 个产物目录",
                accent: Self.devPurple
            )
            kpiCard(
                title: "容器与 AI 模型",
                value: ByteFormatting.format(result.totalContainersAndAIBytes),
                detail: "建议确认或用 CLI",
                accent: NativeTheme.warnAmber
            )
        }
    }

    private func kpiCard(title: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.secondaryText)
            Text(value)
                .font(NativeTheme.monospacedDigit(size: 16, weight: .bold))
                .foregroundColor(accent)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundColor(NativeTheme.tertiaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .styleACard(padding: 10, cornerRadius: 10)
    }

    // MARK: - Local Codebase Project Artifacts Section

    private func projectArtifactsSection(
        allArtifactsCount: Int,
        filteredArtifacts: [DeveloperCleanItem]
    ) -> some View {
        let totalFilteredBytes = filteredArtifacts.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let toolchains = viewModel.availableProjectToolchains()

        return VStack(alignment: .leading, spacing: 9) {
            // Section header
            HStack(spacing: 8) {
                Button(action: { isProjectSectionCollapsed.toggle() }) {
                    HStack(spacing: 7) {
                        Image(systemName: isProjectSectionCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(NativeTheme.tertiaryText)
                            .frame(width: 12)
                        Image(systemName: DeveloperCleanCategory.projectArtifacts.systemImage)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Self.devPurple)
                        Text("本地代码库构建产物")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("\(filteredArtifacts.count) 项")
                            .font(NativeTheme.monospacedDigit(size: 11, weight: .medium))
                            .foregroundColor(NativeTheme.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(NativeTheme.glassSubSurface))
                    }
                }
                .buttonStyle(PlainButtonStyle())

                Spacer()

                if !filteredArtifacts.isEmpty {
                    Button("勾选当前筛选 (\(filteredArtifacts.count))") {
                        viewModel.selectFilteredProjectArtifacts()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                Text(ByteFormatting.format(totalFilteredBytes))
                    .font(NativeTheme.monospacedDigit(size: 13, weight: .bold))
                    .foregroundColor(NativeTheme.primaryText)
                    .frame(minWidth: 74, alignment: .trailing)
            }

            if !isProjectSectionCollapsed {
                // Workspace directory chips
                HStack(spacing: 6) {
                    Text("扫描工作区:")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if viewModel.developerWorkspaceRoots.isEmpty {
                                Text("尚未添加代码目录")
                                    .font(.system(size: 11))
                                    .foregroundColor(NativeTheme.tertiaryText)
                            } else {
                                ForEach(viewModel.developerWorkspaceRoots, id: \.path) { root in
                                    HStack(spacing: 5) {
                                        Image(systemName: "folder")
                                            .font(.system(size: 10.5))
                                            .foregroundColor(NativeTheme.accent)
                                        Text(shortHomePath(root))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(NativeTheme.primaryText)
                                        Button(action: { viewModel.removeDeveloperWorkspaceRoot(root) }) {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundColor(NativeTheme.tertiaryText)
                                        }
                                        .buttonStyle(PlainButtonStyle())
                                        .help("移除此工作区")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(NativeTheme.glassSubSurface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(NativeTheme.glassBorder, lineWidth: 0.8)
                                    )
                                }
                            }

                            Button(action: { viewModel.addDeveloperWorkspaceRoot() }) {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("添加目录")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundColor(NativeTheme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(NativeTheme.accentSoft)
                                )
                            }
                            .buttonStyle(PlainButtonStyle())

                            if viewModel.developerWorkspaceRoots.isEmpty {
                                Button("自动探测常见目录") {
                                    viewModel.resetDeveloperWorkspaceRootsToDefault()
                                }
                                .buttonStyle(SecondaryButtonStyle())
                            }
                        }
                    }
                }

                // Dormancy + Toolchain filters
                if allArtifactsCount > 0 {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            ForEach(ProjectDormancyFilter.allCases) { filter in
                                let selected = viewModel.developerDormancyFilter == filter
                                Button(filter.title) {
                                    viewModel.developerDormancyFilter = filter
                                }
                                .buttonStyle(PlainButtonStyle())
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundColor(selected ? .white : NativeTheme.secondaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? Self.devPurple : NativeTheme.glassSubSurface)
                                )
                            }
                        }

                        if toolchains.count > 1 {
                            GlassDivider(vertical: true)
                                .frame(height: 16)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 4) {
                                    toolchainPill(title: "全部语言", isSelected: viewModel.developerToolchainFilter == nil) {
                                        viewModel.developerToolchainFilter = nil
                                    }
                                    ForEach(toolchains, id: \.self) { tag in
                                        toolchainPill(title: tag, isSelected: viewModel.developerToolchainFilter == tag) {
                                            viewModel.developerToolchainFilter = (viewModel.developerToolchainFilter == tag) ? nil : tag
                                        }
                                    }
                                }
                            }
                        }

                        Spacer()
                    }
                }

                GlassDivider()

                if filteredArtifacts.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: viewModel.developerWorkspaceRoots.isEmpty ? "folder.badge.plus" : "checkmark.circle")
                            .foregroundColor(NativeTheme.secondaryText)
                        Text(
                            viewModel.developerWorkspaceRoots.isEmpty
                                ? "点击「添加目录」指定你的代码仓库路径（如 ~/Workspace），自动识别休眠项目的 node_modules、target、.build、.venv 等构建产物。"
                                : (allArtifactsCount == 0
                                   ? "当前已配置的扫描工作区下未发现大于 1 MB 的项目构建产物。"
                                   : "当前休眠天数或语言筛选条件下无匹配产物，可切换为「全部项目」查看。")
                        )
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                    }
                    .padding(.vertical, 6)
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredArtifacts) { item in
                            developerItemRow(item, groupCommand: nil)
                        }
                    }
                }
            }
        }
        .styleACard(padding: 12)
    }

    private func toolchainPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                .foregroundColor(isSelected ? .white : NativeTheme.secondaryText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(isSelected ? NativeTheme.accent : NativeTheme.glassSubSurface)
                )
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - Developer Group Card

    private func developerGroupCard(_ group: DeveloperCleanGroup) -> some View {
        let isCollapsed = collapsedGroupIDs.contains(group.id)
        let risk = group.highestRisk

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: { toggleGroupCollapse(group.id) }) {
                    HStack(spacing: 7) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(NativeTheme.tertiaryText)
                            .frame(width: 12)

                        Text(group.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)

                        Text(group.toolchainTag)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Self.devPurple)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Self.devPurpleBg))

                        Text(risk.displayName)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(NativeTheme.riskColor(risk))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(NativeTheme.riskBackground(risk)))

                        Text("\(group.items.count) 项")
                            .font(NativeTheme.monospacedDigit(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                }
                .buttonStyle(PlainButtonStyle())

                Spacer()

                if group.safeBytes > 0 {
                    Button("勾选安全项") {
                        viewModel.selectAllSafeInGroup(group)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                Text(ByteFormatting.format(group.totalBytes))
                    .font(NativeTheme.monospacedDigit(size: 13, weight: .bold))
                    .foregroundColor(NativeTheme.primaryText)
                    .frame(minWidth: 74, alignment: .trailing)
            }

            if !isCollapsed {
                Text(group.description)
                    .font(.system(size: 11.5))
                    .foregroundColor(NativeTheme.secondaryText)

                if let cmd = group.recommendedCommand {
                    cliCommandBanner(cmd)
                }

                GlassDivider()

                VStack(spacing: 4) {
                    ForEach(group.items) { item in
                        developerItemRow(item, groupCommand: group.recommendedCommand)
                    }
                }
            }
        }
        .styleACard(padding: 12)
    }

    // MARK: - CLI Command Bar

    private func cliCommandBanner(_ command: DeveloperCLICommand) -> some View {
        let isRunning = (command.executableID != nil && viewModel.runningCLICommandID == command.executableID)
        let runResult = command.executableID.flatMap { viewModel.cliCommandResults[$0] }
        let runError = command.executableID.flatMap { viewModel.cliCommandErrors[$0] }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Self.devPurple)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("$ \(command.displayCommand)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(NativeTheme.primaryText)
                    Text(command.safetyNote)
                        .font(.system(size: 10.5))
                        .foregroundColor(NativeTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button(action: { viewModel.copyDeveloperCommand(command) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5))
                        Text("复制命令")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .fixedSize()

                if command.allowDirectRun {
                    Button(action: { viewModel.runSafeDeveloperCommand(command) }) {
                        HStack(spacing: 4) {
                            if isRunning {
                                ProgressView()
                                    .scaleEffect(0.55)
                                    .frame(width: 11, height: 11)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9.5))
                            }
                            Text(isRunning ? "执行中..." : "安全执行")
                        }
                    }
                    .buttonStyle(PrimaryAccentButtonStyle())
                    .fixedSize()
                    .disabled(viewModel.runningCLICommandID != nil)
                }
            }

            if let err = runError {
                Text("执行提示：\(err)")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.dangerRed)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let result = runResult {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(result.succeeded ? NativeTheme.safeGreen : NativeTheme.warnAmber)
                        Text(result.succeeded
                             ? String(format: "执行完成（%.1f 秒）", result.durationSeconds)
                             : "退出码 \(result.exitCode)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(NativeTheme.secondaryText)
                    }
                    ScrollView {
                        Text(result.output)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(NativeTheme.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 88)
                }
                .padding(7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(NativeTheme.glassSubSurface)
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Self.devPurpleBg.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Self.devPurple.opacity(0.25), lineWidth: 0.9)
        )
    }

    // MARK: - Developer Item Row

    private func developerItemRow(_ item: DeveloperCleanItem, groupCommand: DeveloperCLICommand?) -> some View {
        let checked = viewModel.isCollected(devItem: item)
        let hasDistinctCommand: Bool = {
            guard let itemCmd = item.recommendedCommand else { return false }
            return itemCmd.displayCommand != groupCommand?.displayCommand
        }()

        return HStack(spacing: 10) {
            if item.canAddToCollector {
                Button(action: { viewModel.toggleCollector(devItem: item) }) {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 15))
                        .foregroundColor(checked ? NativeTheme.accent : NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
            } else {
                Image(systemName: "shield.lefthalf.fill")
                    .font(.system(size: 14))
                    .foregroundColor(NativeTheme.warnAmber)
                    .frame(width: 16)
                    .help("受防误删策略保护：请勿直接移至废纸篓，请使用官方 CLI 命令安全清理")
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(NativeTheme.primaryText)
                        .lineLimit(1)

                    if item.category == .projectArtifacts {
                        Text(item.toolchainTag)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Self.devPurple)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Self.devPurpleBg))
                    }

                    if let days = item.inactiveDays {
                        Text(days == 0 ? "今天活跃" : "\(days) 天前")
                            .font(NativeTheme.monospacedDigit(size: 10, weight: .medium))
                            .foregroundColor(days >= 30 ? NativeTheme.warnAmber : NativeTheme.tertiaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(days >= 30 ? NativeTheme.warnAmberBg : NativeTheme.glassSubSurface)
                            )
                    }

                    Text(item.rebuildHint)
                        .font(.system(size: 10))
                        .foregroundColor(NativeTheme.tertiaryText)
                        .lineLimit(1)
                }

                Text("\(item.subtitle) · \(item.itemCount) 项")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            if hasDistinctCommand, let cmd = item.recommendedCommand {
                Button(action: { viewModel.copyDeveloperCommand(cmd) }) {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10))
                        Text("复制命令")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundColor(Self.devPurple)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Self.devPurpleBg)
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .help("复制官方命令：\(cmd.displayCommand)")
            }

            Button(action: { viewModel.inspectWithAI(devItem: item) }) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.accent)
            }
            .buttonStyle(PlainButtonStyle())
            .help("AI 解读此开发者目录的作用与清理建议")

            Button(action: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .help("在 Finder 中显示")

            Text(ByteFormatting.format(item.sizeBytes))
                .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
                .frame(width: 84, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Empty & Error States

    private var emptyInitialView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "terminal")
                .font(.system(size: 36, weight: .light))
                .foregroundColor(Self.devPurple)
            Text("开发者专属磁盘深度清理")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
            Text("全面扫描 Xcode 生态、跨语言包管理器缓存、本地代码库休眠构建产物及 Docker / 本地 AI 模型")
                .font(.system(size: 12))
                .foregroundColor(NativeTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)

            // Pre-scan workspace configuration preview
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("将扫描的本地代码工作区")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Spacer()
                    Button(action: { viewModel.addDeveloperWorkspaceRoot() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                            Text("添加目录")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(NativeTheme.accent)
                    }
                    .buttonStyle(PlainButtonStyle())
                }

                if viewModel.developerWorkspaceRoots.isEmpty {
                    Text("未配置代码工作区（将仅扫描系统级开发缓存与容器/AI 模型，可随时添加代码目录）")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(viewModel.developerWorkspaceRoots, id: \.path) { root in
                                HStack(spacing: 5) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(NativeTheme.accent)
                                    Text(shortHomePath(root))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(NativeTheme.primaryText)
                                    Button(action: { viewModel.removeDeveloperWorkspaceRoot(root) }) {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundColor(NativeTheme.tertiaryText)
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                    .help("移除此工作区")
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(NativeTheme.glassSubSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(NativeTheme.glassBorder, lineWidth: 0.8)
                                )
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 480)
            .styleACard(padding: 10, cornerRadius: 9)

            Button("开始开发者深度扫描") {
                viewModel.startDeveloperScan()
            }
            .buttonStyle(PrimaryAccentButtonStyle())
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundColor(NativeTheme.warnAmber)
            Text("开发者扫描未能完成")
                .font(.system(size: 14.5, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(NativeTheme.secondaryText)
            Button("重试扫描") {
                viewModel.startDeveloperScan()
            }
            .buttonStyle(PrimaryAccentButtonStyle())
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private func toggleGroupCollapse(_ id: String) {
        if collapsedGroupIDs.contains(id) {
            collapsedGroupIDs.remove(id)
        } else {
            collapsedGroupIDs.insert(id)
        }
    }

    private func shortHomePath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}

private struct DeveloperScanningView: View {
    @ObservedObject var progressStore: DeveloperScanProgressStore
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView()
                .scaleEffect(1.05)

            if let progress = progressStore.progress {
                Text(progress.phase)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)

                if progress.discoveredCount > 0 {
                    Text("已发现 \(progress.discoveredCount) 项 · 累计 \(ByteFormatting.format(progress.discoveredBytes))")
                        .font(NativeTheme.monospacedDigit(size: 12, weight: .medium))
                        .foregroundColor(NativeTheme.accent)
                }

                if !progress.currentPath.isEmpty {
                    Text(progress.currentPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(NativeTheme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 520)
                }
            } else {
                Text("正在扫描开发者缓存与代码工作区...")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(NativeTheme.secondaryText)
            }

            Button("取消扫描", action: onCancel)
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
