import AppKit

/// Docked History panel showing clickable undo/redo states (Paint.NET style).
final class HistoryPanel: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var document: DabDocument? {
        didSet { reload() }
    }

    var onHistoryRestored: (() -> Void)?

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let undoButton = NSButton()
    private let redoButton = NSButton()
    private var isReloading = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not used")
    }

    private func buildUI() {
        let header = NSTextField(labelWithString: "History")
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .labelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("HistoryColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 22
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        undoButton.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Undo")
        undoButton.title = " Undo"
        undoButton.imagePosition = .imageLeft
        undoButton.bezelStyle = .recessed
        undoButton.controlSize = .small
        undoButton.font = .systemFont(ofSize: 11)
        undoButton.target = self
        undoButton.action = #selector(undoClicked(_:))

        redoButton.image = NSImage(systemSymbolName: "arrow.uturn.forward", accessibilityDescription: "Redo")
        redoButton.title = " Redo"
        redoButton.imagePosition = .imageLeft
        redoButton.bezelStyle = .recessed
        redoButton.controlSize = .small
        redoButton.font = .systemFont(ofSize: 11)
        redoButton.target = self
        redoButton.action = #selector(redoClicked(_:))

        let toolbar = NSStackView(views: [undoButton, redoButton])
        toolbar.orientation = .horizontal
        toolbar.distribution = .fillEqually
        toolbar.spacing = 4
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let topSep = makeSeparator()
        let bottomSep = makeSeparator()

        for v in [header, topSep, scrollView, bottomSep, toolbar] {
            addSubview(v)
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),

            topSep.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            topSep.leadingAnchor.constraint(equalTo: leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: trailingAnchor),

            toolbar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            toolbar.heightAnchor.constraint(equalToConstant: 24),

            bottomSep.bottomAnchor.constraint(equalTo: toolbar.topAnchor, constant: -4),
            bottomSep.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomSep.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomSep.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    private func makeSeparator() -> NSView {
        let line = NSView()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.cgColor
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    func reload() {
        isReloading = true
        tableView.reloadData()
        if let hist = document?.history, hist.currentIndex >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: hist.currentIndex), byExtendingSelection: false)
            tableView.scrollRowToVisible(hist.currentIndex)
            undoButton.isEnabled = hist.canUndo
            redoButton.isEnabled = hist.canRedo
        } else {
            undoButton.isEnabled = false
            redoButton.isEnabled = false
        }
        isReloading = false
    }

    // MARK: - Table DataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        document?.history.entries.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let hist = document?.history, hist.entries.indices.contains(row) else { return nil }
        let entry = hist.entries[row]
        let isFuture = row > hist.currentIndex

        let label = NSTextField(labelWithString: entry.label)
        label.font = .systemFont(ofSize: 11, weight: row == hist.currentIndex ? .semibold : .regular)
        label.textColor = isFuture ? .tertiaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let cell = NSView()
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let doc = document else { return }
        let row = tableView.selectedRow
        if doc.history.jump(to: row, document: doc) {
            reload()
            onHistoryRestored?()
        }
    }

    @objc func undoClicked(_ sender: Any?) {
        guard let doc = document, doc.history.undo(document: doc) else { return }
        reload()
        onHistoryRestored?()
    }

    @objc func redoClicked(_ sender: Any?) {
        guard let doc = document, doc.history.redo(document: doc) else { return }
        reload()
        onHistoryRestored?()
    }
}
