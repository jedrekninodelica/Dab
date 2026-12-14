import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum LayerBlendMode: String, Codable, CaseIterable {
    case normal = "Normal"
    case multiply = "Multiply"
    case screen = "Screen"
    case overlay = "Overlay"
    case darken = "Darken"
    case lighten = "Lighten"
    case difference = "Difference"

    var cgBlendMode: CGBlendMode {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .darken: return .darken
        case .lighten: return .lighten
        case .difference: return .difference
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

    func fill(color: NSColor) {
        context.saveGState()
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
    }

    func draw(image: CGImage) {
        context.saveGState()
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
    }

    func makeImage() -> CGImage? {
        context.makeImage()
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
