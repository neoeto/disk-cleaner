import CleanerKit
import DiskCore
import SwiftUI

struct UpdateSheetView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let release = viewModel.availableUpdate {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(NativeTheme.accentSoft)
                            .frame(width: 42, height: 42)
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(NativeTheme.accent)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("发现新版本 \(release.tagName)")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        HStack(spacing: 6) {
                            Text("当前 v\(viewModel.currentAppVersion) → \(release.tagName)")
                                .font(NativeTheme.monospacedDigit(size: 12))
                                .foregroundColor(NativeTheme.secondaryText)
                            if let pubDate = release.publishedAt {
                                Text("· 发布于 \(Self.dateFormatter.string(from: pubDate))")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(NativeTheme.tertiaryText)
                            }
                        }
                    }
                    Spacer()
                }

                GlassDivider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("更新说明")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(NativeTheme.secondaryText)

                    ScrollView {
                        Text(release.releaseNotes.isEmpty ? "包含性能优化与问题修复。" : release.releaseNotes)
                            .font(.system(size: 12))
                            .foregroundColor(NativeTheme.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(height: 150)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(NativeTheme.glassBorder, lineWidth: 1)
                    )
                }

                UpdateInstallProgressSection(
                    progressStore: viewModel.updateProgressStore,
                    isInstalling: viewModel.isInstallingUpdate
                )

                if let err = viewModel.updateErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundColor(NativeTheme.dangerRed)
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundColor(NativeTheme.dangerRed)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(NativeTheme.dangerRedBg)
                    )
                }

                HStack {
                    Button("跳过此版本") {
                        viewModel.skipAvailableUpdate()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isInstallingUpdate)

                    Spacer()

                    Button("稍后") {
                        viewModel.activeSheet = nil
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isInstallingUpdate)

                    Button("浏览器查看") {
                        viewModel.openReleasePageInBrowser()
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button(viewModel.isInstallingUpdate ? "正在更新..." : "下载并更新") {
                        viewModel.downloadAndInstallUpdate()
                    }
                    .buttonStyle(PrimaryAccentButtonStyle())
                    .disabled(viewModel.isInstallingUpdate || (release.zipAsset == nil && release.dmgAsset == nil))
                }
            } else {
                VStack(spacing: 12) {
                    Text("当前已是最新版本 (v\(viewModel.currentAppVersion))")
                        .font(.system(size: 14, weight: .semibold))
                    Button("关闭") {
                        viewModel.activeSheet = nil
                    }
                    .buttonStyle(PrimaryAccentButtonStyle())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }
        }
        .padding(16)
        .frame(width: 470)
        .background(GlassSurfaceBackground(role: .modalSheet))
        .background(GlassSheetWindowConfigurator())
    }
}

private struct UpdateInstallProgressSection: View {
    @ObservedObject var progressStore: UpdateProgressStore
    let isInstalling: Bool

    var body: some View {
        if isInstalling || progressStore.installStatus != nil {
            VStack(alignment: .leading, spacing: 6) {
                if isInstalling {
                    ProgressView(value: progressStore.progress)
                }
                if let status = progressStore.installStatus {
                    Text(status)
                        .font(NativeTheme.monospacedDigit(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NativeTheme.accentSoft)
            )
        }
    }
}
