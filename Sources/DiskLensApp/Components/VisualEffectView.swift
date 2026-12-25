import AppKit
import SwiftUI

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State
    let isEmphasized: Bool

    init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active,
        isEmphasized: Bool = false
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
        self.isEmphasized = isEmphasized
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = isEmphasized
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        if nsView.blendingMode != blendingMode {
            nsView.blendingMode = blendingMode
        }
        if nsView.state != state {
            nsView.state = state
        }
        if nsView.isEmphasized != isEmphasized {
            nsView.isEmphasized = isEmphasized
        }
    }
}

enum GlassSurfaceRole {
    case windowCanvas
    case sidebar
    case headerBar
    case footerBar
    case modalSheet
    case popover
    case overlayDrawer
}

private struct SeededRandomGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func nextUnit() -> CGFloat {
        let value = nextUInt64() >> 11
        return CGFloat(value) / CGFloat(1 << 53)
    }

    mutating func nextRange(_ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        lower + (upper - lower) * nextUnit()
    }
}

private struct ColorBlockSpec: Identifiable {
    let id: Int
    let color: Color
    let xFraction: CGFloat
    let yFraction: CGFloat
    let widthFraction: CGFloat
    let heightFraction: CGFloat
    let cornerRadius: CGFloat
    let rotationDegrees: Double
    let opacity: Double
}

struct RandomColorBlocksView: View {
    let preset: GlassBackdropPreset
    let seed: Int
    let intensity: Double

