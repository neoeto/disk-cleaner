import AppKit
import DiskCore

final class SunburstNSView: NSView {
    private struct ArcSegment {
        let nodeID: NodeID? // nil for synthetic "Other" slice
        let title: String
        let bytes: Int64
        let isDirectory: Bool
        let isProtected: Bool
        let startAngle: CGFloat // radians, 0 at 12 o'clock, clockwise
        let endAngle: CGFloat
        let innerRadius: CGFloat
        let outerRadius: CGFloat
        let color: NSColor
    }

    var snapshot: FileTreeSnapshot? {
        didSet { rebuildAndRedraw() }
    }
    var focusedNodeID: NodeID = 0 {
        didSet { rebuildAndRedraw() }
    }
    var sizeMetric: SizeMetric = .allocated {
        didSet { rebuildAndRedraw() }
    }
    var hoveredNodeID: NodeID? {
        didSet {
            if oldValue != hoveredNodeID {
                needsDisplay = true
            }
        }
    }
    var isGlassActive: Bool = true {
        didSet {
            if oldValue != isGlassActive {
                needsDisplay = true
            }
        }
    }
    var glassCardAlpha: CGFloat = 0.52 {
        didSet {
            if oldValue != glassCardAlpha {
                needsDisplay = true
            }
        }
    }

    var onHover: ((NodeID?) -> Void)?
    var onDrillDown: ((NodeID) -> Void)?
    var onDrillUp: (() -> Void)?
    var onShowInFinder: ((NodeID) -> Void)?
    var onQuickLook: ((NodeID) -> Void)?
    var onAddToCollector: ((NodeID) -> Void)?
    var onInspectWithAI: ((NodeID) -> Void)?

