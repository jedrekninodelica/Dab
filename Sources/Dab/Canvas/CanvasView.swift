import AppKit
import CoreGraphics

/// Interactive AppKit canvas with zoom, pan, trackpad pinch-to-zoom,
/// transparency checkerboard, high-zoom pixel grid, dirty-rect compositing,
/// and interactive drawing/shape/text tools.
final class CanvasView: NSView {
    var document: DabDocument? {
        didSet {
            rebuildComposite()
            zoomToFit()
        }
    }

    var toolState: ToolState?

    var onZoomChanged: ((CGFloat) -> Void)?
    var onCursorMoved: ((NSPoint?) -> Void)?
    var onDocumentEdited: (() -> Void)?
    var onColorPicked: (() -> Void)?
    var onToolShortcut: ((ToolKind) -> Void)?
    var onSelectionChanged: ((CGRect?) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    var onViewportChanged: ((CGRect, CGFloat) -> Void)?
    var onUndoRequested: (() -> Void)?
    var onRedoRequested: (() -> Void)?

    var snapEnabled: Bool = true

    private(set) var zoom: CGFloat = 1.0 {
        didSet { onZoomChanged?(zoom) }
    }

    /// Document origin in view coordinates (bottom-left of image in NSView space).
    private var panOffset: CGPoint = .zero
    var showPixelGrid: Bool = true {
        didSet { needsDisplay = true }
    }

    /// Persistent compositing buffer so strokes only re-composite their dirty rect.
    private var compositeContext: CGContext?
    private var cachedComposite: CGImage?

    private var isSpacePressed = false
    private var isPanning = false
    private var lastPanLocation: NSPoint = .zero
    private var trackingArea: NSTrackingArea?

    // Active stroke / shape state
    private var isDrawing = false
    private var useSecondaryColor = false
    private var lastImagePoint: CGPoint?
    private var shapeStartPoint: CGPoint?
    private var shapeCurrentPoint: CGPoint?

    // Clone Stamp anchor & pre-stroke snapshot
    private var cloneAnchorPoint: CGPoint?
    private var cloneSourceOffset: CGPoint = .zero
    private var cloneSourceSnapshot: CGImage?

    // Selection creation / move state
    private var lassoPoints: [CGPoint] = []
    private var selectionOverlayImage: CGImage?
    private var antsPhase: Int = 0
    private var antsTimer: Timer?

    // Floating moved/pasted pixels (Paint.NET-style live move + 8-handle resize until committed)
    private enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    private struct FloatingTransform {
        let image: CGImage
        let originalBounds: CGRect
        var rect: CGRect
        var rotation: CGFloat = 0 // radians, clockwise in top-left coords
        let historyLabel: String
        let isPaste: Bool
    }

    private var floating: FloatingTransform?
    private var activeHandle: ResizeHandle?
    private var isRotatingFloating = false
    private var rotationStartAngle: CGFloat = 0
    private var dragStartRotation: CGFloat = 0
    private var dragStartImagePoint: CGPoint?
    private var dragStartRect: CGRect = .zero
    private var moveMaskOnly: Bool = false
    private var moveDelta: CGPoint = .zero

    // Active snap alignment guide lines (top-left image coords)
    private var activeVerticalGuides: [CGFloat] = []
    private var activeHorizontalGuides: [CGFloat] = []

    // Live on-canvas draggable Text session (Paint.NET style)
    private struct ActiveTextSession {
        var text: String
        var origin: CGPoint // top-left image coords
        var useSecondary: Bool
    }
    private var activeText: ActiveTextSession?
    private var isDraggingText = false
    private var textDragStartOrigin: CGPoint = .zero

    // Live editable Shape / Line-Curve session with draggers (Paint.NET style)
    private struct ActiveShapeSession {
        let tool: ToolKind
        var rect: CGRect         // for shapes (top-left image coords)
        var p0: CGPoint          // for line/curve start
        var p1: CGPoint          // for line/curve end
        var ctrl1: CGPoint       // Bézier control nub 1
        var ctrl2: CGPoint       // Bézier control nub 2
        var useSecondary: Bool
    }
    private var activeShape: ActiveShapeSession?
    private var activeShapeHandle: ResizeHandle?
    private var activeCurveNubIndex: Int? // 0=p0, 1=ctrl1, 2=ctrl2, 3=p1
    private var isDraggingShape = false

    private static let minZoom: CGFloat = 0.05
    private static let maxZoom: CGFloat = 32.0
    private static let pixelGridThreshold: CGFloat = 8.0

    private static let checkerboardColor: NSColor = {
        let tileSize: CGFloat = 16
        let half = tileSize / 2
        let img = NSImage(size: NSSize(width: tileSize, height: tileSize))
        img.lockFocus()
        NSColor(white: 0.92, alpha: 1.0).setFill()
        NSRect(x: 0, y: 0, width: tileSize, height: tileSize).fill()
        NSColor(white: 0.78, alpha: 1.0).setFill()
        NSRect(x: 0, y: 0, width: half, height: half).fill()
        NSRect(x: half, y: half, width: half, height: half).fill()
        img.unlockFocus()
        return NSColor(patternImage: img)
    }()

    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
        registerForDraggedTypes([.fileURL])
    }

