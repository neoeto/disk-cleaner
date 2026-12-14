import AppKit
import CleanerKit
import SwiftUI

enum GlassBackdropKind: String {
    case none
    case geometricBlocks
    case diffusedBlobs
}

enum GlassBackdropPreset: String, CaseIterable, Identifiable {
    case none

    // 几何纯色拼块 (4套)
    case bauhausBlocks
    case nordicBlocks
    case sunsetBlocks
    case morandiBlocks

    // 柔焦弥散色块 (4套)
    case duskGlow
    case sonomaLagoon
    case auroraForest
    case pastelMist

    var id: String { rawValue }

    var kind: GlassBackdropKind {
        switch self {
        case .none:
            return .none
        case .bauhausBlocks, .nordicBlocks, .sunsetBlocks, .morandiBlocks:
            return .geometricBlocks
        case .duskGlow, .sonomaLagoon, .auroraForest, .pastelMist:
            return .diffusedBlobs
        }
    }

    var title: String {
        switch self {
        case .none: return "纯透视"
        case .bauhausBlocks: return "包豪斯拼块"
        case .nordicBlocks: return "北欧冷调块"
        case .sunsetBlocks: return "落日几何块"
        case .morandiBlocks: return "莫兰迪色块"
        case .duskGlow: return "晚霞暮色"
        case .sonomaLagoon: return "湖光青岚"
        case .auroraForest: return "极光森屿"
        case .pastelMist: return "柔光奶杏"
        }
    }

    var subtitle: String {
        switch self {
        case .none: return "仅透视桌面壁纸"
        case .bauhausBlocks, .nordicBlocks, .sunsetBlocks, .morandiBlocks:
            return "多纯色随机几何拼块"
        case .duskGlow, .sonomaLagoon, .auroraForest, .pastelMist:
            return "多纯色随机柔焦弥散"
        }
    }

    var colors: [Color] {
        switch self {
        case .none:
            return []
        case .bauhausBlocks:
            return [
                Color(red: 0.15, green: 0.39, blue: 0.92),
                Color(red: 0.94, green: 0.27, blue: 0.27),
                Color(red: 0.96, green: 0.62, blue: 0.04),
                Color(red: 0.99, green: 0.90, blue: 0.54),
                Color(red: 0.31, green: 0.27, blue: 0.90)
            ]
        case .nordicBlocks:
            return [
                Color(red: 0.22, green: 0.74, blue: 0.97),
                Color(red: 0.39, green: 0.45, blue: 0.55),
                Color(red: 0.18, green: 0.83, blue: 0.75),
                Color(red: 0.20, green: 0.83, blue: 0.60),
                Color(red: 0.23, green: 0.51, blue: 0.96)
            ]
        case .sunsetBlocks:
            return [
                Color(red: 0.98, green: 0.44, blue: 0.52),
                Color(red: 0.98, green: 0.45, blue: 0.09),
                Color(red: 0.55, green: 0.36, blue: 0.96),
                Color(red: 0.93, green: 0.28, blue: 0.60),
                Color(red: 0.98, green: 0.75, blue: 0.14)
            ]
        case .morandiBlocks:
            return [
                Color(red: 0.85, green: 0.65, blue: 0.69),
                Color(red: 0.61, green: 0.69, blue: 0.53),
                Color(red: 0.56, green: 0.66, blue: 0.78),
                Color(red: 0.83, green: 0.71, blue: 0.60),
                Color(red: 0.65, green: 0.60, blue: 0.72)
            ]
        case .duskGlow:
            return [
                Color(red: 1.00, green: 0.46, blue: 0.36),
                Color(red: 0.55, green: 0.36, blue: 0.96),
                Color(red: 0.93, green: 0.28, blue: 0.60),
                Color(red: 0.23, green: 0.51, blue: 0.96)
            ]
        case .sonomaLagoon:
            return [
                Color(red: 0.18, green: 0.83, blue: 0.75),
                Color(red: 0.22, green: 0.74, blue: 0.97),
                Color(red: 0.15, green: 0.39, blue: 0.92),
                Color(red: 0.06, green: 0.73, blue: 0.51)
            ]
        case .auroraForest:
            return [
                Color(red: 0.06, green: 0.73, blue: 0.51),
                Color(red: 0.23, green: 0.51, blue: 0.96),
                Color(red: 0.39, green: 0.40, blue: 0.95),
                Color(red: 0.02, green: 0.71, blue: 0.83)
            ]
        case .pastelMist:
            return [
                Color(red: 0.99, green: 0.73, blue: 0.45),
                Color(red: 0.65, green: 0.55, blue: 0.98),
                Color(red: 0.49, green: 0.83, blue: 0.99),
                Color(red: 0.98, green: 0.66, blue: 0.83)
            ]
        }
    }

