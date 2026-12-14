import SwiftUI

struct SettingsSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    private let transparencyPresets: [Int] = [0, 40, 65, 85, 100]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("DiskLens 偏好设置")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                Button("完成") {
                    viewModel.activeSheet = nil
                }
                .buttonStyle(PrimaryAccentButtonStyle())
            }

            GlassDivider()

            // Frosted Glass & Appearance Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("外观与毛玻璃特效")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Spacer()
                    Text("\(viewModel.glassAppearance.effectivePercent)%")
                        .font(NativeTheme.monospacedDigit(size: 11.5, weight: .semibold))
                        .foregroundColor(NativeTheme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(NativeTheme.accentSoft)
                        )
                }

                Toggle(
                    "在全应用界面启用毛玻璃透视效果",
                    isOn: Binding(
                        get: { viewModel.glassEffectEnabled },
                        set: { viewModel.setGlassEffectEnabled($0) }
                    )
                )
                .toggleStyle(CheckboxToggleStyle())
                .font(.system(size: 12.5))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("毛玻璃透明度百分比")
                            .font(.system(size: 12))
                            .foregroundColor(NativeTheme.secondaryText)
                        Spacer()
                        Text("实时生效")
                            .font(.system(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }

                    Slider(
                        value: Binding(
                            get: { viewModel.glassTransparencyPercent },
                            set: { viewModel.setGlassTransparency($0) }
                        ),
                        in: 0...100,
                        step: 1
                    )

                    HStack {
                        Text("实色 0%")
                        Spacer()
                        Text("均衡 65%")
                        Spacer()
                        Text("极透 100%")
                    }
                    .font(NativeTheme.monospacedDigit(size: 10.5))
                    .foregroundColor(NativeTheme.tertiaryText)
                }

                HStack(spacing: 6) {
                    ForEach(transparencyPresets, id: \.self) { preset in
                        let isSelected = viewModel.glassAppearance.effectivePercent == preset
                        Button(preset == 0 ? "0% 实色" : "\(preset)%") {
                            viewModel.setGlassTransparency(Double(preset))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .font(NativeTheme.monospacedDigit(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? .white : NativeTheme.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? NativeTheme.accent : NativeTheme.glassSubSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isSelected ? Color.clear : NativeTheme.glassBorder, lineWidth: 1)
                        )
                    }
                }

                Text("基于 macOS 原生 NSVisualEffectView 构建，向下兼容 macOS 11.0+。")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
            }
            .styleACard(padding: 11)

            VStack(alignment: .leading, spacing: 8) {
                Text("菜单栏空间监控")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)

                Toggle("在顶部菜单栏显示磁盘剩余空间", isOn: $viewModel.showMenuBarMonitor)
                    .toggleStyle(CheckboxToggleStyle())
                    .font(.system(size: 12.5))

                HStack {
                    Text("低空间提醒阈值")
                        .font(.system(size: 12.5))
                        .foregroundColor(NativeTheme.secondaryText)
                    Spacer()
                    Picker("", selection: $viewModel.lowSpaceThresholdGB) {
                        Text("10 GB").tag(10)
                        Text("20 GB").tag(20)
                        Text("30 GB").tag(30)
                        Text("50 GB").tag(50)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .frame(width: 220)
                }
            }
            .styleACard(padding: 11)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("自动更新（GitHub Releases）")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("v\(viewModel.currentAppVersion)")
                        .font(NativeTheme.monospacedDigit(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }

                Toggle("启动时自动检查 neoeto/disk-cleaner 新版本", isOn: $viewModel.autoCheckUpdates)
                    .toggleStyle(CheckboxToggleStyle())
                    .font(.system(size: 12.5))

                HStack(spacing: 8) {
                    if let last = viewModel.lastUpdateCheckDate {
                        Text("上次检查：\(Self.dateFormatter.string(from: last))")
                            .font(.system(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    } else {
                        Text("尚未检查过更新")
                            .font(.system(size: 11))
                            .foregroundColor(NativeTheme.tertiaryText)
                    }
                    Spacer()
                    if viewModel.isCheckingUpdates {
                        ProgressView()
                            .scaleEffect(0.65)
                    }
                    Button("立即检查更新") {
                        viewModel.checkForUpdates(userInitiated: true)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isCheckingUpdates)
                }

                if let status = viewModel.updateStatusMessage {
                    Text(status)
                        .font(.system(size: 11.5))
                        .foregroundColor(viewModel.availableUpdate != nil ? NativeTheme.accent : NativeTheme.secondaryText)
                }
            }
            .styleACard(padding: 11)

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("系统权限")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(viewModel.hasFullDiskAccess ? "已授权完全磁盘访问" : "尚未授权")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(viewModel.hasFullDiskAccess ? NativeTheme.safeGreen : NativeTheme.warnAmber)
                }
                Text(viewModel.fdaSettingsHint)
                    .font(.system(size: 11.5))
                    .foregroundColor(NativeTheme.secondaryText)
                HStack {
                    Button("刷新权限状态") {
                        viewModel.checkPermissions()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Button("打开系统设置") {
                        viewModel.openFDASettings()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .styleACard(padding: 11)

            HStack {
                Text("DiskLens v\(viewModel.currentAppVersion) · 向下兼容 macOS 11.0+")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                Spacer()
                Button("GitHub Releases") {
                    viewModel.openReleasePageInBrowser()
                }
                .buttonStyle(PlainButtonStyle())
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.accent)
            }
        }
        .padding(16)
        .frame(width: 470)
        .background(GlassSurfaceBackground(role: .modalSheet))
        .background(GlassSheetWindowConfigurator())
    }
}
