import AppKit
import CoreGraphics
import CoreImage

/// Hardware-accelerated Core Image effects rendered off the main thread
/// with live preview and a progress indicator.
enum Effects {
    private static let renderQueue = DispatchQueue(label: "com.dab.effects", qos: .userInitiated)

    static func applyGaussianBlur(to image: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let out = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return Adjustments.ciContext.createCGImage(out, from: input.extent)
    }

    static func applySharpen(to image: CGImage, sharpness: CGFloat, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CISharpenLuminance") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(sharpness, forKey: kCIInputSharpnessKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let out = filter.outputImage else { return nil }
        return Adjustments.ciContext.createCGImage(out, from: input.extent)
    }

    static func applyNoise(to image: CGImage, intensity: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let rand = CIFilter(name: "CIRandomGenerator")?.outputImage?.cropped(to: input.extent),
              let alphaMatrix = CIFilter(name: "CIColorMatrix"),
              let blend = CIFilter(name: "CISourceOverCompositing")
        else { return nil }

        // Scale noise alpha by intensity
        alphaMatrix.setValue(rand, forKey: kCIInputImageKey)
        alphaMatrix.setValue(CIVector(x: 1, y: 0, z: 0, w: 0), forKey: "inputRVector")
        alphaMatrix.setValue(CIVector(x: 0, y: 1, z: 0, w: 0), forKey: "inputGVector")
        alphaMatrix.setValue(CIVector(x: 0, y: 0, z: 1, w: 0), forKey: "inputBVector")
        alphaMatrix.setValue(CIVector(x: 0, y: 0, z: 0, w: max(0, min(1, intensity))), forKey: "inputAVector")

        guard let scaledNoise = alphaMatrix.outputImage else { return nil }
        blend.setValue(scaledNoise, forKey: kCIInputImageKey)
        blend.setValue(input, forKey: kCIInputBackgroundImageKey)

        guard let out = blend.outputImage else { return nil }
        return Adjustments.ciContext.createCGImage(out, from: input.extent)
    }

    static func applyPixelate(to image: CGImage, scale: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(max(1.0, scale), forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: input.extent.midX, y: input.extent.midY), forKey: kCIInputCenterKey)
        guard let out = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return Adjustments.ciContext.createCGImage(out, from: input.extent)
    }

    static func applyVignette(to image: CGImage, intensity: CGFloat, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIVignette") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(intensity, forKey: kCIInputIntensityKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let out = filter.outputImage else { return nil }
        return Adjustments.ciContext.createCGImage(out, from: input.extent)
    }

    /// Runs an effect dialog with off-main-thread rendering, a live spinner, and instant cancel restore.
    static func runAsyncDialog(
        title: String,
        params: [SliderParam],
        document: DabDocument,
        layer: Layer,
        canvasView: CanvasView,
        transform: @escaping ([Double], CGImage) -> CGImage?,
        onApplied: @escaping () -> Void
    ) {
        guard let original = layer.makeImage() else { return }
        let selection = document.selection

        let panel = AsyncEffectPanel(
            title: title,
            params: params,
            renderQueue: renderQueue,
            original: original,
            transform: transform,
            onRendered: { rendered in
                Adjustments.writeFiltered(rendered, onto: layer, original: original, selection: selection)
                canvasView.rebuildComposite()
            },
            onCancel: {
                layer.draw(image: original)
                canvasView.rebuildComposite()
            },
            onApply: {
                layer.markPixelsModified()
                document.recordHistory(title)
                onApplied()
            }
        )
        panel.runModal()
    }
}

/// Modal effect panel that runs Core Image filters off the main thread with a live progress spinner.
private final class AsyncEffectPanel: NSObject {
    private let title: String
    private let params: [SliderParam]
    private var values: [Double]
    private let renderQueue: DispatchQueue
    private let original: CGImage
    private let transform: ([Double], CGImage) -> CGImage?
    private let onRendered: (CGImage) -> Void
    private let onCancel: () -> Void
    private let onApply: () -> Void

    private var valueLabels: [NSTextField] = []
    private let spinner = NSProgressIndicator()
    private var generation: Int = 0

    init(
        title: String,
        params: [SliderParam],
        renderQueue: DispatchQueue,
        original: CGImage,
        transform: @escaping ([Double], CGImage) -> CGImage?,
        onRendered: @escaping (CGImage) -> Void,
        onCancel: @escaping () -> Void,
        onApply: @escaping () -> Void
    ) {
        self.title = title
        self.params = params
        self.values = params.map(\.initial)
        self.renderQueue = renderQueue
        self.original = original
        self.transform = transform
        self.onRendered = onRendered
        self.onCancel = onCancel
        self.onApply = onApply
    }

    func runModal() {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")

        let rowHeight: CGFloat = 28
        let containerHeight = CGFloat(params.count) * rowHeight + 28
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

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: 0, y: 4, width: 16, height: 16)

        let hint = NSTextField(labelWithString: "Live preview (GPU)")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .tertiaryLabelColor
        hint.frame = NSRect(x: 22, y: 5, width: 200, height: 14)

        container.addSubview(spinner)
        container.addSubview(hint)
        alert.accessoryView = container

        scheduleRender()

        if alert.runModal() == .alertFirstButtonReturn {
            // Ensure final render matches current values synchronously if a background render is still pending
            if let finalImg = transform(values, original) {
                onRendered(finalImg)
            }
            onApply()
        } else {
            generation += 1
            onCancel()
        }
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        let idx = sender.tag
        guard values.indices.contains(idx) else { return }
        values[idx] = sender.doubleValue
        valueLabels[idx].stringValue = params[idx].format(sender.doubleValue)
        scheduleRender()
    }

    private func scheduleRender() {
        generation += 1
        let gen = generation
        let snapshotValues = values
        spinner.startAnimation(nil)

        renderQueue.async { [weak self] in
            guard let self else { return }
            let result = self.transform(snapshotValues, self.original)
            DispatchQueue.main.async {
                guard self.generation == gen else { return }
                self.spinner.stopAnimation(nil)
                if let result {
                    self.onRendered(result)
                }
            }
        }
    }
}