    static var geometricPresets: [GlassBackdropPreset] {
        [.bauhausBlocks, .nordicBlocks, .sunsetBlocks, .morandiBlocks]
    }

    static var diffusedPresets: [GlassBackdropPreset] {
        [.duskGlow, .sonomaLagoon, .auroraForest, .pastelMist]
    }
}

struct GlassAppearance: Equatable {
    let isEnabled: Bool
    let transparencyPercent: Double
    let backdropPreset: GlassBackdropPreset
    let backdropSeed: Int

    init(
        isEnabled: Bool,
        transparencyPercent: Double,
        backdropPreset: GlassBackdropPreset = .none,
        backdropSeed: Int = 42
    ) {
        self.isEnabled = isEnabled
        self.transparencyPercent = transparencyPercent
        self.backdropPreset = backdropPreset
        self.backdropSeed = backdropSeed
    }

    var effectivePercent: Int {
        isEnabled ? Int(round(min(100, max(0, transparencyPercent)))) : 0
    }

    var normalized: Double {
        isEnabled ? min(1.0, max(0.0, transparencyPercent / 100.0)) : 0.0
    }

    var isGlassActive: Bool {
        normalized > 0.001
    }

    var hasColorBackdrop: Bool {
        isGlassActive && backdropPreset != .none
    }

    var backdropIntensity: Double {
        isGlassActive ? (0.30 + normalized * 0.55) : 0.0
    }

    var canvasTintAlpha: Double {
        isGlassActive ? (0.92 - normalized * 0.78) : 1.0
    }

    var sidebarTintAlpha: Double {
        isGlassActive ? (0.95 - normalized * 0.71) : 1.0
    }

    var cardTintAlpha: Double {
        isGlassActive ? (0.97 - normalized * 0.69) : 1.0
    }

    var headerTintAlpha: Double {
        isGlassActive ? (0.95 - normalized * 0.65) : 1.0
    }

    var modalTintAlpha: Double {
        isGlassActive ? (0.96 - normalized * 0.58) : 1.0
    }

    var popoverTintAlpha: Double {
        isGlassActive ? (0.96 - normalized * 0.42) : 1.0
    }
}

private struct GlassAppearanceKey: EnvironmentKey {
    static let defaultValue = GlassAppearance(isEnabled: true, transparencyPercent: 65)
}

extension EnvironmentValues {
    var glassAppearance: GlassAppearance {
        get { self[GlassAppearanceKey.self] }
        set { self[GlassAppearanceKey.self] = newValue }
    }
}

