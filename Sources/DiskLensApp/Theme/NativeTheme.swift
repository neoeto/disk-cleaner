import AppKit
import CleanerKit
import SwiftUI

enum NativeTheme {
    // MARK: - Style A Adaptive Colors (Light #F5F5F7 / Dark #1E1E1E)
    static let canvasNS = adaptiveNSColor(
        name: "DiskLensCanvas",
        light: NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1.0), // #F5F5F7
        dark: NSColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1.0)   // #1E1E1E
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
    static let card = Color(cardNS)
    static let hairline = Color(hairlineNS)
    static let accent = Color(accentNS)
    static let accentSoft = Color(accentNS).opacity(0.14)
    static let safeGreen = Color(safeGreenNS)
    static let safeGreenBg = Color(safeGreenNS).opacity(0.14)
    static let warnAmber = Color(warnAmberNS)
    static let warnAmberBg = Color(warnAmberNS).opacity(0.16)
    static let dangerRed = Color(dangerRedNS)
    static let dangerRedBg = Color(dangerRedNS).opacity(0.14)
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
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(baseColor.opacity(configuration.isPressed ? 0.8 : 1.0))
            )
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(NativeTheme.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(NativeTheme.card.opacity(configuration.isPressed ? 0.7 : 1.0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(NativeTheme.hairline, lineWidth: 1)
            )
    }
}

struct StyleACardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(NativeTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(NativeTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func styleACard(padding: CGFloat = 16) -> some View {
        modifier(StyleACardModifier(padding: padding))
    }
}
