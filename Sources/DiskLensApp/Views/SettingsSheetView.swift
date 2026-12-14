import SwiftUI

struct SettingsSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("DiskLens 偏好设置")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Spacer()
                Button("完成") {
                    viewModel.activeSheet = nil
                }
                .buttonStyle(PrimaryAccentButtonStyle())
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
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
            .styleACard(padding: 14)

            VStack(alignment: .leading, spacing: 10) {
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
            .styleACard(padding: 14)

            VStack(alignment: .leading, spacing: 8) {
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
            .styleACard(padding: 14)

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
        .padding(20)
        .frame(width: 460)
        .background(NativeTheme.canvas)
    }
}
