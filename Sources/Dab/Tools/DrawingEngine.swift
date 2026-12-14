import AppKit
import CoreGraphics

/// Pure Core Graphics and pixel-buffer drawing operations.
/// All input points use top-left image pixel coordinates; internally converted
/// to Core Graphics bottom-left coordinates for the layer's CGContext.
enum DrawingEngine {

    /// Clips `ctx` to `selection` if present. Call inside a `saveGState()` / `restoreGState()` pair.
    static func applySelectionClip(_ selection: SelectionMask?, to ctx: CGContext, width: Int, height: Int) {
        guard let selection, !selection.isEmpty, let maskImg = selection.makeClipMaskImage() else {
            return
        }
        ctx.clip(to: CGRect(x: 0, y: 0, width: width, height: height), mask: maskImg)
    }

    // MARK: - Brush & Eraser

    /// Draws a smooth dabbed stroke between `from` and `to` (top-left image coords).
    /// Returns the dirty rect in top-left image coordinates.
    static func drawBrushSegment(
        on layer: Layer,
        from start: CGPoint,
        to end: CGPoint,
        color: NSColor,
        size: CGFloat,
        hardness: CGFloat,
        antialiasing: Bool,
        blendMode: LayerBlendMode,
        isEraser: Bool,
        pressure: CGFloat = 1.0,
        selection: SelectionMask? = nil
    ) -> CGRect {
        let effectiveSize = max(1.0, size * max(0.15, min(1.0, pressure)))
        let radius = effectiveSize * 0.5
        let ctx = layer.context
        let h = CGFloat(layer.height)

        let p0 = CGPoint(x: start.x, y: h - start.y)
        let p1 = CGPoint(x: end.x, y: h - end.y)

        ctx.saveGState()
        applySelectionClip(selection, to: ctx, width: layer.width, height: layer.height)
        ctx.setShouldAntialias(antialiasing)
        ctx.setBlendMode(isEraser ? .clear : blendMode.cgBlendMode)

        let rgbaColor = color.usingColorSpace(.deviceRGB) ?? color
        let cgColor = rgbaColor.cgColor

        if hardness >= 0.98 {
            // Fast hard-edged stroke using Core Graphics path
            ctx.setStrokeColor(cgColor)
            ctx.setFillColor(cgColor)
            ctx.setLineWidth(effectiveSize)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            if hypot(p1.x - p0.x, p1.y - p0.y) < 0.5 {
                ctx.fillEllipse(in: CGRect(x: p0.x - radius, y: p0.y - radius, width: effectiveSize, height: effectiveSize))
            } else {
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
            }
        } else {
            // Soft radial-gradient dabs spaced smoothly along the segment
            let dist = hypot(p1.x - p0.x, p1.y - p0.y)
            let spacing = max(1.0, effectiveSize * 0.2)
            let steps = max(1, Int(ceil(dist / spacing)))

            let innerStop = max(0.0, min(0.95, hardness))
            let clearColor = rgbaColor.withAlphaComponent(0).cgColor
            let colors = [cgColor, cgColor, clearColor] as CFArray
            let locations: [CGFloat] = [0.0, innerStop, 1.0]
            let gradient = CGGradient(colorsSpace: Layer.colorSpace, colors: colors, locations: locations)

            for i in 0...steps {
                let t = steps == 0 ? 0 : CGFloat(i) / CGFloat(steps)
                let cx = p0.x + (p1.x - p0.x) * t
                let cy = p0.y + (p1.y - p0.y) * t
                let center = CGPoint(x: cx, y: cy)
                if let gradient {
                    ctx.drawRadialGradient(
                        gradient,
                        startCenter: center,
                        startRadius: 0,
                        endCenter: center,
                        endRadius: radius,
                        options: []
                    )
                }
            }
        }

        ctx.restoreGState()

        let minX = min(start.x, end.x) - radius - 2
        let minY = min(start.y, end.y) - radius - 2
        let maxX = max(start.x, end.x) + radius + 2
        let maxY = max(start.y, end.y) + radius + 2
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
    }

    // MARK: - Pencil (Crisp Aliased Pixel Drawing)

