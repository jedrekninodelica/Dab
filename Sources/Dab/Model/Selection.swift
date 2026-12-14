import AppKit
import CoreGraphics
import CoreImage

/// 8-bit grayscale selection mask (0 = unselected, 255 = fully selected, 1...254 = feathered).
/// Uses top-left row-major pixel order to match CGBitmapContext raw memory.
final class SelectionMask {
    let width: Int
    let height: Int
    var pixels: [UInt8]
    private(set) var bounds: CGRect = .zero

    private static let graySpace = CGColorSpaceCreateDeviceGray()
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    init(width: Int, height: Int, pixels: [UInt8]? = nil) {
        self.width = width
        self.height = height
        self.pixels = pixels ?? [UInt8](repeating: 0, count: width * height)
        recomputeBounds()
    }

    var isEmpty: Bool { bounds.isEmpty }

    func copy() -> SelectionMask {
        SelectionMask(width: width, height: height, pixels: pixels)
    }

    // MARK: - Factories

    static func makeAll(width: Int, height: Int) -> SelectionMask {
        SelectionMask(width: width, height: height, pixels: [UInt8](repeating: 255, count: width * height))
    }

    static func makeRect(width: Int, height: Int, rect: CGRect) -> SelectionMask {
        let mask = SelectionMask(width: width, height: height)
        let clamped = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !clamped.isEmpty else { return mask }

        let x0 = Int(clamped.minX), x1 = Int(clamped.maxX)
        let y0 = Int(clamped.minY), y1 = Int(clamped.maxY)
        for y in y0..<y1 {
            let rowStart = y * width
            for x in x0..<x1 {
                mask.pixels[rowStart + x] = 255
            }
        }
        mask.recomputeBounds()
        return mask
    }

    static func makeEllipse(width: Int, height: Int, rect: CGRect) -> SelectionMask {
        let mask = SelectionMask(width: width, height: height)
        guard rect.width >= 1, rect.height >= 1 else { return mask }
        mask.rasterize { ctx in
            let cgRect = CGRect(
                x: rect.minX,
                y: CGFloat(height) - rect.maxY,
                width: rect.width,
                height: rect.height
            )
            ctx.setFillColor(gray: 1.0, alpha: 1.0)
            ctx.fillEllipse(in: cgRect)
        }
        return mask
    }