    // MARK: - Drag and Drop Files In

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractDroppedImageURLs(from: sender).isEmpty else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractDroppedImageURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func extractDroppedImageURLs(from info: NSDraggingInfo) -> [URL] {
        let supported = Set(["png", "jpg", "jpeg", "dab", "tiff", "tif", "heic", "bmp", "gif", "webp"])
        guard let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] else {
            return []
        }
        return items.filter { supported.contains($0.pathExtension.lowercased()) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    // MARK: - Tracking & Resize

    private var cachedBrushCursorDiameter: Int = -1
    private var cachedBrushCursor: NSCursor?

    // MARK: - Tool-Specific Cursors (Paint.NET style)

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: baseCursorForActiveTool())
    }

    func updateCursor(at viewPoint: NSPoint? = nil) {
        guard let window, window.isKeyWindow else { return }
        if isPanning {
            NSCursor.closedHand.set()
            return
        }
        if isSpacePressed || toolState?.activeTool == .pan {
            NSCursor.openHand.set()
            return
        }

        // Dynamic hover cursors for floating paste/move handles, rotation zone, and live text nub
        if let loc = viewPoint {
            if let f = floating, toolState?.activeTool == .move {
                if let handle = hitTestHandle(at: loc, floating: f) {
                    cursorForResizeHandle(handle).set()
                    return
                }
                if hitTestRotationZone(at: loc, floating: f) {
                    NSCursor.crosshair.set()
                    return
                }
                let vRect = convertImageRectToView(f.rect)
                let vCenter = CGPoint(x: vRect.midX, y: vRect.midY)
                if vRect.contains(rotatedViewPoint(loc, around: vCenter, angle: -f.rotation)) {
                    NSCursor.openHand.set()
                    return
                }
            }
            if let s = activeShape, (toolState?.activeTool == .rectangle || toolState?.activeTool == .ellipse || toolState?.activeTool == .line) {
                if s.tool == .line {
                    for pt in [s.p0, s.ctrl1, s.ctrl2, s.p1] {
                        if hypot(loc.x - convertImagePointToView(pt).x, loc.y - convertImagePointToView(pt).y) <= 9.0 {
                            NSCursor.openHand.set()
                            return
                        }
                    }
                } else {
                    let vRect = convertImageRectToView(s.rect)
                    for h in ResizeHandle.allCases {
                        let c = handleCenter(for: h, in: vRect)
                        if abs(loc.x - c.x) <= 7.0 && abs(loc.y - c.y) <= 7.0 {
                            cursorForResizeHandle(h).set()
                            return
                        }
                    }
                    if vRect.contains(loc) {
                        NSCursor.openHand.set()
                        return
                    }
                }
            }
            if let t = activeText, toolState?.activeTool == .text {
                let vRect = convertImageRectToView(activeTextBoundingRect(t))
                let nubCenter = CGPoint(x: vRect.maxX + 8, y: vRect.minY - 8)
                if hypot(loc.x - nubCenter.x, loc.y - nubCenter.y) <= 12 || vRect.contains(loc) {
                    NSCursor.openHand.set()
                    return
                }
            }
        }

        baseCursorForActiveTool().set()
    }

    private func cursorForResizeHandle(_ handle: ResizeHandle) -> NSCursor {
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }

    private func baseCursorForActiveTool() -> NSCursor {
        guard let state = toolState else { return .arrow }
        switch state.activeTool {
        case .pan:
            return .openHand
        case .text:
            return .iBeam
        case .move, .moveSelection:
            return .openHand
        case .brush, .eraser, .cloneStamp, .recolor:
            return brushCircleCursor(diameter: state.brushSize * zoom)
        case .pencil:
            return state.brushSize * zoom >= 6 ? brushCircleCursor(diameter: state.brushSize * zoom) : .crosshair
        case .rectSelect, .ellipseSelect, .lassoSelect, .magicWand,
             .bucketFill, .gradient, .colorPicker, .line, .rectangle, .ellipse, .zoom:
            return .crosshair
        }
    }

    /// Generates a crisp high-contrast black+white circular brush cursor scaled to screen pixels.
    private func brushCircleCursor(diameter rawDiameter: CGFloat) -> NSCursor {
        let d = max(6, min(128, Int(round(rawDiameter))))
        if d == cachedBrushCursorDiameter, let cached = cachedBrushCursor {
            return cached
        }
        let size = d + 4
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        let rect = NSRect(x: 2, y: 2, width: CGFloat(d), height: CGFloat(d))
        NSColor.white.setStroke()
        let outer = NSBezierPath(ovalIn: rect.insetBy(dx: -0.5, dy: -0.5))
        outer.lineWidth = 1.5
        outer.stroke()

        NSColor.black.setStroke()
        let inner = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        inner.lineWidth = 1.0
        inner.stroke()

        // Tiny center dot so small/large brushes stay easy to aim
        let mid = CGFloat(size) * 0.5
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: mid - 1, y: mid - 1, width: 2, height: 2)).fill()
        img.unlockFocus()

        let cursor = NSCursor(image: img, hotSpot: NSPoint(x: mid, y: mid))
        cachedBrushCursorDiameter = d
        cachedBrushCursor = cursor
        return cursor
    }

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
        let oldSize = frame.size
        super.setFrameSize(newSize)
        if oldSize.width > 0, oldSize.height > 0 {
            panOffset.x += (newSize.width - oldSize.width) * 0.5
            panOffset.y += (newSize.height - oldSize.height) * 0.5
            notifyViewportChanged()
        } else {
            zoomToFit()
        }
    }

    private func notifyViewportChanged() {
        onViewportChanged?(documentViewRect, zoom)
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - Compositing (Full & Dirty-Rect)

    private func ensureCompositeContext(for doc: DabDocument) -> CGContext? {
        if let ctx = compositeContext, ctx.width == doc.width, ctx.height == doc.height {
            return ctx
        }
        let ctx = CGContext(
            data: nil,
            width: doc.width,
            height: doc.height,
            bitsPerComponent: 8,
            bytesPerRow: doc.width * 4,
            space: Layer.colorSpace,
            bitmapInfo: Layer.bitmapInfo
        )
        compositeContext = ctx
        return ctx
    }

    func rebuildComposite() {
        guard let doc = document else {
            compositeContext = nil
            cachedComposite = nil
            refreshSelectionOverlay()
            needsDisplay = true
            return
        }
        recomposite(in: CGRect(x: 0, y: 0, width: doc.width, height: doc.height))
        refreshSelectionOverlay()
        needsDisplay = true
    }

    func refreshSelectionOverlay() {
        if let sel = document?.selection, !sel.isEmpty {
            selectionOverlayImage = sel.makeOutlineOverlay(phase: antsPhase)
            startAntsTimerIfNeeded()
            onSelectionChanged?(sel.bounds)
        } else {
            selectionOverlayImage = nil
            stopAntsTimer()
            onSelectionChanged?(nil)
        }
        needsDisplay = true
    }

    private func startAntsTimerIfNeeded() {
        guard antsTimer == nil else { return }
        antsTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let f = self.floating {
                // Fast vector-only ants phase tick for floating paste/move (zero pixel scanning!)
                self.antsPhase = (self.antsPhase + 2) % 8
                let vRect = self.convertImageRectToView(f.rect).insetBy(dx: -8, dy: -8)
                self.setNeedsDisplay(vRect)
                return
            }
            guard let sel = self.document?.selection, !sel.isEmpty else {
                self.stopAntsTimer()
                return
            }
            self.antsPhase = (self.antsPhase + 2) % 8
            self.selectionOverlayImage = sel.makeOutlineOverlay(phase: self.antsPhase)
            self.setNeedsDisplayInImageRect(sel.bounds.insetBy(dx: -2, dy: -2))
        }
    }

    private func stopAntsTimer() {
        antsTimer?.invalidate()
        antsTimer = nil
    }

    /// Re-composites ONLY `imageRect` (top-left image coordinates) into `compositeContext`
    /// and invalidates only that slice of the NSView.
    func recomposite(in imageRect: CGRect) {
        guard let doc = document, let ctx = ensureCompositeContext(for: doc) else { return }
        let fullBounds = CGRect(x: 0, y: 0, width: doc.width, height: doc.height)
        let clippedTopLeft = imageRect.integral.intersection(fullBounds)
        guard !clippedTopLeft.isEmpty else { return }

        // Convert top-left rect to CG bottom-left rect
        let cgClip = CGRect(
            x: clippedTopLeft.minX,
            y: CGFloat(doc.height) - clippedTopLeft.maxY,
            width: clippedTopLeft.width,
            height: clippedTopLeft.height
        )

        ctx.saveGState()
        ctx.clip(to: cgClip)
        ctx.clear(cgClip)

        for layer in doc.layers where layer.isVisible && layer.opacity > 0 {
            guard let img = layer.makeImage() else { continue }
            ctx.saveGState()
            ctx.setAlpha(layer.opacity)
            ctx.setBlendMode(layer.blendMode.cgBlendMode)
            ctx.draw(img, in: fullBounds)
            ctx.restoreGState()
        }
        ctx.restoreGState()

        cachedComposite = ctx.makeImage()
        setNeedsDisplayInImageRect(clippedTopLeft)
    }

    func setNeedsDisplayInImageRect(_ imageRect: CGRect) {
        let viewRect = convertImageRectToView(imageRect).insetBy(dx: -2, dy: -2)
        setNeedsDisplay(viewRect)
    }

    // MARK: - Coordinate Conversion

    var documentViewRect: CGRect {
        guard let doc = document else { return .zero }
        let w = CGFloat(doc.width) * zoom
        let h = CGFloat(doc.height) * zoom
        return CGRect(x: floor(panOffset.x), y: floor(panOffset.y), width: w, height: h)
    }

    func convertViewToImage(_ viewPoint: NSPoint) -> NSPoint? {
        guard let doc = document else { return nil }
        let rect = documentViewRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let ix = (viewPoint.x - rect.minX) / zoom
        let iyFromBottom = (viewPoint.y - rect.minY) / zoom
        let iy = CGFloat(doc.height) - iyFromBottom
        return NSPoint(x: ix, y: iy)
    }

    func convertImagePointToView(_ imagePoint: CGPoint) -> NSPoint {
        guard let doc = document else { return .zero }
        let rect = documentViewRect
        let vx = rect.minX + imagePoint.x * zoom
        let vy = rect.minY + (CGFloat(doc.height) - imagePoint.y) * zoom
        return NSPoint(x: vx, y: vy)
    }

    func convertImageRectToView(_ imageRect: CGRect) -> CGRect {
        guard let doc = document else { return .zero }
        let rect = documentViewRect
        let vx = rect.minX + imageRect.minX * zoom
        let vy = rect.minY + (CGFloat(doc.height) - imageRect.maxY) * zoom
        return CGRect(x: vx, y: vy, width: imageRect.width * zoom, height: imageRect.height * zoom)
    }

    // MARK: - Zoom & Pan Controls

    func zoomToFit() {
        guard let doc = document, bounds.width > 20, bounds.height > 20 else {
            needsDisplay = true
            return
        }
        let padding: CGFloat = 32
        let availW = max(1, bounds.width - padding * 2)
        let availH = max(1, bounds.height - padding * 2)
        let fitScale = min(1.0, min(availW / CGFloat(doc.width), availH / CGFloat(doc.height)))
        zoom = clampZoom(fitScale)
        centerDocument()
        notifyViewportChanged()
        needsDisplay = true
    }

    func zoomToActualSize() {
        setZoom(1.0, anchoredAt: NSPoint(x: bounds.midX, y: bounds.midY))
    }

    func zoomIn() {
        setZoom(zoom * 1.25, anchoredAt: NSPoint(x: bounds.midX, y: bounds.midY))
    }

    func zoomOut() {
        setZoom(zoom / 1.25, anchoredAt: NSPoint(x: bounds.midX, y: bounds.midY))
    }

    func setZoom(_ newZoom: CGFloat, anchoredAt viewPoint: NSPoint) {
        let clamped = clampZoom(newZoom)
        guard clamped != zoom else { return }

        let oldZoom = zoom
        let relX = (viewPoint.x - panOffset.x) / oldZoom
        let relY = (viewPoint.y - panOffset.y) / oldZoom

        zoom = clamped
        panOffset.x = viewPoint.x - relX * clamped
        panOffset.y = viewPoint.y - relY * clamped
        notifyViewportChanged()
        needsDisplay = true
    }

    private func centerDocument() {
        guard let doc = document else { return }
        let w = CGFloat(doc.width) * zoom
        let h = CGFloat(doc.height) * zoom
        panOffset = CGPoint(x: (bounds.width - w) * 0.5, y: (bounds.height - h) * 0.5)
    }

    private func clampZoom(_ value: CGFloat) -> CGFloat {
        min(Self.maxZoom, max(Self.minZoom, value))
    }

    // MARK: - Input Events

    override func magnify(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        setZoom(zoom * (1.0 + event.magnification), anchoredAt: loc)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
            let loc = convert(event.locationInWindow, from: nil)
            let factor = 1.0 + (event.scrollingDeltaY * 0.01)
            setZoom(zoom * max(0.5, min(2.0, factor)), anchoredAt: loc)
        } else {
            let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            panOffset.x += event.scrollingDeltaX * multiplier
            panOffset.y -= event.scrollingDeltaY * multiplier
            notifyViewportChanged()
            needsDisplay = true
        }
    }

    // MARK: - Floating Paste, Live Text & Live Shape Commits (Paint.NET workflow)

    var hasFloatingTransform: Bool { floating != nil || activeText != nil || activeShape != nil }

    func commitAllActiveOverlays(clearSelectionAfter: Bool = false) {
        commitFloatingIfNeeded(clearSelectionAfter: clearSelectionAfter)
        commitActiveTextIfNeeded()
        commitActiveShapeIfNeeded()
    }

    func commitActiveTextIfNeeded() {
        guard let t = activeText, let doc = document, let layer = doc.activeLayer, let state = toolState else {
            activeText = nil
            return
        }
        activeText = nil
        isDraggingText = false
        activeVerticalGuides = []
        activeHorizontalGuides = []

        if !t.text.isEmpty {
            let color = t.useSecondary ? state.secondaryColor : state.primaryColor
            let dirty = DrawingEngine.drawText(
                on: layer,
                text: t.text,
                at: t.origin,
                color: color,
                fontSize: state.fontSize,
                bold: state.isBold,
                italic: state.isItalic,
                selection: doc.selection
            )
            if !dirty.isEmpty {
                layer.markPixelsModified()
                doc.recordHistory("Text")
                recomposite(in: dirty)
                onDocumentEdited?()
            }
        }
        needsDisplay = true
    }

    func commitActiveShapeIfNeeded() {
        guard let s = activeShape, let doc = document, let layer = doc.activeLayer, let state = toolState else {
            activeShape = nil
            return
        }
        activeShape = nil
        activeShapeHandle = nil
        activeCurveNubIndex = nil
        isDraggingShape = false
        activeVerticalGuides = []
        activeHorizontalGuides = []

        let strokeColor = s.useSecondary ? state.secondaryColor : state.primaryColor
        let fillColor = s.useSecondary ? state.primaryColor : state.secondaryColor
        let effectiveFill = (state.fillMode == .fill) ? strokeColor : fillColor

        let dirty: CGRect
        if s.tool == .line {
            let ctx = layer.context
            let h = CGFloat(layer.height)
            let cg0 = CGPoint(x: s.p0.x, y: h - s.p0.y)
            let cgc1 = CGPoint(x: s.ctrl1.x, y: h - s.ctrl1.y)
            let cgc2 = CGPoint(x: s.ctrl2.x, y: h - s.ctrl2.y)
            let cg1 = CGPoint(x: s.p1.x, y: h - s.p1.y)

            ctx.saveGState()
            DrawingEngine.applySelectionClip(doc.selection, to: ctx, width: layer.width, height: layer.height)
            ctx.setShouldAntialias(state.antialiasing)
            ctx.setLineWidth(max(1, state.brushSize))
            ctx.setLineCap(.round)
            ctx.setStrokeColor((strokeColor.usingColorSpace(.deviceRGB) ?? strokeColor).cgColor)
            ctx.move(to: cg0)
            ctx.addCurve(to: cg1, control1: cgc1, control2: cgc2)
            ctx.strokePath()
            ctx.restoreGState()

            let xs = [s.p0.x, s.ctrl1.x, s.ctrl2.x, s.p1.x]
            let ys = [s.p0.y, s.ctrl1.y, s.ctrl2.y, s.p1.y]
            let pad = state.brushSize + 4
            dirty = CGRect(
                x: (xs.min() ?? 0) - pad,
                y: (ys.min() ?? 0) - pad,
                width: ((xs.max() ?? 0) - (xs.min() ?? 0)) + pad * 2,
                height: ((ys.max() ?? 0) - (ys.min() ?? 0)) + pad * 2
            ).intersection(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
        } else {
            dirty = DrawingEngine.drawShape(
                on: layer,
                tool: s.tool,
                shapeKind: state.shapeKind,
                from: CGPoint(x: s.rect.minX, y: s.rect.minY),
                to: CGPoint(x: s.rect.maxX, y: s.rect.maxY),
                strokeColor: strokeColor,
                fillColor: effectiveFill,
                lineWidth: state.brushSize,
                fillMode: state.fillMode,
                antialiasing: state.antialiasing,
                selection: doc.selection
            )
        }

        if !dirty.isEmpty {
            layer.markPixelsModified()
            doc.recordHistory(s.tool == .rectangle ? state.shapeKind.rawValue : s.tool.rawValue)
            recomposite(in: dirty)
            onDocumentEdited?()
        }
        needsDisplay = true
    }

    private func activeTextBoundingRect(_ t: ActiveTextSession) -> CGRect {
        guard let state = toolState else { return CGRect(origin: t.origin, size: CGSize(width: 40, height: 24)) }
        var traits: NSFontTraitMask = []
        if state.isBold { traits.insert(.boldFontMask) }
        if state.isItalic { traits.insert(.italicFontMask) }
        let baseFont = NSFont.systemFont(ofSize: state.fontSize, weight: state.isBold ? .bold : .regular)
        let font = NSFontManager.shared.convert(baseFont, toHaveTrait: traits)
        let sample = t.text.isEmpty ? " " : t.text
        let size = (sample as NSString).size(withAttributes: [.font: font])
        return CGRect(x: t.origin.x, y: t.origin.y, width: max(24, ceil(size.width) + 6), height: max(ceil(state.fontSize * 1.2), ceil(size.height)))
    }

    /// Starts a live draggable & resizable pasted image on the active layer (just like Paint.NET).
    func beginFloatingPaste(image: CGImage) {
        commitFloatingIfNeeded()
        guard let doc = document else { return }
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let ox = w < CGFloat(doc.width) ? floor((CGFloat(doc.width) - w) * 0.5) : 0
        let oy = h < CGFloat(doc.height) ? floor((CGFloat(doc.height) - h) * 0.5) : 0
        let rect = CGRect(x: ox, y: oy, width: w, height: h)

        floating = FloatingTransform(
            image: image,
            originalBounds: rect,
            rect: rect,
            historyLabel: "Paste",
            isPaste: true
        )
        doc.selection = SelectionMask.makeRect(width: doc.width, height: doc.height, rect: rect)
        refreshSelectionOverlay()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    /// Commits any live floating pasted/moved pixels onto the active layer and records History.
    func commitFloatingIfNeeded(clearSelectionAfter: Bool = false) {
        guard let f = floating, let doc = document, let layer = doc.activeLayer else {
            floating = nil
            return
        }
        floating = nil
        activeHandle = nil
        isRotatingFloating = false
        dragStartImagePoint = nil
        activeVerticalGuides = []
        activeHorizontalGuides = []

        let ctx = layer.context
        let h = CGFloat(doc.height)
        let cgRect = CGRect(
            x: f.rect.minX,
            y: h - f.rect.maxY,
            width: f.rect.width,
            height: f.rect.height
        )

        ctx.saveGState()
        ctx.interpolationQuality = .high
        if abs(f.rotation) > 0.0001 {
            let cx = cgRect.midX
            let cy = cgRect.midY
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: -f.rotation)
            ctx.draw(f.image, in: CGRect(x: -cgRect.width * 0.5, y: -cgRect.height * 0.5, width: cgRect.width, height: cgRect.height))
        } else {
            ctx.draw(f.image, in: cgRect)
        }
        ctx.restoreGState()
        layer.markPixelsModified()

        if clearSelectionAfter {
            doc.selection = nil
        } else {
            doc.selection = SelectionMask.makeRect(width: doc.width, height: doc.height, rect: f.rect)
        }
        doc.recordHistory(f.historyLabel)
        rebuildComposite()
        onDocumentEdited?()
    }

    private func handleCenter(for handle: ResizeHandle, in viewRect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft:     return CGPoint(x: viewRect.minX, y: viewRect.maxY)
        case .top:         return CGPoint(x: viewRect.midX, y: viewRect.maxY)
        case .topRight:    return CGPoint(x: viewRect.maxX, y: viewRect.maxY)
        case .right:       return CGPoint(x: viewRect.maxX, y: viewRect.midY)
        case .bottomRight: return CGPoint(x: viewRect.maxX, y: viewRect.minY)
        case .bottom:      return CGPoint(x: viewRect.midX, y: viewRect.minY)
        case .bottomLeft:  return CGPoint(x: viewRect.minX, y: viewRect.minY)
        case .left:        return CGPoint(x: viewRect.minX, y: viewRect.midY)
        }
    }

    private func rotatedViewPoint(_ pt: CGPoint, around center: CGPoint, angle: CGFloat) -> CGPoint {
        guard abs(angle) > 0.0001 else { return pt }
        let dx = pt.x - center.x
        let dy = pt.y - center.y
        let c = cos(-angle)
        let s = sin(-angle)
        return CGPoint(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
    }

    private func hitTestHandle(at viewPoint: NSPoint, floating f: FloatingTransform) -> ResizeHandle? {
        let vRect = convertImageRectToView(f.rect)
        let center = CGPoint(x: vRect.midX, y: vRect.midY)
        let hitRadius: CGFloat = 7.0
        for h in ResizeHandle.allCases {
            let c = rotatedViewPoint(handleCenter(for: h, in: vRect), around: center, angle: f.rotation)
            if abs(viewPoint.x - c.x) <= hitRadius && abs(viewPoint.y - c.y) <= hitRadius {
                return h
            }
        }
        return nil
    }

    /// True if `viewPoint` is in the outside-corner rotation zone (Paint.NET corner rotate).
    private func hitTestRotationZone(at viewPoint: NSPoint, floating f: FloatingTransform) -> Bool {
        let vRect = convertImageRectToView(f.rect)
        let center = CGPoint(x: vRect.midX, y: vRect.midY)
        let corners: [ResizeHandle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        for h in corners {
            let c = rotatedViewPoint(handleCenter(for: h, in: vRect), around: center, angle: f.rotation)
            let d = hypot(viewPoint.x - c.x, viewPoint.y - c.y)
            if d > 7.0 && d <= 22.0 {
                return true
            }
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let charLower = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Support BOTH macOS (⌘Z / ⌘⇧Z) and Paint.NET Windows (Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z) Undo/Redo!
        if (mods.contains(.control) || mods.contains(.command)) && charLower == "z" {
            if mods.contains(.shift) {
                onRedoRequested?()
            } else {
                if activeText != nil || activeShape != nil || floating != nil {
                    commitAllActiveOverlays(clearSelectionAfter: false)
                }
                onUndoRequested?()
            }
            return
        }
        if (mods.contains(.control) || mods.contains(.command)) && charLower == "y" {
            onRedoRequested?()
            return
        }

        // Live on-canvas text typing intercepts regular keys!
        if var t = activeText {
            if event.keyCode == 53 { // Escape -> commit text
                commitActiveTextIfNeeded()
                return
            }
            if (event.keyCode == 36 || event.keyCode == 76) && mods.contains(.command) {
                commitActiveTextIfNeeded()
                return
            }
            if event.keyCode == 51 { // Backspace
                if !t.text.isEmpty { t.text.removeLast() }
                activeText = t
                needsDisplay = true
                return
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return -> newline
                t.text.append("\n")
                activeText = t
                needsDisplay = true
                return
            }
            // Arrow keys nudge text when Command/Option held
            if mods.contains(.option) || mods.contains(.command) {
                let step: CGFloat = mods.contains(.shift) ? 10 : 1
                switch event.keyCode {
                case 123: t.origin.x -= step; activeText = t; needsDisplay = true; return
                case 124: t.origin.x += step; activeText = t; needsDisplay = true; return
                case 126: t.origin.y -= step; activeText = t; needsDisplay = true; return
                case 125: t.origin.y += step; activeText = t; needsDisplay = true; return
                default: break
                }
            }
            if mods.intersection([.command, .control]).isEmpty,
               let chars = event.characters, !chars.isEmpty {
                let filtered = chars.filter { !$0.isNewline && $0 != "\u{7F}" }
                if !filtered.isEmpty {
                    t.text.append(contentsOf: filtered)
                    activeText = t
                    needsDisplay = true
                    return
                }
            }
            return
        }

        if event.keyCode == 49 { // Spacebar
            if !isSpacePressed {
                isSpacePressed = true
                NSCursor.openHand.set()
            }
            return
        }

        // Return / Enter -> commit floating paste/move or active shape
        if event.keyCode == 36 || event.keyCode == 76 {
            if activeShape != nil {
                commitActiveShapeIfNeeded()
                return
            }
            if floating != nil {
                commitFloatingIfNeeded(clearSelectionAfter: false)
                return
            }
        }

        // Arrow keys -> nudge floating paste/move OR active shape by 1px (Shift = 10px)
        if var s = activeShape {
            let step: CGFloat = mods.contains(.shift) ? 10 : 1
            var dx: CGFloat = 0, dy: CGFloat = 0
            switch event.keyCode {
            case 123: dx = -step
            case 124: dx = step
            case 126: dy = -step
            case 125: dy = step
            default: break
            }
            if dx != 0 || dy != 0 {
                s.rect = s.rect.offsetBy(dx: dx, dy: dy)
                s.p0 = CGPoint(x: s.p0.x + dx, y: s.p0.y + dy)
                s.p1 = CGPoint(x: s.p1.x + dx, y: s.p1.y + dy)
                s.ctrl1 = CGPoint(x: s.ctrl1.x + dx, y: s.ctrl1.y + dy)
                s.ctrl2 = CGPoint(x: s.ctrl2.x + dx, y: s.ctrl2.y + dy)
                activeShape = s
                needsDisplay = true
                return
            }
        }

        if var f = floating {
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            var moved = true
            switch event.keyCode {
            case 123: f.rect.origin.x -= step // Left
            case 124: f.rect.origin.x += step // Right
            case 126: f.rect.origin.y -= step // Up (top-left coords)
            case 125: f.rect.origin.y += step // Down
            default: moved = false
            }
            if moved {
                let oldViewRect = convertImageRectToView(floating!.rect)
                floating = f
                onSelectionChanged?(f.rect)
                let newViewRect = convertImageRectToView(f.rect)
                setNeedsDisplay(oldViewRect.union(newViewRect).insetBy(dx: -12, dy: -12))
                return
            }
        }

        if event.keyCode == 53 { // Escape -> commit & deselect
            if activeShape != nil {
                commitActiveShapeIfNeeded()
                return
            }
            if floating != nil {
                commitFloatingIfNeeded(clearSelectionAfter: true)
                return
            }
            if let doc = document, doc.selection != nil {
                doc.selection = nil
                refreshSelectionOverlay()
                return
            }
        }

        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Forward Delete
            if activeShape != nil {
                activeShape = nil
                needsDisplay = true
                return
            }
            if floating != nil {
                floating = nil
                document?.selection = nil
                rebuildComposite()
                return
            }
            if let doc = document, let sel = doc.selection, !sel.isEmpty, let layer = doc.activeLayer {
                let dirty = sel.clearSelectedPixels(on: layer)
                if !dirty.isEmpty {
                    layer.markPixelsModified()
                    doc.recordHistory("Erase Selection")
                    recomposite(in: dirty)
                    onDocumentEdited?()
                }
                return
            }
        }

        // Ignore single-key shortcuts when Command/Control is held
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let chars = event.charactersIgnoringModifiers?.lowercased(),
           let state = toolState {
            if chars == "x" {
                state.swapColors()
                onColorPicked?()
                return
            } else if chars == "d" {
                state.resetColors()
                onColorPicked?()
                return
            } else if chars == "[" {
                state.brushSize = max(1, state.brushSize - max(1, round(state.brushSize * 0.2)))
                return
            } else if chars == "]" {
                state.brushSize = min(200, state.brushSize + max(1, round(state.brushSize * 0.2)))
                return
            } else if chars == "s" {
                // Paint.NET cycles selection tools on repeated S press
                let cycle: [ToolKind] = [.rectSelect, .lassoSelect, .ellipseSelect, .magicWand]
                if let idx = cycle.firstIndex(of: state.activeTool) {
                    state.activeTool = cycle[(idx + 1) % cycle.count]
                } else {
                    state.activeTool = .rectSelect
                }
                onToolShortcut?(state.activeTool)
                return
            } else if chars == "m" {
                state.activeTool = (state.activeTool == .move) ? .moveSelection : .move
                onToolShortcut?(state.activeTool)
                return
            } else if chars == "o" {
                state.activeTool = (state.activeTool == .line) ? .rectangle : .line
                onToolShortcut?(state.activeTool)
                return
            } else if let matched = ToolKind.allCases.first(where: { $0.shortcutKey == chars }) {
                state.activeTool = matched
                onToolShortcut?(matched)
                return
            }
        }

        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpacePressed = false
            isPanning = false
            NSCursor.arrow.set()
            return
        }
        super.keyUp(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        handlePointerDown(event, isSecondary: false)
    }

    override func rightMouseDown(with event: NSEvent) {
        handlePointerDown(event, isSecondary: true)
    }

    override func mouseDragged(with event: NSEvent) {
        handlePointerDragged(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        handlePointerDragged(event)
    }

    override func mouseUp(with event: NSEvent) {
        handlePointerUp(event)
    }

    override func rightMouseUp(with event: NSEvent) {
        handlePointerUp(event)
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 {
            isPanning = true
            lastPanLocation = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
            return
        }
        super.otherMouseDown(with: event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        if isPanning {
            let loc = convert(event.locationInWindow, from: nil)
            panOffset.x += loc.x - lastPanLocation.x
            panOffset.y += loc.y - lastPanLocation.y
            lastPanLocation = loc
            needsDisplay = true
            return
        }
        super.otherMouseDragged(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        if isPanning {
            isPanning = false
            NSCursor.arrow.set()
            return
        }
        super.otherMouseUp(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        updateCursorReadout(at: loc)
        updateCursor(at: loc)
    }

    override func mouseEntered(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        updateCursor(at: loc)
    }

    override func mouseExited(with event: NSEvent) {
        onCursorMoved?(nil)
        NSCursor.arrow.set()
    }

    // MARK: - Tool Pointer Handling

    private func handlePointerDown(_ event: NSEvent, isSecondary: Bool) {
        window?.makeFirstResponder(self)
        let loc = convert(event.locationInWindow, from: nil)

        if isSpacePressed || toolState?.activeTool == .pan {
            isPanning = true
            lastPanLocation = loc
            NSCursor.closedHand.set()
            return
        }

        guard let doc = document, let state = toolState, let imgPt = convertViewToImage(loc) else {
            return
        }

        useSecondaryColor = isSecondary
        let activeColor = isSecondary ? state.secondaryColor : state.primaryColor

        switch state.activeTool {
        case .zoom:
            let zoomOut = isSecondary || event.modifierFlags.contains(.option)
            setZoom(zoomOut ? zoom / 1.5 : zoom * 1.5, anchoredAt: loc)

        case .colorPicker:
            if let ctx = compositeContext, let picked = DrawingEngine.sampleColor(from: ctx, at: imgPt) {
                if isSecondary {
                    state.secondaryColor = picked
                } else {
                    state.primaryColor = picked
                }
                onColorPicked?()
            }

        case .bucketFill:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            let dirty = DrawingEngine.floodFill(
                on: layer,
                at: imgPt,
                color: activeColor,
                tolerance: state.tolerance,
                selection: doc.selection,
                contiguous: state.floodMode == .contiguous
            )
            if !dirty.isEmpty {
                layer.markPixelsModified()
                doc.recordHistory("Paint Bucket")
                recomposite(in: dirty)
                onDocumentEdited?()
            }

        case .gradient:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            isDrawing = true
            shapeStartPoint = imgPt
            shapeCurrentPoint = imgPt
            needsDisplay = true

        case .cloneStamp:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            if event.modifierFlags.contains(.option) {
                cloneAnchorPoint = imgPt
                needsDisplay = true
                return
            }
            guard let anchor = cloneAnchorPoint, let snap = layer.makeImage() else { return }
            isDrawing = true
            cloneSourceSnapshot = snap
            cloneSourceOffset = CGPoint(x: anchor.x - imgPt.x, y: anchor.y - imgPt.y)
            lastImagePoint = imgPt
            let dirty = DrawingEngine.drawCloneStampSegment(
                on: layer,
                sourceSnapshot: snap,
                from: imgPt,
                to: imgPt,
                sourceOffset: cloneSourceOffset,
                size: state.brushSize,
                selection: doc.selection
            )
            doc.isDirty = true
            recomposite(in: dirty)

        case .recolor:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            isDrawing = true
            lastImagePoint = imgPt
            let target = isSecondary ? state.primaryColor : state.secondaryColor
            let replacement = isSecondary ? state.secondaryColor : state.primaryColor
            let dirty = DrawingEngine.drawRecolorSegment(
                on: layer,
                from: imgPt,
                to: imgPt,
                targetColor: target,
                replacementColor: replacement,
                tolerance: state.tolerance,
                size: state.brushSize,
                selection: doc.selection
            )
            doc.isDirty = true
            recomposite(in: dirty)

        case .brush, .eraser, .pencil:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            isDrawing = true
            lastImagePoint = imgPt
            let pressure: CGFloat = event.pressure > 0 ? CGFloat(event.pressure) : 1.0
            let dirty: CGRect
            if state.activeTool == .pencil {
                dirty = DrawingEngine.drawPencilSegment(
                    on: layer,
                    from: imgPt,
                    to: imgPt,
                    color: activeColor,
                    size: state.brushSize,
                    selection: doc.selection
                )
            } else {
                dirty = DrawingEngine.drawBrushSegment(
                    on: layer,
                    from: imgPt,
                    to: imgPt,
                    color: activeColor,
                    size: state.brushSize,
                    hardness: state.hardness,
                    antialiasing: state.antialiasing,
                    blendMode: state.blendMode,
                    isEraser: state.activeTool == .eraser,
                    pressure: pressure,
                    selection: doc.selection
                )
            }
            doc.isDirty = true
            recomposite(in: dirty)

        case .line, .rectangle, .ellipse:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            // Check if clicking an existing live shape's handles or body first!
            if let s = activeShape {
                if s.tool == .line {
                    let nubs = [s.p0, s.ctrl1, s.ctrl2, s.p1]
                    for (idx, pt) in nubs.enumerated() {
                        let vp = convertImagePointToView(pt)
                        if hypot(loc.x - vp.x, loc.y - vp.y) <= 9.0 {
                            isDrawing = true
                            activeCurveNubIndex = idx
                            dragStartImagePoint = imgPt
                            return
                        }
                    }
                    commitActiveShapeIfNeeded()
                } else {
                    let vRect = convertImageRectToView(s.rect)
                    for h in ResizeHandle.allCases {
                        let c = handleCenter(for: h, in: vRect)
                        if abs(loc.x - c.x) <= 7.0 && abs(loc.y - c.y) <= 7.0 {
                            isDrawing = true
                            activeShapeHandle = h
                            dragStartImagePoint = imgPt
                            dragStartRect = s.rect
                            return
                        }
                    }
                    if s.rect.contains(imgPt) {
                        isDrawing = true
                        isDraggingShape = true
                        activeShapeHandle = nil
                        dragStartImagePoint = imgPt
                        dragStartRect = s.rect
                        return
                    }
                    commitActiveShapeIfNeeded()
                }
            }
            isDrawing = true
            shapeStartPoint = imgPt
            shapeCurrentPoint = imgPt
            needsDisplay = true

        case .text:
            guard let layer = doc.activeLayer, layer.isVisible else { return }
            // If a live text box is already active, drag it if clicking inside or on its move nub!
            if let t = activeText {
                let tRect = activeTextBoundingRect(t)
                let vRect = convertImageRectToView(tRect)
                let nubCenter = CGPoint(x: vRect.maxX + 8, y: vRect.minY - 8)
                let hitNub = hypot(loc.x - nubCenter.x, loc.y - nubCenter.y) <= 12
                if hitNub || tRect.insetBy(dx: -6, dy: -6).contains(imgPt) {
                    isDrawing = true
                    isDraggingText = true
                    dragStartImagePoint = imgPt
                    textDragStartOrigin = t.origin
                    return
                }
                commitActiveTextIfNeeded()
            }
            // Start a fresh live on-canvas text session right where the user clicked!
            activeText = ActiveTextSession(text: "", origin: imgPt, useSecondary: isSecondary)
            needsDisplay = true

        case .rectSelect, .ellipseSelect:
            isDrawing = true
            shapeStartPoint = imgPt
            shapeCurrentPoint = imgPt
            needsDisplay = true

        case .lassoSelect:
            isDrawing = true
            lassoPoints = [imgPt]
            needsDisplay = true

        case .magicWand:
            guard let layer = doc.activeLayer else { return }
            let newMask = SelectionMask.makeMagicWand(
                on: layer,
                at: imgPt,
                tolerance: state.tolerance,
                contiguous: state.floodMode == .contiguous
            )
            applyNewSelection(newMask, to: doc, state: state, modifiers: event.modifierFlags)

        case .moveSelection:
            guard let sel = doc.selection, !sel.isEmpty else { return }
            isDrawing = true
            dragStartImagePoint = imgPt
            moveDelta = .zero
            moveMaskOnly = true
            needsDisplay = true

        case .move:
            // If we already have a live floating paste/move, check handles, rotation zone, or drag!
            if let f = floating {
                if let handle = hitTestHandle(at: loc, floating: f) {
                    isDrawing = true
                    activeHandle = handle
                    isRotatingFloating = false
                    dragStartImagePoint = imgPt
                    dragStartRect = f.rect
                    return
                }
                if hitTestRotationZone(at: loc, floating: f) {
                    isDrawing = true
                    activeHandle = nil
                    isRotatingFloating = true
                    let center = CGPoint(x: f.rect.midX, y: f.rect.midY)
                    rotationStartAngle = atan2(imgPt.y - center.y, imgPt.x - center.x)
                    dragStartRotation = f.rotation
                    dragStartImagePoint = imgPt
                    return
                }
                // Check inside rotated rect
                let vRect = convertImageRectToView(f.rect)
                let vCenter = CGPoint(x: vRect.midX, y: vRect.midY)
                let unrotatedLoc = rotatedViewPoint(loc, around: vCenter, angle: -f.rotation)
                if vRect.contains(unrotatedLoc) {
                    isDrawing = true
                    activeHandle = nil
                    isRotatingFloating = false
                    dragStartImagePoint = imgPt
                    dragStartRect = f.rect
                    return
                }
                // Clicked outside floating rect -> commit it
                commitFloatingIfNeeded(clearSelectionAfter: true)
                return
            }

            // Otherwise lift the active selection into a live floating transform
            guard let sel = doc.selection, !sel.isEmpty, let layer = doc.activeLayer else { return }
            isDrawing = true
            dragStartImagePoint = imgPt
            moveDelta = .zero
            moveMaskOnly = event.modifierFlags.contains(.option)
            if !moveMaskOnly {
                let bounds = sel.bounds.integral
                if let fullExtracted = sel.extractPixels(from: layer, clearSource: true),
                   let cropped = fullExtracted.cropping(to: bounds) {
                    floating = FloatingTransform(
                        image: cropped,
                        originalBounds: bounds,
                        rect: bounds,
                        historyLabel: "Move Pixels",
                        isPaste: false
                    )
                    dragStartRect = bounds
                    recomposite(in: bounds)
                }
            }
            needsDisplay = true

        default:
            break
        }
    }

    private func handlePointerDragged(_ event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        updateCursorReadout(at: loc)

        if isPanning {
            panOffset.x += loc.x - lastPanLocation.x
            panOffset.y += loc.y - lastPanLocation.y
            lastPanLocation = loc
            notifyViewportChanged()
            needsDisplay = true
            return
        }

        guard isDrawing, let doc = document, let state = toolState, let imgPt = convertViewToImage(loc) else {
            return
        }

        let activeColor = useSecondaryColor ? state.secondaryColor : state.primaryColor

        switch state.activeTool {
        case .brush, .eraser, .pencil:
            guard let layer = doc.activeLayer, let prev = lastImagePoint else { return }
            let pressure: CGFloat = event.pressure > 0 ? CGFloat(event.pressure) : 1.0
            let dirty: CGRect
            if state.activeTool == .pencil {
                dirty = DrawingEngine.drawPencilSegment(
                    on: layer,
                    from: prev,
                    to: imgPt,
                    color: activeColor,
                    size: state.brushSize,
                    selection: doc.selection
                )
            } else {
                dirty = DrawingEngine.drawBrushSegment(
                    on: layer,
                    from: prev,
                    to: imgPt,
                    color: activeColor,
                    size: state.brushSize,
                    hardness: state.hardness,
                    antialiasing: state.antialiasing,
                    blendMode: state.blendMode,
                    isEraser: state.activeTool == .eraser,
                    pressure: pressure,
                    selection: doc.selection
                )
            }
            lastImagePoint = imgPt
            recomposite(in: dirty)

        case .cloneStamp:
            guard let layer = doc.activeLayer, let prev = lastImagePoint, let snap = cloneSourceSnapshot else { return }
            let dirty = DrawingEngine.drawCloneStampSegment(
                on: layer,
                sourceSnapshot: snap,
                from: prev,
                to: imgPt,
                sourceOffset: cloneSourceOffset,
                size: state.brushSize,
                selection: doc.selection
            )
            lastImagePoint = imgPt
            recomposite(in: dirty)

        case .recolor:
            guard let layer = doc.activeLayer, let prev = lastImagePoint else { return }
            let target = useSecondaryColor ? state.primaryColor : state.secondaryColor
            let replacement = useSecondaryColor ? state.secondaryColor : state.primaryColor
            let dirty = DrawingEngine.drawRecolorSegment(
                on: layer,
                from: prev,
                to: imgPt,
                targetColor: target,
                replacementColor: replacement,
                tolerance: state.tolerance,
                size: state.brushSize,
                selection: doc.selection
            )
            lastImagePoint = imgPt
            recomposite(in: dirty)

        case .text:
            if isDraggingText, var t = activeText, let start = dragStartImagePoint {
                let dx = round(imgPt.x - start.x)
                let dy = round(imgPt.y - start.y)
                let size = activeTextBoundingRect(t).size
                var moved = CGRect(x: textDragStartOrigin.x + dx, y: textDragStartOrigin.y + dy, width: size.width, height: size.height)
                activeVerticalGuides = []
                activeHorizontalGuides = []
                if snapEnabled && !event.modifierFlags.contains(.option) {
                    let snap = SnapEngine.snapMove(rect: moved, canvasSize: CGSize(width: doc.width, height: doc.height), zoom: zoom)
                    moved = snap.rect
                    activeVerticalGuides = snap.verticalGuides
                    activeHorizontalGuides = snap.horizontalGuides
                }
                t.origin = moved.origin
                activeText = t
                needsDisplay = true
            }

        case .line, .rectangle, .ellipse:
            if var s = activeShape, let start = dragStartImagePoint {
                let dx = round(imgPt.x - start.x)
                let dy = round(imgPt.y - start.y)
                let canvasSize = CGSize(width: doc.width, height: doc.height)
                let shouldSnap = snapEnabled && !event.modifierFlags.contains(.option)
                activeVerticalGuides = []
                activeHorizontalGuides = []

                if let nubIdx = activeCurveNubIndex {
                    let pt = shouldSnap ? SnapEngine.snapPoint(imgPt, canvasSize: canvasSize, zoom: zoom).point : imgPt
                    switch nubIdx {
                    case 0: s.p0 = pt
                    case 1: s.ctrl1 = pt
                    case 2: s.ctrl2 = pt
                    case 3: s.p1 = pt
                    default: break
                    }
                    activeShape = s
                    needsDisplay = true
                } else if let handle = activeShapeHandle {
                    var r = dragStartRect
                    switch handle {
                    case .topLeft:     r.origin.x += dx; r.size.width -= dx; r.origin.y += dy; r.size.height -= dy
                    case .top:         r.origin.y += dy; r.size.height -= dy
                    case .topRight:    r.size.width += dx; r.origin.y += dy; r.size.height -= dy
                    case .right:       r.size.width += dx
                    case .bottomRight: r.size.width += dx; r.size.height += dy
                    case .bottom:      r.size.height += dy
                    case .bottomLeft:  r.origin.x += dx; r.size.width -= dx; r.size.height += dy
                    case .left:        r.origin.x += dx; r.size.width -= dx
                    }
                    if event.modifierFlags.contains(.shift), dragStartRect.height > 0 {
                        r.size.height = r.size.width / (dragStartRect.width / dragStartRect.height)
                    }
                    r.size.width = max(4, r.size.width)
                    r.size.height = max(4, r.size.height)
                    s.rect = r.integral
                    activeShape = s
                    needsDisplay = true
                } else if isDraggingShape {
                    var moved = dragStartRect.offsetBy(dx: dx, dy: dy)
                    if shouldSnap {
                        let snap = SnapEngine.snapMove(rect: moved, canvasSize: canvasSize, zoom: zoom)
                        moved = snap.rect
                        activeVerticalGuides = snap.verticalGuides
                        activeHorizontalGuides = snap.horizontalGuides
                    }
                    s.rect = moved
                    activeShape = s
                    needsDisplay = true
                }
            } else if let start = shapeStartPoint {
                shapeCurrentPoint = constrainShapePoint(
                    start: start,
                    current: imgPt,
                    tool: state.activeTool,
                    shiftHeld: event.modifierFlags.contains(.shift)
                )
                needsDisplay = true
            }

        case .rectSelect, .ellipseSelect, .gradient:
            if let start = shapeStartPoint {
                shapeCurrentPoint = constrainShapePoint(
                    start: start,
                    current: imgPt,
                    tool: state.activeTool,
                    shiftHeld: event.modifierFlags.contains(.shift)
                )
                needsDisplay = true
            }

        case .lassoSelect:
            if let last = lassoPoints.last, hypot(imgPt.x - last.x, imgPt.y - last.y) >= 2.0 {
                lassoPoints.append(imgPt)
                needsDisplay = true
            }

        case .moveSelection:
            guard let start = dragStartImagePoint else { return }
            moveDelta = CGPoint(x: round(imgPt.x - start.x), y: round(imgPt.y - start.y))
            needsDisplay = true

        case .move:
            guard let start = dragStartImagePoint else { return }
            let dx = round(imgPt.x - start.x)
            let dy = round(imgPt.y - start.y)
            let shouldSnap = snapEnabled && !event.modifierFlags.contains(.option)
            let canvasSize = CGSize(width: doc.width, height: doc.height)

            if var f = floating {
                activeVerticalGuides = []
                activeHorizontalGuides = []

                if isRotatingFloating {
                    let center = CGPoint(x: f.rect.midX, y: f.rect.midY)
                    let curAngle = atan2(imgPt.y - center.y, imgPt.x - center.x)
                    var newRot = dragStartRotation + (curAngle - rotationStartAngle)
                    if event.modifierFlags.contains(.shift) {
                        let step = CGFloat.pi / 12.0 // 15 degrees
                        newRot = round(newRot / step) * step
                    }
                    f.rotation = newRot
                    floating = f
                    needsDisplay = true
                    return
                }

                let oldViewRect = convertImageRectToView(f.rect)
                if let handle = activeHandle {
                    var r = dragStartRect
                    switch handle {
                    case .topLeft:
                        r.origin.x += dx; r.size.width -= dx
                        r.origin.y += dy; r.size.height -= dy
                    case .top:
                        r.origin.y += dy; r.size.height -= dy
                    case .topRight:
                        r.size.width += dx
                        r.origin.y += dy; r.size.height -= dy
                    case .right:
                        r.size.width += dx
                    case .bottomRight:
                        r.size.width += dx
                        r.size.height += dy
                    case .bottom:
                        r.size.height += dy
                    case .bottomLeft:
                        r.origin.x += dx; r.size.width -= dx
                        r.size.height += dy
                    case .left:
                        r.origin.x += dx; r.size.width -= dx
                    }
                    if shouldSnap {
                        let snappedMin = SnapEngine.snapPoint(CGPoint(x: r.minX, y: r.minY), canvasSize: canvasSize, zoom: zoom)
                        let snappedMax = SnapEngine.snapPoint(CGPoint(x: r.maxX, y: r.maxY), canvasSize: canvasSize, zoom: zoom)
                        if [.topLeft, .left, .bottomLeft].contains(handle), let vg = snappedMin.vGuide {
                            let diff = vg - r.minX; r.origin.x += diff; r.size.width -= diff
                            activeVerticalGuides.append(vg)
                        } else if [.topRight, .right, .bottomRight].contains(handle), let vg = snappedMax.vGuide {
                            r.size.width = vg - r.minX
                            activeVerticalGuides.append(vg)
                        }
                        if [.topLeft, .top, .topRight].contains(handle), let hg = snappedMin.hGuide {
                            let diff = hg - r.minY; r.origin.y += diff; r.size.height -= diff
                            activeHorizontalGuides.append(hg)
                        } else if [.bottomLeft, .bottom, .bottomRight].contains(handle), let hg = snappedMax.hGuide {
                            r.size.height = hg - r.minY
                            activeHorizontalGuides.append(hg)
                        }
                    }
                    // Preserve aspect ratio when Shift is held on corner handles
                    if event.modifierFlags.contains(.shift), dragStartRect.height > 0 {
                        let aspect = dragStartRect.width / dragStartRect.height
                        r.size.height = r.size.width / aspect
                    }
                    r.size.width = max(4, r.size.width)
                    r.size.height = max(4, r.size.height)
                    f.rect = r.integral
                } else {
                    var movedRect = dragStartRect.offsetBy(dx: dx, dy: dy)
                    if shouldSnap {
                        let snap = SnapEngine.snapMove(rect: movedRect, canvasSize: canvasSize, zoom: zoom)
                        movedRect = snap.rect
                        activeVerticalGuides = snap.verticalGuides
                        activeHorizontalGuides = snap.horizontalGuides
                    }
                    f.rect = movedRect
                }
                floating = f
                onSelectionChanged?(f.rect)
                if !activeVerticalGuides.isEmpty || !activeHorizontalGuides.isEmpty {
                    needsDisplay = true
                } else {
                    let newViewRect = convertImageRectToView(f.rect)
                    setNeedsDisplay(oldViewRect.union(newViewRect).insetBy(dx: -14, dy: -14))
                }
            } else {
                moveDelta = CGPoint(x: dx, y: dy)
                needsDisplay = true
            }

        default:
            break
        }
    }

    private func handlePointerUp(_ event: NSEvent) {
        if isPanning {
            isPanning = false
            (isSpacePressed ? NSCursor.openHand : NSCursor.arrow).set()
            return
        }

        guard isDrawing, let doc = document, let state = toolState else { return }
        isDrawing = false

        switch state.activeTool {
        case .brush, .eraser, .pencil, .cloneStamp, .recolor:
            lastImagePoint = nil
            cloneSourceSnapshot = nil
            doc.activeLayer?.markPixelsModified()
            doc.recordHistory(state.activeTool.rawValue)
            onDocumentEdited?()

        case .gradient:
            if let layer = doc.activeLayer, let start = shapeStartPoint, let end = shapeCurrentPoint {
                let pColor = useSecondaryColor ? state.secondaryColor : state.primaryColor
                let sColor = useSecondaryColor ? state.primaryColor : state.secondaryColor
                let dirty = DrawingEngine.drawGradient(
                    on: layer,
                    from: start,
                    to: end,
                    primaryColor: pColor,
                    secondaryColor: sColor,
                    style: state.gradientStyle,
                    colorMode: state.gradientColorMode,
                    selection: doc.selection
                )
                layer.markPixelsModified()
                doc.recordHistory("Gradient")
                shapeStartPoint = nil
                shapeCurrentPoint = nil
                recomposite(in: dirty)
                needsDisplay = true
                onDocumentEdited?()
            }

        case .text:
            isDraggingText = false
            dragStartImagePoint = nil
            activeVerticalGuides = []
            activeHorizontalGuides = []
            needsDisplay = true

        case .line, .rectangle, .ellipse:
            activeVerticalGuides = []
            activeHorizontalGuides = []
            if activeShape != nil {
                activeShapeHandle = nil
                activeCurveNubIndex = nil
                isDraggingShape = false
                dragStartImagePoint = nil
                needsDisplay = true
            } else if let start = shapeStartPoint, let end = shapeCurrentPoint {
                let rect = CGRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                if state.activeTool == .line || (rect.width >= 2 && rect.height >= 2) {
                    let c1 = CGPoint(x: start.x + (end.x - start.x) / 3.0, y: start.y + (end.y - start.y) / 3.0)
                    let c2 = CGPoint(x: start.x + (end.x - start.x) * 2.0 / 3.0, y: start.y + (end.y - start.y) * 2.0 / 3.0)
                    activeShape = ActiveShapeSession(
                        tool: state.activeTool,
                        rect: rect,
                        p0: start,
                        p1: end,
                        ctrl1: c1,
                        ctrl2: c2,
                        useSecondary: useSecondaryColor
                    )
                }
                shapeStartPoint = nil
                shapeCurrentPoint = nil
                needsDisplay = true
            }

        case .rectSelect, .ellipseSelect:
            if let start = shapeStartPoint, let end = shapeCurrentPoint {
                let rect = CGRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                if rect.width >= 2 && rect.height >= 2 {
                    let incoming = (state.activeTool == .rectSelect)
                        ? SelectionMask.makeRect(width: doc.width, height: doc.height, rect: rect)
                        : SelectionMask.makeEllipse(width: doc.width, height: doc.height, rect: rect)
                    applyNewSelection(incoming, to: doc, state: state, modifiers: event.modifierFlags)
                } else if state.selectionCombineMode == .replace {
                    doc.selection = nil
                    refreshSelectionOverlay()
                }
                shapeStartPoint = nil
                shapeCurrentPoint = nil
            }

        case .lassoSelect:
            if lassoPoints.count >= 3 {
                let incoming = SelectionMask.makeLasso(width: doc.width, height: doc.height, points: lassoPoints)
                applyNewSelection(incoming, to: doc, state: state, modifiers: event.modifierFlags)
            } else if state.selectionCombineMode == .replace {
                doc.selection = nil
                refreshSelectionOverlay()
            }
            lassoPoints.removeAll()

        case .moveSelection:
            let dx = Int(moveDelta.x)
            let dy = Int(moveDelta.y)
            if let sel = doc.selection {
                sel.offset(dx: dx, dy: dy)
                if sel.isEmpty { doc.selection = nil }
            }
            dragStartImagePoint = nil
            moveDelta = .zero
            moveMaskOnly = false
            refreshSelectionOverlay()
            needsDisplay = true

        case .move:
            activeVerticalGuides = []
            activeHorizontalGuides = []
            if let f = floating {
                // Keep floating alive so user can continue dragging, resizing, rotating, or nudging!
                activeHandle = nil
                isRotatingFloating = false
                dragStartImagePoint = nil
                doc.selection = SelectionMask.makeRect(width: doc.width, height: doc.height, rect: f.rect)
                onSelectionChanged?(f.rect)
                needsDisplay = true
            } else {
                let dx = Int(moveDelta.x)
                let dy = Int(moveDelta.y)
                if let sel = doc.selection {
                    sel.offset(dx: dx, dy: dy)
                    if sel.isEmpty { doc.selection = nil }
                }
                dragStartImagePoint = nil
                moveDelta = .zero
                moveMaskOnly = false
                refreshSelectionOverlay()
                needsDisplay = true
            }

        default:
            break
        }
    }

    private func applyNewSelection(
        _ incoming: SelectionMask,
        to doc: DabDocument,
        state: ToolState,
        modifiers: NSEvent.ModifierFlags
    ) {
        let mode: SelectionCombineMode
        if modifiers.contains(.option) {
            mode = .subtract
        } else if modifiers.contains(.shift) && doc.selection != nil {
            mode = .add
        } else {
            mode = state.selectionCombineMode
        }

        if mode == .replace || doc.selection == nil {
            doc.selection = incoming.isEmpty ? nil : incoming
        } else if let existing = doc.selection {
            existing.combine(with: incoming, mode: mode)
            if existing.isEmpty { doc.selection = nil }
        }
        refreshSelectionOverlay()
    }

    private func constrainShapePoint(start: CGPoint, current: CGPoint, tool: ToolKind, shiftHeld: Bool) -> CGPoint {
        guard shiftHeld else { return current }
        let dx = current.x - start.x
        let dy = current.y - start.y
        if tool == .line {
            let angle = atan2(dy, dx)
            let snapped = round(angle / (.pi / 4)) * (.pi / 4)
            let dist = hypot(dx, dy)
            return CGPoint(x: start.x + cos(snapped) * dist, y: start.y + sin(snapped) * dist)
        } else {
            let side = max(abs(dx), abs(dy))
            return CGPoint(
                x: start.x + (dx >= 0 ? side : -side),
                y: start.y + (dy >= 0 ? side : -side)
            )
        }
    }

    private func promptAndDrawText(
        on layer: Layer,
        doc: DabDocument,
        at imgPt: CGPoint,
        color: NSColor,
        state: ToolState
    ) {
        let alert = NSAlert()
        alert.messageText = "Insert Text"
        alert.informativeText = "Text will be drawn at (\(Int(imgPt.x)), \(Int(imgPt.y)))."
        alert.addButton(withTitle: "Place")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = "Type text…"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = input.stringValue
        let dirty = DrawingEngine.drawText(
            on: layer,
            text: text,
            at: imgPt,
            color: color,
            fontSize: state.fontSize,
            bold: state.isBold,
            italic: state.isItalic,
            selection: doc.selection
        )
        if !dirty.isEmpty {
            layer.markPixelsModified()
            doc.recordHistory("Text")
            recomposite(in: dirty)
            onDocumentEdited?()
        }
    }

    private func updateCursorReadout(at viewPoint: NSPoint) {
        guard let doc = document, let pt = convertViewToImage(viewPoint) else {
            onCursorMoved?(nil)
            return
        }
        let ix = Int(floor(pt.x))
        let iy = Int(floor(pt.y))
        if ix >= 0, ix < doc.width, iy >= 0, iy < doc.height {
            onCursorMoved?(NSPoint(x: ix, y: iy))
        } else {
            onCursorMoved?(nil)
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let clippedDirty = dirtyRect.intersection(bounds)
        guard !clippedDirty.isEmpty else { return }

        ctx.setFillColor(NSColor.underPageBackgroundColor.cgColor)
        ctx.fill(clippedDirty)

        guard let doc = document, let image = cachedComposite else { return }

        let destRect = documentViewRect
        let visibleDocRect = destRect.intersection(dirtyRect)
        guard !visibleDocRect.isNull else { return }

        // Lightweight crisp canvas outline (avoid per-frame CGContext software shadow blur!)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.18).cgColor)
        ctx.fill(destRect.offsetBy(dx: 0, dy: -2).insetBy(dx: -1, dy: -1))

        ctx.saveGState()
        ctx.clip(to: visibleDocRect)

        // Transparency checkerboard
        ctx.setFillColor(Self.checkerboardColor.cgColor)
        ctx.fill(visibleDocRect)

        // Composited image
        ctx.interpolationQuality = zoom >= 1.0 ? .none : .high
        ctx.draw(image, in: destRect)

        // Floating moved/pasted pixels preview + Paint.NET-style 8 resize handles + rotation
        if let f = floating {
            let vRect = convertImageRectToView(f.rect)
            let vCenter = CGPoint(x: vRect.midX, y: vRect.midY)

            ctx.saveGState()
            ctx.interpolationQuality = zoom >= 1.0 ? .none : .high
            if abs(f.rotation) > 0.0001 {
                ctx.translateBy(x: vCenter.x, y: vCenter.y)
                ctx.rotate(by: -f.rotation)
                ctx.draw(f.image, in: CGRect(x: -vRect.width * 0.5, y: -vRect.height * 0.5, width: vRect.width, height: vRect.height))
            } else {
                ctx.draw(f.image, in: vRect)
            }
            ctx.restoreGState()

            // Crisp dashed border + 8 corner/edge handles (rotated cleanly with the rect)
            ctx.saveGState()
            if abs(f.rotation) > 0.0001 {
                ctx.translateBy(x: vCenter.x, y: vCenter.y)
                ctx.rotate(by: -f.rotation)
                ctx.translateBy(x: -vCenter.x, y: -vCenter.y)
            }
            ctx.setLineWidth(1.0)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.stroke(vRect)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineDash(phase: CGFloat(antsPhase), lengths: [4, 4])
            ctx.stroke(vRect)

            let handleSize: CGFloat = 7
            ctx.setLineDash(phase: 0, lengths: [])
            for h in ResizeHandle.allCases {
                let c = handleCenter(for: h, in: vRect)
                let hr = CGRect(x: c.x - handleSize * 0.5, y: c.y - handleSize * 0.5, width: handleSize, height: handleSize)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(hr)
                ctx.setStrokeColor(NSColor.black.cgColor)
                ctx.stroke(hr)
            }
            ctx.restoreGState()
        } else if let selImg = selectionOverlayImage {
            // Active selection marching-ants overlay
            let selRect = CGRect(
                x: destRect.minX + moveDelta.x * zoom,
                y: destRect.minY - moveDelta.y * zoom,
                width: destRect.width,
                height: destRect.height
            )
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.draw(selImg, in: selRect)
            ctx.restoreGState()
        }

        // Live on-canvas draggable Shape / Line-Curve with handles
        if let s = activeShape, let state = toolState {
            drawActiveShapeOverlay(in: ctx, session: s, state: state)
        }

        // Live on-canvas draggable Text box with move nub
        if let t = activeText, let state = toolState {
            drawActiveTextOverlay(in: ctx, session: t, state: state)
        }

        // Live shape or selection preview overlay while dragging
        if isDrawing, let state = toolState {
            if let start = shapeStartPoint, let end = shapeCurrentPoint {
                if state.activeTool == .rectSelect || state.activeTool == .ellipseSelect {
                    drawSelectionPreview(in: ctx, start: start, end: end, isEllipse: state.activeTool == .ellipseSelect)
                } else {
                    drawShapePreview(in: ctx, start: start, end: end, state: state)
                }
            } else if state.activeTool == .lassoSelect, lassoPoints.count >= 2 {
                drawLassoPreview(in: ctx, points: lassoPoints)
            }
        }

        // Pixel grid at high zoom
        if showPixelGrid && zoom >= Self.pixelGridThreshold {
            drawPixelGrid(in: ctx, doc: doc, destRect: destRect, visibleRect: visibleDocRect)
        }

        // Magnetic snap alignment guide lines (cyan/accent)
        if !activeVerticalGuides.isEmpty || !activeHorizontalGuides.isEmpty {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemCyan.cgColor)
            ctx.setLineWidth(1.0)
            for gx in activeVerticalGuides {
                let vx = floor(destRect.minX + gx * zoom) + 0.5
                ctx.move(to: CGPoint(x: vx, y: destRect.minY))
                ctx.addLine(to: CGPoint(x: vx, y: destRect.maxY))
            }
            for gy in activeHorizontalGuides {
                let vy = floor(destRect.minY + (CGFloat(doc.height) - gy) * zoom) + 0.5
                ctx.move(to: CGPoint(x: destRect.minX, y: vy))
                ctx.addLine(to: CGPoint(x: destRect.maxX, y: vy))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()

        // Crisp border
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(destRect.insetBy(dx: -0.5, dy: -0.5))
    }

    private func drawActiveShapeOverlay(in ctx: CGContext, session s: ActiveShapeSession, state: ToolState) {
        let strokeColor = s.useSecondary ? state.secondaryColor : state.primaryColor
        let fillColor = s.useSecondary ? state.primaryColor : state.secondaryColor
        let effectiveFill = (state.fillMode == .fill) ? strokeColor : fillColor

        ctx.saveGState()
        ctx.setShouldAntialias(state.antialiasing)
        ctx.setLineWidth(max(1, state.brushSize * zoom))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setFillColor(effectiveFill.cgColor)

        if s.tool == .line {
            let vp0 = convertImagePointToView(s.p0)
            let vc1 = convertImagePointToView(s.ctrl1)
            let vc2 = convertImagePointToView(s.ctrl2)
            let vp1 = convertImagePointToView(s.p1)
            ctx.move(to: vp0)
            ctx.addCurve(to: vp1, control1: vc1, control2: vc2)
            ctx.strokePath()

            // Guide lines to control nubs + 4 draggable circular nubs
            ctx.setLineWidth(1.0)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.6).cgColor)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: vp0); ctx.addLine(to: vc1)
            ctx.move(to: vp1); ctx.addLine(to: vc2)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])

            for (i, pt) in [vp0, vc1, vc2, vp1].enumerated() {
                let r: CGFloat = (i == 0 || i == 3) ? 5.0 : 4.5
                let nr = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                ctx.setFillColor((i == 1 || i == 2 ? NSColor.systemCyan : NSColor.white).cgColor)
                ctx.fillEllipse(in: nr)
                ctx.setStrokeColor(NSColor.black.cgColor)
                ctx.strokeEllipse(in: nr)
            }
        } else {
            let vRect = convertImageRectToView(s.rect)
            let kind: ShapeKind = (s.tool == .ellipse) ? .ellipse : state.shapeKind
            let path = DrawingEngine.shapePath(for: kind, in: vRect)
            if state.fillMode == .fill || state.fillMode == .fillAndOutline {
                ctx.addPath(path); ctx.fillPath()
            }
            if state.fillMode == .outline || state.fillMode == .fillAndOutline {
                ctx.addPath(path); ctx.strokePath()
            }

            // Bounding box + 8 draggable resize handles
            ctx.setLineWidth(1.0)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.stroke(vRect)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.stroke(vRect)
            ctx.setLineDash(phase: 0, lengths: [])

            let handleSize: CGFloat = 7
            for h in ResizeHandle.allCases {
                let c = handleCenter(for: h, in: vRect)
                let hr = CGRect(x: c.x - handleSize * 0.5, y: c.y - handleSize * 0.5, width: handleSize, height: handleSize)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(hr)
                ctx.setStrokeColor(NSColor.black.cgColor)
                ctx.stroke(hr)
            }
        }
        ctx.restoreGState()
    }

    private func drawActiveTextOverlay(in ctx: CGContext, session t: ActiveTextSession, state: ToolState) {
        let imgRect = activeTextBoundingRect(t)
        let vRect = convertImageRectToView(imgRect)

        // Render live text scaled at current zoom
        var traits: NSFontTraitMask = []
        if state.isBold { traits.insert(.boldFontMask) }
        if state.isItalic { traits.insert(.italicFontMask) }
        let baseFont = NSFont.systemFont(ofSize: state.fontSize * zoom, weight: state.isBold ? .bold : .regular)
        let font = NSFontManager.shared.convert(baseFont, toHaveTrait: traits)
        let color = t.useSecondary ? state.secondaryColor : state.primaryColor

        let displayStr = t.text.isEmpty ? "Type text…" : t.text
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: t.text.isEmpty ? NSColor.secondaryLabelColor.withAlphaComponent(0.6) : color
        ]
        (displayStr as NSString).draw(at: NSPoint(x: vRect.minX, y: vRect.minY), withAttributes: attrs)

        // Dashed frame around live text + Paint.NET-style draggable move nub at bottom-right
        ctx.saveGState()
        ctx.setLineWidth(1.0)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(vRect.insetBy(dx: -3, dy: -3))
        ctx.setLineDash(phase: 0, lengths: [])

        // Blinking-style caret at end if empty or active
        let caretX = t.text.isEmpty ? vRect.minX + 1 : vRect.maxX - 2
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(1.5)
        ctx.move(to: CGPoint(x: caretX, y: vRect.minY + 2))
        ctx.addLine(to: CGPoint(x: caretX, y: vRect.maxY - 2))
        ctx.strokePath()

        // Draggable 4-way move nub
        let nub = CGRect(x: vRect.maxX + 2, y: vRect.minY - 14, width: 12, height: 12)
        ctx.setFillColor(NSColor.controlAccentColor.cgColor)
        ctx.fillEllipse(in: nub)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokeEllipse(in: nub)
        ctx.restoreGState()
    }

    private func drawShapePreview(in ctx: CGContext, start: CGPoint, end: CGPoint, state: ToolState) {
        let p0 = convertImagePointToView(start)
        let p1 = convertImagePointToView(end)
        let strokeColor = useSecondaryColor ? state.secondaryColor : state.primaryColor
        let fillColor = useSecondaryColor ? state.primaryColor : state.secondaryColor
        let effectiveFill = (state.fillMode == .fill) ? strokeColor : fillColor

        ctx.saveGState()
        ctx.setShouldAntialias(state.antialiasing)
        ctx.setLineWidth(max(1, state.brushSize * zoom))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setFillColor(effectiveFill.cgColor)

        let rect = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
        switch state.activeTool {
        case .line:
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()
        case .gradient:
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()
            for pt in [p0, p1] {
                let nub = CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: nub)
                ctx.setStrokeColor(NSColor.black.cgColor)
                ctx.strokeEllipse(in: nub)
            }
        case .rectangle, .ellipse:
            let kind: ShapeKind = (state.activeTool == .ellipse) ? .ellipse : state.shapeKind
            let path = DrawingEngine.shapePath(for: kind, in: rect)
            if state.fillMode == .fill || state.fillMode == .fillAndOutline {
                ctx.addPath(path); ctx.fillPath()
            }
            if state.fillMode == .outline || state.fillMode == .fillAndOutline {
                ctx.addPath(path); ctx.strokePath()
            }
        default:
            break
        }
        ctx.restoreGState()
    }

    private func drawSelectionPreview(in ctx: CGContext, start: CGPoint, end: CGPoint, isEllipse: Bool) {
        let p0 = convertImagePointToView(start)
        let p1 = convertImagePointToView(end)
        let rect = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y), width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))

        ctx.saveGState()
        ctx.setLineWidth(1.0)
        ctx.setStrokeColor(NSColor.white.cgColor)
        if isEllipse { ctx.strokeEllipse(in: rect) } else { ctx.stroke(rect) }
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        if isEllipse { ctx.strokeEllipse(in: rect) } else { ctx.stroke(rect) }
        ctx.restoreGState()
    }

    private func drawLassoPreview(in ctx: CGContext, points: [CGPoint]) {
        ctx.saveGState()
        ctx.setLineWidth(1.0)
        ctx.beginPath()
        ctx.move(to: convertImagePointToView(points[0]))
        for pt in points.dropFirst() {
            ctx.addLine(to: convertImagePointToView(pt))
        }
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.strokePath()

        ctx.beginPath()
        ctx.move(to: convertImagePointToView(points[0]))
        for pt in points.dropFirst() {
            ctx.addLine(to: convertImagePointToView(pt))
        }
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawPixelGrid(
        in ctx: CGContext,
        doc: DabDocument,
        destRect: CGRect,
        visibleRect: CGRect
    ) {
        let startCol = max(1, Int(floor((visibleRect.minX - destRect.minX) / zoom)))
        let endCol = min(doc.width - 1, Int(ceil((visibleRect.maxX - destRect.minX) / zoom)))
        let startRow = max(1, Int(floor((visibleRect.minY - destRect.minY) / zoom)))
        let endRow = min(doc.height - 1, Int(ceil((visibleRect.maxY - destRect.minY) / zoom)))

        let scale = window?.backingScaleFactor ?? 2.0
        ctx.setStrokeColor(NSColor.gray.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(1.0 / scale)

        if startCol <= endCol {
            for col in startCol...endCol {
                let x = destRect.minX + CGFloat(col) * zoom
                ctx.move(to: CGPoint(x: x, y: visibleRect.minY))
                ctx.addLine(to: CGPoint(x: x, y: visibleRect.maxY))
            }
        }
        if startRow <= endRow {
            for row in startRow...endRow {
                let y = destRect.minY + CGFloat(row) * zoom
                ctx.move(to: CGPoint(x: visibleRect.minX, y: y))
                ctx.addLine(to: CGPoint(x: visibleRect.maxX, y: y))
            }
        }
        ctx.strokePath()
    }
}