    static func drawPencilSegment(
        on layer: Layer,
        from start: CGPoint,
        to end: CGPoint,
        color: NSColor,
        size: CGFloat,
        selection: SelectionMask? = nil
    ) -> CGRect {
        let pxSize = max(1, Int(round(size)))
        let half = pxSize / 2
        let ctx = layer.context
        let h = layer.height

        var x0 = Int(floor(start.x))
        var y0 = Int(floor(start.y))
        let x1 = Int(floor(end.x))
        let y1 = Int(floor(end.y))

        let dx = abs(x1 - x0)
        let dy = -abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1
        let sy = y0 < y1 ? 1 : -1
        var err = dx + dy

        ctx.saveGState()
        applySelectionClip(selection, to: ctx, width: layer.width, height: layer.height)
        ctx.setShouldAntialias(false)
        ctx.setFillColor((color.usingColorSpace(.deviceRGB) ?? color).cgColor)

        while true {
            let rx = x0 - half
            let ryTop = y0 - half
            let ryCG = h - ryTop - pxSize
            ctx.fill(CGRect(x: rx, y: ryCG, width: pxSize, height: pxSize))
            if x0 == x1 && y0 == y1 { break }
            let e2 = 2 * err
            if e2 >= dy {
                err += dy
                x0 += sx
            }
            if e2 <= dx {
                err += dx
                y0 += sy
            }
        }

        ctx.restoreGState()

        let pad = CGFloat(pxSize + 1)
        let minX = min(start.x, end.x) - pad
        let minY = min(start.y, end.y) - pad
        let maxX = max(start.x, end.x) + pad
        let maxY = max(start.y, end.y) + pad
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
    }

    // MARK: - Paint Bucket (Fast Iterative Scanline Flood Fill)

    /// Flood-fills contiguous matching pixels starting at `point` (top-left image coords).
    static func floodFill(
        on layer: Layer,
        at point: CGPoint,
        color: NSColor,
        tolerance: Int,
        selection: SelectionMask? = nil
    ) -> CGRect {
        let w = layer.width
        let h = layer.height
        let sx = Int(floor(point.x))
        let sy = Int(floor(point.y))
        guard sx >= 0, sx < w, sy >= 0, sy < h, let rawPtr = layer.context.data else {
            return .zero
        }
        if let sel = selection, !sel.isEmpty, sel.pixels[sy * w + sx] == 0 {
            return .zero
        }

        // Note: CGBitmapContext memory row 0 is the TOP row of the image.
        let pixels = rawPtr.bindMemory(to: UInt8.self, capacity: w * h * 4)

        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        let fa = UInt8(round(rgb.alphaComponent * 255))
        let alphaScale = CGFloat(fa) / 255.0
        let fr = UInt8(round(rgb.redComponent * 255 * alphaScale))
        let fg = UInt8(round(rgb.greenComponent * 255 * alphaScale))
        let fb = UInt8(round(rgb.blueComponent * 255 * alphaScale))

        let startIdx = (sy * w + sx) * 4
        let tr = Int(pixels[startIdx])
        let tg = Int(pixels[startIdx + 1])
        let tb = Int(pixels[startIdx + 2])
        let ta = Int(pixels[startIdx + 3])

        // Avoid redundant fill when target pixel already matches fill color
        if tr == Int(fr) && tg == Int(fg) && tb == Int(fb) && ta == Int(fa) {
            return .zero
        }

        let maxDiff = Int(round(Double(max(0, min(100, tolerance))) * 2.55))

        @inline(__always)
        func matches(_ x: Int, _ y: Int) -> Bool {
            if let sel = selection, !sel.isEmpty, sel.pixels[y * w + x] == 0 {
                return false
            }
            let i = (y * w + x) * 4
            return abs(Int(pixels[i]) - tr) <= maxDiff &&
                   abs(Int(pixels[i + 1]) - tg) <= maxDiff &&
                   abs(Int(pixels[i + 2]) - tb) <= maxDiff &&
                   abs(Int(pixels[i + 3]) - ta) <= maxDiff
        }

        var visited = [Bool](repeating: false, count: w * h)
        var stack: [(Int, Int)] = [(sx, sy)]
        stack.reserveCapacity(1024)

        var minX = sx, maxX = sx, minY = sy, maxY = sy

        while let (x, y) = stack.popLast() {
            var left = x
            while left > 0 && !visited[y * w + (left - 1)] && matches(left - 1, y) {
                left -= 1
            }
            var right = x
            while right < w - 1 && !visited[y * w + (right + 1)] && matches(right + 1, y) {
                right += 1
            }

            if left < minX { minX = left }
            if right > maxX { maxX = right }
            if y < minY { minY = y }
            if y > maxY { maxY = y }

            var spanAbove = false
            var spanBelow = false

            for cx in left...right {
                let pIndex = y * w + cx
                visited[pIndex] = true
                let byteIdx = pIndex * 4
                pixels[byteIdx] = fr
                pixels[byteIdx + 1] = fg
                pixels[byteIdx + 2] = fb
                pixels[byteIdx + 3] = fa

                if y > 0 {
                    let upMatch = !visited[(y - 1) * w + cx] && matches(cx, y - 1)
                    if !spanAbove && upMatch {
                        stack.append((cx, y - 1))
                        spanAbove = true
                    } else if spanAbove && !upMatch {
                        spanAbove = false
                    }
                }
                if y < h - 1 {
                    let downMatch = !visited[(y + 1) * w + cx] && matches(cx, y + 1)
                    if !spanBelow && downMatch {
                        stack.append((cx, y + 1))
                        spanBelow = true
                    } else if spanBelow && !downMatch {
                        spanBelow = false
                    }
                }
            }
        }

        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    // MARK: - Color Picker

    static func sampleColor(from compositeContext: CGContext, at point: CGPoint) -> NSColor? {
        let w = compositeContext.width
        let h = compositeContext.height
        let x = Int(floor(point.x))
        let y = Int(floor(point.y))
        guard x >= 0, x < w, y >= 0, y < h, let rawPtr = compositeContext.data else {
            return nil
        }
        let pixels = rawPtr.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let i = (y * w + x) * 4
        let a = CGFloat(pixels[i + 3]) / 255.0
        guard a > 0.001 else {
            return NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 0)
        }
        // Un-premultiply RGB
        let r = min(1.0, (CGFloat(pixels[i]) / 255.0) / a)
        let g = min(1.0, (CGFloat(pixels[i + 1]) / 255.0) / a)
        let b = min(1.0, (CGFloat(pixels[i + 2]) / 255.0) / a)
        return NSColor(deviceRed: r, green: g, blue: b, alpha: a)
    }