    static func makeLasso(width: Int, height: Int, points: [CGPoint]) -> SelectionMask {
        let mask = SelectionMask(width: width, height: height)
        guard points.count >= 3 else { return mask }
        mask.rasterize { ctx in
            ctx.setFillColor(gray: 1.0, alpha: 1.0)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: points[0].x, y: CGFloat(height) - points[0].y))
            for pt in points.dropFirst() {
                ctx.addLine(to: CGPoint(x: pt.x, y: CGFloat(height) - pt.y))
            }
            ctx.closePath()
            ctx.fillPath()
        }
        return mask
    }

    /// Fast iterative scanline (contiguous) or full-layer (global) magic wand selection.
    static func makeMagicWand(on layer: Layer, at point: CGPoint, tolerance: Int, contiguous: Bool = true) -> SelectionMask {
        let w = layer.width
        let h = layer.height
        let mask = SelectionMask(width: w, height: h)
        let sx = Int(floor(point.x))
        let sy = Int(floor(point.y))
        guard sx >= 0, sx < w, sy >= 0, sy < h, let rawPtr = layer.context.data else {
            return mask
        }

        let src = rawPtr.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let startIdx = (sy * w + sx) * 4
        let tr = Int(src[startIdx])
        let tg = Int(src[startIdx + 1])
        let tb = Int(src[startIdx + 2])
        let ta = Int(src[startIdx + 3])
        let maxDiff = Int(round(Double(max(0, min(100, tolerance))) * 2.55))

        @inline(__always)
        func matches(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return abs(Int(src[i]) - tr) <= maxDiff &&
                   abs(Int(src[i + 1]) - tg) <= maxDiff &&
                   abs(Int(src[i + 2]) - tb) <= maxDiff &&
                   abs(Int(src[i + 3]) - ta) <= maxDiff
        }

        if !contiguous {
            for y in 0..<h {
                let rowOff = y * w
                for x in 0..<w where matches(x, y) {
                    mask.pixels[rowOff + x] = 255
                }
            }
            mask.recomputeBounds()
            return mask
        }

        var visited = [Bool](repeating: false, count: w * h)
        var stack: [(Int, Int)] = [(sx, sy)]
        stack.reserveCapacity(1024)

        while let (x, y) = stack.popLast() {
            var left = x
            while left > 0 && !visited[y * w + (left - 1)] && matches(left - 1, y) {
                left -= 1
            }
            var right = x
            while right < w - 1 && !visited[y * w + (right + 1)] && matches(right + 1, y) {
                right += 1
            }

            var spanAbove = false
            var spanBelow = false
            let rowOff = y * w

            for cx in left...right {
                let pIdx = rowOff + cx
                visited[pIdx] = true
                mask.pixels[pIdx] = 255

                if y > 0 {
                    let up = !visited[(y - 1) * w + cx] && matches(cx, y - 1)
                    if !spanAbove && up {
                        stack.append((cx, y - 1))
                        spanAbove = true
                    } else if spanAbove && !up {
                        spanAbove = false
                    }
                }
                if y < h - 1 {
                    let down = !visited[(y + 1) * w + cx] && matches(cx, y + 1)
                    if !spanBelow && down {
                        stack.append((cx, y + 1))
                        spanBelow = true
                    } else if spanBelow && !down {
                        spanBelow = false
                    }
                }
            }
        }

        mask.recomputeBounds()
        return mask
    }

    // MARK: - Operations

    /// Combines `incoming` into this selection mask using Paint.NET's 5 boolean combine modes.
    func combine(with incoming: SelectionMask, mode: SelectionCombineMode) {
        guard incoming.width == width, incoming.height == height else { return }
        switch mode {
        case .replace:
            pixels = incoming.pixels
        case .add:
            for i in 0..<pixels.count {
                pixels[i] = max(pixels[i], incoming.pixels[i])
            }
        case .subtract:
            for i in 0..<pixels.count {
                pixels[i] = pixels[i] > incoming.pixels[i] ? (pixels[i] &- incoming.pixels[i]) : 0
            }
        case .intersect:
            for i in 0..<pixels.count {
                pixels[i] = min(pixels[i], incoming.pixels[i])
            }
        case .xor:
            for i in 0..<pixels.count {
                let a = pixels[i] > 127
                let b = incoming.pixels[i] > 127
                pixels[i] = (a != b) ? 255 : 0
            }
        }
        recomputeBounds()
    }

    func fillSelectedPixels(on layer: Layer, color: NSColor) -> CGRect {
        guard !isEmpty, let maskImg = makeClipMaskImage() else { return .zero }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let ctx = layer.context
        ctx.saveGState()
        ctx.clip(to: rect, mask: maskImg)
        ctx.setFillColor((color.usingColorSpace(.deviceRGB) ?? color).cgColor)
        ctx.fill(rect)
        ctx.restoreGState()
        layer.markPixelsModified()
        return bounds
    }

    func invert() {
        for i in 0..<pixels.count {
            pixels[i] = 255 &- pixels[i]
        }
        recomputeBounds()
    }

    func offset(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        var shifted = [UInt8](repeating: 0, count: width * height)
        let yStart = max(0, -dy)
        let yEnd = min(height, height - dy)
        let xStart = max(0, -dx)
        let xEnd = min(width, width - dx)
        if yStart < yEnd && xStart < xEnd {
            for y in yStart..<yEnd {
                let srcRow = y * width
                let dstRow = (y + dy) * width
                for x in xStart..<xEnd {
                    shifted[dstRow + x + dx] = pixels[srcRow + x]
                }
            }
        }
        pixels = shifted
        recomputeBounds()
    }

    func feather(radius: CGFloat) {
        guard radius > 0, let cgMask = makeGrayscaleImage() else { return }
        let ciIn = CIImage(cgImage: cgMask).clampedToExtent()
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return }
        blur.setValue(ciIn, forKey: kCIInputImageKey)
        blur.setValue(radius, forKey: kCIInputRadiusKey)
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        guard let ciOut = blur.outputImage?.cropped(to: extent) else { return }

        pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return }
            Self.ciContext.render(
                ciOut,
                toBitmap: base,
                rowBytes: width,
                bounds: extent,
                format: .L8,
                colorSpace: Self.graySpace
            )
        }
        recomputeBounds()
    }

    // MARK: - Pixel Extraction & Clearing

    /// Extracts the selected pixels from `layer` into a new CGImage (same size as layer)
    /// and optionally clears them from `layer` (used by Move Selection & Delete).
    func extractPixels(from layer: Layer, clearSource: Bool) -> CGImage? {
        guard !isEmpty, let srcPtr = layer.context.data else { return nil }
        guard let outCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: Layer.colorSpace,
            bitmapInfo: Layer.bitmapInfo
        ), let dstPtr = outCtx.data else {
            return nil
        }

        let src = srcPtr.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let dst = dstPtr.bindMemory(to: UInt8.self, capacity: width * height * 4)

        let x0 = Int(bounds.minX), x1 = Int(bounds.maxX)
        let y0 = Int(bounds.minY), y1 = Int(bounds.maxY)

        for y in y0..<y1 {
            let row = y * width
            for x in x0..<x1 {
                let m = pixels[row + x]
                guard m > 0 else { continue }
                let i = (row + x) * 4
                let mf = Int(m)
                dst[i]     = UInt8((Int(src[i])     * mf) / 255)
                dst[i + 1] = UInt8((Int(src[i + 1]) * mf) / 255)
                dst[i + 2] = UInt8((Int(src[i + 2]) * mf) / 255)
                dst[i + 3] = UInt8((Int(src[i + 3]) * mf) / 255)

                if clearSource {
                    let inv = 255 - mf
                    src[i]     = UInt8((Int(src[i])     * inv) / 255)
                    src[i + 1] = UInt8((Int(src[i + 1]) * inv) / 255)
                    src[i + 2] = UInt8((Int(src[i + 2]) * inv) / 255)
                    src[i + 3] = UInt8((Int(src[i + 3]) * inv) / 255)
                }
            }
        }
        return outCtx.makeImage()
    }

    func clearSelectedPixels(on layer: Layer) -> CGRect {
        guard !isEmpty, let srcPtr = layer.context.data else { return .zero }
        let src = srcPtr.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let x0 = Int(bounds.minX), x1 = Int(bounds.maxX)
        let y0 = Int(bounds.minY), y1 = Int(bounds.maxY)

        for y in y0..<y1 {
            let row = y * width
            for x in x0..<x1 {
                let m = pixels[row + x]
                guard m > 0 else { continue }
                let i = (row + x) * 4
                let inv = 255 - Int(m)
                src[i]     = UInt8((Int(src[i])     * inv) / 255)
                src[i + 1] = UInt8((Int(src[i + 1]) * inv) / 255)
                src[i + 2] = UInt8((Int(src[i + 2]) * inv) / 255)
                src[i + 3] = UInt8((Int(src[i + 3]) * inv) / 255)
            }
        }
        return bounds
    }

    /// Creates a CGImage alpha mask suitable for `CGContext.clip(to:mask:)`.
    func makeClipMaskImage() -> CGImage? {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: Self.graySpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// Builds a crisp black/white dashed boundary overlay image for rendering any selection shape.
    func makeOutlineOverlay(phase: Int = 0) -> CGImage? {
        guard !isEmpty else { return nil }
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: Layer.colorSpace,
            bitmapInfo: Layer.bitmapInfo
        ), let ptr = ctx.data else {
            return nil
        }

        let dst = ptr.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let x0 = Int(bounds.minX), x1 = Int(bounds.maxX)
        let y0 = Int(bounds.minY), y1 = Int(bounds.maxY)

        for y in y0..<y1 {
            let row = y * width
            for x in x0..<x1 {
                guard pixels[row + x] >= 128 else { continue }
                let isEdge =
                    x == 0 || x == width - 1 || y == 0 || y == height - 1 ||
                    pixels[row + x - 1] < 128 ||
                    pixels[row + x + 1] < 128 ||
                    pixels[(y - 1) * width + x] < 128 ||
                    pixels[(y + 1) * width + x] < 128
                if isEdge {
                    let isWhite = ((x + y + phase) / 4) % 2 == 0
                    let v: UInt8 = isWhite ? 255 : 20
                    let i = (row + x) * 4
                    dst[i] = v
                    dst[i + 1] = v
                    dst[i + 2] = v
                    dst[i + 3] = 255
                }
            }
        }
        return ctx.makeImage()
    }

    // MARK: - Private Helpers

    private func makeGrayscaleImage() -> CGImage? {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: Self.graySpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private func rasterize(_ draw: (CGContext) -> Void) {
        pixels.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: Self.graySpace,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  )
            else { return }
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            draw(ctx)
        }
        recomputeBounds()
    }

    func recomputeBounds() {
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                if pixels[row + x] > 0 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        if maxX >= minX && maxY >= minY {
            bounds = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        } else {
            bounds = .zero
        }
    }
}
