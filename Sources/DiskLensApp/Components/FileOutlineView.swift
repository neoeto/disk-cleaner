import AppKit
import CleanerKit
import DiskCore
import SwiftUI

final class KeyableOutlineView: NSOutlineView {
    var onSpaceKey: ((NodeID) -> Void)?
    var onHoverRow: ((Int) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let row = self.row(at: pt)
        onHoverRow?(row)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverRow?(-1)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { // Spacebar
            let row = selectedRow
            if row >= 0, let nodeID = item(atRow: row) as? NodeID {
                onSpaceKey?(nodeID)
                return
            }
        }
        super.keyDown(with: event)
    }

    func syncColumnWidths() {
        let containerWidth = enclosingScrollView?.contentView.bounds.width ?? bounds.width
        guard containerWidth > 120,
              let checkCol = tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("check")),
              let nameCol = tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name")),
              let aiCol = tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("ai")),
              let sizeCol = tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("size")) else {
            return
        }
        let targetNameWidth = max(
            nameCol.minWidth,
            floor(containerWidth - checkCol.width - aiCol.width - sizeCol.width - intercellSpacing.width * 4 - 8)
        )
        if abs(nameCol.width - targetNameWidth) > 1.0 {
            nameCol.width = targetNameWidth
        }
    }
}

struct FileOutlineView: NSViewRepresentable {
    let snapshot: FileTreeSnapshot?
    let focusedNodeID: NodeID
    let sizeMetric: SizeMetric
    let hoveredNodeID: NodeID?
    let collectedIDs: Set<String>

