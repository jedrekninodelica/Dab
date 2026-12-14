import AppKit
import CoreGraphics
import CoreImage

/// Hardware-accelerated Core Image color & tone adjustments,
/// plus a reusable live-preview parameter sheet helper.
enum Adjustments {
    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: - Core Image Filters

    static func applyBrightnessContrast(to image: CGImage, brightness: CGFloat, contrast: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(brightness, forKey: kCIInputBrightnessKey)
        filter.setValue(contrast, forKey: kCIInputContrastKey)
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyHueSaturation(to image: CGImage, hueDegrees: CGFloat, saturation: CGFloat, lightness: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let hueFilter = CIFilter(name: "CIHueAdjust"),
              let satFilter = CIFilter(name: "CIColorControls")
        else { return nil }

        hueFilter.setValue(input, forKey: kCIInputImageKey)
        hueFilter.setValue(hueDegrees * .pi / 180.0, forKey: kCIInputAngleKey)

        guard let hueOut = hueFilter.outputImage else { return nil }
        satFilter.setValue(hueOut, forKey: kCIInputImageKey)
        satFilter.setValue(saturation, forKey: kCIInputSaturationKey)
        satFilter.setValue(lightness, forKey: kCIInputBrightnessKey)

        guard let out = satFilter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyLevels(to image: CGImage, inputBlack: CGFloat, inputWhite: CGFloat, gamma: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let span = max(0.01, inputWhite - inputBlack)
        let scale = 1.0 / span
        let bias = -inputBlack * scale

        guard let matrix = CIFilter(name: "CIColorMatrix"),
              let clamp = CIFilter(name: "CIColorClamp"),
              let gammaFilter = CIFilter(name: "CIGammaAdjust")
        else { return nil }

        matrix.setValue(input, forKey: kCIInputImageKey)
        matrix.setValue(CIVector(x: scale, y: 0, z: 0, w: 0), forKey: "inputRVector")
        matrix.setValue(CIVector(x: 0, y: scale, z: 0, w: 0), forKey: "inputGVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: scale, w: 0), forKey: "inputBVector")
        matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        matrix.setValue(CIVector(x: bias, y: bias, z: bias, w: 0), forKey: "inputBiasVector")

        guard let mOut = matrix.outputImage else { return nil }
        clamp.setValue(mOut, forKey: kCIInputImageKey)
        clamp.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputMinComponents")
        clamp.setValue(CIVector(x: 1, y: 1, z: 1, w: 1), forKey: "inputMaxComponents")

        guard let cOut = clamp.outputImage else { return nil }
        gammaFilter.setValue(cOut, forKey: kCIInputImageKey)
        gammaFilter.setValue(1.0 / max(0.1, gamma), forKey: "inputPower")

        guard let out = gammaFilter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyCurves(to image: CGImage, p0: CGFloat, p1: CGFloat, p2: CGFloat, p3: CGFloat, p4: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIToneCurve") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: 0.00, y: p0), forKey: "inputPoint0")
        filter.setValue(CIVector(x: 0.25, y: p1), forKey: "inputPoint1")
        filter.setValue(CIVector(x: 0.50, y: p2), forKey: "inputPoint2")
        filter.setValue(CIVector(x: 0.75, y: p3), forKey: "inputPoint3")
        filter.setValue(CIVector(x: 1.00, y: p4), forKey: "inputPoint4")
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyInvert(to image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorInvert") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyBlackAndWhite(to image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(0.0, forKey: kCIInputSaturationKey)
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applySepia(to image: CGImage, intensity: CGFloat = 0.85) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CISepiaTone") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(intensity, forKey: kCIInputIntensityKey)
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyAutoLevel(to image: CGImage) -> CGImage? {
        var current = CIImage(cgImage: image)
        let extent = current.extent
        let filters = current.autoAdjustmentFilters(options: [.redEye: false])
        for filter in filters {
            filter.setValue(current, forKey: kCIInputImageKey)
            if let out = filter.outputImage {
                current = out
            }
        }
        return ciContext.createCGImage(current, from: extent)
    }

    static func applyExposure(to image: CGImage, ev: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIExposureAdjust") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(ev, forKey: kCIInputEVKey)
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyShadowsHighlights(to image: CGImage, shadows: CGFloat, highlights: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIHighlightShadowAdjust") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(shadows, forKey: "inputShadowAmount")
        filter.setValue(highlights, forKey: "inputHighlightAmount")
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyPosterize(to image: CGImage, levels: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorPosterize") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(max(2, round(levels)), forKey: "inputLevels")
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    static func applyTemperatureTint(to image: CGImage, temperature: CGFloat, tint: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CITemperatureAndTint") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
        filter.setValue(CIVector(x: temperature, y: tint), forKey: "inputTargetNeutral")
        guard let out = filter.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent)
    }

    // MARK: - Selection-Aware Layer Application

    /// Draws `filtered` onto `layer`, clipping to `selection` if present (leaving unselected pixels intact).
    static func writeFiltered(_ filtered: CGImage, onto layer: Layer, original: CGImage, selection: SelectionMask?) {
        let rect = CGRect(x: 0, y: 0, width: layer.width, height: layer.height)
        let ctx = layer.context
        ctx.saveGState()
        ctx.clear(rect)
        if let sel = selection, !sel.isEmpty, let maskImg = sel.makeClipMaskImage() {
            ctx.draw(original, in: rect)
            ctx.clip(to: rect, mask: maskImg)
            ctx.clear(rect)
            ctx.draw(filtered, in: rect)
        } else {
            ctx.draw(filtered, in: rect)
        }
        ctx.restoreGState()
    }
}

// MARK: - Reusable Live-Preview Slider Dialog

struct SliderParam {
    let name: String
    let min: Double
    let max: Double
    let initial: Double
    let format: (Double) -> String
}

/// Lightweight modal panel with sliders that live-preview changes on the canvas.
final class LiveFilterDialog {
    private let title: String
    private let params: [SliderParam]
    private var values: [Double]
    private var valueLabels: [NSTextField] = []
    private let onPreview: ([Double]) -> Void

    init(title: String, params: [SliderParam], onPreview: @escaping ([Double]) -> Void) {
        self.title = title
        self.params = params
        self.values = params.map(\.initial)
        self.onPreview = onPreview
    }

    /// Returns `true` if user clicked Apply, `false` if cancelled.
    func runModal() -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")

        let rowHeight: CGFloat = 28
        let containerHeight = CGFloat(params.count) * rowHeight + 8
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: containerHeight))

        for (i, param) in params.enumerated() {
            let y = containerHeight - CGFloat(i + 1) * rowHeight

            let nameLabel = NSTextField(labelWithString: param.name)
            nameLabel.font = .systemFont(ofSize: 11)
            nameLabel.frame = NSRect(x: 0, y: y + 4, width: 100, height: 18)

            let slider = NSSlider(value: param.initial, minValue: param.min, maxValue: param.max, target: self, action: #selector(sliderMoved(_:)))
            slider.tag = i
            slider.isContinuous = true
            slider.controlSize = .small
            slider.frame = NSRect(x: 104, y: y + 4, width: 156, height: 18)

            let valLabel = NSTextField(labelWithString: param.format(param.initial))
            valLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            valLabel.alignment = .right
            valLabel.frame = NSRect(x: 264, y: y + 4, width: 54, height: 18)
            valueLabels.append(valLabel)

            container.addSubview(nameLabel)
            container.addSubview(slider)
            container.addSubview(valLabel)
        }

        alert.accessoryView = container
        onPreview(values)
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        let idx = sender.tag
        guard values.indices.contains(idx) else { return }
        values[idx] = sender.doubleValue
        valueLabels[idx].stringValue = params[idx].format(sender.doubleValue)
        onPreview(values)
    }
}
