import AppKit
import CoreGraphics

final class DabDocument {
    let id: UUID = UUID()
    var title: String
    var fileURL: URL?
    var width: Int
    var height: Int
    var layers: [Layer]
    var activeLayerIndex: Int
    var selection: SelectionMask?
    var isDirty: Bool = false
    let history = HistoryManager()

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
        self.history.record(label: fileURL == nil ? "New Image" : "Open Image", document: self)
    }

    func recordHistory(_ label: String) {
        isDirty = true
        history.record(label: label, document: self)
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

    // MARK: - Layer Operations

    @discardableResult
    func addLayer(name: String? = nil) -> Layer? {
        let layerName = name ?? "Layer \(layers.count + 1)"
        guard let layer = Layer(name: layerName, width: width, height: height) else { return nil }
        let insertIndex = min(layers.count, activeLayerIndex + 1)
        layers.insert(layer, at: insertIndex)
        activeLayerIndex = insertIndex
        isDirty = true
        return layer
    }

    @discardableResult
    func deleteActiveLayer() -> Bool {
        guard layers.count > 1, layers.indices.contains(activeLayerIndex) else { return false }
        layers.remove(at: activeLayerIndex)
        activeLayerIndex = max(0, min(activeLayerIndex, layers.count - 1))
        isDirty = true
        return true
    }

    @discardableResult
    func duplicateActiveLayer() -> Layer? {
        guard let current = activeLayer, let copy = current.duplicate() else { return nil }
        let insertIndex = activeLayerIndex + 1
        layers.insert(copy, at: insertIndex)
        activeLayerIndex = insertIndex
        isDirty = true
        return copy
    }

    @discardableResult
    func moveActiveLayerUp() -> Bool {
        guard activeLayerIndex < layers.count - 1 else { return false }
        layers.swapAt(activeLayerIndex, activeLayerIndex + 1)
        activeLayerIndex += 1
        isDirty = true
        return true
    }

    @discardableResult
    func moveActiveLayerDown() -> Bool {
        guard activeLayerIndex > 0 else { return false }
        layers.swapAt(activeLayerIndex, activeLayerIndex - 1)
        activeLayerIndex -= 1
        isDirty = true
        return true
    }

    func moveLayer(from sourceIndex: Int, to destIndex: Int) {
        guard layers.indices.contains(sourceIndex),
              destIndex >= 0, destIndex < layers.count,
              sourceIndex != destIndex
        else { return }
        let activeID = activeLayer?.id
        let item = layers.remove(at: sourceIndex)
        layers.insert(item, at: destIndex)
        if let activeID, let newIdx = layers.firstIndex(where: { $0.id == activeID }) {
            activeLayerIndex = newIdx
        }
        isDirty = true
    }

    @discardableResult
    func mergeActiveLayerDown() -> Bool {
        guard activeLayerIndex > 0, layers.indices.contains(activeLayerIndex) else { return false }
        let top = layers[activeLayerIndex]
        let bottom = layers[activeLayerIndex - 1]
        if top.isVisible, top.opacity > 0, let topImg = top.makeImage() {
            bottom.context.saveGState()
            bottom.context.setAlpha(top.opacity)
            bottom.context.setBlendMode(top.blendMode.cgBlendMode)
            bottom.context.draw(topImg, in: CGRect(x: 0, y: 0, width: width, height: height))
            bottom.context.restoreGState()
            bottom.markPixelsModified()
        }
        layers.remove(at: activeLayerIndex)
        activeLayerIndex -= 1
        isDirty = true
        return true
    }

    func flatten() {
        guard layers.count > 1, let composite = compositeImage(),
              let flat = Layer(name: "Background", width: width, height: height)
        else { return }
        flat.draw(image: composite)
        layers = [flat]
        activeLayerIndex = 0
        recordHistory("Flatten")
    }

    func flipActiveLayer(horizontal: Bool) {
        guard let layer = activeLayer, let img = layer.makeImage() else { return }
        let ctx = layer.context
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.saveGState()
        ctx.clear(rect)
        if horizontal {
            ctx.translateBy(x: CGFloat(width), y: 0)
            ctx.scaleBy(x: -1, y: 1)
        } else {
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(img, in: rect)
        ctx.restoreGState()
        layer.markPixelsModified()
        recordHistory(horizontal ? "Flip Layer Horizontal" : "Flip Layer Vertical")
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
