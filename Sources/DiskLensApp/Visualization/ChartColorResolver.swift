import AppKit
import DiskCore

enum ChartColorResolver {
    private static let lightPalette: [NSColor] = [
        NSColor(srgbRed: 0.290, green: 0.565, blue: 0.886, alpha: 1.0), // #4A90E2
        NSColor(srgbRed: 0.220, green: 0.698, blue: 0.675, alpha: 1.0), // #38B2AC
        NSColor(srgbRed: 0.949, green: 0.545, blue: 0.314, alpha: 1.0), // #F28B50
        NSColor(srgbRed: 0.557, green: 0.486, blue: 0.765, alpha: 1.0), // #8E7CC3
        NSColor(srgbRed: 0.902, green: 0.706, blue: 0.133, alpha: 1.0), // #E6B422
        NSColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)  // #94A3B8
    ]

    private static let darkPalette: [NSColor] = [
        NSColor(srgbRed: 0.302, green: 0.639, blue: 1.000, alpha: 1.0), // #4DA3FF
        NSColor(srgbRed: 0.310, green: 0.820, blue: 0.773, alpha: 1.0), // #4FD1C5
        NSColor(srgbRed: 1.000, green: 0.624, blue: 0.408, alpha: 1.0), // #FF9F68
        NSColor(srgbRed: 0.655, green: 0.545, blue: 0.980, alpha: 1.0), // #A78BFA
        NSColor(srgbRed: 0.965, green: 0.678, blue: 0.333, alpha: 1.0), // #F6AD55
        NSColor(srgbRed: 0.557, green: 0.600, blue: 0.659, alpha: 1.0)  // #8E99A8
    ]

    static func color(branchIndex: Int, depth: Int = 0, appearance: NSAppearance) -> NSColor {
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = isDark ? darkPalette : lightPalette
        let base = palette[abs(branchIndex) % palette.count]
        guard depth > 0 else { return base }

        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        let hsb = base.usingColorSpace(.sRGB) ?? base
        hsb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        if isDark {
            let newB = max(0.35, b - CGFloat(depth) * 0.11)
            return NSColor(hue: h, saturation: s, brightness: newB, alpha: a)
        } else {
            let newS = max(0.18, s - CGFloat(depth) * 0.11)
            let newB = min(0.97, b + CGFloat(depth) * 0.06)
            return NSColor(hue: h, saturation: newS, brightness: newB, alpha: a)
        }
    }

    static func otherColor(appearance: NSAppearance) -> NSColor {
        color(branchIndex: 5, depth: 1, appearance: appearance)
    }
}
