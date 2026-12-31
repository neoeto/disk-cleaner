import CleanerKit
import DiskCore
import SwiftUI

struct SmartCleanView: View {
    @ObservedObject var viewModel: AppViewModel

    private let primaryCategories: [CleanCategoryID] = [
        .appAndBrowserCaches,
        .logsAndReports,
        .mailAndMessaging,
        .trashAndOldInstallers
    ]

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            GlassDivider()

            if viewModel.isScanningJunk {
                VStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                    Text("正在检查缓存、日志与过期安装包...")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.junkCandidates.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: viewModel.hasCompletedJunkScan ? "checkmark.circle" : "sparkles")
                        .font(.system(size: 36, weight: .light))
                        .foregroundColor(viewModel.hasCompletedJunkScan ? NativeTheme.safeGreen : NativeTheme.accent)
                    Text(viewModel.hasCompletedJunkScan ? "系统当前非常干净，未发现可清理项" : "智能清理扫描")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("自动检测浏览器缓存、系统运行日志、邮件附件缓存、废纸篓与超过 30 天的旧安装包")
                        .font(.system(size: 12))
                        .foregroundColor(NativeTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Button(viewModel.hasCompletedJunkScan ? "重新扫描" : "开始智能扫描") {
                        viewModel.scanJunk()
                    }
                    .buttonStyle(PrimaryAccentButtonStyle())
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(primaryCategories, id: \.self) { category in
                            let items = viewModel.junkCandidates.filter { $0.category == category }
                            if !items.isEmpty {
                                categoryCard(category: category, items: items)
                            }
                        }

                        // Collapsed Advanced Developer Caches
                        let devItems = viewModel.junkCandidates.filter { $0.category == .advancedDeveloper }
                        if !devItems.isEmpty {
                            advancedDeveloperCard(items: devItems)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(Color.clear)
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("智能清理")
                    .font(.system(size: 14, weight: .semibold))
                Text("仅展示可安全处理的缓存、日志与旧安装包，自动保护个人文稿与系统核心")
                    .font(.system(size: 11.5))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            Spacer()
            if !viewModel.junkCandidates.isEmpty {
                Button("一键勾选全部安全项") {
                    viewModel.selectAllSafeJunk()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            if viewModel.hasCompletedJunkScan {
                Button(action: { viewModel.scanJunk() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("重新扫描")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(viewModel.isScanningJunk)
            } else {
                Button(action: { viewModel.scanJunk() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                        Text("开始扫描")
                    }
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                .disabled(viewModel.isScanningJunk)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(GlassSurfaceBackground(role: .headerBar))
    }

    private func categoryCard(category: CleanCategoryID, items: [CleanCandidate]) -> some View {
        let total = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let risk = items.first?.riskLevel ?? .safe

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(category.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)
                Text(risk.displayName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(NativeTheme.riskColor(risk))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(NativeTheme.riskBackground(risk))
                    )
                Spacer()
                Text(ByteFormatting.format(total))
                    .font(NativeTheme.monospacedDigit(size: 13, weight: .bold))
                    .foregroundColor(NativeTheme.primaryText)
            }

            Text(category.description)
                .font(.system(size: 11.5))
                .foregroundColor(NativeTheme.secondaryText)

            GlassDivider()

            VStack(spacing: 4) {
                ForEach(items) { item in
                    candidateRow(item)
                }
            }
        }
        .styleACard(padding: 12)
    }

    private func advancedDeveloperCard(items: [CleanCandidate]) -> some View {
        let total = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: { viewModel.showAdvancedDeveloperClean.toggle() }) {
                    HStack(spacing: 8) {
                        Image(systemName: viewModel.showAdvancedDeveloperClean ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(NativeTheme.tertiaryText)
                            .frame(width: 12)
                        Text(CleanCategoryID.advancedDeveloper.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(NativeTheme.primaryText)
                        Text("发现 \(ByteFormatting.format(total))")
                            .font(NativeTheme.monospacedDigit(size: 11.5))
                            .foregroundColor(NativeTheme.secondaryText)
                    }
                }
                .buttonStyle(PlainButtonStyle())

                Spacer()

                Button(action: {
                    viewModel.selectedTab = .developerClean
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal")
                            .font(.system(size: 11))
                        Text("前往开发者清理 →")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            if viewModel.showAdvancedDeveloperClean {
                GlassDivider()
                VStack(spacing: 4) {
                    ForEach(items) { item in
                        candidateRow(item)
                    }
                }
            }
        }
        .styleACard(padding: 12)
    }

    private func candidateRow(_ item: CleanCandidate) -> some View {
        let checked = viewModel.isCollected(candidate: item)
        return HStack(spacing: 10) {
            Button(action: { viewModel.toggleCollector(candidate: item) }) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15))
                    .foregroundColor(checked ? NativeTheme.accent : NativeTheme.tertiaryText)
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                Text("\(item.subtitle) · \(item.itemCount) 项")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
            }

            Spacer()

            Button(action: { viewModel.inspectWithAI(candidate: item) }) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.accent)
            }
            .buttonStyle(PlainButtonStyle())
            .help("AI 解读此目录的作用与删除建议")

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
}
