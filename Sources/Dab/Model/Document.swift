import AppKit
import CoreGraphics

final class DabDocument {
    let id: UUID = UUID()
    var title: String
    var fileURL: URL?
    let width: Int
    let height: Int
    var layers: [Layer]
    var activeLayerIndex: Int
    var isDirty: Bool = false

    static let defaultWidth = 1920
    static let defaultHeight = 1080

    init(
        title: String = "Untitled",
        fileURL: URL? = nil,
        width: Int = defaultWidth,
        height: Int = defaultHeight,
        layers: [Layer]
    ) {
        self.title = title
        self.fileURL = fileURL
        self.width = width
        self.height = height
        self.layers = layers
        self.activeLayerIndex = max(0, layers.count - 1)
    }

    static func makeBlank(
        title: String = "Untitled",
        width: Int = defaultWidth,
        height: Int = defaultHeight,
        backgroundColor: NSColor? = .white
    ) -> DabDocument {
        let bg = Layer(
            name: "Background",
            width: width,
            height: height,
            fillColor: backgroundColor
        )!
        return DabDocument(title: title, width: width, height: height, layers: [bg])
    }

    var activeLayer: Layer? {
        guard layers.indices.contains(activeLayerIndex) else { return nil }
        return layers[activeLayerIndex]
    }

    /// Flattens all visible layers into a single CGImage respecting opacity and blend modes.
    func compositeImage(backgroundFill: NSColor? = nil) -> CGImage? {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: Layer.colorSpace,
            bitmapInfo: Layer.bitmapInfo
        ) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let bg = backgroundFill {
            ctx.setFillColor(bg.cgColor)
            ctx.fill(rect)
        } else {
            ctx.clear(rect)
        }

        for layer in layers where layer.isVisible && layer.opacity > 0 {
            guard let img = layer.makeImage() else { continue }
            ctx.saveGState()
            ctx.setAlpha(layer.opacity)
            ctx.setBlendMode(layer.blendMode.cgBlendMode)
            ctx.draw(img, in: rect)
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }
}