enum NativeTheme {
    // MARK: - Style A Adaptive Colors (Light #F5F5F7 / Dark #1E1E1E)
    static let canvasNS = adaptiveNSColor(
        name: "DiskLensCanvas",
        light: NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0), // #F5F5F7
        dark: NSColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1.0)   // #1E1E1E
    )

    static let sidebarSolidNS = adaptiveNSColor(
        name: "DiskLensSidebarSolid",
        light: NSColor(srgbRed: 0.925, green: 0.925, blue: 0.937, alpha: 1.0), // #ECECEF
        dark: NSColor(srgbRed: 0.137, green: 0.137, blue: 0.149, alpha: 1.0)   // #232326
    )

    static let cardNS = adaptiveNSColor(
        name: "DiskLensCard",
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),       // #FFFFFF
        dark: NSColor(srgbRed: 0.165, green: 0.165, blue: 0.173, alpha: 1.0)   // #2A2A2C
    )

    static let hairlineNS = adaptiveNSColor(
        name: "DiskLensHairline",
        light: NSColor(srgbRed: 0.898, green: 0.898, blue: 0.918, alpha: 1.0), // #E5E5EA
        dark: NSColor(srgbRed: 0.227, green: 0.227, blue: 0.235, alpha: 1.0)   // #3A3A3C
    )

    // MARK: - Frosted Glass Adaptive Tint & Specular Tokens
    static let glassCanvasTintNS = adaptiveNSColor(
        name: "DiskLensGlassCanvasTint",
        light: NSColor(srgbRed: 0.957, green: 0.961, blue: 0.976, alpha: 1.0),
        dark: NSColor(srgbRed: 0.102, green: 0.106, blue: 0.125, alpha: 1.0)
    )

    static let glassSidebarTintNS = adaptiveNSColor(
        name: "DiskLensGlassSidebarTint",
        light: NSColor(srgbRed: 0.933, green: 0.941, blue: 0.965, alpha: 1.0),
        dark: NSColor(srgbRed: 0.118, green: 0.122, blue: 0.149, alpha: 1.0)
    )

    static let glassCardTintNS = adaptiveNSColor(
        name: "DiskLensGlassCardTint",
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0.173, green: 0.176, blue: 0.204, alpha: 1.0)
    )

    static let glassHeaderTintNS = adaptiveNSColor(
        name: "DiskLensGlassHeaderTint",
        light: NSColor(srgbRed: 0.973, green: 0.976, blue: 0.988, alpha: 1.0),
        dark: NSColor(srgbRed: 0.133, green: 0.137, blue: 0.165, alpha: 1.0)
    )

    static let glassModalTintNS = adaptiveNSColor(
        name: "DiskLensGlassModalTint",
        light: NSColor(srgbRed: 0.988, green: 0.988, blue: 1.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0.149, green: 0.153, blue: 0.180, alpha: 1.0)
    )

    static let glassSubSurfaceNS = adaptiveNSColor(
        name: "DiskLensGlassSubSurface",
        light: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.045),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.075)
    )

    static let glassBorderNS = adaptiveNSColor(
        name: "DiskLensGlassBorder",
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.72),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.16)
    )

    static let glassSpecularTopNS = adaptiveNSColor(
        name: "DiskLensGlassSpecularTop",
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.88),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24)
    )

    static let glassHairlineNS = adaptiveNSColor(
        name: "DiskLensGlassHairline",
        light: NSColor(srgbRed: 0.059, green: 0.090, blue: 0.165, alpha: 0.10),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.11)
    )

    static let accentNS = adaptiveNSColor(
        name: "DiskLensAccent",
        light: NSColor(srgbRed: 0.0, green: 0.478, blue: 1.0, alpha: 1.0),     // #007AFF
        dark: NSColor(srgbRed: 0.039, green: 0.518, blue: 1.0, alpha: 1.0)    // #0A84FF
    )

    static let safeGreenNS = adaptiveNSColor(
        name: "DiskLensSafeGreen",
        light: NSColor(srgbRed: 0.157, green: 0.655, blue: 0.271, alpha: 1.0), // #28A745
        dark: NSColor(srgbRed: 0.188, green: 0.820, blue: 0.345, alpha: 1.0)   // #30D158
    )

    static let warnAmberNS = adaptiveNSColor(
        name: "DiskLensWarnAmber",
        light: NSColor(srgbRed: 0.851, green: 0.467, blue: 0.024, alpha: 1.0),
        dark: NSColor(srgbRed: 1.0, green: 0.624, blue: 0.039, alpha: 1.0)
    )

    static let dangerRedNS = adaptiveNSColor(
        name: "DiskLensDangerRed",
        light: NSColor(srgbRed: 0.863, green: 0.149, blue: 0.149, alpha: 1.0),
        dark: NSColor(srgbRed: 1.0, green: 0.271, blue: 0.227, alpha: 1.0)
    )

    // macOS 11-safe `Color(_ nsColor:)` initializer (without `nsColor:` label)
    static let canvas = Color(canvasNS)
    static let sidebarSolid = Color(sidebarSolidNS)
    static let card = Color(cardNS)
    static let hairline = Color(hairlineNS)
    static let glassCanvasTint = Color(glassCanvasTintNS)
    static let glassSidebarTint = Color(glassSidebarTintNS)
    static let glassCardTint = Color(glassCardTintNS)
    static let glassHeaderTint = Color(glassHeaderTintNS)
    static let glassModalTint = Color(glassModalTintNS)
    static let glassSubSurface = Color(glassSubSurfaceNS)
    static let glassBorder = Color(glassBorderNS)
    static let glassSpecularTop = Color(glassSpecularTopNS)
    static let glassHairline = Color(glassHairlineNS)
    static let accent = Color(accentNS)
    static let accentSoft = Color(accentNS).opacity(0.16)
    static let safeGreen = Color(safeGreenNS)
    static let safeGreenBg = Color(safeGreenNS).opacity(0.15)
    static let warnAmber = Color(warnAmberNS)
    static let warnAmberBg = Color(warnAmberNS).opacity(0.17)
    static let dangerRed = Color(dangerRedNS)
    static let dangerRedBg = Color(dangerRedNS).opacity(0.15)
    static let primaryText = Color(NSColor.labelColor)
    static let secondaryText = Color(NSColor.secondaryLabelColor)
    static let tertiaryText = Color(NSColor.tertiaryLabelColor)

    static func riskColor(_ risk: RiskLevel) -> Color {
        switch risk {
        case .safe: return safeGreen
        case .review: return warnAmber
        case .protected: return dangerRed
        }
    }

    static func riskBackground(_ risk: RiskLevel) -> Color {
        switch risk {
        case .safe: return safeGreenBg
        case .review: return warnAmberBg
        case .protected: return dangerRedBg
        }
    }

    static func monospacedDigit(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight))
    }

    private static func adaptiveNSColor(name: String, light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }
}

