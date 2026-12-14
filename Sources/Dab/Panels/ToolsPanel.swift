import AppKit

/// Slim docked 2-column tool palette on the left (Paint.NET layout).
final class ToolsPanel: NSView {
    let toolState: ToolState
    private var buttons: [ToolKind: NSButton] = [:]

    init(toolState: ToolState) {
        self.toolState = toolState
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        buildUI()
        syncSelection()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    private func buildUI() {
        let header = NSTextField(labelWithString: "Tools")
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        let gridStack = NSStackView()
        gridStack.orientation = .vertical
        gridStack.spacing = 4
        gridStack.alignment = .centerX
        gridStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(gridStack)

        let allTools = ToolKind.allCases
        var index = 0
        while index < allTools.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 4
            row.distribution = .fillEqually

            for col in 0..<2 {
                let i = index + col
                guard i < allTools.count else { break }
                let tool = allTools[i]
                let btn = makeToolButton(for: tool)
                buttons[tool] = btn
                row.addArrangedSubview(btn)
            }

            gridStack.addArrangedSubview(row)
            index += 2
        }

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 70),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            gridStack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            gridStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            gridStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        ])
    }

    private func makeToolButton(for tool: ToolKind) -> NSButton {
        let btn = NSButton()
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        btn.image = NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.rawValue)?
            .withSymbolConfiguration(config)
        btn.imagePosition = .imageOnly
        btn.bezelStyle = .recessed
        btn.setButtonType(.pushOnPushOff)
        btn.contentTintColor = tool.iconColor
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 5
        btn.target = self
        btn.action = #selector(toolClicked(_:))
        btn.tag = ToolKind.allCases.firstIndex(of: tool) ?? 0
        let shortcutText = tool.shortcutKey.map { " (\($0.uppercased()))" } ?? ""
        btn.toolTip = "\(tool.rawValue)\(shortcutText)"
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 28),
            btn.heightAnchor.constraint(equalToConstant: 28)
        ])
        return btn
    }

    @objc private func toolClicked(_ sender: NSButton) {
        let all = ToolKind.allCases
        guard all.indices.contains(sender.tag) else { return }
        toolState.activeTool = all[sender.tag]
        syncSelection()
    }

    func syncSelection() {
        for (tool, btn) in buttons {
            let isSelected = (tool == toolState.activeTool)
            btn.state = isSelected ? .on : .off
            btn.contentTintColor = tool.iconColor
            btn.layer?.backgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
                : NSColor.clear.cgColor
            btn.layer?.borderWidth = isSelected ? 1.0 : 0.0
            btn.layer?.borderColor = isSelected
                ? NSColor.controlAccentColor.cgColor
                : NSColor.clear.cgColor
        }
    }
}
