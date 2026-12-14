import AppKit

/// Docked Colors panel with Primary/Secondary swatches, swap/reset, hex input, and quick palette.
final class ColorsPanel: NSView {
    let toolState: ToolState

    private let primaryWell = NSColorWell()
    private let secondaryWell = NSColorWell()
    private let hexField = NSTextField()
    private let alphaSlider = NSSlider(value: 255, minValue: 0, maxValue: 255, target: nil, action: nil)
    private let alphaValueLabel = NSTextField(labelWithString: "255")

    private static let paletteHex: [String] = [
        "#000000", "#404040", "#808080", "#C0C0C0", "#FFFFFF", "#FF0000", "#FF6A00", "#FFD800",
        "#B6FF00", "#4CFF00", "#00FF90", "#00FFFF", "#0094FF", "#0026FF", "#4800FF", "#B200FF",
        "#FF00DC", "#FF006E", "#7F0000", "#7F3300", "#7F6A00", "#5B7F00", "#007F0E", "#007F46",
        "#007F7F", "#004A7F", "#00137F", "#21007F", "#57007F", "#7F006E", "#FF7F7F", "#FFE97F"
    ]

    init(toolState: ToolState) {
        self.toolState = toolState
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        buildUI()
        syncFromState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    private func buildUI() {
        let header = NSTextField(labelWithString: "Colors")
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .labelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        // Primary & Secondary color wells
        primaryWell.target = self
        primaryWell.action = #selector(primaryWellChanged(_:))
        primaryWell.toolTip = "Primary Color (Left-click)"
        primaryWell.translatesAutoresizingMaskIntoConstraints = false

        secondaryWell.target = self
        secondaryWell.action = #selector(secondaryWellChanged(_:))
        secondaryWell.toolTip = "Secondary Color (Right-click)"
        secondaryWell.translatesAutoresizingMaskIntoConstraints = false

        let swapBtn = NSButton()
        swapBtn.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: "Swap Colors")
        swapBtn.bezelStyle = .recessed
        swapBtn.controlSize = .small
        swapBtn.toolTip = "Swap Primary/Secondary (X)"
        swapBtn.target = self
        swapBtn.action = #selector(swapClicked(_:))

        let resetBtn = NSButton(title: "B/W", target: self, action: #selector(resetClicked(_:)))
        resetBtn.bezelStyle = .recessed
        resetBtn.controlSize = .small
        resetBtn.font = .systemFont(ofSize: 10, weight: .medium)
        resetBtn.toolTip = "Reset to Black & White (D)"

        // Hex input
        let hexLabel = NSTextField(labelWithString: "Hex:")
        hexLabel.font = .systemFont(ofSize: 11)
        hexLabel.textColor = .secondaryLabelColor

        hexField.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        hexField.controlSize = .small
        hexField.target = self
        hexField.action = #selector(hexSubmitted(_:))
        hexField.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView(views: [primaryWell, secondaryWell, swapBtn, resetBtn])
        topRow.orientation = .horizontal
        topRow.spacing = 6
        topRow.alignment = .centerY
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let hexRow = NSStackView(views: [hexLabel, hexField])
        hexRow.orientation = .horizontal
        hexRow.spacing = 6
        hexRow.alignment = .centerY
        hexRow.translatesAutoresizingMaskIntoConstraints = false

        // Opacity / Alpha (0-255, Paint.NET style)
        let alphaLabel = NSTextField(labelWithString: "Alpha:")
        alphaLabel.font = .systemFont(ofSize: 11)
        alphaLabel.textColor = .secondaryLabelColor
        alphaSlider.controlSize = .mini
        alphaSlider.isContinuous = true
        alphaSlider.target = self
        alphaSlider.action = #selector(alphaChanged(_:))
        alphaValueLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        alphaValueLabel.textColor = .secondaryLabelColor
        alphaValueLabel.alignment = .right
        alphaValueLabel.widthAnchor.constraint(equalToConstant: 26).isActive = true

        let alphaRow = NSStackView(views: [alphaLabel, alphaSlider, alphaValueLabel])
        alphaRow.orientation = .horizontal
        alphaRow.spacing = 4
        alphaRow.alignment = .centerY
        alphaRow.translatesAutoresizingMaskIntoConstraints = false

        // 4 rows × 8 columns quick palette (32 colors)
        let paletteStack = NSStackView()
        paletteStack.orientation = .vertical
        paletteStack.spacing = 3
        paletteStack.translatesAutoresizingMaskIntoConstraints = false

        for r in 0..<4 {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 3
            row.distribution = .fillEqually
            for c in 0..<8 {
                let hex = Self.paletteHex[r * 8 + c]
                let swatch = SwatchButton(color: Self.color(fromHex: hex) ?? .black) { [weak self] color, isSecondary in
                    guard let self else { return }
                    let alpha = CGFloat(self.alphaSlider.doubleValue) / 255.0
                    let cWithAlpha = color.withAlphaComponent(alpha)
                    if isSecondary {
                        self.toolState.secondaryColor = cWithAlpha
                    } else {
                        self.toolState.primaryColor = cWithAlpha
                    }
                    self.syncFromState()
                }
                row.addArrangedSubview(swatch)
            }
            paletteStack.addArrangedSubview(row)
        }

        for v in [header, topRow, hexRow, alphaRow, paletteStack] {
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            primaryWell.widthAnchor.constraint(equalToConstant: 36),
            primaryWell.heightAnchor.constraint(equalToConstant: 24),
            secondaryWell.widthAnchor.constraint(equalToConstant: 36),
            secondaryWell.heightAnchor.constraint(equalToConstant: 24),

            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),

            topRow.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            topRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            topRow.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),

            hexRow.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 5),
            hexRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            hexRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            alphaRow.topAnchor.constraint(equalTo: hexRow.bottomAnchor, constant: 5),
            alphaRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            alphaRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            paletteStack.topAnchor.constraint(equalTo: alphaRow.bottomAnchor, constant: 6),
            paletteStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            paletteStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
        ])
    }

    func syncFromState() {
        primaryWell.color = toolState.primaryColor
        secondaryWell.color = toolState.secondaryColor
        hexField.stringValue = Self.hexString(from: toolState.primaryColor)
        let alpha255 = Int(round((toolState.primaryColor.usingColorSpace(.deviceRGB)?.alphaComponent ?? 1.0) * 255))
        alphaSlider.doubleValue = Double(alpha255)
        alphaValueLabel.stringValue = "\(alpha255)"
    }

    @objc private func alphaChanged(_ sender: NSSlider) {
        let val = Int(round(sender.doubleValue))
        alphaValueLabel.stringValue = "\(val)"
        toolState.primaryColor = toolState.primaryColor.withAlphaComponent(CGFloat(val) / 255.0)
        primaryWell.color = toolState.primaryColor
    }

    @objc private func primaryWellChanged(_ sender: NSColorWell) {
        toolState.primaryColor = sender.color
        hexField.stringValue = Self.hexString(from: sender.color)
    }

    @objc private func secondaryWellChanged(_ sender: NSColorWell) {
        toolState.secondaryColor = sender.color
    }

    @objc private func swapClicked(_ sender: Any?) {
        toolState.swapColors()
        syncFromState()
    }

    @objc private func resetClicked(_ sender: Any?) {
        toolState.resetColors()
        syncFromState()
    }

    @objc private func hexSubmitted(_ sender: NSTextField) {
        if let parsed = Self.color(fromHex: sender.stringValue) {
            toolState.primaryColor = parsed
            syncFromState()
        } else {
            hexField.stringValue = Self.hexString(from: toolState.primaryColor)
        }
    }

    static func hexString(from color: NSColor) -> String {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    static func color(fromHex raw: String) -> NSColor? {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if str.hasPrefix("#") { str.removeFirst() }
        guard str.count == 6, let val = UInt32(str, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return NSColor(deviceRed: r, green: g, blue: b, alpha: 1.0)
    }
}

/// Tiny clickable swatch supporting left-click (primary) and right-click (secondary).
private final class SwatchButton: NSView {
    private let color: NSColor
    private let onPick: (NSColor, Bool) -> Void

    init(color: NSColor, onPick: @escaping (NSColor, Bool) -> Void) {
        self.color = color
        self.onPick = onPick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = 2
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    override func mouseDown(with event: NSEvent) {
        onPick(color, false)
    }

    override func rightMouseDown(with event: NSEvent) {
        onPick(color, true)
    }
}
