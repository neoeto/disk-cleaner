import AppKit
import DiskCore

final class TreemapNSView: NSView {
    private struct Tile {
        let nodeID: NodeID?
        let title: String
        let bytes: Int64
        let isDirectory: Bool
        let rect: CGRect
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

    var onHover: ((NodeID?) -> Void)?
    var onDrillDown: ((NodeID) -> Void)?
    var onShowInFinder: ((NodeID) -> Void)?
    var onQuickLook: ((NodeID) -> Void)?
    var onAddToCollector: ((NodeID) -> Void)?
    var onInspectWithAI: ((NodeID) -> Void)?

    private var tiles: [Tile] = []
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
        tiles.removeAll(keepingCapacity: true)
        guard let snapshot = snapshot else {
            needsDisplay = true
            return
        }

        let insetBounds = bounds.insetBy(dx: 8, dy: 8)
        guard insetBounds.width > 20 && insetBounds.height > 20 else {
            needsDisplay = true
            return
        }

        let children = snapshot.children(of: focusedNodeID, sortedBy: sizeMetric)
            .filter { $0.size(using: sizeMetric) > 0 }
        guard !children.isEmpty else {
            needsDisplay = true
            return
        }

        let appearance = effectiveAppearance
        let total = children.reduce(Int64(0)) { $0 + $1.size(using: sizeMetric) }
        guard total > 0 else {
            needsDisplay = true
            return
        }

        // Aggregate very tiny items (< 0.8% of focused directory) into a single "Other" block
        var entries: [(node: FileNode?, title: String, bytes: Int64, color: NSColor)] = []
        var otherBytes: Int64 = 0
        var otherCount = 0

        for (idx, child) in children.enumerated() {
            let b = child.size(using: sizeMetric)
            let fraction = Double(b) / Double(total)
            if fraction < 0.008 && children.count > 12 {
                otherBytes += b
                otherCount += 1
            } else {
                let color = ChartColorResolver.color(branchIndex: idx, depth: 0, appearance: appearance)
                entries.append((child, child.name, b, color))
            }
        }
        if otherBytes > 0 {
            entries.append((nil, "其他 \(otherCount) 项", otherBytes, ChartColorResolver.otherColor(appearance: appearance)))
        }

        let totalArea = insetBounds.width * insetBounds.height
        let scaled = entries.map { entry in
            (
                node: entry.node,
                title: entry.title,
                bytes: entry.bytes,
                color: entry.color,
                area: CGFloat(Double(entry.bytes) / Double(total)) * totalArea
            )
        }

        func worstAspect(row: [(node: FileNode?, title: String, bytes: Int64, color: NSColor, area: CGFloat)], shortSide: CGFloat) -> CGFloat {
            guard !row.isEmpty, shortSide > 0 else { return .infinity }
            let sum = row.reduce(CGFloat(0)) { $0 + $1.area }
            let maxA = row.map { $0.area }.max() ?? 0
            let minA = row.map { $0.area }.min() ?? 0
            guard sum > 0, minA > 0 else { return .infinity }
            let s2 = shortSide * shortSide
            return max((s2 * maxA) / (sum * sum), (sum * sum) / (s2 * minA))
        }

        func layoutRow(
            row: [(node: FileNode?, title: String, bytes: Int64, color: NSColor, area: CGFloat)],
            rx: CGFloat,
            ry: CGFloat,
            rw: CGFloat,
            rh: CGFloat,
            horizontal: Bool
        ) {
            let sum = row.reduce(CGFloat(0)) { $0 + $1.area }
            guard sum > 0, rw > 0, rh > 0 else { return }

            if horizontal {
                let rowH = sum / rw
                var cx = rx
                for item in row {
                    let cw = item.area / max(0.01, rowH)
                    let rect = CGRect(x: cx, y: ry, width: cw, height: rowH).insetBy(dx: 2, dy: 2)
                    if rect.width > 1 && rect.height > 1 {
                        tiles.append(Tile(
                            nodeID: item.node?.id,
                            title: item.title,
                            bytes: item.bytes,
                            isDirectory: item.node?.isDirectory ?? false,
                            rect: rect,
                            color: item.color
                        ))
                    }
                    cx += cw
                }
            } else {
                let rowW = sum / rh
                var cy = ry
                for item in row {
                    let ch = item.area / max(0.01, rowW)
                    let rect = CGRect(x: rx, y: cy, width: rowW, height: ch).insetBy(dx: 2, dy: 2)
                    if rect.width > 1 && rect.height > 1 {
                        tiles.append(Tile(
                            nodeID: item.node?.id,
                            title: item.title,
                            bytes: item.bytes,
                            isDirectory: item.node?.isDirectory ?? false,
                            rect: rect,
                            color: item.color
                        ))
                    }
                    cy += ch
                }
            }
        }

