import DiskCore
import SwiftUI

enum VisualizationMode: String, CaseIterable {
    case sunburst
    case treemap

    var title: String {
        switch self {
        case .sunburst: return "旭日图"
        case .treemap: return "矩形树图"
        }
    }
}

struct SpaceChartRepresentable: NSViewRepresentable {
    let mode: VisualizationMode
    let snapshot: FileTreeSnapshot?
    let focusedNodeID: NodeID
    let sizeMetric: SizeMetric
    let hoveredNodeID: NodeID?
    let glassAppearance: GlassAppearance

    let onHover: (NodeID?) -> Void
    let onDrillDown: (NodeID) -> Void
    let onDrillUp: () -> Void
    let onShowInFinder: (NodeID) -> Void
    let onQuickLook: (NodeID) -> Void
    let onAddToCollector: (NodeID) -> Void
    let onInspectWithAI: (NodeID) -> Void

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let sunburst = SunburstNSView()
        let treemap = TreemapNSView()

        for sub in [sunburst, treemap] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(sub)
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                sub.topAnchor.constraint(equalTo: container.topAnchor),
                sub.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }

        context.coordinator.sunburst = sunburst
        context.coordinator.treemap = treemap
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let sunburst = context.coordinator.sunburst,
              let treemap = context.coordinator.treemap else { return }

        sunburst.isHidden = (mode != .sunburst)
        treemap.isHidden = (mode != .treemap)

        sunburst.onHover = onHover
        sunburst.onDrillDown = onDrillDown
        sunburst.onDrillUp = onDrillUp
        sunburst.onShowInFinder = onShowInFinder
        sunburst.onQuickLook = onQuickLook
        sunburst.onAddToCollector = onAddToCollector
        sunburst.onInspectWithAI = onInspectWithAI

        treemap.onHover = onHover
        treemap.onDrillDown = onDrillDown
        treemap.onShowInFinder = onShowInFinder
        treemap.onQuickLook = onQuickLook
        treemap.onAddToCollector = onAddToCollector
        treemap.onInspectWithAI = onInspectWithAI

        if sunburst.snapshot !== snapshot || sunburst.focusedNodeID != focusedNodeID || sunburst.sizeMetric != sizeMetric {
            sunburst.snapshot = snapshot
            sunburst.focusedNodeID = focusedNodeID
            sunburst.sizeMetric = sizeMetric
        }
        sunburst.hoveredNodeID = hoveredNodeID
        sunburst.isGlassActive = glassAppearance.isGlassActive
        sunburst.glassCardAlpha = CGFloat(glassAppearance.cardTintAlpha)

        if treemap.snapshot !== snapshot || treemap.focusedNodeID != focusedNodeID || treemap.sizeMetric != sizeMetric {
            treemap.snapshot = snapshot
            treemap.focusedNodeID = focusedNodeID
            treemap.sizeMetric = sizeMetric
        }
        treemap.hoveredNodeID = hoveredNodeID
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var sunburst: SunburstNSView?
        var treemap: TreemapNSView?
    }
}