    // MARK: - Shapes (Line, Rectangle, Ellipse)

    static func drawShape(
        on layer: Layer,
        tool: ToolKind,
        from start: CGPoint,
        to end: CGPoint,
        strokeColor: NSColor,
        fillColor: NSColor,
        lineWidth: CGFloat,
        fillMode: ShapeFillMode,
        antialiasing: Bool,
        selection: SelectionMask? = nil
    ) -> CGRect {
        let ctx = layer.context
        let h = CGFloat(layer.height)
        let p0 = CGPoint(x: start.x, y: h - start.y)
        let p1 = CGPoint(x: end.x, y: h - end.y)

        ctx.saveGState()
        applySelectionClip(selection, to: ctx, width: layer.width, height: layer.height)
        ctx.setShouldAntialias(antialiasing)
        ctx.setLineWidth(max(1, lineWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.miter)
        ctx.setStrokeColor((strokeColor.usingColorSpace(.deviceRGB) ?? strokeColor).cgColor)
        ctx.setFillColor((fillColor.usingColorSpace(.deviceRGB) ?? fillColor).cgColor)

        let rectCG = CGRect(
            x: min(p0.x, p1.x),
            y: min(p0.y, p1.y),
            width: abs(p1.x - p0.x),
            height: abs(p1.y - p0.y)
        )

        switch tool {
        case .line:
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()

        case .rectangle:
            if fillMode == .fill || fillMode == .fillAndOutline {
                ctx.fill(rectCG)
            }
            if fillMode == .outline || fillMode == .fillAndOutline {
                ctx.stroke(rectCG)
            }

        case .ellipse:
            if fillMode == .fill || fillMode == .fillAndOutline {
                ctx.fillEllipse(in: rectCG)
            }
            if fillMode == .outline || fillMode == .fillAndOutline {
                ctx.strokeEllipse(in: rectCG)
            }

        default:
            break
        }

        ctx.restoreGState()

        let pad = lineWidth + 4
        let minX = min(start.x, end.x) - pad
        let minY = min(start.y, end.y) - pad
        let maxX = max(start.x, end.x) + pad
        let maxY = max(start.y, end.y) + pad
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
    }

    // MARK: - Text Tool

    static func drawText(
        on layer: Layer,
        text: String,
        at topLeftPoint: CGPoint,
        color: NSColor,
        fontSize: CGFloat,
        bold: Bool,
        italic: Bool,
        selection: SelectionMask? = nil
    ) -> CGRect {
        guard !text.isEmpty else { return .zero }

        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }

        let baseFont = NSFont.systemFont(ofSize: fontSize, weight: bold ? .bold : .regular)
        let font = NSFontManager.shared.convert(baseFont, toHaveTrait: traits)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.usingColorSpace(.deviceRGB) ?? color
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let textSize = attrStr.size()

        let ctx = layer.context
        let h = CGFloat(layer.height)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        ctx.saveGState()
        applySelectionClip(selection, to: ctx, width: layer.width, height: layer.height)
        ctx.setShouldAntialias(true)
        let drawY = h - topLeftPoint.y - textSize.height
        attrStr.draw(at: NSPoint(x: topLeftPoint.x, y: drawY))
        ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()

        let dirty = CGRect(
            x: topLeftPoint.x - 4,
            y: topLeftPoint.y - 4,
            width: textSize.width + 8,
            height: textSize.height + 8
        )
        return dirty.intersection(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
    }
}
