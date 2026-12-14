import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum LayerBlendMode: String, Codable, CaseIterable {
    case normal = "Normal"
    case multiply = "Multiply"
    case additive = "Additive"
    case colorBurn = "Color Burn"
    case colorDodge = "Color Dodge"
    case overlay = "Overlay"
    case softLight = "Soft Light"
    case hardLight = "Hard Light"
    case difference = "Difference"
    case negation = "Negation"
    case lighten = "Lighten"
    case darken = "Darken"
    case screen = "Screen"
    case xor = "XOR"

    var cgBlendMode: CGBlendMode {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .additive: return .plusLighter
        case .colorBurn: return .colorBurn
        case .colorDodge: return .colorDodge
        case .overlay: return .overlay
        case .softLight: return .softLight
        case .hardLight: return .hardLight
        case .difference: return .difference
        case .negation: return .exclusion
        case .lighten: return .lighten
        case .darken: return .darken
        case .screen: return .screen
        case .xor: return .xor
        }
    }
}

final class Layer {
    let id: UUID
    var name: String
    let width: Int
    let height: Int
    var opacity: CGFloat
    var isVisible: Bool
    var blendMode: LayerBlendMode
    /// Incremented whenever the layer's pixel buffer is mutated so History can deduplicate untouched layers.
    var pixelRevision: UInt64 = 0

    /// Premultiplied RGBA8 bitmap backing this layer.
    let context: CGContext

    static let colorSpace = CGColorSpaceCreateDeviceRGB()
    static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    init?(
        id: UUID = UUID(),
        name: String,
        width: Int,
        height: Int,
        opacity: CGFloat = 1.0,
        isVisible: Bool = true,
        blendMode: LayerBlendMode = .normal,
        fillColor: NSColor? = nil
    ) {
        guard width > 0, height > 0 else { return nil }
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: Self.colorSpace,
            bitmapInfo: Self.bitmapInfo
        ) else {
            return nil
        }

        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.opacity = opacity
        self.isVisible = isVisible
        self.blendMode = blendMode
        self.context = ctx

        if let color = fillColor {
            fill(color: color)
        } else {
            ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func markPixelsModified() {
        pixelRevision &+= 1
    }

    func fill(color: NSColor) {
        context.saveGState()
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
        markPixelsModified()
    }

    func draw(image: CGImage) {
        context.saveGState()
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
        markPixelsModified()
    }

    func makeImage() -> CGImage? {
        context.makeImage()
    }

    func duplicate(nameSuffix: String = " Copy") -> Layer? {
        guard let copy = Layer(
            name: name + nameSuffix,
            width: width,
            height: height,
            opacity: opacity,
            isVisible: isVisible,
            blendMode: blendMode
        ) else {
            return nil
        }
        if let src = context.data, let dst = copy.context.data {
            memcpy(dst, src, width * height * 4)
        }
        return copy
    }

    func makeThumbnail(size: NSSize = NSSize(width: 28, height: 22)) -> NSImage? {
        guard let cgImage = makeImage() else { return nil }
        let thumb = NSImage(size: size)
        thumb.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        // Tiny checkerboard behind thumbnail
        NSColor(white: 0.9, alpha: 1).setFill()
        rect.fill()
        NSColor(white: 0.75, alpha: 1).setFill()
        let step: CGFloat = 5
        var y: CGFloat = 0
        var row = 0
        while y < size.height {
            var x: CGFloat = (row % 2 == 0) ? 0 : step
            while x < size.width {
                NSRect(x: x, y: y, width: step, height: step).fill()
                x += step * 2
            }
            y += step
            row += 1
        }
        // Aspect-fit image inside thumbnail
        let aspect = CGFloat(width) / max(1, CGFloat(height))
        var drawRect = rect
        if aspect > size.width / size.height {
            let h = size.width / aspect
            drawRect = NSRect(x: 0, y: (size.height - h) * 0.5, width: size.width, height: h)
        } else {
            let w = size.height * aspect
            drawRect = NSRect(x: (size.width - w) * 0.5, y: 0, width: w, height: size.height)
        }
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.interpolationQuality = .low
            ctx.draw(cgImage, in: drawRect)
        }
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        thumb.unlockFocus()
        return thumb
    }

    func pngData() -> Data? {
        guard let cgImage = makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func fromPNGData(
        _ data: Data,
        id: UUID = UUID(),
        name: String,
        width: Int,
        height: Int,
        opacity: CGFloat = 1.0,
        isVisible: Bool = true,
        blendMode: LayerBlendMode = .normal
    ) -> Layer? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let layer = Layer(
                id: id,
                name: name,
                width: width,
                height: height,
                opacity: opacity,
                isVisible: isVisible,
                blendMode: blendMode
              )
        else {
            return nil
        }
        layer.draw(image: cgImage)
        return layer
    }
}