    let onHover: (NodeID?) -> Void
    let onDrillDown: (NodeID) -> Void
    let onToggleCollect: (NodeID) -> Void
    let onShowInFinder: (NodeID) -> Void
    let onQuickLook: (NodeID) -> Void
    let onInspectWithAI: (NodeID) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let outline = KeyableOutlineView()
        outline.headerView = nil
        outline.style = .plain
        outline.rowHeight = 32
        outline.intercellSpacing = NSSize(width: 6, height: 2)
        outline.selectionHighlightStyle = .regular
        outline.backgroundColor = .clear
        outline.usesAlternatingRowBackgroundColors = false
        outline.floatsGroupRows = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("check"))
        checkCol.width = 24
        checkCol.minWidth = 24
        checkCol.maxWidth = 24
        checkCol.resizingMask = []
        outline.addTableColumn(checkCol)

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.minWidth = 140
        nameCol.maxWidth = 10_000
        nameCol.resizingMask = .autoresizingMask
        outline.addTableColumn(nameCol)

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.width = 74
        sizeCol.minWidth = 70
        sizeCol.maxWidth = 78
        sizeCol.resizingMask = []
        outline.addTableColumn(sizeCol)

        let aiCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ai"))
        aiCol.width = 24
        aiCol.minWidth = 24
        aiCol.maxWidth = 24
        aiCol.resizingMask = []
        outline.addTableColumn(aiCol)

        outline.outlineTableColumn = nameCol
        outline.delegate = context.coordinator
        outline.dataSource = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.handleDoubleClick(_:))

        outline.onSpaceKey = { nodeID in
            context.coordinator.parent.onQuickLook(nodeID)
        }
        outline.onHoverRow = { row in
            context.coordinator.handleHoverRow(row)
        }

        let menu = NSMenu()
        menu.delegate = context.coordinator
        outline.menu = menu

        scrollView.documentView = outline
        scrollView.contentView.postsFrameChangedNotifications = true
        context.coordinator.outlineView = outline
        context.coordinator.observeClipViewFrame(scrollView.contentView)
        DispatchQueue.main.async {
            outline.syncColumnWidths()
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coord = context.coordinator
        let needsReload = coord.snapshot !== snapshot
            || coord.focusedNodeID != focusedNodeID
            || coord.sizeMetric != sizeMetric
        let collectedChanged = coord.collectedIDs != collectedIDs
        let hoverChanged = coord.hoveredNodeID != hoveredNodeID

        coord.parent = self
        coord.snapshot = snapshot
        coord.focusedNodeID = focusedNodeID
        coord.sizeMetric = sizeMetric
        coord.collectedIDs = collectedIDs
        coord.hoveredNodeID = hoveredNodeID

        guard let outline = coord.outlineView else { return }
        if needsReload {
            outline.reloadData()
            DispatchQueue.main.async {
                outline.syncColumnWidths()
            }
        } else if collectedChanged || hoverChanged {
            outline.reloadData(forRowIndexes: IndexSet(integersIn: 0..<outline.numberOfRows),
                               columnIndexes: IndexSet(integersIn: 0..<outline.numberOfColumns))
        }
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        var parent: FileOutlineView
        weak var outlineView: KeyableOutlineView?
        private var frameObserver: NSObjectProtocol?

        var snapshot: FileTreeSnapshot?
        var focusedNodeID: NodeID = 0
        var sizeMetric: SizeMetric = .allocated
        var hoveredNodeID: NodeID?
        var collectedIDs: Set<String> = []
        private let safetyGuard = PathSafetyGuard()

        init(parent: FileOutlineView) {
            self.parent = parent
        }

        deinit {
            if let observer = frameObserver {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func observeClipViewFrame(_ clipView: NSClipView) {
            if let existing = frameObserver {
                NotificationCenter.default.removeObserver(existing)
            }
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                self?.outlineView?.syncColumnWidths()
            }
        }

        func handleHoverRow(_ row: Int) {
            guard let outline = outlineView, row >= 0, row < outline.numberOfRows else {
                if hoveredNodeID != nil { parent.onHover(nil) }
                return
            }
            if let id = outline.item(atRow: row) as? NodeID, id != hoveredNodeID {
                parent.onHover(id)
            }
        }

        @objc func handleDoubleClick(_ sender: Any?) {
            guard let outline = outlineView else { return }
            let row = outline.clickedRow
            guard row >= 0,
                  let nodeID = outline.item(atRow: row) as? NodeID,
                  let node = snapshot?.node(for: nodeID),
                  node.isDirectory else { return }
            parent.onDrillDown(nodeID)
        }

        // MARK: - NSOutlineViewDataSource
        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let snapshot = snapshot else { return 0 }
            let parentID = (item as? NodeID) ?? focusedNodeID
            return snapshot.children(of: parentID, sortedBy: sizeMetric).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let snapshot = snapshot else { return NodeID(0) }
            let parentID = (item as? NodeID) ?? focusedNodeID
            let children = snapshot.children(of: parentID, sortedBy: sizeMetric)
            guard index < children.count else { return NodeID(0) }
            return children[index].id
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let snapshot = snapshot,
                  let nodeID = item as? NodeID,
                  let node = snapshot.node(for: nodeID) else { return false }
            return node.isDirectory && node.childCount > 0
        }

        // MARK: - NSOutlineViewDelegate
        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let snapshot = snapshot,
                  let nodeID = item as? NodeID,
                  let node = snapshot.node(for: nodeID),
                  let colID = tableColumn?.identifier.rawValue else { return nil }

            let url = snapshot.url(for: nodeID)
            let isProtected = safetyGuard.classify(url: url) == .protected
            let isHovered = (hoveredNodeID == nodeID)

            if colID == "check" {
                let id = NSUserInterfaceItemIdentifier("CheckCell")
                let btn = (outlineView.makeView(withIdentifier: id, owner: self) as? NSButton) ?? {
                    let b = NSButton(checkboxWithTitle: "", target: nil, action: nil)
                    b.identifier = id
                    return b
                }()
                btn.target = self
                btn.action = #selector(handleCheckTapped(_:))
                btn.tag = Int(nodeID)
                btn.isEnabled = !isProtected
                btn.state = collectedIDs.contains("node:\(nodeID)") ? .on : .off
                btn.toolTip = isProtected ? "受保护路径禁止删除" : "加入待清理篮子"
                return btn
            }

            if colID == "name" {
                let id = NSUserInterfaceItemIdentifier("NameCell")
                let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NameBarCellView) ?? NameBarCellView(identifier: id)

                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 18, height: 18)

                let parentTotal = max(1, snapshot.node(for: node.parentID)?.size(using: sizeMetric) ?? 1)
                let fraction = min(1.0, max(0.0, Double(node.size(using: sizeMetric)) / Double(parentTotal)))
                let branchIdx = snapshot.branchIndex(of: nodeID, relativeTo: focusedNodeID)
                let color = ChartColorResolver.color(branchIndex: branchIdx, depth: 0, appearance: outlineView.effectiveAppearance)

                cell.configure(
                    icon: icon,
                    title: node.name,
                    fraction: fraction,
                    barColor: color,
                    isProtected: isProtected,
                    isHovered: isHovered
                )
                return cell
            }

            if colID == "size" {
                let id = NSUserInterfaceItemIdentifier("SizeCell")
                let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? SizeCellView) ?? SizeCellView(identifier: id)
                cell.configure(
                    text: node.isDataless ? "云端占位" : ByteFormatting.format(node.size(using: sizeMetric)),
                    isDataless: node.isDataless
                )
                return cell
            }

            if colID == "ai" {
                let id = NSUserInterfaceItemIdentifier("AIInspectCell")
                let btn = (outlineView.makeView(withIdentifier: id, owner: self) as? NSButton) ?? {
                    let b = NSButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
                    b.identifier = id
                    b.isBordered = false
                    b.bezelStyle = .inline
                    b.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI 解读")
                    b.contentTintColor = NativeTheme.accentNS
                    b.imagePosition = .imageOnly
                    return b
                }()
                btn.target = self
                btn.action = #selector(handleAIInspectTapped(_:))
                btn.tag = Int(nodeID)
                btn.toolTip = "AI 解读此文件/文件夹的作用与删除建议"
                return btn
            }

            return nil
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            let rowView = HoverableTableRowView()
            if let nodeID = item as? NodeID {
                rowView.isHoveredHighlight = (nodeID == hoveredNodeID)
            }
            return rowView
        }

        @objc private func handleCheckTapped(_ sender: NSButton) {
            parent.onToggleCollect(NodeID(sender.tag))
        }

        @objc private func handleAIInspectTapped(_ sender: NSButton) {
            parent.onInspectWithAI(NodeID(sender.tag))
        }

        // MARK: - Context Menu
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let outline = outlineView else { return }
            let row = outline.clickedRow
            guard row >= 0,
                  let nodeID = outline.item(atRow: row) as? NodeID,
                  let node = snapshot?.node(for: nodeID) else { return }

            if node.isDirectory {
                let drill = NSMenuItem(title: "进入此文件夹", action: #selector(menuDrillDown(_:)), keyEquivalent: "")
                drill.representedObject = nodeID
                drill.target = self
                menu.addItem(drill)
            }

            let finder = NSMenuItem(title: "在 Finder 中显示", action: #selector(menuShowInFinder(_:)), keyEquivalent: "")
            finder.representedObject = nodeID
            finder.target = self
            menu.addItem(finder)

            let ql = NSMenuItem(title: "快速预览 (Quick Look)", action: #selector(menuQuickLook(_:)), keyEquivalent: "")
            ql.representedObject = nodeID
            ql.target = self
            menu.addItem(ql)

            let aiItem = NSMenuItem(title: "✨ AI 解读作用与删除建议", action: #selector(menuInspectWithAI(_:)), keyEquivalent: "")
            aiItem.representedObject = nodeID
            aiItem.target = self
            menu.addItem(aiItem)

            if let url = snapshot?.url(for: nodeID), safetyGuard.classify(url: url) != .protected {
                menu.addItem(.separator())
                let collect = NSMenuItem(title: "加入/移出待清理篮子", action: #selector(menuToggleCollect(_:)), keyEquivalent: "")
                collect.representedObject = nodeID
                collect.target = self
                menu.addItem(collect)
            }
        }

        @objc private func menuDrillDown(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? NodeID { parent.onDrillDown(id) }
        }

        @objc private func menuShowInFinder(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? NodeID { parent.onShowInFinder(id) }
        }

        @objc private func menuQuickLook(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? NodeID { parent.onQuickLook(id) }
        }

        @objc private func menuToggleCollect(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? NodeID { parent.onToggleCollect(id) }
        }

        @objc private func menuInspectWithAI(_ sender: NSMenuItem) {
            if let id = sender.representedObject as? NodeID { parent.onInspectWithAI(id) }
        }
    }
}

private final class HoverableTableRowView: NSTableRowView {
    var isHoveredHighlight: Bool = false {
        didSet { needsDisplay = true }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if isHoveredHighlight && !isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
    }
}

private final class NameBarCellView: NSView {
    private let dotView = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let trackView = NSView()
    private let fillView = NSView()
    private var fillWidthConstraint: NSLayoutConstraint?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 4
        dotView.translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        trackView.wantsLayer = true
        trackView.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.18).cgColor
        trackView.layer?.cornerRadius = 2
        trackView.translatesAutoresizingMaskIntoConstraints = false

        fillView.wantsLayer = true
        fillView.layer?.cornerRadius = 2
        fillView.translatesAutoresizingMaskIntoConstraints = false
        trackView.addSubview(fillView)

        addSubview(dotView)
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(trackView)

        let widthConstraint = fillView.widthAnchor.constraint(equalTo: trackView.widthAnchor, multiplier: 0.1)
        self.fillWidthConstraint = widthConstraint

        NSLayoutConstraint.activate([
            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -5),
            dotView.widthAnchor.constraint(equalToConstant: 8),
            dotView.heightAnchor.constraint(equalToConstant: 8),

            iconView.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 3),

            trackView.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            trackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            trackView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            trackView.heightAnchor.constraint(equalToConstant: 3.5),

            fillView.leadingAnchor.constraint(equalTo: trackView.leadingAnchor),
            fillView.topAnchor.constraint(equalTo: trackView.topAnchor),
            fillView.bottomAnchor.constraint(equalTo: trackView.bottomAnchor),
            widthConstraint
        ])
    }

    func configure(
        icon: NSImage,
        title: String,
        fraction: Double,
        barColor: NSColor,
        isProtected: Bool,
        isHovered: Bool
    ) {
        iconView.image = icon
        titleLabel.stringValue = isProtected ? "\(title)（受保护）" : title
        titleLabel.textColor = isProtected ? .secondaryLabelColor : .labelColor
        dotView.layer?.backgroundColor = barColor.cgColor
        fillView.layer?.backgroundColor = barColor.cgColor

        let clamped = CGFloat(min(1.0, max(0.02, fraction)))
        if let existing = fillWidthConstraint {
            existing.isActive = false
        }
        let updated = fillView.widthAnchor.constraint(equalTo: trackView.widthAnchor, multiplier: clamped)
        updated.isActive = true
        fillWidthConstraint = updated
        _ = isHovered
    }
}

private final class SizeCellView: NSView {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.alignment = .right
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String, isDataless: Bool) {
        label.stringValue = text
        label.textColor = isDataless ? .tertiaryLabelColor : .labelColor
    }
}
