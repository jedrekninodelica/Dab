import AppKit

/// Context-sensitive top bar showing options for the currently active tool.
final class ToolOptionsBar: NSView {
    let toolState: ToolState
    private let stack = NSStackView()

    private let sizeSlider = NSSlider(value: 12, minValue: 1, maxValue: 200, target: nil, action: nil)
    private let sizeValueLabel = NSTextField(labelWithString: "12 px")

    private let hardnessSlider = NSSlider(value: 85, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let hardnessValueLabel = NSTextField(labelWithString: "85%")

    private let toleranceSlider = NSSlider(value: 25, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let toleranceValueLabel = NSTextField(labelWithString: "25%")

    private let aaCheckbox = NSButton(checkboxWithTitle: "Antialiasing", target: nil, action: nil)
    private let blendPopup = NSPopUpButton()
    private let fillModePopup = NSPopUpButton()
    private let combineModePopup = NSPopUpButton()
    private let floodModePopup = NSPopUpButton()
    private let gradientStylePopup = NSPopUpButton()
    private let gradientModePopup = NSPopUpButton()
    private let shapeKindPopup = NSPopUpButton()

    private let fontSizeSlider = NSSlider(value: 36, minValue: 8, maxValue: 200, target: nil, action: nil)
    private let fontSizeLabel = NSTextField(labelWithString: "36 pt")
    private let boldButton = NSButton(title: "B", target: nil, action: nil)
    private let italicButton = NSButton(title: "I", target: nil, action: nil)

    init(toolState: ToolState) {
        self.toolState = toolState
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        configureControls()
        buildLayout()
        rebuildForActiveTool()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    private func configureControls() {
        sizeSlider.controlSize = .small
        sizeSlider.isContinuous = true
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeChanged(_:))
        sizeSlider.widthAnchor.constraint(equalToConstant: 90).isActive = true

        hardnessSlider.controlSize = .small
        hardnessSlider.isContinuous = true
        hardnessSlider.target = self
        hardnessSlider.action = #selector(hardnessChanged(_:))
        hardnessSlider.widthAnchor.constraint(equalToConstant: 76).isActive = true

        toleranceSlider.controlSize = .small
        toleranceSlider.isContinuous = true
        toleranceSlider.target = self
        toleranceSlider.action = #selector(toleranceChanged(_:))
        toleranceSlider.widthAnchor.constraint(equalToConstant: 86).isActive = true

        aaCheckbox.controlSize = .small
        aaCheckbox.font = .systemFont(ofSize: 11)
        aaCheckbox.target = self
        aaCheckbox.action = #selector(aaChanged(_:))

        blendPopup.controlSize = .small
        blendPopup.font = .systemFont(ofSize: 11)
        blendPopup.addItems(withTitles: LayerBlendMode.allCases.map(\.rawValue))
        blendPopup.target = self
        blendPopup.action = #selector(blendChanged(_:))

        fillModePopup.controlSize = .small
        fillModePopup.font = .systemFont(ofSize: 11)
        fillModePopup.addItems(withTitles: ShapeFillMode.allCases.map(\.rawValue))
        fillModePopup.target = self
        fillModePopup.action = #selector(fillModeChanged(_:))

        combineModePopup.controlSize = .small
        combineModePopup.font = .systemFont(ofSize: 11)
        combineModePopup.addItems(withTitles: SelectionCombineMode.allCases.map(\.rawValue))
        combineModePopup.target = self
        combineModePopup.action = #selector(combineModeChanged(_:))

        floodModePopup.controlSize = .small
        floodModePopup.font = .systemFont(ofSize: 11)
        floodModePopup.addItems(withTitles: FloodMode.allCases.map(\.rawValue))
        floodModePopup.target = self
        floodModePopup.action = #selector(floodModeChanged(_:))

        gradientStylePopup.controlSize = .small
        gradientStylePopup.font = .systemFont(ofSize: 11)
        gradientStylePopup.addItems(withTitles: GradientStyle.allCases.map(\.rawValue))
        gradientStylePopup.target = self
        gradientStylePopup.action = #selector(gradientStyleChanged(_:))

        gradientModePopup.controlSize = .small
        gradientModePopup.font = .systemFont(ofSize: 11)
        gradientModePopup.addItems(withTitles: GradientColorMode.allCases.map(\.rawValue))
        gradientModePopup.target = self
        gradientModePopup.action = #selector(gradientModeChanged(_:))

        shapeKindPopup.controlSize = .small
        shapeKindPopup.font = .systemFont(ofSize: 11)
        shapeKindPopup.addItems(withTitles: ShapeKind.allCases.map(\.rawValue))
        shapeKindPopup.target = self
        shapeKindPopup.action = #selector(shapeKindChanged(_:))

        fontSizeSlider.controlSize = .small
        fontSizeSlider.isContinuous = true
        fontSizeSlider.target = self
        fontSizeSlider.action = #selector(fontSizeChanged(_:))
        fontSizeSlider.widthAnchor.constraint(equalToConstant: 86).isActive = true

        boldButton.bezelStyle = .recessed
        boldButton.setButtonType(.pushOnPushOff)
        boldButton.font = .boldSystemFont(ofSize: 11)
        boldButton.controlSize = .small
        boldButton.target = self
        boldButton.action = #selector(boldChanged(_:))

        italicButton.bezelStyle = .recessed
        italicButton.setButtonType(.pushOnPushOff)
        italicButton.font = NSFontManager.shared.convert(.systemFont(ofSize: 11), toHaveTrait: .italicFontMask)
        italicButton.controlSize = .small
        italicButton.target = self
        italicButton.action = #selector(italicChanged(_:))

        for label in [sizeValueLabel, hardnessValueLabel, toleranceValueLabel, fontSizeLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
        }
    }

    private func buildLayout() {
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func rebuildForActiveTool() {
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let tool = toolState.activeTool
        let titleLabel = NSTextField(labelWithString: tool.rawValue)
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(makeDivider())

        switch tool {
        case .brush:
            sizeSlider.maxValue = 200
            sizeSlider.doubleValue = Double(toolState.brushSize)
            sizeValueLabel.stringValue = "\(Int(round(toolState.brushSize))) px"
            hardnessSlider.doubleValue = Double(toolState.hardness * 100)
            hardnessValueLabel.stringValue = "\(Int(round(toolState.hardness * 100)))%"
            aaCheckbox.state = toolState.antialiasing ? .on : .off
            if let idx = LayerBlendMode.allCases.firstIndex(of: toolState.blendMode) {
                blendPopup.selectItem(at: idx)
            }
            addGroup("Size:", sizeSlider, sizeValueLabel)
            addGroup("Hardness:", hardnessSlider, hardnessValueLabel)
            stack.addArrangedSubview(aaCheckbox)
            addGroup("Blend:", blendPopup)

        case .eraser:
            sizeSlider.maxValue = 200
            sizeSlider.doubleValue = Double(toolState.brushSize)
            sizeValueLabel.stringValue = "\(Int(round(toolState.brushSize))) px"
            hardnessSlider.doubleValue = Double(toolState.hardness * 100)
            hardnessValueLabel.stringValue = "\(Int(round(toolState.hardness * 100)))%"
            addGroup("Size:", sizeSlider, sizeValueLabel)
            addGroup("Hardness:", hardnessSlider, hardnessValueLabel)

        case .pencil:
            sizeSlider.maxValue = 32
            let clamped = min(32, max(1, toolState.brushSize))
            sizeSlider.doubleValue = Double(clamped)
            sizeValueLabel.stringValue = "\(Int(round(clamped))) px"
            addGroup("Size:", sizeSlider, sizeValueLabel)
            stack.addArrangedSubview(makeHint("Crisp aliased pixels"))

        case .bucketFill:
            toleranceSlider.doubleValue = Double(toolState.tolerance)
            toleranceValueLabel.stringValue = "\(toolState.tolerance)%"
            if let idx = FloodMode.allCases.firstIndex(of: toolState.floodMode) {
                floodModePopup.selectItem(at: idx)
            }
            addGroup("Flood:", floodModePopup)
            addGroup("Tolerance:", toleranceSlider, toleranceValueLabel)

        case .magicWand:
            toleranceSlider.doubleValue = Double(toolState.tolerance)
            toleranceValueLabel.stringValue = "\(toolState.tolerance)%"
            if let idx = SelectionCombineMode.allCases.firstIndex(of: toolState.selectionCombineMode) {
                combineModePopup.selectItem(at: idx)
            }
            if let idx = FloodMode.allCases.firstIndex(of: toolState.floodMode) {
                floodModePopup.selectItem(at: idx)
            }
            addGroup("Mode:", combineModePopup)
            addGroup("Flood:", floodModePopup)
            addGroup("Tolerance:", toleranceSlider, toleranceValueLabel)

        case .gradient:
            if let idx = GradientStyle.allCases.firstIndex(of: toolState.gradientStyle) {
                gradientStylePopup.selectItem(at: idx)
            }
            if let idx = GradientColorMode.allCases.firstIndex(of: toolState.gradientColorMode) {
                gradientModePopup.selectItem(at: idx)
            }
            addGroup("Style:", gradientStylePopup)
            addGroup("Mode:", gradientModePopup)
            stack.addArrangedSubview(makeHint("Drag to draw gradient (Right-drag swaps colors)"))

        case .cloneStamp:
            sizeSlider.maxValue = 200
            sizeSlider.doubleValue = Double(toolState.brushSize)
            sizeValueLabel.stringValue = "\(Int(round(toolState.brushSize))) px"
            addGroup("Size:", sizeSlider, sizeValueLabel)
            stack.addArrangedSubview(makeHint("Option-click to set source anchor, then paint"))

        case .recolor:
            sizeSlider.maxValue = 200
            sizeSlider.doubleValue = Double(toolState.brushSize)
            sizeValueLabel.stringValue = "\(Int(round(toolState.brushSize))) px"
            toleranceSlider.doubleValue = Double(toolState.tolerance)
            toleranceValueLabel.stringValue = "\(toolState.tolerance)%"
            addGroup("Size:", sizeSlider, sizeValueLabel)
            addGroup("Tolerance:", toleranceSlider, toleranceValueLabel)
            stack.addArrangedSubview(makeHint("Replaces Secondary color with Primary"))

        case .line:
            sizeSlider.maxValue = 100
            sizeSlider.doubleValue = Double(min(100, toolState.brushSize))
            sizeValueLabel.stringValue = "\(Int(round(min(100, toolState.brushSize)))) px"
            aaCheckbox.state = toolState.antialiasing ? .on : .off
            addGroup("Width:", sizeSlider, sizeValueLabel)
            stack.addArrangedSubview(aaCheckbox)
            stack.addArrangedSubview(makeHint("Hold Shift to snap 45°"))

        case .rectangle, .ellipse:
            sizeSlider.maxValue = 100
            sizeSlider.doubleValue = Double(min(100, toolState.brushSize))
            sizeValueLabel.stringValue = "\(Int(round(min(100, toolState.brushSize)))) px"
            aaCheckbox.state = toolState.antialiasing ? .on : .off
            if let idx = ShapeFillMode.allCases.firstIndex(of: toolState.fillMode) {
                fillModePopup.selectItem(at: idx)
            }
            if tool == .rectangle, let sIdx = ShapeKind.allCases.firstIndex(of: toolState.shapeKind) {
                shapeKindPopup.selectItem(at: sIdx)
                addGroup("Shape:", shapeKindPopup)
            }
            addGroup("Fill:", fillModePopup)
            addGroup("Stroke:", sizeSlider, sizeValueLabel)
            stack.addArrangedSubview(aaCheckbox)
            stack.addArrangedSubview(makeHint("Hold Shift for 1:1"))

        case .text:
            fontSizeSlider.doubleValue = Double(toolState.fontSize)
            fontSizeLabel.stringValue = "\(Int(round(toolState.fontSize))) pt"
            boldButton.state = toolState.isBold ? .on : .off
            italicButton.state = toolState.isItalic ? .on : .off
            addGroup("Font Size:", fontSizeSlider, fontSizeLabel)
            stack.addArrangedSubview(boldButton)
            stack.addArrangedSubview(italicButton)
            stack.addArrangedSubview(makeHint("Click canvas & type  •  Drag text or nub to move  •  Esc / click outside to commit"))

        case .colorPicker:
            stack.addArrangedSubview(makeHint("Left-click: Primary color  •  Right-click: Secondary color"))

        case .pan:
            stack.addArrangedSubview(makeHint("Drag to pan canvas (or hold Space with any tool)"))

        case .zoom:
            stack.addArrangedSubview(makeHint("Click: Zoom in  •  Option-click: Zoom out"))

        case .rectSelect, .ellipseSelect:
            if let idx = SelectionCombineMode.allCases.firstIndex(of: toolState.selectionCombineMode) {
                combineModePopup.selectItem(at: idx)
            }
            addGroup("Mode:", combineModePopup)
            stack.addArrangedSubview(makeHint("Shift: Add  •  Option: Subtract  •  ⌘D: Deselect"))

        case .lassoSelect:
            if let idx = SelectionCombineMode.allCases.firstIndex(of: toolState.selectionCombineMode) {
                combineModePopup.selectItem(at: idx)
            }
            addGroup("Mode:", combineModePopup)
            stack.addArrangedSubview(makeHint("Drag freehand  •  Shift: Add  •  Option: Subtract"))

        case .move:
            stack.addArrangedSubview(makeHint("Drag to move  •  Handles to resize (Shift: aspect)  •  Corners: rotate  •  Arrows: nudge"))

        case .moveSelection:
            stack.addArrangedSubview(makeHint("Drag to move selection outline only (pixels stay put)"))
        }
    }

    private func addGroup(_ labelText: String, _ views: NSView...) {
        let lbl = NSTextField(labelWithString: labelText)
        lbl.font = .systemFont(ofSize: 11)
        lbl.textColor = .secondaryLabelColor
        stack.addArrangedSubview(lbl)
        for v in views {
            stack.addArrangedSubview(v)
        }
    }

    private func makeHint(_ text: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font = .systemFont(ofSize: 11)
        lbl.textColor = .tertiaryLabelColor
        return lbl
    }

    private func makeDivider() -> NSView {
        let div = NSView()
        div.wantsLayer = true
        div.layer?.backgroundColor = NSColor.separatorColor.cgColor
        div.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            div.widthAnchor.constraint(equalToConstant: 1),
            div.heightAnchor.constraint(equalToConstant: 16)
        ])
        return div
    }

    /// Updates slider/label values in-place WITHOUT removing controls from the view hierarchy.
    func syncValuesFromState() {
        let clampedSize = min(CGFloat(sizeSlider.maxValue), max(CGFloat(sizeSlider.minValue), toolState.brushSize))
        sizeSlider.doubleValue = Double(clampedSize)
        sizeValueLabel.stringValue = "\(Int(round(clampedSize))) px"

        let hardPct = Int(round(toolState.hardness * 100))
        hardnessSlider.doubleValue = Double(hardPct)
        hardnessValueLabel.stringValue = "\(hardPct)%"

        toleranceSlider.doubleValue = Double(toolState.tolerance)
        toleranceValueLabel.stringValue = "\(toolState.tolerance)%"

        fontSizeSlider.doubleValue = Double(toolState.fontSize)
        fontSizeLabel.stringValue = "\(Int(round(toolState.fontSize))) pt"
        boldButton.state = toolState.isBold ? .on : .off
        italicButton.state = toolState.isItalic ? .on : .off
    }

    // MARK: - Actions

    @objc private func sizeChanged(_ sender: NSSlider) {
        toolState.brushSize = CGFloat(round(sender.doubleValue))
        sizeValueLabel.stringValue = "\(Int(toolState.brushSize)) px"
    }

    @objc private func hardnessChanged(_ sender: NSSlider) {
        let pct = Int(round(sender.doubleValue))
        toolState.hardness = CGFloat(pct) / 100.0
        hardnessValueLabel.stringValue = "\(pct)%"
    }

    @objc private func toleranceChanged(_ sender: NSSlider) {
        let pct = Int(round(sender.doubleValue))
        toolState.tolerance = pct
        toleranceValueLabel.stringValue = "\(pct)%"
    }

    @objc private func aaChanged(_ sender: NSButton) {
        toolState.antialiasing = (sender.state == .on)
    }

    @objc private func blendChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard LayerBlendMode.allCases.indices.contains(idx) else { return }
        toolState.blendMode = LayerBlendMode.allCases[idx]
    }

