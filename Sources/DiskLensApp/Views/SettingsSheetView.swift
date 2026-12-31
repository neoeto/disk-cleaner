import CleanerKit
import SwiftUI

struct SettingsSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var aiViewModel: AIAdvisorViewModel

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.aiViewModel = viewModel.aiAdvisor
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    private let transparencyPresets: [Int] = [0, 40, 65, 85, 100]

    var body: some View {
        VStack(spacing: 0) {
            // Header bar matching other content views
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("设置")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                    Text("配置 AI 文件顾问、毛玻璃外观、菜单栏监控、自动更新与系统权限")
                        .font(.system(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Spacer()
                Text("v\(viewModel.currentAppVersion) · macOS 11.0+")
                    .font(NativeTheme.monospacedDigit(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                Button("GitHub Releases") {
                    viewModel.openReleasePageInBrowser()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(GlassSurfaceBackground(role: .headerBar))

            GlassDivider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    // AI File Advisor Configuration Card
                    aiAdvisorSettingsCard

                    // Frosted Glass & Appearance Card
                    appearanceGlassCard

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
                }
                .padding(12)
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.clear)
    }

    private var aiAdvisorSettingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(NativeTheme.accent)
                    Text("AI 文件顾问（OpenAI 兼容协议）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(NativeTheme.primaryText)
                }
                Spacer()
                Text(aiViewModel.isAIConfigured ? "已就绪" : "未配置")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(aiViewModel.isAIConfigured ? NativeTheme.safeGreen : NativeTheme.tertiaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(aiViewModel.isAIConfigured ? NativeTheme.safeGreenBg : NativeTheme.glassSubSurface)
                    )
            }

            // Provider preset selector
            HStack(spacing: 5) {
                ForEach(AIProviderPreset.allCases) { preset in
                    let selected = aiViewModel.providerPreset == preset
                    Button(preset.displayName) {
                        aiViewModel.providerPreset = preset
                    }
                    .buttonStyle(PlainButtonStyle())
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundColor(selected ? .white : NativeTheme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selected ? NativeTheme.accent : NativeTheme.glassSubSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(selected ? Color.clear : NativeTheme.glassBorder, lineWidth: 1)
                    )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Base URL")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 62, alignment: .leading)
                    TextField("例如 https://api.deepseek.com/v1", text: $aiViewModel.baseURL)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .font(.system(size: 11.5))
                }

                if let endpoint = aiViewModel.resolvedEndpointPreview {
                    HStack(spacing: 8) {
                        Spacer()
                            .frame(width: 62)
                        Text("实际接口：\(endpoint)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(NativeTheme.tertiaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                HStack(spacing: 8) {
                    Text("模型名称")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 62, alignment: .leading)
                    TextField("例如 deepseek-chat / gpt-4o-mini", text: $aiViewModel.model)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .font(.system(size: 11.5))
                }

                HStack(spacing: 8) {
                    Text("API Key")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 62, alignment: .leading)
                    SecureField(
                        aiViewModel.providerPreset.requiresAPIKey
                            ? "输入 API Key（将加密存入 macOS 钥匙串）"
                            : "本地或免密接口可留空",
                        text: $aiViewModel.apiKeyInput,
                        onCommit: { aiViewModel.saveAPIKeyToKeychain() }
                    )
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .font(.system(size: 11.5))

                    Button("保存") {
                        aiViewModel.saveAPIKeyToKeychain()
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    if aiViewModel.hasSavedAPIKey {
                        Button("清除") {
                            aiViewModel.clearAPIKeyFromKeychain()
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }

                HStack(spacing: 8) {
                    Text("代理地址")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .frame(width: 62, alignment: .leading)
                    TextField("可选，如 http://127.0.0.1:7890（留空跟随系统网络）", text: $aiViewModel.proxyURL)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .font(.system(size: 11.5))
                }
            }

            if let saveMsg = aiViewModel.keySaveFeedback {
                Text(saveMsg)
                    .font(.system(size: 10.5))
                    .foregroundColor(NativeTheme.safeGreen)
            }

            HStack(spacing: 8) {
                if aiViewModel.providerPreset != .custom {
                    Button("恢复默认地址") {
                        aiViewModel.resetCurrentPresetDefaults()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }

                Spacer()

                if aiViewModel.isTestingConnection {
                    ProgressView()
                        .scaleEffect(0.65)
                }

                Button("测试连接") {
                    aiViewModel.testConnection()
                }
                .buttonStyle(PrimaryAccentButtonStyle())
                .disabled(aiViewModel.isTestingConnection)
            }

            if let testMsg = aiViewModel.connectionTestMessage {
                Text(testMsg)
                    .font(.system(size: 11))
                    .foregroundColor(aiViewModel.connectionTestSucceeded ? NativeTheme.safeGreen : NativeTheme.dangerRed)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("隐私说明：仅发送脱敏后的路径（用户名替换为 ~）与目录结构元数据，绝不读取或上传任何文件内容；未配置 AI 时仍可使用内置 macOS 目录本地知识库。")
                .font(.system(size: 10.5))
                .foregroundColor(NativeTheme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .styleACard(padding: 11)
    }

    private var appearanceGlassCard: some View {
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

            if viewModel.glassEffectEnabled {
                GlassDivider()
                    .padding(.vertical, 2)

                backdropPreferenceSection
            } else {
                Text("开启毛玻璃特效后，可自定义多种纯色随机色块底色。")
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
            }
        }
        .styleACard(padding: 11)
    }

    private var backdropPreferenceSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("毛玻璃背景底色")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)

                Text(viewModel.glassBackdropPreset.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(NativeTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(NativeTheme.accentSoft)
                    )

                Spacer()

                if viewModel.glassBackdropPreset != .none {
                    Button(action: { viewModel.randomizeGlassBackdrop() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "shuffle")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("随机换一版")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(NativeTheme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(NativeTheme.glassSubSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(NativeTheme.glassBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("重新随机排布当前纯色色块位置与大小")
                }
            }

            // Pure desktop option
            let isNoneSelected = viewModel.glassBackdropPreset == .none
            Button(action: { viewModel.glassBackdropPreset = .none }) {
                HStack(spacing: 7) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 11.5))
                        .foregroundColor(isNoneSelected ? NativeTheme.accent : NativeTheme.secondaryText)
                    Text("纯透视（不叠加底色，仅透视桌面壁纸）")
                        .font(.system(size: 11.5, weight: isNoneSelected ? .semibold : .regular))
                        .foregroundColor(isNoneSelected ? NativeTheme.accent : NativeTheme.primaryText)
                    Spacer()
                    if isNoneSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(NativeTheme.accent)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isNoneSelected ? NativeTheme.accentSoft : NativeTheme.glassSubSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(isNoneSelected ? NativeTheme.accent : NativeTheme.glassBorder, lineWidth: isNoneSelected ? 1.2 : 1)
                )
            }
            .buttonStyle(PlainButtonStyle())

            Text("几何纯色拼块（4 套）")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(NativeTheme.secondaryText)

            HStack(spacing: 6) {
                ForEach(GlassBackdropPreset.geometricPresets) { preset in
                    backdropSwatchCard(preset)
                }
            }

            Text("柔焦弥散色块（4 套）")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(NativeTheme.secondaryText)

            HStack(spacing: 6) {
                ForEach(GlassBackdropPreset.diffusedPresets) { preset in
                    backdropSwatchCard(preset)
                }
            }
        }
    }

    private func backdropSwatchCard(_ preset: GlassBackdropPreset) -> some View {
        let selected = viewModel.glassBackdropPreset == preset
        return Button(action: { viewModel.glassBackdropPreset = preset }) {
            VStack(spacing: 4) {
                backdropMiniPreview(preset)
                    .frame(height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                    )

                Text(preset.title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .foregroundColor(selected ? NativeTheme.accent : NativeTheme.primaryText)
                    .lineLimit(1)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? NativeTheme.accentSoft : NativeTheme.glassSubSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? NativeTheme.accent : NativeTheme.glassBorder, lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
        .help(preset.subtitle)
    }

    private func backdropMiniPreview(_ preset: GlassBackdropPreset) -> some View {
        let cols = preset.colors
        return GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.18)
                if preset.kind == .geometricBlocks {
                    if cols.count >= 4 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(cols[0])
                            .frame(width: geo.size.width * 0.56, height: geo.size.height * 0.8)
                            .rotationEffect(.degrees(-12))
                            .position(x: geo.size.width * 0.24, y: geo.size.height * 0.45)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(cols[1])
                            .frame(width: geo.size.width * 0.48, height: geo.size.height * 0.72)
                            .rotationEffect(.degrees(14))
                            .position(x: geo.size.width * 0.62, y: geo.size.height * 0.35)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(cols[2])
                            .frame(width: geo.size.width * 0.45, height: geo.size.height * 0.65)
                            .rotationEffect(.degrees(-8))
                            .position(x: geo.size.width * 0.82, y: geo.size.height * 0.75)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(cols[3])
                            .frame(width: geo.size.width * 0.38, height: geo.size.height * 0.55)
                            .rotationEffect(.degrees(18))
                            .position(x: geo.size.width * 0.42, y: geo.size.height * 0.78)
                    }
                } else {
                    if cols.count >= 4 {
                        Circle()
                            .fill(cols[0])
                            .frame(width: geo.size.width * 0.65, height: geo.size.width * 0.65)
                            .position(x: geo.size.width * 0.22, y: geo.size.height * 0.32)
                        Circle()
                            .fill(cols[1])
                            .frame(width: geo.size.width * 0.68, height: geo.size.width * 0.68)
                            .position(x: geo.size.width * 0.76, y: geo.size.height * 0.28)
                        Circle()
                            .fill(cols[2])
                            .frame(width: geo.size.width * 0.62, height: geo.size.width * 0.62)
                            .position(x: geo.size.width * 0.48, y: geo.size.height * 0.82)
                        Circle()
                            .fill(cols[3])
                            .frame(width: geo.size.width * 0.52, height: geo.size.width * 0.52)
                            .position(x: geo.size.width * 0.86, y: geo.size.height * 0.78)
                    }
                }
            }
            .blur(radius: preset.kind == .geometricBlocks ? 1.8 : 6.0)
        }
    }
}