        var rem = scaled[...]
        var rx = insetBounds.minX
        var ry = insetBounds.minY
        var rw = insetBounds.width
        var rh = insetBounds.height

        while !rem.isEmpty && rw > 0.5 && rh > 0.5 {
            let horizontal = rw <= rh
            let shortSide = min(rw, rh)
            var row: [(node: FileNode?, title: String, bytes: Int64, color: NSColor, area: CGFloat)] = [rem.removeFirst()]

            while let next = rem.first {
                let candidate = row + [next]
                if worstAspect(row: candidate, shortSide: shortSide) <= worstAspect(row: row, shortSide: shortSide) {
                    row = candidate
                    rem.removeFirst()
                } else {
                    break
                }
            }

            layoutRow(row: row, rx: rx, ry: ry, rw: rw, rh: rh, horizontal: horizontal)
            let rowSum = row.reduce(CGFloat(0)) { $0 + $1.area }
            if horizontal {
                let usedH = rowSum / max(0.01, rw)
                ry += usedH
                rh = max(0, rh - usedH)
            } else {
                let usedW = rowSum / max(0.01, rh)
                rx += usedW
                rw = max(0, rw - usedW)
            }
        }

        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for tile in tiles {
            let isHovered = (tile.nodeID != nil && tile.nodeID == hoveredNodeID)
            let dimmed = (hoveredNodeID != nil && !isHovered)

            let path = NSBezierPath(roundedRect: tile.rect, xRadius: 7, yRadius: 7)
            tile.color.withAlphaComponent(dimmed ? 0.68 : 0.96).setFill()
            path.fill()

            if isHovered {
                NSColor.white.setStroke()
                path.lineWidth = 2.4
                path.stroke()
            } else {
                NSColor.white.withAlphaComponent(0.16).setStroke()
                path.lineWidth = 0.8
                path.stroke()
            }

            if tile.rect.width > 68 && tile.rect.height > 34 {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingMiddle

                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: paragraph
                ]
                let titleBox = CGRect(
                    x: tile.rect.minX + 8,
                    y: tile.rect.minY + 7,
                    width: tile.rect.width - 16,
                    height: 18
                )
                NSAttributedString(string: tile.title, attributes: titleAttrs).draw(in: titleBox)

                if tile.rect.height > 52 {
                    let sizeText = ByteFormatting.format(tile.bytes) + (tile.isDirectory ? " ›" : "")
                    let sizeAttrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                        .foregroundColor: NSColor.white.withAlphaComponent(0.88),
                        .paragraphStyle: paragraph
                    ]
                    let sizeBox = CGRect(
                        x: tile.rect.minX + 8,
                        y: tile.rect.minY + 25,
                        width: tile.rect.width - 16,
                        height: 16
                    )
                    NSAttributedString(string: sizeText, attributes: sizeAttrs).draw(in: sizeBox)
                }
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = tiles.first { $0.rect.contains(pt) }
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
        if let hit = tiles.first(where: { $0.rect.contains(pt) }),
           let nodeID = hit.nodeID,
           hit.isDirectory {
            onDrillDown?(nodeID)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = tiles.first(where: { $0.rect.contains(pt) }),
              let nodeID = hit.nodeID else { return nil }

        let menu = NSMenu()
        if hit.isDirectory {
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
}