    var body: some View {
        let palette = preset.colors
        let specs = buildSpecs(palette: palette)

        GeometryReader { geo in
            ZStack {
                ForEach(specs) { spec in
                    if preset.kind == .geometricBlocks {
                        RoundedRectangle(cornerRadius: spec.cornerRadius, style: .continuous)
                            .fill(spec.color.opacity(spec.opacity))
                            .frame(
                                width: geo.size.width * spec.widthFraction,
                                height: geo.size.height * spec.heightFraction
                            )
                            .rotationEffect(.degrees(spec.rotationDegrees))
                            .position(
                                x: geo.size.width * spec.xFraction,
                                y: geo.size.height * spec.yFraction
                            )
                    } else if preset.kind == .diffusedBlobs {
                        Ellipse()
                            .fill(spec.color.opacity(spec.opacity))
                            .frame(
                                width: geo.size.width * spec.widthFraction,
                                height: geo.size.height * spec.heightFraction
                            )
                            .rotationEffect(.degrees(spec.rotationDegrees))
                            .position(
                                x: geo.size.width * spec.xFraction,
                                y: geo.size.height * spec.yFraction
                            )
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .blur(radius: preset.kind == .geometricBlocks ? 18 : 52)
            .opacity(intensity)
            .drawingGroup()
            .clipped()
        }
        .allowsHitTesting(false)
    }

    private func buildSpecs(palette: [Color]) -> [ColorBlockSpec] {
        guard !palette.isEmpty, preset.kind != .none else { return [] }

        var presetHash: UInt64 = 14695981039346656037
        for byte in preset.rawValue.utf8 {
            presetHash ^= UInt64(byte)
            presetHash &*= 1099511628211
        }
        var rng = SeededRandomGenerator(seed: UInt64(bitPattern: Int64(seed)) ^ presetHash)

        let count = preset.kind == .geometricBlocks ? 10 : 8
        var items: [ColorBlockSpec] = []
        items.reserveCapacity(count)

        for idx in 0..<count {
            let color = palette[(idx + Int(rng.nextUInt64() % UInt64(palette.count))) % palette.count]
            let xFrac = rng.nextRange(0.06, 0.94)
            let yFrac = rng.nextRange(0.06, 0.94)

            if preset.kind == .geometricBlocks {
                let wFrac = rng.nextRange(0.28, 0.56)
                let hFrac = rng.nextRange(0.26, 0.54)
                let radius = rng.nextRange(14, 32)
                let angle = Double(rng.nextRange(-22, 22))
                let alpha = Double(rng.nextRange(0.72, 0.96))
                items.append(ColorBlockSpec(
                    id: idx,
                    color: color,
                    xFraction: xFrac,
                    yFraction: yFrac,
                    widthFraction: wFrac,
                    heightFraction: hFrac,
                    cornerRadius: radius,
                    rotationDegrees: angle,
                    opacity: alpha
                ))
            } else {
                let wFrac = rng.nextRange(0.44, 0.78)
                let hFrac = rng.nextRange(0.44, 0.78)
                let angle = Double(rng.nextRange(-35, 35))
                let alpha = Double(rng.nextRange(0.68, 0.95))
                items.append(ColorBlockSpec(
                    id: idx,
                    color: color,
                    xFraction: xFrac,
                    yFraction: yFrac,
                    widthFraction: wFrac,
                    heightFraction: hFrac,
                    cornerRadius: 0,
                    rotationDegrees: angle,
                    opacity: alpha
                ))
            }
        }
        return items
    }
}

struct GlassSurfaceBackground: View {
    @Environment(\.glassAppearance) private var glass
    let role: GlassSurfaceRole

    var body: some View {
        if glass.isGlassActive {
            ZStack {
                if usesRootVisualEffect {
                    VisualEffectView(
                        material: material,
                        blendingMode: role == .overlayDrawer ? .withinWindow : .behindWindow,
                        state: .active
                    )
                    if usesBackdropLayer && glass.hasColorBackdrop {
                        RandomColorBlocksView(
                            preset: glass.backdropPreset,
                            seed: glass.backdropSeed,
                            intensity: glass.backdropIntensity
                        )
                        backdropVeilColor
                    }
                }
                tintColor
            }
        } else {
            solidColor
        }
    }

    private var usesRootVisualEffect: Bool {
        role == .windowCanvas || role == .modalSheet || role == .popover || role == .overlayDrawer
    }

    private var usesBackdropLayer: Bool {
        role == .windowCanvas || role == .modalSheet
    }

    private var material: NSVisualEffectView.Material {
        switch role {
        case .windowCanvas:
            return .hudWindow
        case .sidebar:
            return .sidebar
        case .headerBar, .footerBar:
            return .headerView
        case .modalSheet, .popover, .overlayDrawer:
            return .popover
        }
    }

    private var backdropVeilColor: Color {
        switch role {
        case .modalSheet, .popover:
            return NativeTheme.glassModalTint.opacity(0.20)
        default:
            return NativeTheme.glassCanvasTint.opacity(0.20)
        }
    }

    private var tintColor: Color {
        switch role {
        case .windowCanvas:
            return NativeTheme.glassCanvasTint.opacity(glass.canvasTintAlpha)
        case .sidebar:
            return NativeTheme.glassSidebarTint.opacity(glass.sidebarTintAlpha)
        case .headerBar, .footerBar:
            return NativeTheme.glassHeaderTint.opacity(glass.headerTintAlpha)
        case .modalSheet:
            return NativeTheme.glassModalTint.opacity(glass.modalTintAlpha)
        case .popover:
            return NativeTheme.glassModalTint.opacity(glass.popoverTintAlpha)
        case .overlayDrawer:
            return NativeTheme.glassModalTint.opacity(max(0.74, glass.popoverTintAlpha))
        }
    }

    private var solidColor: Color {
        switch role {
        case .windowCanvas:
            return NativeTheme.canvas
        case .sidebar:
            return NativeTheme.sidebarSolid
        case .headerBar, .footerBar, .modalSheet, .popover, .overlayDrawer:
            return NativeTheme.card
        }
    }
}

struct GlassDivider: View {
    @Environment(\.glassAppearance) private var glass
    var vertical: Bool = false

    var body: some View {
        Rectangle()
            .fill(glass.isGlassActive ? NativeTheme.glassHairline : NativeTheme.hairline)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

struct GlassSheetWindowConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        configureWindow(for: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configureWindow(for: nsView, coordinator: context.coordinator)
    }

    private func configureWindow(for view: NSView, coordinator: Coordinator) {
        if let window = view.window {
            if coordinator.configuredWindow === window && !window.isOpaque && window.backgroundColor == .clear {
                return
            }
            coordinator.configuredWindow = window
            window.isOpaque = false
            window.backgroundColor = .clear
            return
        }
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            if coordinator.configuredWindow === window && !window.isOpaque && window.backgroundColor == .clear {
                return
            }
            coordinator.configuredWindow = window
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }

    final class Coordinator {
        weak var configuredWindow: NSWindow?
    }
}
