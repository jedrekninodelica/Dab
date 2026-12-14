import AppKit
import CoreGraphics

enum CanvasAnchor: String, CaseIterable {
    case topLeft = "Top Left"
    case topCenter = "Top Center"
    case topRight = "Top Right"
    case middleLeft = "Middle Left"
    case center = "Center"
    case middleRight = "Middle Right"
    case bottomLeft = "Bottom Left"
    case bottomCenter = "Bottom Center"
    case bottomRight = "Bottom Right"

    func originOffset(oldSize: CGSize, newSize: CGSize) -> CGPoint {
        let dx: CGFloat
        switch self {
        case .topLeft, .middleLeft, .bottomLeft: dx = 0
        case .topCenter, .center, .bottomCenter: dx = floor((newSize.width - oldSize.width) * 0.5)
        case .topRight, .middleRight, .bottomRight: dx = newSize.width - oldSize.width
        }

        // Core Graphics y=0 is bottom
        let dy: CGFloat
        switch self {
        case .bottomLeft, .bottomCenter, .bottomRight: dy = 0
        case .middleLeft, .center, .middleRight: dy = floor((newSize.height - oldSize.height) * 0.5)
        case .topLeft, .topCenter, .topRight: dy = newSize.height - oldSize.height
        }
        return CGPoint(x: dx, y: dy)
    }
}

/// Whole-document image geometry operations (applied across every layer).
enum ImageOps {

    static func resize(_ doc: DabDocument, newWidth: Int, newHeight: Int, nearestNeighbor: Bool = false) {
        let w = max(1, min(16384, newWidth))
        let h = max(1, min(16384, newHeight))
        guard w != doc.width || h != doc.height else { return }

        var newLayers: [Layer] = []
        for old in doc.layers {
            guard let img = old.makeImage(),
                  let resized = Layer(
                    id: old.id,
                    name: old.name,
                    width: w,
                    height: h,
                    opacity: old.opacity,
                    isVisible: old.isVisible,
                    blendMode: old.blendMode
                  )
            else { continue }

            let ctx = resized.context
            ctx.saveGState()
            ctx.interpolationQuality = nearestNeighbor ? .none : .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
            resized.markPixelsModified()
            newLayers.append(resized)
        }

        doc.width = w
        doc.height = h
        doc.layers = newLayers
        doc.selection = nil
        doc.recordHistory("Resize (\(w)×\(h))")
    }

    static func changeCanvasSize(_ doc: DabDocument, newWidth: Int, newHeight: Int, anchor: CanvasAnchor) {
        let w = max(1, min(16384, newWidth))
        let h = max(1, min(16384, newHeight))
        guard w != doc.width || h != doc.height else { return }

        let oldSize = CGSize(width: doc.width, height: doc.height)
        let newSize = CGSize(width: w, height: h)
        let offset = anchor.originOffset(oldSize: oldSize, newSize: newSize)

        var newLayers: [Layer] = []
        for old in doc.layers {
            guard let img = old.makeImage(),
                  let resized = Layer(
                    id: old.id,
                    name: old.name,
                    width: w,
                    height: h,
                    opacity: old.opacity,
                    isVisible: old.isVisible,
                    blendMode: old.blendMode
                  )
            else { continue }

            resized.context.draw(img, in: CGRect(origin: offset, size: oldSize))
            resized.markPixelsModified()
            newLayers.append(resized)
        }

        doc.width = w
        doc.height = h
        doc.layers = newLayers
        doc.selection = nil
        doc.recordHistory("Canvas Size (\(w)×\(h))")
    }

    static func cropToSelection(_ doc: DabDocument) -> Bool {
        guard let sel = doc.selection, !sel.isEmpty else { return false }
        let cropRect = sel.bounds.integral.intersection(CGRect(x: 0, y: 0, width: doc.width, height: doc.height))
        let w = Int(cropRect.width)
        let h = Int(cropRect.height)
        guard w >= 1, h >= 1 else { return false }

        // CGImage.cropping(to:) uses top-left pixel coordinates
        var newLayers: [Layer] = []
        for old in doc.layers {
            guard let fullImg = old.makeImage(),
                  let croppedImg = fullImg.cropping(to: cropRect),
                  let newLayer = Layer(
                    id: old.id,
                    name: old.name,
                    width: w,
                    height: h,
                    opacity: old.opacity,
                    isVisible: old.isVisible,
                    blendMode: old.blendMode
                  )
            else { continue }

            newLayer.draw(image: croppedImg)
            newLayers.append(newLayer)
        }

        doc.width = w
        doc.height = h
        doc.layers = newLayers
        doc.selection = nil
        doc.recordHistory("Crop (\(w)×\(h))")
        return true
    }

    static func flipHorizontal(_ doc: DabDocument) {
        transformAllLayers(doc, newWidth: doc.width, newHeight: doc.height, label: "Flip Horizontal") { ctx, img, w, h in
            ctx.translateBy(x: CGFloat(w), y: 0)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    static func flipVertical(_ doc: DabDocument) {
        transformAllLayers(doc, newWidth: doc.width, newHeight: doc.height, label: "Flip Vertical") { ctx, img, w, h in
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    static func rotate90CW(_ doc: DabDocument) {
        let oldW = doc.width, oldH = doc.height
        transformAllLayers(doc, newWidth: oldH, newHeight: oldW, label: "Rotate 90° CW") { ctx, img, _, _ in
            ctx.translateBy(x: 0, y: CGFloat(oldW))
            ctx.rotate(by: -.pi / 2)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: oldW, height: oldH))
        }
    }

    static func rotate90CCW(_ doc: DabDocument) {
        let oldW = doc.width, oldH = doc.height
        transformAllLayers(doc, newWidth: oldH, newHeight: oldW, label: "Rotate 90° CCW") { ctx, img, _, _ in
            ctx.translateBy(x: CGFloat(oldH), y: 0)
            ctx.rotate(by: .pi / 2)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: oldW, height: oldH))
        }
    }

    static func rotate180(_ doc: DabDocument) {
        transformAllLayers(doc, newWidth: doc.width, newHeight: doc.height, label: "Rotate 180°") { ctx, img, w, h in
            ctx.translateBy(x: CGFloat(w), y: CGFloat(h))
            ctx.rotate(by: .pi)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    private static func transformAllLayers(
        _ doc: DabDocument,
        newWidth: Int,
        newHeight: Int,
        label: String,
        draw: (CGContext, CGImage, Int, Int) -> Void
    ) {
        var newLayers: [Layer] = []
        for old in doc.layers {
            guard let img = old.makeImage(),
                  let newLayer = Layer(
                    id: old.id,
                    name: old.name,
                    width: newWidth,
                    height: newHeight,
                    opacity: old.opacity,
                    isVisible: old.isVisible,
                    blendMode: old.blendMode
                  )
            else { continue }

            let ctx = newLayer.context
            ctx.saveGState()
            draw(ctx, img, newWidth, newHeight)
            ctx.restoreGState()
            newLayer.markPixelsModified()
            newLayers.append(newLayer)
        }

        doc.width = newWidth
        doc.height = newHeight
        doc.layers = newLayers
        doc.selection = nil
        doc.recordHistory(label)
    }
}
