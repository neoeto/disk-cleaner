import DiskCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Full Disk Access Banner
                fdaBanner

                // Volume Overview Cards
                ForEach(viewModel.volumes) { volume in
                    volumeCard(volume)
                }

                // Quick Actions (2x2 grid, macOS 11 compatible)
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        quickActionCard(
                            icon: "chart.pie",
                            iconColor: NativeTheme.accent,
                            iconBg: NativeTheme.accentSoft,
                            title: "扫描磁盘空间",
                            subtitle: "通过旭日图与矩形树图双视角定位大体积文件夹。",
                            buttonTitle: "开始扫描",
                            isPrimary: true
                        ) {
                            let url = viewModel.primaryVolume?.mountURL ?? viewModel.selectedScanURL
                            viewModel.startScan(url: url)
                        }

                        quickActionCard(
                            icon: "sparkles",
                            iconColor: NativeTheme.safeGreen,
                            iconBg: NativeTheme.safeGreenBg,
                            title: "智能清理扫描",
                            subtitle: "自动发现浏览器缓存、系统日志与过期安装包，安全可撤回。",
                            buttonTitle: "扫描垃圾",
                            isPrimary: false
                        ) {
                            viewModel.selectedTab = .smartClean
                            viewModel.scanJunk()
                        }
                    }

                    HStack(spacing: 10) {
                        quickActionCard(
                            icon: "terminal",
                            iconColor: Color(red: 0.49, green: 0.36, blue: 0.96),
                            iconBg: Color(red: 0.49, green: 0.36, blue: 0.96).opacity(0.15),
                            title: "开发者清理模式",
                            subtitle: "精细管理 Xcode、包管理器缓存、休眠代码库构建产物与本地 AI 模型。",
                            buttonTitle: "进入开发者清理",
                            isPrimary: false
                        ) {
                            viewModel.selectedTab = .developerClean
                            if viewModel.developerScanResult == nil && !viewModel.isScanningDeveloper {
                                viewModel.startDeveloperScan()
                            }
                        }

                        quickActionCard(
                            icon: "square.grid.2x2",
                            iconColor: NativeTheme.warnAmber,
                            iconBg: NativeTheme.warnAmberBg,
                            title: "应用卸载与残留",
                            subtitle: "统计应用真实总占盘，清理已移除应用的孤儿残留文件。",
                            buttonTitle: "扫描应用",
                            isPrimary: false
                        ) {
                            viewModel.selectedTab = .apps
                            viewModel.scanApps()
                        }
                    }
                }

                // Cumulative Stats
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("累计安全释放空间")
                            .font(.system(size: 11.5))
                            .foregroundColor(NativeTheme.secondaryText)
                        Text(ByteFormatting.format(viewModel.totalHistoryBytesFreed))
                            .font(NativeTheme.monospacedDigit(size: 19, weight: .bold))
                            .foregroundColor(NativeTheme.primaryText)
                    }
                    Spacer()
                    Button("查看清理记录") {
                        viewModel.selectedTab = .history
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .styleACard(padding: 12)
            }
            .padding(12)
        }
        .background(Color.clear)
    }

    private var fdaBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: viewModel.hasFullDiskAccess ? "checkmark.shield" : "exclamationmark.shield")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(viewModel.hasFullDiskAccess ? NativeTheme.safeGreen : NativeTheme.warnAmber)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(viewModel.hasFullDiskAccess ? NativeTheme.safeGreenBg : NativeTheme.warnAmberBg)
                )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(viewModel.hasFullDiskAccess ? "已获得完全磁盘访问权限" : "建议授予「完全磁盘访问权限」")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Text(viewModel.hasFullDiskAccess
                     ? "可完整分析 ~/Library 缓存、废纸篓与全盘宗卷占用。"
                     : viewModel.fdaSettingsHint)
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.secondaryText)
            }

            Spacer()

            if viewModel.hasFullDiskAccess {
                Text("权限就绪")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(NativeTheme.safeGreen)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(NativeTheme.safeGreenBg)
                    )
            } else {
                Button("刷新检测") {
                    viewModel.checkPermissions()
                }
                .buttonStyle(SecondaryButtonStyle())

                Button("前往设置授权") {
                    viewModel.openFDASettings()
                }
                .buttonStyle(PrimaryAccentButtonStyle())
            }
        }
        .styleACard(padding: 10)
    }

    private func volumeCard(_ volume: VolumeInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(NativeTheme.accentSoft)
                            .frame(width: 36, height: 36)
                        Image(systemName: volume.isRemovable ? "externaldrive" : "internaldrive")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(NativeTheme.accent)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(volume.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("\(volume.mountURL.path) · \(volume.fileSystemType)")
                            .font(.system(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(ByteFormatting.format(volume.availableBytes)) 可用")
                        .font(NativeTheme.monospacedDigit(size: 15, weight: .bold))
                        .foregroundColor(NativeTheme.accent)
                    Text("总容量 \(ByteFormatting.format(volume.totalBytes))")
                        .font(NativeTheme.monospacedDigit(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
            }

            // Capacity bar
            GeometryReader { geo in
                let totalW = max(1, geo.size.width)
                let usedW = totalW * CGFloat(volume.usedFraction)
                let purgeFrac = volume.totalBytes > 0
                    ? min(1.0 - volume.usedFraction, Double(volume.purgeableBytes) / Double(volume.totalBytes))
                    : 0
                let purgeW = totalW * CGFloat(max(0, purgeFrac))

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(NativeTheme.glassSubSurface)
                    HStack(spacing: 1) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [
                                        NativeTheme.accent,
                                        Color(red: 0.22, green: 0.74, blue: 0.97)
                                    ]),
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, usedW))
                        if purgeW > 2 {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(NativeTheme.warnAmber.opacity(0.85))
                                .frame(width: purgeW)
                        }
                    }
                    .padding(2)
                }
            }
            .frame(height: 13)

            HStack(spacing: 14) {
                legendDot(color: NativeTheme.accent, label: "已用空间 \(ByteFormatting.format(volume.usedBytes))")
                if volume.purgeableBytes > 0 {
                    legendDot(color: NativeTheme.warnAmber, label: "系统可清除 (Purgeable) \(ByteFormatting.format(volume.purgeableBytes))")
                }
                Spacer()
                Button("分析此宗卷") {
                    viewModel.startScan(url: volume.mountURL)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .styleACard(padding: 13)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7.5, height: 7.5)
            Text(label)
                .font(NativeTheme.monospacedDigit(size: 11))
                .foregroundColor(NativeTheme.secondaryText)
        }
    }

    private func quickActionCard(
        icon: String,
        iconColor: Color,
        iconBg: Color,
        title: String,
        subtitle: String,
        buttonTitle: String,
        isPrimary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(iconBg)
                        .frame(width: 28, height: 28)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(iconColor)
                }
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
            }
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundColor(NativeTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            HStack {
                Spacer()
                if isPrimary {
                    Button(buttonTitle, action: action)
                        .buttonStyle(PrimaryAccentButtonStyle())
                } else {
                    Button(buttonTitle, action: action)
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .styleACard(padding: 11)
    }
}
