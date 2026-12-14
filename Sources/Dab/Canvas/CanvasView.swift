import AppKit
import CoreGraphics

/// Interactive AppKit canvas with zoom, pan, trackpad pinch-to-zoom,
/// transparency checkerboard, high-zoom pixel grid, and dirty-rect rendering.
final class CanvasView: NSView {
    var document: DabDocument? {
        didSet {
            rebuildComposite()
            zoomToFit()
        }
    }

    var onZoomChanged: ((CGFloat) -> Void)?
    var onCursorMoved: ((NSPoint?) -> Void)?

    private(set) var zoom: CGFloat = 1.0 {
        didSet {
            onZoomChanged?(zoom)
        }
    }

    /// Document origin in view coordinates (bottom-left of image in NSView space).
    private var panOffset: CGPoint = .zero
    var showPixelGrid: Bool = true {
        didSet { needsDisplay = true }
    }

    private var cachedComposite: CGImage?
    private var isSpacePressed = false
    private var isPanning = false
    private var lastPanLocation: NSPoint = .zero
    private var trackingArea: NSTrackingArea?

    private static let minZoom: CGFloat = 0.05
    private static let maxZoom: CGFloat = 32.0
    private static let pixelGridThreshold: CGFloat = 8.0

    /// Cached 16x16 checkerboard pattern color so we never recreate it per frame.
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
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    // MARK: - Tracking Area (live cursor coordinates)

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
            // Keep document centered relative to viewport resize
            panOffset.x += (newSize.width - oldSize.width) * 0.5
            panOffset.y += (newSize.height - oldSize.height) * 0.5
        } else {
            zoomToFit()
        }
    }

    // MARK: - Composite & Dirty-Rect Invalidation

    func rebuildComposite() {
        cachedComposite = document?.compositeImage()
        needsDisplay = true
    }

    /// Invalidates only the view region corresponding to an image-space rect (top-left origin).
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

    /// Converts a point in NSView coordinates to top-left-origin image pixel coordinates.
    func convertViewToImage(_ viewPoint: NSPoint) -> NSPoint? {
        guard let doc = document else { return nil }
        let rect = documentViewRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let ix = (viewPoint.x - rect.minX) / zoom
        let iyFromBottom = (viewPoint.y - rect.minY) / zoom
        let iy = CGFloat(doc.height) - iyFromBottom
        return NSPoint(x: ix, y: iy)
    }

    /// Converts a top-left-origin image rect into NSView coordinates.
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
        needsDisplay = true
    }

    private func centerDocument() {
        guard let doc = document else { return }
        let w = CGFloat(doc.width) * zoom
        let h = CGFloat(doc.height) * zoom
        panOffset = CGPoint(
            x: (bounds.width - w) * 0.5,
            y: (bounds.height - h) * 0.5
        )
    }

    private func clampZoom(_ value: CGFloat) -> CGFloat {
        min(Self.maxZoom, max(Self.minZoom, value))
    }

    // MARK: - Input Events (Pinch, Scroll, Space-Drag Pan, Cursor)

    override func magnify(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        let factor = 1.0 + event.magnification
        setZoom(zoom * factor, anchoredAt: loc)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
            let loc = convert(event.locationInWindow, from: nil)
            let factor = 1.0 + (event.scrollingDeltaY * 0.01)
            setZoom(zoom * max(0.5, min(2.0, factor)), anchoredAt: loc)
        } else {
            // Smooth two-finger trackpad pan
            let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            panOffset.x += event.scrollingDeltaX * multiplier
            panOffset.y -= event.scrollingDeltaY * multiplier
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { // Spacebar
            if !isSpacePressed {
                isSpacePressed = true
                NSCursor.openHand.set()
            }
            return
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
        window?.makeFirstResponder(self)
        if isSpacePressed {
            isPanning = true
            lastPanLocation = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if isPanning {
            panOffset.x += loc.x - lastPanLocation.x
            panOffset.y += loc.y - lastPanLocation.y
            lastPanLocation = loc
            needsDisplay = true
            return
        }
        updateCursorReadout(at: loc)
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if isPanning {
            isPanning = false
            (isSpacePressed ? NSCursor.openHand : NSCursor.arrow).set()
            return
        }
        super.mouseUp(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        // Middle mouse button pan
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
    }

    override func mouseExited(with event: NSEvent) {
        onCursorMoved?(nil)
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

        // 1. Workspace backdrop
        ctx.setFillColor(NSColor.underPageBackgroundColor.cgColor)
        ctx.fill(dirtyRect)

        guard let doc = document, let image = cachedComposite else { return }

        let destRect = documentViewRect
        let visibleDocRect = destRect.intersection(dirtyRect)
        guard !visibleDocRect.isNull else { return }

        // 2. Drop shadow around canvas
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 10,
            color: NSColor.black.withAlphaComponent(0.28).cgColor
        )
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(destRect)
        ctx.restoreGState()

        // 3. Transparency checkerboard (screen-space pattern, clipped to visible canvas area)
        ctx.saveGState()
        ctx.clip(to: visibleDocRect)
        ctx.setFillColor(Self.checkerboardColor.cgColor)
        ctx.fill(visibleDocRect)

        // 4. Composited image (nearest-neighbor when >= 100% for crisp pixels)
        ctx.interpolationQuality = zoom >= 1.0 ? .none : .high
        ctx.draw(image, in: destRect)

        // 5. Pixel grid at high zoom (only lines intersecting dirtyRect)
        if showPixelGrid && zoom >= Self.pixelGridThreshold {
            drawPixelGrid(in: ctx, doc: doc, destRect: destRect, visibleRect: visibleDocRect)
        }
        ctx.restoreGState()

        // 6. Crisp 1px canvas border
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(destRect.insetBy(dx: -0.5, dy: -0.5))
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
        let pixelWidth = 1.0 / scale

        ctx.setStrokeColor(NSColor.gray.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(pixelWidth)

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
