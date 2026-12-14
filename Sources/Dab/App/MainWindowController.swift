import AppKit
import UniformTypeIdentifiers

final class MainWindowController: NSWindowController {
    private(set) var documents: [DabDocument] = []
    private(set) var activeIndex: Int = 0

    private let toolState = ToolState()
    private let tabStack = NSStackView()
    private lazy var toolOptionsBar = ToolOptionsBar(toolState: toolState)
    private lazy var toolsPanel = ToolsPanel(toolState: toolState)
    private lazy var colorsPanel = ColorsPanel(toolState: toolState)
    private let canvasView = CanvasView()
    private let hRuler = RulerView(orientation: .horizontal)
    private let vRuler = RulerView(orientation: .vertical)
    private let rulerCorner = NSView()
    private var hRulerHeightConstraint: NSLayoutConstraint!
    private var vRulerWidthConstraint: NSLayoutConstraint!
    private var showRulers = true
    private let layersPanel = LayersPanel()
    private let historyPanel = HistoryPanel()
    private let statusLeftLabel = NSTextField(labelWithString: "")
    private let statusCursorLabel = NSTextField(labelWithString: "")
    private let statusSelectionLabel = NSTextField(labelWithString: "")
    private let statusZoomLabel = NSTextField(labelWithString: "100%")
    private var zoomSlider: NSSlider!

    var activeDocument: DabDocument? {
        guard documents.indices.contains(activeIndex) else { return nil }
        return documents[activeIndex]
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Dab"
        window.minSize = NSSize(width: 800, height: 540)
        window.center()

        super.init(window: window)
        buildLayout(in: window)
        wireCanvasCallbacks()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    // MARK: - Layout

    private func buildLayout(in window: NSWindow) {
        let root = NSView(frame: window.contentLayoutRect)
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        // 1. Top Tool Options Bar
        toolOptionsBar.translatesAutoresizingMaskIntoConstraints = false

        // 2. Document Tab Strip (Paint.NET thumbnail tabs)
        let tabBar = makeChromeBar(height: 36)
        tabStack.orientation = .horizontal
        tabStack.spacing = 6
        tabStack.alignment = .centerY
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(tabStack)
        NSLayoutConstraint.activate([
            tabStack.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor, constant: 8),
            tabStack.trailingAnchor.constraint(lessThanOrEqualTo: tabBar.trailingAnchor, constant: -8),
            tabStack.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor)
        ])

        // 3. Left Docked Tools Sidebar
        toolsPanel.translatesAutoresizingMaskIntoConstraints = false

        // 4. Right Docked Inspector Sidebar (explicit edge-to-edge Auto Layout — no NSStackView width bugs!)
        let rightSidebar = NSView()
        rightSidebar.translatesAutoresizingMaskIntoConstraints = false
        rightSidebar.wantsLayer = true
        rightSidebar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        layersPanel.translatesAutoresizingMaskIntoConstraints = false
        layersPanel.onLayersChanged = { [weak self] in
            guard let self else { return }
            self.canvasView.rebuildComposite()
            self.historyPanel.reload()
            self.rebuildTabs()
            self.updateStatusBar()
        }

        historyPanel.translatesAutoresizingMaskIntoConstraints = false
        historyPanel.onHistoryRestored = { [weak self] in
            guard let self else { return }
            self.canvasView.rebuildComposite()
            self.layersPanel.reload()
            self.rebuildTabs()
            self.updateStatusBar()
        }

        colorsPanel.translatesAutoresizingMaskIntoConstraints = false
        let sepLayersHist = makeHorizontalSeparator()
        let sepHistColors = makeHorizontalSeparator()

        for v in [layersPanel, sepLayersHist, historyPanel, sepHistColors, colorsPanel] {
            rightSidebar.addSubview(v)
        }

        NSLayoutConstraint.activate([
            layersPanel.topAnchor.constraint(equalTo: rightSidebar.topAnchor),
            layersPanel.leadingAnchor.constraint(equalTo: rightSidebar.leadingAnchor),
            layersPanel.trailingAnchor.constraint(equalTo: rightSidebar.trailingAnchor),

            sepLayersHist.topAnchor.constraint(equalTo: layersPanel.bottomAnchor),
            sepLayersHist.leadingAnchor.constraint(equalTo: rightSidebar.leadingAnchor),
            sepLayersHist.trailingAnchor.constraint(equalTo: rightSidebar.trailingAnchor),

            historyPanel.topAnchor.constraint(equalTo: sepLayersHist.bottomAnchor),
            historyPanel.leadingAnchor.constraint(equalTo: rightSidebar.leadingAnchor),
            historyPanel.trailingAnchor.constraint(equalTo: rightSidebar.trailingAnchor),
            historyPanel.heightAnchor.constraint(equalTo: layersPanel.heightAnchor),

            sepHistColors.topAnchor.constraint(equalTo: historyPanel.bottomAnchor),
            sepHistColors.leadingAnchor.constraint(equalTo: rightSidebar.leadingAnchor),
            sepHistColors.trailingAnchor.constraint(equalTo: rightSidebar.trailingAnchor),

            colorsPanel.topAnchor.constraint(equalTo: sepHistColors.bottomAnchor),
            colorsPanel.bottomAnchor.constraint(equalTo: rightSidebar.bottomAnchor),
            colorsPanel.leadingAnchor.constraint(equalTo: rightSidebar.leadingAnchor),
            colorsPanel.trailingAnchor.constraint(equalTo: rightSidebar.trailingAnchor),
            colorsPanel.heightAnchor.constraint(equalToConstant: 204)
        ])

        // 5. Center Canvas + Rulers
        canvasView.translatesAutoresizingMaskIntoConstraints = false
        hRuler.translatesAutoresizingMaskIntoConstraints = false
        vRuler.translatesAutoresizingMaskIntoConstraints = false
        rulerCorner.translatesAutoresizingMaskIntoConstraints = false
        rulerCorner.wantsLayer = true
        rulerCorner.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        // 6. Bottom Status Bar
        let statusBar = makeChromeBar(height: 24)
        statusLeftLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLeftLabel.textColor = .secondaryLabelColor
        statusLeftLabel.translatesAutoresizingMaskIntoConstraints = false

        statusCursorLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusCursorLabel.textColor = .secondaryLabelColor
        statusCursorLabel.translatesAutoresizingMaskIntoConstraints = false

        statusSelectionLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusSelectionLabel.textColor = .secondaryLabelColor
        statusSelectionLabel.translatesAutoresizingMaskIntoConstraints = false