    private var segments: [ArcSegment] = []
    private var centerCircleRadius: CGFloat = 58
    private var centerPoint: CGPoint = .zero
    private var trackingArea: NSTrackingArea?
    private var lastHitNodeID: NodeID?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        rebuildAndRedraw()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        rebuildAndRedraw()
    }

    private func rebuildAndRedraw() {
        segments.removeAll(keepingCapacity: true)
        guard let snapshot = snapshot,
              let focused = snapshot.node(for: focusedNodeID) else {
            needsDisplay = true
            return
        }

        let size = min(bounds.width, bounds.height)
        guard size > 80 else {
            needsDisplay = true
            return
        }

        centerPoint = CGPoint(x: bounds.midX, y: bounds.midY)
        let maxR = (size * 0.5) - 16
        let innerR = max(44, maxR * 0.34)
        centerCircleRadius = innerR - 4

        let ringCount = 3
        let ringGap: CGFloat = 2.5
        let ringThickness = max(16, (maxR - innerR - ringGap * CGFloat(ringCount - 1)) / CGFloat(ringCount))

        let topChildren = snapshot.children(of: focusedNodeID, sortedBy: sizeMetric)
        let totalBytes = max(1, topChildren.reduce(Int64(0)) { $0 + $1.size(using: sizeMetric) })
        let appearance = effectiveAppearance

        func buildRing(
            items: [FileNode],
            parentTotal: Int64,
            startAngle: CGFloat,
            endAngle: CGFloat,
            depth: Int,
            branchIndexOverride: Int?
        ) {
            guard depth < ringCount, !items.isEmpty, parentTotal > 0 else { return }
            let rIn = innerR + CGFloat(depth) * (ringThickness + ringGap)
            let rOut = rIn + ringThickness
            let span = endAngle - startAngle
            let minSliceAngle: CGFloat = (1.5 * .pi) / 180.0

            var visible: [(node: FileNode?, title: String, bytes: Int64, branchIdx: Int)] = []
            var otherBytes: Int64 = 0
            var otherCount = 0

            for (idx, item) in items.enumerated() {
                let bSize = item.size(using: sizeMetric)
                guard bSize > 0 else { continue }
                let bIdx = branchIndexOverride ?? idx
                let angle = span * (CGFloat(bSize) / CGFloat(parentTotal))
                if angle < minSliceAngle && items.count > 3 {
                    otherBytes += bSize
                    otherCount += 1
                } else {
                    visible.append((item, item.name, bSize, bIdx))
                }
            }

            if otherBytes > 0 {
                visible.append((nil, "其他 \(otherCount) 项", otherBytes, 5))
            }

            var cursor = startAngle
            for entry in visible {
                let sliceAngle = span * (CGFloat(entry.bytes) / CGFloat(parentTotal))
                guard sliceAngle > 0.004 else { continue }
                let sliceEnd = cursor + sliceAngle
                let color = entry.node == nil
                    ? ChartColorResolver.otherColor(appearance: appearance)
                    : ChartColorResolver.color(branchIndex: entry.branchIdx, depth: depth, appearance: appearance)

                segments.append(ArcSegment(
                    nodeID: entry.node?.id,
                    title: entry.title,
                    bytes: entry.bytes,
                    isDirectory: entry.node?.isDirectory ?? false,
                    isProtected: false,
                    startAngle: cursor,
                    endAngle: sliceEnd,
                    innerRadius: rIn,
                    outerRadius: rOut,
                    color: color
                ))

                if let node = entry.node, node.isDirectory, sliceAngle >= (4.0 * .pi / 180.0) {
                    let subItems = snapshot.children(of: node.id, sortedBy: sizeMetric)
                    let subTotal = subItems.reduce(Int64(0)) { $0 + $1.size(using: sizeMetric) }
                    if subTotal > 0 {
                        buildRing(
                            items: subItems,
                            parentTotal: subTotal,
                            startAngle: cursor,
                            endAngle: sliceEnd,
                            depth: depth + 1,
                            branchIndexOverride: entry.branchIdx
                        )
                    }
                }

                cursor = sliceEnd
            }
        }

        _ = focused
        buildRing(
            items: topChildren,
            parentTotal: totalBytes,
            startAngle: 0,
            endAngle: 2 * .pi,
            depth: 0,
            branchIndexOverride: nil
        )
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let dividerColor: CGColor
        if isGlassActive {
            dividerColor = (isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.white.withAlphaComponent(0.65)).cgColor
        } else {
            dividerColor = NativeTheme.cardNS.resolvedColor(with: effectiveAppearance).cgColor
        }
        let highlightBorder = NSColor.white.cgColor

        for seg in segments {
            let isHovered = (seg.nodeID != nil && seg.nodeID == hoveredNodeID)
            let dimmed = (hoveredNodeID != nil && !isHovered)

            let path = CGMutablePath()
            // Convert 12-o'clock clockwise angle to CG flipped coordinates (0 at 3 o'clock, +pi/2 down)
            let cgStart = seg.startAngle - (.pi / 2)
            let cgEnd = seg.endAngle - (.pi / 2)

            if (seg.endAngle - seg.startAngle) >= (2 * .pi - 0.002) {
                path.addArc(center: centerPoint, radius: seg.outerRadius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
                path.addArc(center: centerPoint, radius: seg.innerRadius, startAngle: 2 * .pi, endAngle: 0, clockwise: true)
            } else {
                path.addArc(center: centerPoint, radius: seg.outerRadius, startAngle: cgStart, endAngle: cgEnd, clockwise: false)
                path.addArc(center: centerPoint, radius: seg.innerRadius, startAngle: cgEnd, endAngle: cgStart, clockwise: true)
                path.closeSubpath()
            }

            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(seg.color.withAlphaComponent(dimmed ? 0.65 : 1.0).cgColor)
            ctx.fillPath()

            ctx.addPath(path)
            ctx.setStrokeColor(isHovered ? highlightBorder : dividerColor)
            ctx.setLineWidth(isHovered ? 2.2 : 1.5)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Draw Center Circle
        let centerRect = CGRect(
            x: centerPoint.x - centerCircleRadius,
            y: centerPoint.y - centerCircleRadius,
            width: centerCircleRadius * 2,
            height: centerCircleRadius * 2
        )
        ctx.saveGState()
        if isGlassActive {
            let centerFill = NativeTheme.glassCardTintNS
                .resolvedColor(with: effectiveAppearance)
                .withAlphaComponent(max(0.24, glassCardAlpha * 0.72))
            let centerStroke = NativeTheme.glassBorderNS.resolvedColor(with: effectiveAppearance)
            ctx.setFillColor(centerFill.cgColor)
            ctx.fillEllipse(in: centerRect)
            ctx.setStrokeColor(centerStroke.cgColor)
        } else {
            ctx.setFillColor(NativeTheme.cardNS.resolvedColor(with: effectiveAppearance).cgColor)
            ctx.fillEllipse(in: centerRect)
            ctx.setStrokeColor(NativeTheme.hairlineNS.resolvedColor(with: effectiveAppearance).cgColor)
        }
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: centerRect)
        ctx.restoreGState()

        drawCenterLabels()
    }

    private func drawCenterLabels() {
        guard let snapshot = snapshot,
              let focused = snapshot.node(for: focusedNodeID) else { return }

        let displayNode = hoveredNodeID.flatMap { snapshot.node(for: $0) } ?? focused
        let bytes = displayNode.size(using: sizeMetric)
        let sizeText = ByteFormatting.format(bytes)
        let subText = displayNode.name

        let sizeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 18, weight: .bold),
            .foregroundColor: NSColor.labelColor
        ]
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        let sizeStr = NSAttributedString(string: sizeText, attributes: sizeAttrs)
        let sizeRect = sizeStr.boundingRect(with: CGSize(width: centerCircleRadius * 1.8, height: 30))
        sizeStr.draw(at: CGPoint(x: centerPoint.x - sizeRect.width / 2, y: centerPoint.y - sizeRect.height + 2))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        paragraph.alignment = .center
        var subAttrsCentered = subAttrs
        subAttrsCentered[.paragraphStyle] = paragraph

        let subStr = NSAttributedString(string: subText, attributes: subAttrsCentered)
        let subBox = CGRect(
            x: centerPoint.x - centerCircleRadius * 0.85,
            y: centerPoint.y + 4,
            width: centerCircleRadius * 1.7,
            height: 18
        )
        subStr.draw(in: subBox)

        if hoveredNodeID == nil && focusedNodeID != 0 {
            let hintStr = NSAttributedString(
                string: "点击返回上一级",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
                    .foregroundColor: NSColor.tertiaryLabelColor
                ]
            )
            let hintSize = hintStr.size()
            hintStr.draw(at: CGPoint(x: centerPoint.x - hintSize.width / 2, y: centerPoint.y + 22))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestSegment(at: pt)
        if hit?.nodeID != lastHitNodeID {
            lastHitNodeID = hit?.nodeID
            onHover?(hit?.nodeID)
        }
        if let hit = hit {
            toolTip = "\(hit.title) — \(ByteFormatting.format(hit.bytes))"
        } else {
            toolTip = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        if lastHitNodeID != nil {
            lastHitNodeID = nil
            onHover?(nil)
        }
        toolTip = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let dx = pt.x - centerPoint.x
        let dy = pt.y - centerPoint.y
        let dist = hypot(dx, dy)

        if dist <= centerCircleRadius {
            onDrillUp?()
            return
        }

        if let hit = hitTestSegment(at: pt), let nodeID = hit.nodeID, hit.isDirectory {
            onDrillDown?(nodeID)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = hitTestSegment(at: pt), let nodeID = hit.nodeID else { return nil }
        return buildContextMenu(for: nodeID, isDirectory: hit.isDirectory)
    }

    private func buildContextMenu(for nodeID: NodeID, isDirectory: Bool) -> NSMenu {
        let menu = NSMenu()
        if isDirectory {
            let drill = NSMenuItem(title: "进入此文件夹", action: #selector(handleMenuDrillDown(_:)), keyEquivalent: "")
            drill.representedObject = nodeID
            drill.target = self
            menu.addItem(drill)
        }
        let finder = NSMenuItem(title: "在 Finder 中显示", action: #selector(handleMenuShowInFinder(_:)), keyEquivalent: "")
        finder.representedObject = nodeID
        finder.target = self
        menu.addItem(finder)

        let ql = NSMenuItem(title: "快速预览 (Quick Look)", action: #selector(handleMenuQuickLook(_:)), keyEquivalent: "")
        ql.representedObject = nodeID
        ql.target = self
        menu.addItem(ql)

        let aiItem = NSMenuItem(title: "✨ AI 解读作用与删除建议", action: #selector(handleMenuInspectWithAI(_:)), keyEquivalent: "")
        aiItem.representedObject = nodeID
        aiItem.target = self
        menu.addItem(aiItem)

        menu.addItem(.separator())
        let collect = NSMenuItem(title: "加入待清理篮子", action: #selector(handleMenuCollect(_:)), keyEquivalent: "")
        collect.representedObject = nodeID
        collect.target = self
        menu.addItem(collect)
        return menu
    }

    @objc private func handleMenuDrillDown(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? NodeID { onDrillDown?(id) }
    }

    @objc private func handleMenuShowInFinder(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? NodeID { onShowInFinder?(id) }
    }

    @objc private func handleMenuQuickLook(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? NodeID { onQuickLook?(id) }
    }

    @objc private func handleMenuCollect(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? NodeID { onAddToCollector?(id) }
    }

    @objc private func handleMenuInspectWithAI(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? NodeID { onInspectWithAI?(id) }
    }

    private func hitTestSegment(at point: CGPoint) -> ArcSegment? {
        let dx = point.x - centerPoint.x
        let dy = point.y - centerPoint.y
        let radius = hypot(dx, dy)
        // Compute clockwise angle starting from 12 o'clock (0 ..< 2*pi)
        var angle = atan2(dy, dx) + (.pi / 2)
        if angle < 0 { angle += 2 * .pi }

        return segments.first { seg in
            radius >= seg.innerRadius && radius <= seg.outerRadius &&
            angle >= seg.startAngle && angle <= seg.endAngle
        }
    }
}

private extension NSColor {
    func resolvedColor(with appearance: NSAppearance) -> NSColor {
        var resolved: NSColor = self
        appearance.performAsCurrentDrawingAppearance {
            resolved = self.usingColorSpace(.sRGB) ?? self
        }
        return resolved
    }
}
