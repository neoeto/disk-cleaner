import CleanerKit
import DiskCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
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
        .frame(minWidth: 1040, minHeight: 680)
        .sheet(item: $viewModel.activeSheet) { sheet in
            switch sheet {
            case .cleanConfirmation:
                CleanConfirmationSheet(viewModel: viewModel)
            case .settings:
                SettingsSheetView(viewModel: viewModel)
            case .update:
                UpdateSheetView(viewModel: viewModel)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(NativeTheme.accent)
                Text("DiskLens")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                Button(action: { viewModel.showSettingsSheet = true }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("偏好设置")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ForEach(SidebarTab.allCases) { tab in
                let selected = (viewModel.selectedTab == tab)
                Button(action: { viewModel.selectedTab = tab }) {
                    HStack(spacing: 9) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 13.5, weight: .medium))
                            .frame(width: 18)
                        Text(tab.title)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        Spacer()
                    }
                    .foregroundColor(selected ? NativeTheme.accent : NativeTheme.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? NativeTheme.accentSoft : Color.clear)
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .padding(.horizontal, 10)
            }

            Spacer()

            if let volume = viewModel.primaryVolume {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(volume.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int(volume.usedFraction * 100))%")
                            .font(NativeTheme.monospacedDigit(size: 11))
                            .foregroundColor(NativeTheme.secondaryText)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(NativeTheme.hairline)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(NativeTheme.accent)
                                .frame(width: max(4, geo.size.width * CGFloat(volume.usedFraction)))
                        }
                    }
                    .frame(height: 6)

                    HStack {
                        Text("已用 \(ByteFormatting.format(volume.usedBytes))")
                        Spacer()
                        Text("剩 \(ByteFormatting.format(volume.availableBytes))")
                    }
                    .font(NativeTheme.monospacedDigit(size: 10.5))
                    .foregroundColor(NativeTheme.tertiaryText)
                }
                .styleACard(padding: 10)
                .padding(12)
            }
        }
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .background(VisualEffectView(material: .sidebar, blendingMode: .behindWindow))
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
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(NativeTheme.safeGreenBg)
    }

    private func updateAvailableBanner(_ release: CleanerKit.ReleaseUpdateInfo) -> some View {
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
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(NativeTheme.accentSoft)
    }
}