        let zoomOutBtn = makeStatusButton(title: "−", action: #selector(zoomOutAction(_:)))
        let zoomInBtn = makeStatusButton(title: "+", action: #selector(zoomInAction(_:)))
        let fitBtn = makeStatusButton(title: "Fit", action: #selector(zoomToFitAction(_:)))

        zoomSlider = NSSlider(value: 0, minValue: -1.3, maxValue: 1.5, target: self, action: #selector(zoomSliderChanged(_:)))
        zoomSlider.controlSize = .mini
        zoomSlider.translatesAutoresizingMaskIntoConstraints = false
        zoomSlider.widthAnchor.constraint(equalToConstant: 90).isActive = true

        statusZoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusZoomLabel.textColor = .secondaryLabelColor
        statusZoomLabel.alignment = .right
        statusZoomLabel.translatesAutoresizingMaskIntoConstraints = false
        statusZoomLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true

        let zoomControls = NSStackView(views: [fitBtn, zoomOutBtn, zoomSlider, zoomInBtn, statusZoomLabel])
        zoomControls.orientation = .horizontal
        zoomControls.spacing = 4
        zoomControls.alignment = .centerY
        zoomControls.translatesAutoresizingMaskIntoConstraints = false

        statusBar.addSubview(statusLeftLabel)
        statusBar.addSubview(statusCursorLabel)
        statusBar.addSubview(statusSelectionLabel)
        statusBar.addSubview(zoomControls)
        NSLayoutConstraint.activate([
            statusLeftLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 10),
            statusLeftLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            statusCursorLabel.leadingAnchor.constraint(equalTo: statusLeftLabel.trailingAnchor, constant: 18),
            statusCursorLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            statusSelectionLabel.leadingAnchor.constraint(equalTo: statusCursorLabel.trailingAnchor, constant: 18),
            statusSelectionLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            zoomControls.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            zoomControls.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])

        // Separators
        let sep1 = makeHorizontalSeparator()
        let sep2 = makeHorizontalSeparator()
        let sepBottom = makeHorizontalSeparator()
        let sepLeft = makeVerticalSeparator()
        let sepRight = makeVerticalSeparator()

        // Add canvasView FIRST (lowest z-order) so chrome panels always sit cleanly above it
        for v in [canvasView, rulerCorner, hRuler, vRuler, toolOptionsBar, sep1, tabBar, sep2, toolsPanel, sepLeft, sepRight, rightSidebar, sepBottom, statusBar] {
            root.addSubview(v)
        }

        hRulerHeightConstraint = hRuler.heightAnchor.constraint(equalToConstant: RulerView.thickness)
        vRulerWidthConstraint = vRuler.widthAnchor.constraint(equalToConstant: RulerView.thickness)

        NSLayoutConstraint.activate([
            toolOptionsBar.topAnchor.constraint(equalTo: root.topAnchor),
            toolOptionsBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolOptionsBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            sep1.topAnchor.constraint(equalTo: toolOptionsBar.bottomAnchor),
            sep1.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep1.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            tabBar.topAnchor.constraint(equalTo: sep1.bottomAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            sep2.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            sep2.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep2.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            sepBottom.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            sepBottom.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sepBottom.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            toolsPanel.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            toolsPanel.bottomAnchor.constraint(equalTo: sepBottom.topAnchor),
            toolsPanel.leadingAnchor.constraint(equalTo: root.leadingAnchor),

            sepLeft.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            sepLeft.bottomAnchor.constraint(equalTo: sepBottom.topAnchor),
            sepLeft.leadingAnchor.constraint(equalTo: toolsPanel.trailingAnchor),

            rightSidebar.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            rightSidebar.bottomAnchor.constraint(equalTo: sepBottom.topAnchor),
            rightSidebar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rightSidebar.widthAnchor.constraint(equalToConstant: 240),

            sepRight.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            sepRight.bottomAnchor.constraint(equalTo: sepBottom.topAnchor),
            sepRight.trailingAnchor.constraint(equalTo: rightSidebar.leadingAnchor),

            rulerCorner.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            rulerCorner.leadingAnchor.constraint(equalTo: sepLeft.trailingAnchor),
            rulerCorner.widthAnchor.constraint(equalTo: vRuler.widthAnchor),
            rulerCorner.heightAnchor.constraint(equalTo: hRuler.heightAnchor),

            hRuler.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            hRuler.leadingAnchor.constraint(equalTo: rulerCorner.trailingAnchor),
            hRuler.trailingAnchor.constraint(equalTo: sepRight.leadingAnchor),
            hRulerHeightConstraint,

            vRuler.topAnchor.constraint(equalTo: rulerCorner.bottomAnchor),
            vRuler.bottomAnchor.constraint(equalTo: sepBottom.topAnchor),
            vRuler.leadingAnchor.constraint(equalTo: sepLeft.trailingAnchor),
            vRulerWidthConstraint,

            canvasView.topAnchor.constraint(equalTo: hRuler.bottomAnchor),
            canvasView.bottomAnchor.constraint(equalTo: sepBottom.topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: vRuler.trailingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: sepRight.leadingAnchor)
        ])
    }

    private func makeChromeBar(height: CGFloat) -> NSView {
        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        bar.heightAnchor.constraint(equalToConstant: height).isActive = true
        return bar
    }

    private func makeSidebarBox(title: String, width: CGFloat) -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view.widthAnchor.constraint(equalToConstant: width).isActive = true

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)
        ])
        return view
    }

    private func makeInspectorSection(title: String, placeholder: String) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let header = NSTextField(labelWithString: title)
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .labelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        let body = NSTextField(labelWithString: placeholder)
        body.font = .systemFont(ofSize: 11)
        body.textColor = .tertiaryLabelColor
        body.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(header)
        container.addSubview(body)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            body.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            body.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }

    private func makeHorizontalSeparator() -> NSView {
        let line = NSView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.cgColor
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    private func makeVerticalSeparator() -> NSView {
        let line = NSView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.cgColor
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    private func makeStatusButton(title: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .recessed
        btn.controlSize = .mini
        btn.font = .systemFont(ofSize: 10, weight: .medium)
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    private func wireCanvasCallbacks() {
        canvasView.toolState = toolState

        toolState.onToolChanged = { [weak self] in
            guard let self else { return }
            let active = self.toolState.activeTool
            if active != .move {
                self.canvasView.commitFloatingIfNeeded(clearSelectionAfter: false)
            }
            if active != .text {
                self.canvasView.commitActiveTextIfNeeded()
            }
            if active != .line && active != .rectangle && active != .ellipse {
                self.canvasView.commitActiveShapeIfNeeded()
            }
            self.toolsPanel.syncSelection()
            self.toolOptionsBar.rebuildForActiveTool()
            self.window?.makeFirstResponder(self.canvasView)
            self.window?.invalidateCursorRects(for: self.canvasView)
            self.canvasView.needsDisplay = true
        }
        toolState.onOptionChanged = { [weak self] in
            guard let self else { return }
            self.toolOptionsBar.syncValuesFromState()
            self.window?.invalidateCursorRects(for: self.canvasView)
            self.canvasView.needsDisplay = true
        }
        toolState.onColorChange = { [weak self] in
            self?.colorsPanel.syncFromState()
            self?.canvasView.needsDisplay = true
        }

        canvasView.onZoomChanged = { [weak self] zoom in
            guard let self else { return }
            let pct = Int(round(zoom * 100))
            self.statusZoomLabel.stringValue = "\(pct)%"
            self.zoomSlider?.doubleValue = log10(Double(zoom))
        }
        canvasView.onCursorMoved = { [weak self] pt in
            guard let self else { return }
            if let pt {
                self.statusCursorLabel.stringValue = "X: \(Int(pt.x))  Y: \(Int(pt.y))"
                self.hRuler.cursorImageCoord = pt.x
                self.vRuler.cursorImageCoord = pt.y
            } else {
                self.statusCursorLabel.stringValue = ""
                self.hRuler.cursorImageCoord = nil
                self.vRuler.cursorImageCoord = nil
            }
        }
        canvasView.onViewportChanged = { [weak self] docViewRect, zoom in
            guard let self else { return }
            self.hRuler.zoom = zoom
            self.hRuler.canvasOrigin = docViewRect.minX
            self.vRuler.zoom = zoom
            self.vRuler.canvasOrigin = docViewRect.maxY
        }
        canvasView.onDocumentEdited = { [weak self] in
            guard let self else { return }
            self.layersPanel.reload()
            self.historyPanel.reload()
            self.rebuildTabs()
        }
        canvasView.onColorPicked = { [weak self] in
            self?.colorsPanel.syncFromState()
        }
        canvasView.onToolShortcut = { [weak self] _ in
            guard let self else { return }
            self.toolsPanel.syncSelection()
            self.toolOptionsBar.rebuildForActiveTool()
        }
        canvasView.onSelectionChanged = { [weak self] bounds in
            guard let self else { return }
            if let bounds, !bounds.isEmpty {
                self.statusSelectionLabel.stringValue = "Selection: \(Int(bounds.width)) × \(Int(bounds.height))"
                self.hRuler.selectionRange = (bounds.minX, bounds.maxX)
                self.vRuler.selectionRange = (bounds.minY, bounds.maxY)
            } else {
                self.statusSelectionLabel.stringValue = ""
                self.hRuler.selectionRange = nil
                self.vRuler.selectionRange = nil
            }
        }
        canvasView.onFilesDropped = { [weak self] urls in
            for url in urls {
                self?.openURL(url)
            }
        }
        canvasView.onUndoRequested = { [weak self] in
            self?.undoAction(nil)
        }
        canvasView.onRedoRequested = { [weak self] in
            self?.redoAction(nil)
        }
    }

    // MARK: - Clipboard (Step 10)

    @objc func copyAction(_ sender: Any?) {
        guard let doc = activeDocument, let layer = doc.activeLayer else { return }
        let cgImage: CGImage?
        if let sel = doc.selection, !sel.isEmpty {
            cgImage = sel.extractPixels(from: layer, clearSource: false)?.cropping(to: sel.bounds.integral)
        } else {
            cgImage = layer.makeImage()
        }
        guard let cgImage else { return }
        writeImageToPasteboard(cgImage)
    }

    @objc func copyMergedAction(_ sender: Any?) {
        guard let doc = activeDocument, var composite = doc.compositeImage() else { return }
        if let sel = doc.selection, !sel.isEmpty,
           let cropped = composite.cropping(to: sel.bounds.integral) {
            composite = cropped
        }
        writeImageToPasteboard(composite)
    }

    @objc func cutAction(_ sender: Any?) {
        guard let doc = activeDocument, let layer = doc.activeLayer else { return }
        if let sel = doc.selection, !sel.isEmpty {
            if let extracted = sel.extractPixels(from: layer, clearSource: true),
               let cropped = extracted.cropping(to: sel.bounds.integral) {
                writeImageToPasteboard(cropped)
            }
        } else if let full = layer.makeImage() {
            writeImageToPasteboard(full)
            layer.context.clear(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
        }
        layer.markPixelsModified()
        doc.recordHistory("Cut")
        canvasView.rebuildComposite()
        layersPanel.reload()
        historyPanel.reload()
        rebuildTabs()
    }

    @objc func pasteAction(_ sender: Any?) {
        guard let cgImage = readImageFromPasteboard() else { return }
        guard let doc = activeDocument else {
            pasteIntoNewImageAction(sender)
            return
        }

        canvasView.commitFloatingIfNeeded(clearSelectionAfter: false)

        // Paint.NET behavior: ask whether to expand canvas if pasted image is larger
        if cgImage.width > doc.width || cgImage.height > doc.height {
            let alert = NSAlert()
            alert.messageText = "The image being pasted is larger than the canvas size."
            alert.informativeText = "Pasted image: \(cgImage.width) × \(cgImage.height) px\nCanvas size: \(doc.width) × \(doc.height) px"
            alert.addButton(withTitle: "Expand canvas")
            alert.addButton(withTitle: "Keep canvas size")
            alert.addButton(withTitle: "Cancel")

            let resp = alert.runModal()
            if resp == .alertThirdButtonReturn { return }
            if resp == .alertFirstButtonReturn {
                ImageOps.changeCanvasSize(
                    doc,
                    newWidth: max(doc.width, cgImage.width),
                    newHeight: max(doc.height, cgImage.height),
                    anchor: .topLeft
                )
                refreshAfterGeometryChange()
            }
        }

        // Switch to Move Selected Pixels and float the pasted image with resize handles
        toolState.activeTool = .move
        canvasView.beginFloatingPaste(image: cgImage)
    }

    @objc func pasteIntoNewLayerAction(_ sender: Any?) {
        guard let cgImage = readImageFromPasteboard() else { return }
        guard let doc = activeDocument else {
            pasteIntoNewImageAction(sender)
            return
        }
        canvasView.commitFloatingIfNeeded(clearSelectionAfter: false)
        doc.addLayer(name: "Pasted Layer")
        layersPanel.reload()
        updateStatusBar()
        toolState.activeTool = .move
        canvasView.beginFloatingPaste(image: cgImage)
    }

    @objc func fillSelectionAction(_ sender: Any?) {
        guard let doc = activeDocument, let layer = doc.activeLayer else { return }
        let color = toolState.primaryColor
        if let sel = doc.selection, !sel.isEmpty {
            let dirty = sel.fillSelectedPixels(on: layer, color: color)
            if !dirty.isEmpty {
                doc.recordHistory("Fill Selection")
                canvasView.recomposite(in: dirty)
                layersPanel.reload()
                historyPanel.reload()
                rebuildTabs()
            }
        } else {
            layer.fill(color: color)
            doc.recordHistory("Fill Layer")
            canvasView.rebuildComposite()
            layersPanel.reload()
            historyPanel.reload()
            rebuildTabs()
        }
    }

    @objc func pasteIntoNewImageAction(_ sender: Any?) {
        guard let cgImage = readImageFromPasteboard() else { return }
        guard let layer = Layer(name: "Background", width: cgImage.width, height: cgImage.height) else { return }
        layer.draw(image: cgImage)
        let doc = DabDocument(
            title: "Clipboard \(documents.count + 1)",
            width: cgImage.width,
            height: cgImage.height,
            layers: [layer]
        )
        addDocument(doc)
    }

    private func writeImageToPasteboard(_ cgImage: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let nsImg = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        pb.writeObjects([nsImg])
    }

    private func readImageFromPasteboard() -> CGImage? {
        let pb = NSPasteboard.general
        guard let nsImg = NSImage(pasteboard: pb) else { return nil }
        var rect = NSRect(origin: .zero, size: nsImg.size)
        return nsImg.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    // MARK: - History Actions

    @objc func undoAction(_ sender: Any?) { historyPanel.undoClicked(sender) }
    @objc func redoAction(_ sender: Any?) { historyPanel.redoClicked(sender) }

    // MARK: - Adjustments (Step 7)

    func runInstantFilter(label: String, transform: (CGImage) -> CGImage?) {
        guard let doc = activeDocument, let layer = doc.activeLayer, let original = layer.makeImage() else { return }
        guard let filtered = transform(original) else { return }
        Adjustments.writeFiltered(filtered, onto: layer, original: original, selection: doc.selection)
        layer.markPixelsModified()
        doc.recordHistory(label)
        canvasView.rebuildComposite()
        layersPanel.reload()
        historyPanel.reload()
        rebuildTabs()
    }

    func runLiveFilterDialog(
        title: String,
        params: [SliderParam],
        transform: @escaping (CGImage, [Double]) -> CGImage?
    ) {
        guard let doc = activeDocument, let layer = doc.activeLayer, let original = layer.makeImage() else { return }
        let selection = doc.selection

        let dialog = LiveFilterDialog(title: title, params: params) { [weak self] values in
            guard let self, let filtered = transform(original, values) else { return }
            Adjustments.writeFiltered(filtered, onto: layer, original: original, selection: selection)
            self.canvasView.rebuildComposite()
        }

        if dialog.runModal() {
            layer.markPixelsModified()
            doc.recordHistory(title)
            layersPanel.reload()
            historyPanel.reload()
            rebuildTabs()
        } else {
            layer.draw(image: original)
            canvasView.rebuildComposite()
        }
    }

    @objc func brightnessContrastAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Brightness / Contrast",
            params: [
                SliderParam(name: "Brightness:", min: -0.5, max: 0.5, initial: 0.0) { String(format: "%+.0f%%", $0 * 200) },
                SliderParam(name: "Contrast:", min: 0.25, max: 2.5, initial: 1.0) { String(format: "%.0f%%", $0 * 100) }
            ]
        ) { img, vals in
            Adjustments.applyBrightnessContrast(to: img, brightness: CGFloat(vals[0]), contrast: CGFloat(vals[1]))
        }
    }

    @objc func hueSaturationAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Hue / Saturation",
            params: [
                SliderParam(name: "Hue:", min: -180, max: 180, initial: 0) { String(format: "%.0f°", $0) },
                SliderParam(name: "Saturation:", min: 0.0, max: 2.0, initial: 1.0) { String(format: "%.0f%%", $0 * 100) },
                SliderParam(name: "Lightness:", min: -0.5, max: 0.5, initial: 0.0) { String(format: "%+.0f%%", $0 * 200) }
            ]
        ) { img, vals in
            Adjustments.applyHueSaturation(
                to: img,
                hueDegrees: CGFloat(vals[0]),
                saturation: CGFloat(vals[1]),
                lightness: CGFloat(vals[2])
            )
        }
    }

    @objc func levelsAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Levels",
            params: [
                SliderParam(name: "Shadows:", min: 0.0, max: 0.85, initial: 0.0) { String(format: "%.0f", $0 * 255) },
                SliderParam(name: "Highlights:", min: 0.15, max: 1.0, initial: 1.0) { String(format: "%.0f", $0 * 255) },
                SliderParam(name: "Gamma:", min: 0.2, max: 3.0, initial: 1.0) { String(format: "%.2f", $0) }
            ]
        ) { img, vals in
            Adjustments.applyLevels(to: img, inputBlack: CGFloat(vals[0]), inputWhite: CGFloat(vals[1]), gamma: CGFloat(vals[2]))
        }
    }

    @objc func curvesAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Curves",
            params: [
                SliderParam(name: "Blacks:", min: 0.0, max: 1.0, initial: 0.0) { String(format: "%.2f", $0) },
                SliderParam(name: "Shadows:", min: 0.0, max: 1.0, initial: 0.25) { String(format: "%.2f", $0) },
                SliderParam(name: "Midtones:", min: 0.0, max: 1.0, initial: 0.50) { String(format: "%.2f", $0) },
                SliderParam(name: "Lights:", min: 0.0, max: 1.0, initial: 0.75) { String(format: "%.2f", $0) },
                SliderParam(name: "Whites:", min: 0.0, max: 1.0, initial: 1.0) { String(format: "%.2f", $0) }
            ]
        ) { img, vals in
            Adjustments.applyCurves(
                to: img,
                p0: CGFloat(vals[0]),
                p1: CGFloat(vals[1]),
                p2: CGFloat(vals[2]),
                p3: CGFloat(vals[3]),
                p4: CGFloat(vals[4])
            )
        }
    }

    @objc func invertColorsAction(_ sender: Any?) {
        runInstantFilter(label: "Invert Colors") { Adjustments.applyInvert(to: $0) }
    }

    @objc func blackAndWhiteAction(_ sender: Any?) {
        runInstantFilter(label: "Black and White") { Adjustments.applyBlackAndWhite(to: $0) }
    }

    @objc func sepiaAction(_ sender: Any?) {
        runInstantFilter(label: "Sepia") { Adjustments.applySepia(to: $0) }
    }

    @objc func autoLevelAction(_ sender: Any?) {
        runInstantFilter(label: "Auto-Level") { Adjustments.applyAutoLevel(to: $0) }
    }

    @objc func exposureAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Exposure",
            params: [
                SliderParam(name: "Exposure:", min: -3.0, max: 3.0, initial: 0.0) { String(format: "%+.2f EV", $0) }
            ]
        ) { img, vals in
            Adjustments.applyExposure(to: img, ev: CGFloat(vals[0]))
        }
    }

    @objc func shadowsHighlightsAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Shadows / Highlights",
            params: [
                SliderParam(name: "Shadows:", min: -1.0, max: 1.0, initial: 0.0) { String(format: "%+.0f%%", $0 * 100) },
                SliderParam(name: "Highlights:", min: 0.0, max: 1.0, initial: 1.0) { String(format: "%.0f%%", $0 * 100) }
            ]
        ) { img, vals in
            Adjustments.applyShadowsHighlights(to: img, shadows: CGFloat(vals[0]), highlights: CGFloat(vals[1]))
        }
    }

    @objc func posterizeAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Posterize",
            params: [
                SliderParam(name: "Levels:", min: 2, max: 32, initial: 6) { "\(Int(round($0)))" }
            ]
        ) { img, vals in
            Adjustments.applyPosterize(to: img, levels: CGFloat(vals[0]))
        }
    }

    @objc func temperatureTintAction(_ sender: Any?) {
        runLiveFilterDialog(
            title: "Temperature / Tint",
            params: [
                SliderParam(name: "Temp:", min: 2500, max: 11000, initial: 6500) { "\(Int(round($0))) K" },
                SliderParam(name: "Tint:", min: -120, max: 120, initial: 0) { String(format: "%+.0f", $0) }
            ]
        ) { img, vals in
            Adjustments.applyTemperatureTint(to: img, temperature: CGFloat(vals[0]), tint: CGFloat(vals[1]))
        }
    }

    private var lastEffectTitle: String?
    private var lastEffectApply: ((CGImage) -> CGImage?)?
    var onLastEffectChanged: ((String) -> Void)?

    // MARK: - Effects (Step 8 & Phase 6)

    private func runAsyncEffect(
        title: String,
        params: [SliderParam],
        transform: @escaping ([Double], CGImage) -> CGImage?
    ) {
        guard let doc = activeDocument, let layer = doc.activeLayer else { return }
        Effects.runAsyncDialog(
            title: title,
            params: params,
            document: doc,
            layer: layer,
            canvasView: canvasView,
            transform: transform
        ) { [weak self] finalVals in
            guard let self else { return }
            self.lastEffectTitle = title
            self.lastEffectApply = { img in transform(finalVals, img) }
            self.onLastEffectChanged?(title)
            self.layersPanel.reload()
            self.historyPanel.reload()
            self.rebuildTabs()
        }
    }

    @objc func repeatLastEffectAction(_ sender: Any?) {
        guard let title = lastEffectTitle, let apply = lastEffectApply else { return }
        runInstantFilter(label: "Repeat \(title)", transform: apply)
    }

    @objc func boxBlurAction(_ sender: Any?) {
        runAsyncEffect(title: "Box Blur", params: [
            SliderParam(name: "Radius:", min: 1, max: 60, initial: 6) { String(format: "%.0f px", $0) }
        ]) { vals, img in Effects.applyBoxBlur(to: img, radius: CGFloat(vals[0])) }
    }

    @objc func motionBlurAction(_ sender: Any?) {
        runAsyncEffect(title: "Motion Blur", params: [
            SliderParam(name: "Distance:", min: 1, max: 80, initial: 15) { String(format: "%.0f px", $0) },
            SliderParam(name: "Angle:", min: -180, max: 180, initial: 0) { String(format: "%.0f°", $0) }
        ]) { vals, img in Effects.applyMotionBlur(to: img, radius: CGFloat(vals[0]), angleDegrees: CGFloat(vals[1])) }
    }

    @objc func zoomBlurAction(_ sender: Any?) {
        runAsyncEffect(title: "Zoom Blur", params: [
            SliderParam(name: "Amount:", min: 0, max: 60, initial: 15) { String(format: "%.0f", $0) }
        ]) { vals, img in Effects.applyZoomBlur(to: img, amount: CGFloat(vals[0])) }
    }

    @objc func unfocusAction(_ sender: Any?) {
        runAsyncEffect(title: "Unfocus", params: [
            SliderParam(name: "Radius:", min: 1, max: 40, initial: 6) { String(format: "%.0f px", $0) }
        ]) { vals, img in Effects.applyUnfocus(to: img, radius: CGFloat(vals[0])) }
    }

    @objc func bulgeAction(_ sender: Any?) {
        runAsyncEffect(title: "Bulge", params: [
            SliderParam(name: "Radius:", min: 20, max: 1000, initial: 300) { String(format: "%.0f px", $0) },
            SliderParam(name: "Scale:", min: -1.0, max: 1.0, initial: 0.5) { String(format: "%+.2f", $0) }
        ]) { vals, img in Effects.applyBulge(to: img, radius: CGFloat(vals[0]), scale: CGFloat(vals[1])) }
    }

    @objc func crystallizeAction(_ sender: Any?) {
        runAsyncEffect(title: "Crystallize", params: [
            SliderParam(name: "Cell Size:", min: 2, max: 100, initial: 18) { String(format: "%.0f px", $0) }
        ]) { vals, img in Effects.applyCrystallize(to: img, radius: CGFloat(vals[0])) }
    }

    @objc func twistAction(_ sender: Any?) {
        runAsyncEffect(title: "Twist", params: [
            SliderParam(name: "Radius:", min: 20, max: 1000, initial: 300) { String(format: "%.0f px", $0) },
            SliderParam(name: "Angle:", min: -360, max: 360, initial: 90) { String(format: "%.0f°", $0) }
        ]) { vals, img in Effects.applyTwist(to: img, radius: CGFloat(vals[0]), angleDegrees: CGFloat(vals[1])) }
    }

    @objc func medianAction(_ sender: Any?) {
        lastEffectTitle = "Median"
        lastEffectApply = { Effects.applyMedian(to: $0) }
        onLastEffectChanged?("Median")
        runInstantFilter(label: "Median") { Effects.applyMedian(to: $0) }
    }

    @objc func reduceNoiseAction(_ sender: Any?) {
        runAsyncEffect(title: "Reduce Noise", params: [
            SliderParam(name: "Strength:", min: 0.0, max: 0.1, initial: 0.02) { String(format: "%.3f", $0) },
            SliderParam(name: "Sharpness:", min: 0.0, max: 2.0, initial: 0.4) { String(format: "%.2f", $0) }
        ]) { vals, img in Effects.applyReduceNoise(to: img, noiseLevel: CGFloat(vals[0]), sharpness: CGFloat(vals[1])) }
    }

    @objc func glowAction(_ sender: Any?) {
        runAsyncEffect(title: "Glow", params: [
            SliderParam(name: "Radius:", min: 1, max: 40, initial: 10) { String(format: "%.0f px", $0) },
            SliderParam(name: "Intensity:", min: 0.0, max: 2.0, initial: 0.7) { String(format: "%.2f", $0) }
        ]) { vals, img in Effects.applyGlow(to: img, radius: CGFloat(vals[0]), intensity: CGFloat(vals[1])) }
    }

    @objc func inkSketchAction(_ sender: Any?) {
        lastEffectTitle = "Ink Sketch"
        lastEffectApply = { Effects.applyInkSketch(to: $0) }
        onLastEffectChanged?("Ink Sketch")
        runInstantFilter(label: "Ink Sketch") { Effects.applyInkSketch(to: $0) }
    }

    @objc func edgeDetectAction(_ sender: Any?) {
        runAsyncEffect(title: "Edge Detect", params: [
            SliderParam(name: "Intensity:", min: 0.5, max: 10.0, initial: 3.0) { String(format: "%.1f", $0) }
        ]) { vals, img in Effects.applyEdgeDetect(to: img, intensity: CGFloat(vals[0])) }
    }

    @objc func embossAction(_ sender: Any?) {
        runAsyncEffect(title: "Emboss", params: [
            SliderParam(name: "Strength:", min: 0.2, max: 3.0, initial: 1.0) { String(format: "%.1f", $0) }
        ]) { vals, img in Effects.applyEmboss(to: img, strength: CGFloat(vals[0])) }
    }

    @objc func outlineAction(_ sender: Any?) {
        runAsyncEffect(title: "Outline", params: [
            SliderParam(name: "Radius:", min: 0.5, max: 10.0, initial: 3.0) { String(format: "%.1f px", $0) }
        ]) { vals, img in Effects.applyOutline(to: img, radius: CGFloat(vals[0])) }
    }

    @objc func gaussianBlurAction(_ sender: Any?) {
        runAsyncEffect(
            title: "Gaussian Blur",
            params: [
                SliderParam(name: "Radius:", min: 0, max: 60, initial: 6) { String(format: "%.1f px", $0) }
            ]
        ) { vals, img in
            Effects.applyGaussianBlur(to: img, radius: CGFloat(vals[0]))
        }
    }

    @objc func sharpenAction(_ sender: Any?) {
        runAsyncEffect(
            title: "Sharpen",
            params: [
                SliderParam(name: "Sharpness:", min: 0, max: 3.0, initial: 0.8) { String(format: "%.2f", $0) },
                SliderParam(name: "Radius:", min: 0.5, max: 5.0, initial: 1.6) { String(format: "%.1f px", $0) }
            ]
        ) { vals, img in
            Effects.applySharpen(to: img, sharpness: CGFloat(vals[0]), radius: CGFloat(vals[1]))
        }
    }

    @objc func noiseAction(_ sender: Any?) {
        runAsyncEffect(
            title: "Add Noise",
            params: [
                SliderParam(name: "Intensity:", min: 0, max: 1.0, initial: 0.25) { String(format: "%.0f%%", $0 * 100) }
            ]
        ) { vals, img in
            Effects.applyNoise(to: img, intensity: CGFloat(vals[0]))
        }
    }

    @objc func pixelateAction(_ sender: Any?) {
        runAsyncEffect(
            title: "Pixelate",
            params: [
                SliderParam(name: "Cell Size:", min: 1, max: 80, initial: 12) { String(format: "%.0f px", $0) }
            ]
        ) { vals, img in
            Effects.applyPixelate(to: img, scale: CGFloat(vals[0]))
        }
    }

    @objc func vignetteAction(_ sender: Any?) {
        runAsyncEffect(
            title: "Vignette",
            params: [
                SliderParam(name: "Intensity:", min: 0, max: 3.0, initial: 1.2) { String(format: "%.2f", $0) },
                SliderParam(name: "Radius:", min: 0.5, max: 5.0, initial: 1.5) { String(format: "%.1f", $0) }
            ]
        ) { vals, img in
            Effects.applyVignette(to: img, intensity: CGFloat(vals[0]), radius: CGFloat(vals[1]))
        }
    }

    // MARK: - Image Menu Operations (Step 9)

    private func refreshAfterGeometryChange() {
        canvasView.rebuildComposite()
        canvasView.zoomToFit()
        layersPanel.reload()
        historyPanel.reload()
        rebuildTabs()
        updateStatusBar()
    }

    @objc func resizeImageAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        let alert = NSAlert()
        alert.messageText = "Resize Image"
        alert.informativeText = "Scale all layers to the new dimensions."
        alert.addButton(withTitle: "Resize")
        alert.addButton(withTitle: "Cancel")

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 86))
        let wLbl = NSTextField(labelWithString: "Width:")
        wLbl.frame = NSRect(x: 0, y: 60, width: 70, height: 20)
        let wField = NSTextField(string: "\(doc.width)")
        wField.frame = NSRect(x: 74, y: 58, width: 110, height: 22)

        let hLbl = NSTextField(labelWithString: "Height:")
        hLbl.frame = NSRect(x: 0, y: 32, width: 70, height: 20)
        let hField = NSTextField(string: "\(doc.height)")
        hField.frame = NSRect(x: 74, y: 30, width: 110, height: 22)

        let nearestCheck = NSButton(checkboxWithTitle: "Nearest Neighbor (pixel art)", target: nil, action: nil)
        nearestCheck.frame = NSRect(x: 0, y: 2, width: 240, height: 20)

        for v in [wLbl, wField, hLbl, hField, nearestCheck] { view.addSubview(v) }
        alert.accessoryView = view

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let newW = Int(wField.stringValue) ?? doc.width
        let newH = Int(hField.stringValue) ?? doc.height
        ImageOps.resize(doc, newWidth: newW, newHeight: newH, nearestNeighbor: nearestCheck.state == .on)
        refreshAfterGeometryChange()
    }

    @objc func canvasSizeAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        let alert = NSAlert()
        alert.messageText = "Canvas Size"
        alert.informativeText = "Change canvas dimensions without scaling pixels."
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 88))
        let wLbl = NSTextField(labelWithString: "Width:")
        wLbl.frame = NSRect(x: 0, y: 62, width: 70, height: 20)
        let wField = NSTextField(string: "\(doc.width)")
        wField.frame = NSRect(x: 74, y: 60, width: 110, height: 22)

        let hLbl = NSTextField(labelWithString: "Height:")
        hLbl.frame = NSRect(x: 0, y: 34, width: 70, height: 20)
        let hField = NSTextField(string: "\(doc.height)")
        hField.frame = NSRect(x: 74, y: 32, width: 110, height: 22)

        let aLbl = NSTextField(labelWithString: "Anchor:")
        aLbl.frame = NSRect(x: 0, y: 4, width: 70, height: 20)
        let anchorPopup = NSPopUpButton(frame: NSRect(x: 74, y: 2, width: 160, height: 24))
        anchorPopup.addItems(withTitles: CanvasAnchor.allCases.map(\.rawValue))
        anchorPopup.selectItem(at: CanvasAnchor.allCases.firstIndex(of: .center) ?? 4)

        for v in [wLbl, wField, hLbl, hField, aLbl, anchorPopup] { view.addSubview(v) }
        alert.accessoryView = view

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let newW = Int(wField.stringValue) ?? doc.width
        let newH = Int(hField.stringValue) ?? doc.height
        let anchor = CanvasAnchor.allCases[max(0, anchorPopup.indexOfSelectedItem)]
        ImageOps.changeCanvasSize(doc, newWidth: newW, newHeight: newH, anchor: anchor)
        refreshAfterGeometryChange()
    }

    @objc func cropToSelectionAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        guard ImageOps.cropToSelection(doc) else {
            presentErrorAlert(title: "No Selection", message: "Make a selection first to crop to it.")
            return
        }
        refreshAfterGeometryChange()
    }

    @objc func flipHorizontalAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        ImageOps.flipHorizontal(doc)
        refreshAfterGeometryChange()
    }

    @objc func flipVerticalAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        ImageOps.flipVertical(doc)
        refreshAfterGeometryChange()
    }

    @objc func rotate90CWAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        ImageOps.rotate90CW(doc)
        refreshAfterGeometryChange()
    }

    @objc func rotate90CCWAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        ImageOps.rotate90CCW(doc)
        refreshAfterGeometryChange()
    }

    @objc func rotate180Action(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        ImageOps.rotate180(doc)
        refreshAfterGeometryChange()
    }

    // MARK: - Selection Actions

    @objc func selectAllAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        doc.selection = SelectionMask.makeAll(width: doc.width, height: doc.height)
        canvasView.refreshSelectionOverlay()
    }

    @objc func deselectAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        if canvasView.hasFloatingTransform {
            canvasView.commitFloatingIfNeeded(clearSelectionAfter: true)
            return
        }
        doc.selection = nil
        canvasView.refreshSelectionOverlay()
    }

    @objc func invertSelectionAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        if let sel = doc.selection {
            sel.invert()
            if sel.isEmpty { doc.selection = nil }
        } else {
            doc.selection = SelectionMask.makeAll(width: doc.width, height: doc.height)
        }
        canvasView.refreshSelectionOverlay()
    }

    @objc func featherSelectionAction(_ sender: Any?) {
        guard let doc = activeDocument, let sel = doc.selection, !sel.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Feather Selection"
        alert.informativeText = "Enter feather radius in pixels (softens selection edges)."
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        input.stringValue = "8"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let radius = max(1, min(200, CGFloat(Double(input.stringValue) ?? 8)))
        sel.feather(radius: radius)
        canvasView.refreshSelectionOverlay()
    }

    // MARK: - View / Zoom Actions

    @objc func zoomInAction(_ sender: Any?) { canvasView.zoomIn() }
    @objc func zoomOutAction(_ sender: Any?) { canvasView.zoomOut() }
    @objc func zoomToActualSizeAction(_ sender: Any?) { canvasView.zoomToActualSize() }
    @objc func zoomToFitAction(_ sender: Any?) { canvasView.zoomToFit() }

    @objc func togglePixelGridAction(_ sender: Any?) {
        canvasView.showPixelGrid.toggle()
        if let item = sender as? NSMenuItem {
            item.state = canvasView.showPixelGrid ? .on : .off
        }
    }

    @objc func toggleRulersAction(_ sender: Any?) {
        showRulers.toggle()
        hRulerHeightConstraint.constant = showRulers ? RulerView.thickness : 0
        vRulerWidthConstraint.constant = showRulers ? RulerView.thickness : 0
        hRuler.isHidden = !showRulers
        vRuler.isHidden = !showRulers
        rulerCorner.isHidden = !showRulers
        if let item = sender as? NSMenuItem {
            item.state = showRulers ? .on : .off
        }
    }

    @objc func toggleSnapAction(_ sender: Any?) {
        canvasView.snapEnabled.toggle()
        if let item = sender as? NSMenuItem {
            item.state = canvasView.snapEnabled ? .on : .off
        }
    }

    @objc private func zoomSliderChanged(_ sender: NSSlider) {
        let newZoom = CGFloat(pow(10.0, sender.doubleValue))
        let center = NSPoint(x: canvasView.bounds.midX, y: canvasView.bounds.midY)
        canvasView.setZoom(newZoom, anchoredAt: center)
    }

    // MARK: - Layer Menu Actions

    @objc func addLayerAction(_ sender: Any?) { layersPanel.addLayerAction(sender) }
    @objc func deleteLayerAction(_ sender: Any?) { layersPanel.deleteLayerAction(sender) }
    @objc func duplicateLayerAction(_ sender: Any?) { layersPanel.duplicateLayerAction(sender) }
    @objc func moveLayerUpAction(_ sender: Any?) { layersPanel.moveUpAction(sender) }
    @objc func moveLayerDownAction(_ sender: Any?) { layersPanel.moveDownAction(sender) }
    @objc func mergeLayerDownAction(_ sender: Any?) { layersPanel.mergeDownAction(sender) }

    @objc func flattenImageAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        canvasView.commitFloatingIfNeeded(clearSelectionAfter: true)
        doc.flatten()
        canvasView.rebuildComposite()
        layersPanel.reload()
        historyPanel.reload()
        rebuildTabs()
        updateStatusBar()
    }

    @objc func importLayerFromFileAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .gif, .bmp]
        guard panel.runModal() == .OK, let url = panel.url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return }

        canvasView.commitFloatingIfNeeded(clearSelectionAfter: false)
        doc.addLayer(name: url.deletingPathExtension().lastPathComponent)
        layersPanel.reload()
        updateStatusBar()
        toolState.activeTool = .move
        canvasView.beginFloatingPaste(image: cgImage)
    }

    @objc func flipLayerHorizontalAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        doc.flipActiveLayer(horizontal: true)
        canvasView.rebuildComposite()
        layersPanel.reload()
        historyPanel.reload()
        rebuildTabs()
    }

    @objc func flipLayerVerticalAction(_ sender: Any?) {
        guard let doc = activeDocument else { return }
        doc.flipActiveLayer(horizontal: false)
        canvasView.rebuildComposite()
        layersPanel.reload()
        historyPanel.reload()
        rebuildTabs()
    }

    // MARK: - Document Tabs & State

    func addDocument(_ doc: DabDocument) {
        documents.append(doc)
        selectDocument(at: documents.count - 1)
    }

    func selectDocument(at index: Int) {
        guard documents.indices.contains(index) else {
            canvasView.document = nil
            layersPanel.document = nil
            historyPanel.document = nil
            rebuildTabs()
            updateStatusBar()
            return
        }
        activeIndex = index
        canvasView.document = documents[index]
        layersPanel.document = documents[index]
        historyPanel.document = documents[index]
        window?.title = "Dab — \(documents[index].title)"
        window?.makeFirstResponder(canvasView)
        rebuildTabs()
        updateStatusBar()
    }

    func closeActiveTab() {
        guard documents.indices.contains(activeIndex) else { return }
        documents.remove(at: activeIndex)
        if documents.isEmpty {
            activeIndex = 0
            canvasView.document = nil
            layersPanel.document = nil
            historyPanel.document = nil
            window?.title = "Dab"
            rebuildTabs()
            updateStatusBar()
        } else {
            let next = min(activeIndex, documents.count - 1)
            selectDocument(at: next)
        }
    }

    private func rebuildTabs() {
        for view in tabStack.arrangedSubviews {
            tabStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (idx, doc) in documents.enumerated() {
            let isSelected = (idx == activeIndex)
            let pill = NSView()
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 4
            pill.layer?.backgroundColor = (isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.18)
                : NSColor.controlBackgroundColor.withAlphaComponent(0.6)
            ).cgColor
            pill.layer?.borderWidth = 1
            pill.layer?.borderColor = (isSelected ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor

            // Live tiny document thumbnail
            let thumbView = NSImageView()
            thumbView.image = doc.activeLayer?.makeThumbnail(size: NSSize(width: 24, height: 18))
            thumbView.imageScaling = .scaleAxesIndependently
            thumbView.translatesAutoresizingMaskIntoConstraints = false

            let titleBtn = NSButton(title: doc.title + (doc.isDirty ? " •" : ""), target: self, action: #selector(tabClicked(_:)))
            titleBtn.tag = idx
            titleBtn.isBordered = false
            titleBtn.font = .systemFont(ofSize: 11, weight: isSelected ? .semibold : .regular)
            titleBtn.translatesAutoresizingMaskIntoConstraints = false

            let closeBtn = NSButton(title: "×", target: self, action: #selector(tabCloseClicked(_:)))
            closeBtn.tag = idx
            closeBtn.isBordered = false
            closeBtn.font = .systemFont(ofSize: 12, weight: .medium)
            closeBtn.contentTintColor = .secondaryLabelColor
            closeBtn.translatesAutoresizingMaskIntoConstraints = false

            pill.addSubview(thumbView)
            pill.addSubview(titleBtn)
            pill.addSubview(closeBtn)
            NSLayoutConstraint.activate([
                pill.heightAnchor.constraint(equalToConstant: 26),
                thumbView.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 5),
                thumbView.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                thumbView.widthAnchor.constraint(equalToConstant: 24),
                thumbView.heightAnchor.constraint(equalToConstant: 18),

                titleBtn.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 5),
                titleBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),

                closeBtn.leadingAnchor.constraint(equalTo: titleBtn.trailingAnchor, constant: 4),
                closeBtn.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -5),
                closeBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                closeBtn.widthAnchor.constraint(equalToConstant: 14)
            ])
            tabStack.addArrangedSubview(pill)
        }

        // Quick "+" button for a new tab
        let addBtn = NSButton(title: "+", target: self, action: #selector(newTabClicked(_:)))
        addBtn.bezelStyle = .recessed
        addBtn.controlSize = .small
        addBtn.toolTip = "New Image (⌘N)"
        tabStack.addArrangedSubview(addBtn)
    }

    @objc private func tabClicked(_ sender: NSButton) {
        selectDocument(at: sender.tag)
    }

    @objc private func tabCloseClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard documents.indices.contains(idx) else { return }
        activeIndex = idx
        closeActiveTab()
    }

    @objc private func newTabClicked(_ sender: NSButton) {
        showNewDocumentDialog()
    }

    private func updateStatusBar() {
        guard let doc = activeDocument else {
            statusLeftLabel.stringValue = "No document open"
            statusCursorLabel.stringValue = ""
            statusZoomLabel.stringValue = ""
            return
        }
        let layerWord = doc.layers.count == 1 ? "layer" : "layers"
        statusLeftLabel.stringValue = "\(doc.width) × \(doc.height) px   •   \(doc.layers.count) \(layerWord)"
        statusZoomLabel.stringValue = "\(Int(round(canvasView.zoom * 100)))%"
    }

    // MARK: - File Actions

    func showNewDocumentDialog() {
        let alert = NSAlert()
        alert.messageText = "New Image"
        alert.informativeText = "Choose canvas dimensions in pixels."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let grid = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 84))

        let wLabel = NSTextField(labelWithString: "Width:")
        wLabel.frame = NSRect(x: 0, y: 58, width: 80, height: 22)
        let wField = NSTextField(string: "\(DabDocument.defaultWidth)")
        wField.frame = NSRect(x: 86, y: 58, width: 100, height: 22)

        let hLabel = NSTextField(labelWithString: "Height:")
        hLabel.frame = NSRect(x: 0, y: 30, width: 80, height: 22)
        let hField = NSTextField(string: "\(DabDocument.defaultHeight)")
        hField.frame = NSRect(x: 86, y: 30, width: 100, height: 22)

        let bgLabel = NSTextField(labelWithString: "Background:")
        bgLabel.frame = NSRect(x: 0, y: 2, width: 80, height: 22)
        let bgPopup = NSPopUpButton(frame: NSRect(x: 86, y: 0, width: 130, height: 24))
        bgPopup.addItems(withTitles: ["White", "Transparent"])

        for v in [wLabel, wField, hLabel, hField, bgLabel, bgPopup] {
            grid.addSubview(v)
        }
        alert.accessoryView = grid

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let width = max(1, min(16384, Int(wField.stringValue) ?? DabDocument.defaultWidth))
        let height = max(1, min(16384, Int(hField.stringValue) ?? DabDocument.defaultHeight))
        let bg: NSColor? = (bgPopup.indexOfSelectedItem == 0) ? .white : nil

        let doc = DabDocument.makeBlank(
            title: "Untitled \(documents.count + 1)",
            width: width,
            height: height,
            backgroundColor: bg
        )
        addDocument(doc)
    }

    func openDocumentPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "dab") ?? .data,
            .png,
            .jpeg
        ]

        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            openURL(url)
        }
    }

    func openURL(_ url: URL) {
        do {
            let doc = try FileFormat.open(url: url)
            addDocument(doc)
        } catch {
            presentErrorAlert(title: "Could Not Open File", message: error.localizedDescription)
        }
    }

    func saveActiveDocument() {
        guard let doc = activeDocument else { return }
        if let url = doc.fileURL {
            do {
                try FileFormat.save(doc, to: url)
                doc.isDirty = false
                rebuildTabs()
            } catch {
                presentErrorAlert(title: "Could Not Save File", message: error.localizedDescription)
            }
        } else {
            saveActiveDocumentAs()
        }
    }

    func saveActiveDocumentAs() {
        guard let doc = activeDocument else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true

        let baseName = (doc.title as NSString).deletingPathExtension
        let defaultToDab = doc.layers.count > 1
        panel.nameFieldStringValue = "\(baseName).\(defaultToDab ? "dab" : "png")"

        // Format + JPEG Quality accessory
        let accessory = ExportAccessoryView(defaultFormatIndex: defaultToDab ? 0 : 1)
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, var url = panel.url else { return }

        let chosenFormat: ExportFormat
        let ext: String
        switch accessory.selectedFormatIndex {
        case 1: chosenFormat = .png; ext = "png"
        case 2: chosenFormat = .jpeg(quality: accessory.lossyQuality); ext = "jpg"
        case 3: chosenFormat = .heic(quality: accessory.lossyQuality); ext = "heic"
        case 4: chosenFormat = .tiff; ext = "tiff"
        case 5: chosenFormat = .bmp; ext = "bmp"
        case 6: chosenFormat = .gif; ext = "gif"
        default: chosenFormat = .dab; ext = "dab"
        }

        if url.pathExtension.lowercased() != ext {
            url = url.deletingPathExtension().appendingPathExtension(ext)
        }

        do {
            try FileFormat.save(doc, to: url, format: chosenFormat)
            doc.fileURL = url
            doc.title = url.lastPathComponent
            doc.isDirty = false
            window?.title = "Dab — \(doc.title)"
            rebuildTabs()
        } catch {
            presentErrorAlert(title: "Could Not Save File", message: error.localizedDescription)
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

/// Save/Export accessory view with multi-format picker and live quality slider for JPEG/HEIC.
private final class ExportAccessoryView: NSView {
    private let formatPopup = NSPopUpButton()
    private let qualitySlider = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    private let qualityLabel = NSTextField(labelWithString: "90%")

    var selectedFormatIndex: Int { formatPopup.indexOfSelectedItem }
    var lossyQuality: CGFloat { CGFloat(qualitySlider.doubleValue) / 100.0 }

    init(defaultFormatIndex: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 310, height: 64))

        let fmtLabel = NSTextField(labelWithString: "Format:")
        fmtLabel.frame = NSRect(x: 0, y: 36, width: 72, height: 20)

        formatPopup.frame = NSRect(x: 76, y: 34, width: 226, height: 24)
        formatPopup.addItems(withTitles: [
            "Dab Project (.dab — keeps layers)",
            "PNG Image (.png — lossless)",
            "JPEG Image (.jpg — lossy)",
            "HEIC Image (.heic — high efficiency)",
            "TIFF Image (.tiff — lossless)",
            "BMP Image (.bmp)",
            "GIF Image (.gif)"
        ])
        formatPopup.selectItem(at: defaultFormatIndex)
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged(_:))

        let qTitle = NSTextField(labelWithString: "Quality:")
        qTitle.frame = NSRect(x: 0, y: 8, width: 72, height: 20)

        qualitySlider.frame = NSRect(x: 76, y: 8, width: 176, height: 20)
        qualitySlider.controlSize = .small
        qualitySlider.isContinuous = true
        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged(_:))

        qualityLabel.frame = NSRect(x: 256, y: 8, width: 44, height: 18)
        qualityLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        qualityLabel.alignment = .right

        for v in [fmtLabel, formatPopup, qTitle, qualitySlider, qualityLabel] {
            addSubview(v)
        }
        syncQualityEnabled()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    @objc private func formatChanged(_ sender: NSPopUpButton) {
        syncQualityEnabled()
    }

    @objc private func qualityChanged(_ sender: NSSlider) {
        qualityLabel.stringValue = "\(Int(round(sender.doubleValue)))%"
    }

    private func syncQualityEnabled() {
        let isLossy = (formatPopup.indexOfSelectedItem == 2 || formatPopup.indexOfSelectedItem == 3)
        qualitySlider.isEnabled = isLossy
        qualityLabel.textColor = isLossy ? .labelColor : .tertiaryLabelColor
    }
}
