import AppKit

/// Docked Layers inspector panel (topmost layer shown first, like Paint.NET).
final class LayersPanel: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var document: DabDocument? {
        didSet { reload() }
    }

    /// Called whenever layers or their visual properties change so the canvas can re-composite.
    var onLayersChanged: (() -> Void)?

    private let blendPopup = NSPopUpButton()
    private let opacitySlider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let opacityValueLabel = NSTextField(labelWithString: "100%")
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    private static let dragPasteboardType = NSPasteboard.PasteboardType("com.dab.layer-row")
    private var isReloading = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    // MARK: - UI Construction

    private func buildUI() {
        let header = NSTextField(labelWithString: "Layers")
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .labelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        // Blend mode + opacity controls
        blendPopup.controlSize = .small
        blendPopup.font = .systemFont(ofSize: 11)
        blendPopup.addItems(withTitles: LayerBlendMode.allCases.map(\.rawValue))
        blendPopup.target = self
        blendPopup.action = #selector(blendModeChanged(_:))
        blendPopup.translatesAutoresizingMaskIntoConstraints = false

        opacitySlider.controlSize = .mini
        opacitySlider.target = self
        opacitySlider.action = #selector(opacityChanged(_:))
        opacitySlider.isContinuous = true
        opacitySlider.translatesAutoresizingMaskIntoConstraints = false

        opacityValueLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        opacityValueLabel.textColor = .secondaryLabelColor
        opacityValueLabel.alignment = .right
        opacityValueLabel.translatesAutoresizingMaskIntoConstraints = false
        opacityValueLabel.widthAnchor.constraint(equalToConstant: 32).isActive = true

        let opacityRow = NSStackView(views: [opacitySlider, opacityValueLabel])
        opacityRow.orientation = .horizontal
        opacityRow.spacing = 4
        opacityRow.alignment = .centerY
        opacityRow.translatesAutoresizingMaskIntoConstraints = false

        // Layer list table
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("LayerColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 30
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.allowsEmptySelection = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.registerForDraggedTypes([Self.dragPasteboardType])

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Bottom action bar
        let addBtn = makeIconButton(symbol: "plus", tooltip: "Add New Layer (⌘⇧N)", action: #selector(addLayerAction(_:)))
        let delBtn = makeIconButton(symbol: "minus", tooltip: "Delete Layer", action: #selector(deleteLayerAction(_:)))
        let dupBtn = makeIconButton(symbol: "plus.square.on.square", tooltip: "Duplicate Layer (⌘⇧D)", action: #selector(duplicateLayerAction(_:)))
        let upBtn = makeIconButton(symbol: "arrow.up", tooltip: "Move Layer Up (⌘])", action: #selector(moveUpAction(_:)))
        let downBtn = makeIconButton(symbol: "arrow.down", tooltip: "Move Layer Down (⌘[)", action: #selector(moveDownAction(_:)))
        let mergeBtn = makeIconButton(symbol: "square.stack.3d.down.right", tooltip: "Merge Layer Down (⌘⇧M)", action: #selector(mergeDownAction(_:)))

        let toolbar = NSStackView(views: [addBtn, delBtn, dupBtn, upBtn, downBtn, mergeBtn])
        toolbar.orientation = .horizontal
        toolbar.distribution = .fillEqually
        toolbar.spacing = 2
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let topSep = makeSeparator()
        let bottomSep = makeSeparator()

        for v in [header, blendPopup, opacityRow, topSep, scrollView, bottomSep, toolbar] {
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),

            blendPopup.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            blendPopup.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            blendPopup.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),

            opacityRow.topAnchor.constraint(equalTo: blendPopup.bottomAnchor, constant: 4),
            opacityRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            opacityRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),

            topSep.topAnchor.constraint(equalTo: opacityRow.bottomAnchor, constant: 6),
            topSep.leadingAnchor.constraint(equalTo: leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: trailingAnchor),

            toolbar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            toolbar.heightAnchor.constraint(equalToConstant: 24),

            bottomSep.bottomAnchor.constraint(equalTo: toolbar.topAnchor, constant: -4),
            bottomSep.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    private func makeIconButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let btn = NSButton()
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.bezelStyle = .recessed
        btn.isBordered = false
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    private func makeSeparator() -> NSView {
        let line = NSView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.cgColor
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    // MARK: - Reload & Index Mapping (topmost layer = row 0)

    private func layerIndex(forRow row: Int) -> Int? {
        guard let count = document?.layers.count, row >= 0, row < count else { return nil }
        return count - 1 - row
    }

    private func row(forLayerIndex index: Int) -> Int? {
        guard let count = document?.layers.count, index >= 0, index < count else { return nil }
        return count - 1 - index
    }

    func reload() {
        isReloading = true
        tableView.reloadData()
        if let doc = document, let selectedRow = row(forLayerIndex: doc.activeLayerIndex) {
            tableView.selectRowIndexes(IndexSet(integer: selectedRow), byExtendingSelection: false)
        }
        syncActiveLayerControls()
        isReloading = false
    }

    private func syncActiveLayerControls() {
        guard let layer = document?.activeLayer else {
            blendPopup.isEnabled = false
            opacitySlider.isEnabled = false
            opacityValueLabel.stringValue = ""
            return
        }
        blendPopup.isEnabled = true
        opacitySlider.isEnabled = true
        if let idx = LayerBlendMode.allCases.firstIndex(of: layer.blendMode) {
            blendPopup.selectItem(at: idx)
        }
        let pct = Int(round(layer.opacity * 100))
        opacitySlider.doubleValue = Double(pct)
        opacityValueLabel.stringValue = "\(pct)%"
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        document?.layers.count ?? 0
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString("\(row)", forType: Self.dragPasteboardType)
        return item
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        if dropOperation == .above {
            return .move
        }
        return []
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard let doc = document,
              let str = info.draggingPasteboard.string(forType: Self.dragPasteboardType),
              let sourceRow = Int(str),
              let sourceLayerIdx = layerIndex(forRow: sourceRow)
        else {
            return false
        }

        // Convert target table row into destination layer index
        var targetRow = row
        if sourceRow < targetRow {
            targetRow -= 1
        }
        targetRow = max(0, min(doc.layers.count - 1, targetRow))
        guard let destLayerIdx = layerIndex(forRow: targetRow) else { return false }

        doc.moveLayer(from: sourceLayerIdx, to: destLayerIdx)
        doc.recordHistory("Reorder Layer")
        reload()
        onLayersChanged?()
        return true
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let doc = document, let idx = layerIndex(forRow: row) else { return nil }
        let layer = doc.layers[idx]

        let cell = NSView()

        let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(visibilityToggled(_:)))
        check.state = layer.isVisible ? .on : .off
        check.tag = idx
        check.controlSize = .small
        check.translatesAutoresizingMaskIntoConstraints = false

        let thumbView = NSImageView()
        thumbView.image = layer.makeThumbnail()
        thumbView.imageScaling = .scaleAxesIndependently
        thumbView.translatesAutoresizingMaskIntoConstraints = false

        let nameField = NSTextField(string: layer.name)
        nameField.isBordered = false
        nameField.drawsBackground = false
        nameField.font = .systemFont(ofSize: 11)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.tag = idx
        nameField.target = self
        nameField.action = #selector(layerRenamed(_:))
        nameField.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(check)
        cell.addSubview(thumbView)
        cell.addSubview(nameField)

        NSLayoutConstraint.activate([
            check.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            check.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            check.widthAnchor.constraint(equalToConstant: 18),

            thumbView.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: 4),
            thumbView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 28),
            thumbView.heightAnchor.constraint(equalToConstant: 22),

            nameField.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 6),
            nameField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            nameField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])

        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let doc = document else { return }
        let row = tableView.selectedRow
        if let idx = layerIndex(forRow: row) {
            doc.activeLayerIndex = idx
            syncActiveLayerControls()
        }
    }

    // MARK: - Actions

    @objc private func visibilityToggled(_ sender: NSButton) {
        guard let doc = document, doc.layers.indices.contains(sender.tag) else { return }
        doc.layers[sender.tag].isVisible = (sender.state == .on)
        doc.recordHistory("Toggle Visibility")
        onLayersChanged?()
    }

    @objc private func layerRenamed(_ sender: NSTextField) {
        guard let doc = document, doc.layers.indices.contains(sender.tag) else { return }
        let trimmed = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            doc.layers[sender.tag].name = trimmed
            doc.recordHistory("Rename Layer")
            onLayersChanged?()
        } else {
            sender.stringValue = doc.layers[sender.tag].name
        }
    }

    @objc private func blendModeChanged(_ sender: NSPopUpButton) {
        guard let doc = document, let layer = doc.activeLayer else { return }
        let idx = sender.indexOfSelectedItem
        guard LayerBlendMode.allCases.indices.contains(idx) else { return }
        layer.blendMode = LayerBlendMode.allCases[idx]
        doc.recordHistory("Blend Mode: \(layer.blendMode.rawValue)")
        onLayersChanged?()
    }

    @objc private func opacityChanged(_ sender: NSSlider) {
        guard let doc = document, let layer = doc.activeLayer else { return }
        let pct = Int(round(sender.doubleValue))
        layer.opacity = CGFloat(pct) / 100.0
        opacityValueLabel.stringValue = "\(pct)%"
        doc.isDirty = true
        if NSApp.currentEvent?.type == .leftMouseUp {
            doc.recordHistory("Layer Opacity (\(pct)%)")
        }
        onLayersChanged?()
    }

    @objc func addLayerAction(_ sender: Any?) {
        guard let doc = document else { return }
        doc.addLayer()
        doc.recordHistory("Add Layer")
        reload()
        onLayersChanged?()
    }

    @objc func deleteLayerAction(_ sender: Any?) {
        guard let doc = document, doc.deleteActiveLayer() else { return }
        doc.recordHistory("Delete Layer")
        reload()
        onLayersChanged?()
    }

    @objc func duplicateLayerAction(_ sender: Any?) {
        guard let doc = document, doc.duplicateActiveLayer() != nil else { return }
        doc.recordHistory("Duplicate Layer")
        reload()
        onLayersChanged?()
    }

    @objc func moveUpAction(_ sender: Any?) {
        guard let doc = document, doc.moveActiveLayerUp() else { return }
        doc.recordHistory("Move Layer Up")
        reload()
        onLayersChanged?()
    }

    @objc func moveDownAction(_ sender: Any?) {
        guard let doc = document, doc.moveActiveLayerDown() else { return }
        doc.recordHistory("Move Layer Down")
        reload()
        onLayersChanged?()
    }

    @objc func mergeDownAction(_ sender: Any?) {
        guard let doc = document, doc.mergeActiveLayerDown() else { return }
        doc.recordHistory("Merge Layer Down")
        reload()
        onLayersChanged?()
    }
}
