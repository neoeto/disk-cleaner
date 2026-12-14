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
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
        nsView.isEmphasized = isEmphasized
    }
}

enum GlassSurfaceRole {
    case windowCanvas
    case sidebar
    case headerBar
    case footerBar
    case modalSheet
    case popover
}

struct GlassSurfaceBackground: View {
    @Environment(\.glassAppearance) private var glass
    let role: GlassSurfaceRole

    var body: some View {
        if glass.isGlassActive {
            ZStack {
                VisualEffectView(
                    material: material,
                    blendingMode: .behindWindow,
                    state: .active
                )
                tintColor
            }
        } else {
            solidColor
        }
    }

    private var material: NSVisualEffectView.Material {
        switch role {
        case .windowCanvas:
            return .hudWindow
        case .sidebar:
            return .sidebar
        case .headerBar, .footerBar:
            return .headerView
        case .modalSheet, .popover:
            return .popover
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
        }
    }

    private var solidColor: Color {
        switch role {
        case .windowCanvas:
            return NativeTheme.canvas
        case .sidebar:
            return NativeTheme.sidebarSolid
        case .headerBar, .footerBar, .modalSheet, .popover:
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
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        configureWindow(for: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configureWindow(for: nsView)
    }

    private func configureWindow(for view: NSView) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}