    @objc private func fillModeChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard ShapeFillMode.allCases.indices.contains(idx) else { return }
        toolState.fillMode = ShapeFillMode.allCases[idx]
    }

    @objc private func combineModeChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard SelectionCombineMode.allCases.indices.contains(idx) else { return }
        toolState.selectionCombineMode = SelectionCombineMode.allCases[idx]
    }

    @objc private func floodModeChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard FloodMode.allCases.indices.contains(idx) else { return }
        toolState.floodMode = FloodMode.allCases[idx]
    }

    @objc private func gradientStyleChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard GradientStyle.allCases.indices.contains(idx) else { return }
        toolState.gradientStyle = GradientStyle.allCases[idx]
    }

    @objc private func gradientModeChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard GradientColorMode.allCases.indices.contains(idx) else { return }
        toolState.gradientColorMode = GradientColorMode.allCases[idx]
    }

    @objc private func shapeKindChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard ShapeKind.allCases.indices.contains(idx) else { return }
        toolState.shapeKind = ShapeKind.allCases[idx]
    }

    @objc private func fontSizeChanged(_ sender: NSSlider) {
        toolState.fontSize = CGFloat(round(sender.doubleValue))
        fontSizeLabel.stringValue = "\(Int(toolState.fontSize)) pt"
    }

    @objc private func boldChanged(_ sender: NSButton) {
        toolState.isBold = (sender.state == .on)
    }

    @objc private func italicChanged(_ sender: NSButton) {
        toolState.isItalic = (sender.state == .on)
    }
}
