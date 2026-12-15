import AppKit
import Foundation

/// Preview-before-write window for batch import. Nothing touches disk until the user confirms.
final class ImportPreviewWindow: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    private let summaryLabel = NSTextField(labelWithString: "")
    private let defaultAuthorField = NSTextField()
    private let tableScroll = NSScrollView()
    private let table = NSTableView()
    private let detailScroll = NSScrollView()
    private let detailView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let importButton = NSButton()

    private var drafts: [ImportDraft] = []
    private var candidates: [ImportCandidate] = []
    private var sourceName = ""
    private var existingIndex: PoemImporter.ExistingIndex?

    /// Returns the number of poems written, or an error to show inline.
    var onImport: ((_ drafts: [ImportDraft], _ sourceName: String) -> Result<Int, Error>)?

    private enum Column: String {
        case check, status, title, author, firstLine
    }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        title = localized("导入诗歌")
        isFloatingPanel = true
        hidesOnDeactivate = false
        minSize = NSSize(width: 640, height: 460)
        setupUI()
        center()
    }

    private func setupUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: 560))
        contentView = root

        summaryLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(summaryLabel)

        let hint = NSTextField(labelWithString: localized("新增默认勾选；已在库与批内重复默认不勾选，可手动勾选强制导入。导入内容只写入私人诗库，并自动备份。"))
        hint.font = NSFont.systemFont(ofSize: 11.5)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(hint)

        let authorLabel = NSTextField(labelWithString: localized("未识别作者时使用："))
        authorLabel.font = NSFont.systemFont(ofSize: 12)
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(authorLabel)

        defaultAuthorField.placeholderString = localized("例如：佚名")
        defaultAuthorField.target = self
        defaultAuthorField.action = #selector(applyDefaultAuthor)
        defaultAuthorField.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(defaultAuthorField)

        let applyAuthorBtn = NSButton(title: localized("应用"), target: self, action: #selector(applyDefaultAuthor))
        applyAuthorBtn.bezelStyle = .rounded
        applyAuthorBtn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(applyAuthorBtn)

        let selectNewBtn = NSButton(title: localized("只勾选新增"), target: self, action: #selector(selectOnlyNew))
        selectNewBtn.bezelStyle = .rounded
        selectNewBtn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(selectNewBtn)

        let selectNoneBtn = NSButton(title: localized("全部取消"), target: self, action: #selector(selectNone))
        selectNoneBtn.bezelStyle = .rounded
        selectNoneBtn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(selectNoneBtn)

        let columns: [(Column, String, CGFloat)] = [
            (.check, "", 28),
            (.status, localized("状态"), 84),
            (.title, localized("诗名"), 200),
            (.author, localized("作者"), 110),
            (.firstLine, localized("首行 / 说明"), 300)
        ]
        for (id, header, width) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id.rawValue))
            col.title = header
            col.width = width
            col.minWidth = id == .check ? 28 : 60
            if id == .check { col.maxWidth = 28 }
            table.addTableColumn(col)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tableScroll)

        detailView.isEditable = false
        detailView.isRichText = false
        detailView.font = NSFont(name: "STSongti-SC-Regular", size: 13.5) ?? NSFont.systemFont(ofSize: 13.5)
        detailView.textContainerInset = NSSize(width: 6, height: 6)
        detailView.isVerticallyResizable = true
        detailView.autoresizingMask = [.width]
        detailView.textContainer?.widthTracksTextView = true
        detailScroll.documentView = detailView
        detailScroll.hasVerticalScroller = true
        detailScroll.borderType = .bezelBorder
        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(detailScroll)

        statusLabel.font = NSFont.systemFont(ofSize: 11.5)
        statusLabel.textColor = .systemRed
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusLabel)

        let cancelBtn = NSButton(title: localized("取消"), target: self, action: #selector(cancelAction))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(cancelBtn)

        importButton.target = self
        importButton.action = #selector(importAction)
        importButton.bezelStyle = .rounded
        importButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(importButton)

        NSLayoutConstraint.activate([
            summaryLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            summaryLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            summaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),

            hint.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 4),
            hint.leadingAnchor.constraint(equalTo: summaryLabel.leadingAnchor),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),

            authorLabel.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
            authorLabel.leadingAnchor.constraint(equalTo: summaryLabel.leadingAnchor),
            defaultAuthorField.centerYAnchor.constraint(equalTo: authorLabel.centerYAnchor),
            defaultAuthorField.leadingAnchor.constraint(equalTo: authorLabel.trailingAnchor, constant: 6),
            defaultAuthorField.widthAnchor.constraint(equalToConstant: 140),
            applyAuthorBtn.centerYAnchor.constraint(equalTo: authorLabel.centerYAnchor),
            applyAuthorBtn.leadingAnchor.constraint(equalTo: defaultAuthorField.trailingAnchor, constant: 6),
            selectNoneBtn.centerYAnchor.constraint(equalTo: authorLabel.centerYAnchor),
            selectNoneBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            selectNewBtn.centerYAnchor.constraint(equalTo: authorLabel.centerYAnchor),
            selectNewBtn.trailingAnchor.constraint(equalTo: selectNoneBtn.leadingAnchor, constant: -6),

            tableScroll.topAnchor.constraint(equalTo: authorLabel.bottomAnchor, constant: 12),
            tableScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            tableScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            detailScroll.topAnchor.constraint(equalTo: tableScroll.bottomAnchor, constant: 10),
            detailScroll.leadingAnchor.constraint(equalTo: tableScroll.leadingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: tableScroll.trailingAnchor),
            detailScroll.heightAnchor.constraint(equalToConstant: 130),

            cancelBtn.topAnchor.constraint(equalTo: detailScroll.bottomAnchor, constant: 12),
            cancelBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            importButton.centerYAnchor.constraint(equalTo: cancelBtn.centerYAnchor),
            importButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            cancelBtn.trailingAnchor.constraint(equalTo: importButton.leadingAnchor, constant: -8),
            statusLabel.centerYAnchor.constraint(equalTo: cancelBtn.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelBtn.leadingAnchor, constant: -12)
        ])
    }

    func present(drafts: [ImportDraft], sourceName: String, warnings: [String], activateApp: Bool = true, existing: @escaping () -> [NormalizedPoem]) {
        self.drafts = drafts
        self.sourceName = sourceName
        self.existingIndex = PoemImporter.buildIndex(existing: existing())
        defaultAuthorField.stringValue = ""
        statusLabel.textColor = .systemOrange
        statusLabel.stringValue = warnings.joined(separator: "；")
        reanalyze()
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        makeKeyAndOrderFront(nil)
    }

    #if POEMENT_SELF_TESTS
    func selectRowForTesting(_ row: Int) {
        guard candidates.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
    #endif

    private func reanalyze() {
        let index = existingIndex ?? PoemImporter.buildIndex(existing: [])
        candidates = PoemImporter.analyze(drafts, index: index, defaultAuthor: defaultAuthorField.stringValue)
        table.reloadData()
        if !candidates.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        } else {
            detailView.string = ""
        }
        refreshSummary()
    }

    private func refreshSummary() {
        let s = PoemImporter.summarize(candidates)
        summaryLabel.stringValue = localized("%@：共 %@ 首 · 新增 %@ · 已在库 %@ · 疑似重复 %@ · 批内重复 %@ · 无法导入 %@",
                                             sourceName,
                                             String(candidates.count), String(s.new), String(s.existing),
                                             String(s.suspected), String(s.batchDuplicate), String(s.invalid))
        let n = candidates.filter { $0.selected && $0.status.isImportable }.count
        importButton.title = localized("导入所选（%@ 首）", String(n))
        importButton.isEnabled = n > 0
    }

    // MARK: Actions

    @objc private func applyDefaultAuthor() {
        // Keep user's manual checkbox choices for rows whose status did not change.
        let previous = candidates
        reanalyze()
        for i in candidates.indices where i < previous.count && previous[i].status == candidates[i].status {
            candidates[i].selected = previous[i].selected
        }
        table.reloadData()
        refreshSummary()
    }

    @objc private func selectOnlyNew() {
        for i in candidates.indices { candidates[i].selected = candidates[i].status == .new }
        table.reloadData()
        refreshSummary()
    }

    @objc private func selectNone() {
        for i in candidates.indices { candidates[i].selected = false }
        table.reloadData()
        refreshSummary()
    }

    @objc private func toggleRow(_ sender: NSButton) {
        let row = sender.tag
        guard candidates.indices.contains(row), candidates[row].status.isImportable else {
            sender.state = .off
            return
        }
        candidates[row].selected = sender.state == .on
        refreshSummary()
    }

    @objc private func cancelAction() {
        close()
    }

    @objc private func importAction() {
        let chosen = candidates.filter { $0.selected && $0.status.isImportable }.map(\.draft)
        guard !chosen.isEmpty, let onImport else { return }
        importButton.isEnabled = false
        switch onImport(chosen, sourceName) {
        case .success:
            close()
        case .failure(let err):
            statusLabel.textColor = .systemRed
            statusLabel.stringValue = err.localizedDescription
            refreshSummary()
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        candidates.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let raw = tableColumn?.identifier.rawValue, let col = Column(rawValue: raw), candidates.indices.contains(row) else { return nil }
        let c = candidates[row]
        if col == .check {
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleRow(_:)))
            box.tag = row
            box.state = c.selected ? .on : .off
            box.isEnabled = c.status.isImportable
            return box
        }
        let id = NSUserInterfaceItemIdentifier("cell-\(raw)")
        let field: NSTextField
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField {
            field = reused
        } else {
            field = NSTextField(labelWithString: "")
            field.identifier = id
            field.lineBreakMode = .byTruncatingTail
            field.font = NSFont.systemFont(ofSize: 12.5)
        }
        field.textColor = .labelColor
        switch col {
        case .status:
            field.stringValue = c.status.displayName
            switch c.status {
            case .new: field.textColor = .systemGreen
            case .suspected: field.textColor = .systemOrange
            case .existing, .batchDuplicate: field.textColor = .secondaryLabelColor
            case .invalid: field.textColor = .systemRed
            }
        case .title:
            field.stringValue = c.draft.title
        case .author:
            field.stringValue = c.draft.era.isEmpty ? c.draft.author : "\(c.draft.author)（\(c.draft.era)）"
        case .firstLine:
            switch c.status {
            case .existing(let label): field.stringValue = localized("与库中%@重复", label)
            case .suspected(let label): field.stringValue = localized("疑似与库中%@异文重复", label)
            case .invalid(let reason): field.stringValue = reason
            default: field.stringValue = c.draft.text.components(separatedBy: "\n").first ?? ""
            }
        case .check:
            break
        }
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard candidates.indices.contains(row) else {
            detailView.string = ""
            return
        }
        let d = candidates[row].draft
        var head = "《\(d.title)》"
        if !d.author.isEmpty { head += "  \(d.author)" }
        if !d.era.isEmpty { head += "（\(d.era)）" }
        detailView.string = "\(head)\n\(d.sourceLabel)\n\n\(d.text)"
        detailView.scrollToBeginningOfDocument(nil)
    }
}