struct PrimaryAccentButtonStyle: ButtonStyle {
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let baseColor = destructive ? NativeTheme.dangerRed : NativeTheme.accent
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [
                                baseColor.opacity(configuration.isPressed ? 0.85 : 1.0),
                                baseColor.opacity(configuration.isPressed ? 0.72 : 0.88)
                            ]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
            )
    }
}

private struct SecondaryButtonBody: View {
    @Environment(\.glassAppearance) private var glass
    let configuration: ButtonStyle.Configuration

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(NativeTheme.primaryText)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        glass.isGlassActive
                            ? NativeTheme.glassSubSurface.opacity(configuration.isPressed ? 0.65 : 1.0)
                            : NativeTheme.card.opacity(configuration.isPressed ? 0.7 : 1.0)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(glass.isGlassActive ? NativeTheme.glassBorder : NativeTheme.hairline, lineWidth: 1)
            )
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SecondaryButtonBody(configuration: configuration)
    }
}

struct StyleACardModifier: ViewModifier {
    @Environment(\.glassAppearance) private var glass
    var padding: CGFloat = 12
    var cornerRadius: CGFloat = 11

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderGradient = LinearGradient(
            gradient: Gradient(colors: [
                NativeTheme.glassSpecularTop,
                NativeTheme.glassBorder.opacity(0.45)
            ]),
            startPoint: .top,
            endPoint: .bottom
        )

        content
            .padding(padding)
            .background(
                shape.fill(
                    glass.isGlassActive
                        ? NativeTheme.glassCardTint.opacity(glass.cardTintAlpha)
                        : NativeTheme.card
                )
            )
            .overlay(
                Group {
                    if glass.isGlassActive {
                        shape.stroke(borderGradient, lineWidth: 1)
                    } else {
                        shape.stroke(NativeTheme.hairline, lineWidth: 1)
                    }
                }
            )
            .shadow(color: Color.black.opacity(glass.isGlassActive ? 0.08 : 0.0), radius: 6, x: 0, y: 2)
    }
}

extension View {
    func styleACard(padding: CGFloat = 12, cornerRadius: CGFloat = 11) -> some View {
        modifier(StyleACardModifier(padding: padding, cornerRadius: cornerRadius))
    }

    func glassCard(padding: CGFloat = 12, cornerRadius: CGFloat = 11) -> some View {
        modifier(StyleACardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}
