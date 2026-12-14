import AppKit

/// Lightweight top or left pixel ruler tracking zoom, pan, cursor position, and selection span.
final class RulerView: NSView {
    enum Orientation {
        case horizontal
        case vertical
    }

    let orientation: Orientation

    /// Document origin in CanvasView coordinates (minX for horizontal, maxY for vertical top-left origin).
    var canvasOrigin: CGFloat = 0 { didSet { needsDisplay = true } }
    var zoom: CGFloat = 1.0 { didSet { needsDisplay = true } }
    var cursorImageCoord: CGFloat? { didSet { needsDisplay = true } }
    var selectionRange: (min: CGFloat, max: CGFloat)? { didSet { needsDisplay = true } }

    static let thickness: CGFloat = 20

    init(orientation: Orientation) {
        self.orientation = orientation
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(NSColor.controlBackgroundColor.cgColor)
        ctx.fill(bounds)

        // Selection highlight band on ruler
        if let sel = selectionRange {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor)
            if orientation == .horizontal {
                let x0 = canvasOrigin + sel.min * zoom
                let x1 = canvasOrigin + sel.max * zoom
                ctx.fill(CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: bounds.height))
            } else {
                let yTop = canvasOrigin - sel.min * zoom
                let yBot = canvasOrigin - sel.max * zoom
                ctx.fill(CGRect(x: 0, y: min(yTop, yBot), width: bounds.width, height: max(1, abs(yTop - yBot))))
            }
        }

        // Choose a clean major tick step in image pixels so labels stay ~50-90pt apart
        let targetSpacing: CGFloat = 65
        let rawStep = targetSpacing / max(0.05, zoom)
        let niceSteps: [CGFloat] = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000]
        let majorStep = niceSteps.first(where: { $0 >= rawStep }) ?? 5000
        let minorStep = majorStep / 5.0

        let tickColor = NSColor.secondaryLabelColor.withAlphaComponent(0.6).cgColor
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        ctx.setStrokeColor(tickColor)
        ctx.setLineWidth(1.0)

        if orientation == .horizontal {
            let minImg = floor((-canvasOrigin) / zoom / minorStep) * minorStep
            let maxImg = ceil((bounds.width - canvasOrigin) / zoom / minorStep) * minorStep

            var v = minImg
            while v <= maxImg {
                let x = floor(canvasOrigin + v * zoom) + 0.5
                let isMajor = abs(v.truncatingRemainder(dividingBy: majorStep)) < 0.001
                let tickH: CGFloat = isMajor ? 10 : 4
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: tickH))

                if isMajor {
                    let text = "\(Int(round(v)))" as NSString
                    text.draw(at: NSPoint(x: x + 3, y: 8), withAttributes: labelAttrs)
                }
                v += minorStep
            }
            ctx.strokePath()

            // Cursor indicator
            if let cur = cursorImageCoord {
                let cx = floor(canvasOrigin + cur * zoom) + 0.5
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.move(to: CGPoint(x: cx, y: 0))
                ctx.addLine(to: CGPoint(x: cx, y: bounds.height))
                ctx.strokePath()
            }

            // Bottom border
            ctx.setStrokeColor(NSColor.separatorColor.cgColor)
            ctx.move(to: CGPoint(x: 0, y: 0.5))
            ctx.addLine(to: CGPoint(x: bounds.width, y: 0.5))
            ctx.strokePath()
        } else {
            // Vertical ruler: image y=0 is at canvasOrigin (top of document in view coords), increasing downward
            let minImg = floor((canvasOrigin - bounds.height) / zoom / minorStep) * minorStep
            let maxImg = ceil(canvasOrigin / zoom / minorStep) * minorStep

            var v = minImg
            while v <= maxImg {
                let y = floor(canvasOrigin - v * zoom) + 0.5
                let isMajor = abs(v.truncatingRemainder(dividingBy: majorStep)) < 0.001
                let tickW: CGFloat = isMajor ? 10 : 4
                ctx.move(to: CGPoint(x: bounds.width, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width - tickW, y: y))

                if isMajor {
                    let text = "\(Int(round(v)))" as NSString
                    ctx.saveGState()
                    ctx.translateBy(x: 11, y: y - 3)
                    ctx.rotate(by: -.pi / 2)
                    text.draw(at: .zero, withAttributes: labelAttrs)
                    ctx.restoreGState()
                }
                v += minorStep
            }
            ctx.strokePath()

            // Cursor indicator
            if let cur = cursorImageCoord {
                let cy = floor(canvasOrigin - cur * zoom) + 0.5
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.move(to: CGPoint(x: 0, y: cy))
                ctx.addLine(to: CGPoint(x: bounds.width, y: cy))
                ctx.strokePath()
            }

            // Right border
            ctx.setStrokeColor(NSColor.separatorColor.cgColor)
            ctx.move(to: CGPoint(x: bounds.width - 0.5, y: 0))
            ctx.addLine(to: CGPoint(x: bounds.width - 0.5, y: bounds.height))
            ctx.strokePath()
        }
    }
}
