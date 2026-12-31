import CleanerKit
import DiskCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var hoveredTab: SidebarTab?
    @State private var isHoveringAIButton: Bool = false

    var body: some View {
        ZStack {
            GlassSurfaceBackground(role: .windowCanvas)
                .edgesIgnoringSafeArea(.all)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebar
                    GlassDivider(vertical: true)

                    GeometryReader { geo in
                        let shouldDockAI = geo.size.width >= 1000
                        let maxAllowedPanelWidth: CGFloat = shouldDockAI
                            ? max(AIAdvisorViewModel.minPanelWidth, min(AIAdvisorViewModel.maxPanelWidth, geo.size.width - 560))
                            : max(AIAdvisorViewModel.minPanelWidth, min(AIAdvisorViewModel.maxPanelWidth, geo.size.width - 36))

                        ZStack(alignment: .trailing) {
                            HStack(spacing: 0) {
                                VStack(spacing: 0) {
                                    if let update = viewModel.availableUpdate {
                                        updateAvailableBanner(update)
                                    }
                                    if let banner = viewModel.lastCleanBanner {
                                        bannerToast(banner)
                                    }
                                    activeContent
                                }
                                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()

                                if shouldDockAI {
                                    AIInspectorHostView(
                                        viewModel: viewModel,
                                        aiViewModel: viewModel.aiAdvisor,
                                        maxAllowedWidth: maxAllowedPanelWidth,
                                        isOverlay: false
                                    )
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)

                            if !shouldDockAI {
                                AIInspectorHostView(
                                    viewModel: viewModel,
                                    aiViewModel: viewModel.aiAdvisor,
                                    maxAllowedWidth: maxAllowedPanelWidth,
                                    isOverlay: true
                                )
                                .frame(height: geo.size.height)
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                }

                CollectorBarView(viewModel: viewModel)
            }
        }
        .environment(\.glassAppearance, viewModel.glassAppearance)
        .frame(minWidth: 1040, minHeight: 680)
        .sheet(item: $viewModel.activeSheet) { sheet in
            switch sheet {
            case .cleanConfirmation:
                CleanConfirmationSheet(viewModel: viewModel)
                    .environment(\.glassAppearance, viewModel.glassAppearance)
            case .update:
                UpdateSheetView(viewModel: viewModel)
                    .environment(\.glassAppearance, viewModel.glassAppearance)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Brand header positioned compactly at the top of the sidebar
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    NativeTheme.accent,
                                    Color(red: 0.22, green: 0.74, blue: 0.97)
                                ]),
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 30, height: 30)
                        .shadow(color: NativeTheme.accent.opacity(0.32), radius: 5, x: 0, y: 2)
                    Image(systemName: "internaldrive")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("DiskLens")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("磁盘透视与安全清理")
                        .font(.system(size: 10.5))
                        .foregroundColor(NativeTheme.tertiaryText)
                }

                Spacer(minLength: 4)

                Button(action: { viewModel.aiAdvisor.togglePanel() }) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(NativeTheme.accent)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isHoveringAIButton ? NativeTheme.accentSoft : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(PlainButtonStyle())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isHoveringAIButton = hovering
                    }
                }
                .help("展开/收起 AI 文件顾问")
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)

            VStack(spacing: 3) {
                ForEach(SidebarTab.allCases) { tab in
                    let selected = (viewModel.selectedTab == tab)
                    let hovered = (hoveredTab == tab)

                    if tab == .settings {
                        GlassDivider()
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                    }

                    Button(action: { viewModel.selectedTab = tab }) {
                        HStack(spacing: 9) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 13, weight: (selected || hovered) ? .semibold : .medium))
                                .frame(width: 18)
                            Text(tab.title)
                                .font(.system(size: 12.5, weight: selected ? .semibold : (hovered ? .medium : .regular)))
                            Spacer()
                        }
                        .foregroundColor(selected ? NativeTheme.accent : NativeTheme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    selected
                                        ? NativeTheme.accentSoft
                                        : (hovered ? NativeTheme.glassSubSurface : Color.clear)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(
                                    selected
                                        ? Color.white.opacity(0.14)
                                        : (hovered ? NativeTheme.glassBorder.opacity(0.65) : Color.clear),
                                    lineWidth: 0.8
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .onHover { isHovering in
                        withAnimation(.easeOut(duration: 0.12)) {
                            if isHovering {
                                hoveredTab = tab
                            } else if hoveredTab == tab {
                                hoveredTab = nil
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }

            Spacer()

            if let volume = viewModel.primaryVolume {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(volume.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(volume.usedFraction * 100))%")
                            .font(NativeTheme.monospacedDigit(size: 11, weight: .semibold))
                            .foregroundColor(NativeTheme.accent)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(NativeTheme.glassSubSurface)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(
                                    LinearGradient(
                                        gradient: Gradient(colors: [
                                            NativeTheme.accent,
                                            Color(red: 0.35, green: 0.78, blue: 0.98)
                                        ]),
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(4, geo.size.width * CGFloat(volume.usedFraction)))
                        }
                    }
                    .frame(height: 5.5)

                    HStack {
                        Text("已用 \(ByteFormatting.format(volume.usedBytes))")
                        Spacer()
                        Text("剩 \(ByteFormatting.format(volume.availableBytes))")
                    }
                    .font(NativeTheme.monospacedDigit(size: 10.5))
                    .foregroundColor(NativeTheme.tertiaryText)
                }
                .styleACard(padding: 9, cornerRadius: 10)
                .padding(8)
            }
        }
        .frame(width: 218)
        .frame(maxHeight: .infinity)
        .background(
            GlassSurfaceBackground(role: .sidebar)
                .edgesIgnoringSafeArea(.top)
        )
    }

    @ViewBuilder
    private var activeContent: some View {
        switch viewModel.selectedTab {
        case .overview:
            DashboardView(viewModel: viewModel)
        case .analyzer:
            SpaceAnalyzerView(viewModel: viewModel)
        case .smartClean:
            SmartCleanView(viewModel: viewModel)
        case .developerClean:
            DeveloperCleanView(viewModel: viewModel)
        case .largeFiles:
            LargeFilesView(viewModel: viewModel)
        case .duplicates:
            DuplicatesView(viewModel: viewModel)
        case .apps:
            AppsManagerView(viewModel: viewModel)
        case .history:
            CleanHistoryView(viewModel: viewModel)
        case .settings:
            SettingsSheetView(viewModel: viewModel)
        }
    }

    private func bannerToast(_ text: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(NativeTheme.safeGreen)
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                Button(action: { viewModel.lastCleanBanner = nil }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(NativeTheme.safeGreenBg)

            GlassDivider()
        }
    }

    private func updateAvailableBanner(_ release: CleanerKit.ReleaseUpdateInfo) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundColor(NativeTheme.accent)
                Text("发现新版本 DiskLens \(release.tagName)（当前 v\(viewModel.currentAppVersion)）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                Button("查看更新") {
                    viewModel.activeSheet = .update
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                Button(action: { viewModel.skipAvailableUpdate() }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("跳过此版本")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(NativeTheme.accentSoft)

            GlassDivider()
        }
    }
}
