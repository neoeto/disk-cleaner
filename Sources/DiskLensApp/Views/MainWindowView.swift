import CleanerKit
import DiskCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showGlassPopover = false

    var body: some View {
        ZStack {
            GlassSurfaceBackground(role: .windowCanvas)
                .edgesIgnoringSafeArea(.top)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    sidebar
                    GlassDivider(vertical: true)
                    VStack(spacing: 0) {
                        if let update = viewModel.availableUpdate {
                            updateAvailableBanner(update)
                        }
                        if let banner = viewModel.lastCleanBanner {
                            bannerToast(banner)
                        }
                        activeContent
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            case .settings:
                SettingsSheetView(viewModel: viewModel)
                    .environment(\.glassAppearance, viewModel.glassAppearance)
            case .update:
                UpdateSheetView(viewModel: viewModel)
                    .environment(\.glassAppearance, viewModel.glassAppearance)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Top bar aligned with macOS traffic lights
            HStack(spacing: 6) {
                Spacer()

                Button(action: { showGlassPopover.toggle() }) {
                    Image(systemName: "circle.lefthalf.fill")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(viewModel.glassEffectEnabled ? NativeTheme.accent : NativeTheme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(showGlassPopover ? NativeTheme.accentSoft : Color.clear)
                        )
                }
                .buttonStyle(PlainButtonStyle())
                .help("快速调节毛玻璃透明度")
                .popover(isPresented: $showGlassPopover, arrowEdge: .bottom) {
                    quickGlassPopover
                        .environment(\.glassAppearance, viewModel.glassAppearance)
                }

                Button(action: { viewModel.showSettingsSheet = true }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PlainButtonStyle())
                .help("偏好设置")
            }
            .frame(height: 26)
            .padding(.horizontal, 12)
            .padding(.top, 8)

            // Brand header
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
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 2)
            .padding(.bottom, 8)

            VStack(spacing: 3) {
                ForEach(SidebarTab.allCases) { tab in
                    let selected = (viewModel.selectedTab == tab)
                    Button(action: { viewModel.selectedTab = tab }) {
                        HStack(spacing: 9) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 18)
                            Text(tab.title)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                            Spacer()
                        }
                        .foregroundColor(selected ? NativeTheme.accent : NativeTheme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? NativeTheme.accentSoft : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(selected ? Color.white.opacity(0.14) : Color.clear, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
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

    private var quickGlassPopover: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("毛玻璃特效")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                Text("\(viewModel.glassAppearance.effectivePercent)%")
                    .font(NativeTheme.monospacedDigit(size: 11, weight: .semibold))
                    .foregroundColor(NativeTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(NativeTheme.accentSoft)
                    )
            }

            Toggle(
                "启用窗口透明模糊",
                isOn: Binding(
                    get: { viewModel.glassEffectEnabled },
                    set: { viewModel.setGlassEffectEnabled($0) }
                )
            )
            .toggleStyle(CheckboxToggleStyle())
            .font(.system(size: 12))

            VStack(spacing: 3) {
                Slider(
                    value: Binding(
                        get: { viewModel.glassTransparencyPercent },
                        set: { viewModel.setGlassTransparency($0) }
                    ),
                    in: 0...100,
                    step: 1
                )

                HStack {
                    Text("0% 实色")
                    Spacer()
                    Text("65%")
                    Spacer()
                    Text("100% 极透")
                }
                .font(NativeTheme.monospacedDigit(size: 10))
                .foregroundColor(NativeTheme.tertiaryText)
            }
        }
        .padding(12)
        .frame(width: 236)
        .background(GlassSurfaceBackground(role: .popover))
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
        case .largeFiles:
            LargeFilesView(viewModel: viewModel)
        case .duplicates:
            DuplicatesView(viewModel: viewModel)
        case .apps:
            AppsManagerView(viewModel: viewModel)
        case .history:
            CleanHistoryView(viewModel: viewModel)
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
