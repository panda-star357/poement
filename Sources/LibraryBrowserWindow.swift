import AppKit
import Foundation

final class LibraryBrowserNSWindow: NSWindow {
    var onCommandF: (() -> Void)?
    var onEscapeKey: (() -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if flags == .command && chars == "w" {
                close()
                return true
            }
            if flags == .command && chars == "f" {
                onCommandF?()
                return true
            }
            if event.keyCode == 53 && flags.isEmpty { // Esc
                if onEscapeKey?() == true {
                    return true
                }
                close()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class LibraryBrowserWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    enum SidebarSection: Int, CaseIterable {
        case all = 0
        case favorites
        case recent
        case unread
        case classical
        case modernChinese
        case foreign
        case privateModern
        case songCiMasters
        case byAuthor

        var title: String {
            switch self {
            case .all: return localized("全部诗歌")
            case .favorites: return localized("我的收藏")
            case .recent: return localized("最近读过")
            case .unread: return localized("尚未读过")
            case .classical: return localized("古典诗词")
            case .modernChinese: return localized("近现代公版")
            case .foreign: return localized("外国诗歌")
            case .privateModern: return localized("私人现当代")
            case .songCiMasters: return localized("宋词六大家")
            case .byAuthor: return localized("按作者浏览")
            }
        }

        var symbolName: String {
            switch self {
            case .all: return "books.vertical"
            case .favorites: return "heart"
            case .recent: return "clock"
            case .unread: return "circle.dashed"
            case .classical: return "scroll"
            case .modernChinese: return "text.quote"
            case .foreign: return "globe"
            case .privateModern: return "bookmark"
            case .songCiMasters: return "sparkles"
            case .byAuthor: return "person.2"
            }
        }
    }

    private enum SidebarRow {
        case header(String)
        case section(SidebarSection)
    }

    private let sidebarRows: [SidebarRow] = [
        .header(localized("个人")),
        .section(.favorites),
        .section(.recent),
        .section(.unread),
        .header(localized("诗库")),
        .section(.all),
        .section(.classical),
        .section(.modernChinese),
        .section(.foreign),
        .section(.privateModern),
        .section(.songCiMasters),
        .header(localized("浏览")),
        .section(.byAuthor)
    ]

    private let engine: RotationEngine

    private let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let addPoemButton = NSButton(title: localized("添加私人诗…"), target: nil, action: nil)

    private let splitView = NSSplitView()
    private let sidebarTable = NSTableView()
    private let listTable = NSTableView()
    private let backToAuthorsButton = NSButton(title: localized("← 返回作者列表"), target: nil, action: nil)
    private let listContainer = NSView()
    private let listScrollView = NSScrollView()
    private var listScrollTopConstraint: NSLayoutConstraint?

    private let readerTitleLabel = NSTextField(labelWithString: "")
    private let readerMetaLabel = NSTextField(labelWithString: "")
    private let readerScrollView = NSScrollView()
    private let readerTextView = NSTextView()
    private let favButton = NSButton(title: localized("收藏"), target: nil, action: nil)
    private let copyButton = NSButton(title: localized("复制"), target: nil, action: nil)
    private let showOnDesktopButton = NSButton(title: localized("在桌面显示"), target: nil, action: nil)
    private let sameAuthorButton = NSButton(title: localized("同作者"), target: nil, action: nil)
    private let rotateAuthorButton = NSButton(title: localized("仅轮播该作者"), target: nil, action: nil)

    private var currentSection: SidebarSection = .all
    private var drilledAuthor: String? = nil
    private var searchQuery: String = ""
    private var searchDebounceWork: DispatchWorkItem?
    private var isUpdatingSelectionProgrammatically = false

    private var displayedPoems: [NormalizedPoem] = []
    private var displayedAuthors: [(author: String, count: Int, readCount: Int)] = []
    private var selectedPoem: NormalizedPoem? = nil

    var onAddPrivatePoem: (() -> Void)?
    var onShowOnDesktop: ((NormalizedPoem) -> Void)?
    var onRotateAuthor: ((String) -> Void)?
    var onToggleFavorite: ((NormalizedPoem) -> Bool)?
    var onCopyPoem: ((NormalizedPoem) -> Void)?

    init(engine: RotationEngine) {
        self.engine = engine
        let win = LibraryBrowserNSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = localized("片刻 · 诗 · 诗库")
        win.minSize = NSSize(width: 760, height: 480)
        win.isReleasedWhenClosed = false
        win.center()
        super.init(window: win)
        win.delegate = self
        win.onCommandF = { [weak self] in self?.focusSearchField() }
        win.onEscapeKey = { [weak self] in self?.handleEscape() ?? false }
        setupUI()
        selectSidebarSection(.all)
        refreshData(preserveSelection: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let root = window?.contentView else { return }

        // Top toolbar strip
        let topBar = NSView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topBar)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = localized("搜索诗名、作者、诗句、译文、年代或标签… (⌘F)")
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = false
        topBar.addSubview(searchField)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = NSFont.systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        topBar.addSubview(countLabel)

        addPoemButton.translatesAutoresizingMaskIntoConstraints = false
        addPoemButton.bezelStyle = .rounded
        addPoemButton.target = self
        addPoemButton.action = #selector(actionAddPoem)
        topBar.addSubview(addPoemButton)

        let topSep = NSBox()
        topSep.translatesAutoresizingMaskIntoConstraints = false
        topSep.boxType = .separator
        root.addSubview(topSep)

        // 3-pane split view
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        root.addSubview(splitView)

        // Pane 1: Sidebar
        let sidebarScroll = NSScrollView()
        sidebarScroll.borderType = .noBorder
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.drawsBackground = false
        let sideCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        sideCol.width = 185
        sidebarTable.addTableColumn(sideCol)
        sidebarTable.headerView = nil
        sidebarTable.rowHeight = 28
        sidebarTable.style = .sourceList
        sidebarTable.dataSource = self
        sidebarTable.delegate = self
        sidebarScroll.documentView = sidebarTable
        splitView.addArrangedSubview(sidebarScroll)

        // Pane 2: Middle List
        listContainer.translatesAutoresizingMaskIntoConstraints = false

        backToAuthorsButton.translatesAutoresizingMaskIntoConstraints = false
        backToAuthorsButton.bezelStyle = .rounded
        backToAuthorsButton.controlSize = .small
        backToAuthorsButton.target = self
        backToAuthorsButton.action = #selector(actionBackToAuthors)
        backToAuthorsButton.isHidden = true
        listContainer.addSubview(backToAuthorsButton)

        listScrollView.translatesAutoresizingMaskIntoConstraints = false
        listScrollView.borderType = .noBorder
        listScrollView.hasVerticalScroller = true
        let listCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("list"))
        listCol.width = 250
        listTable.addTableColumn(listCol)
        listTable.headerView = nil
        listTable.rowHeight = 46
        listTable.usesAlternatingRowBackgroundColors = false
        listTable.dataSource = self
        listTable.delegate = self
        listTable.target = self
        listTable.doubleAction = #selector(actionListDoubleClick)
        listScrollView.documentView = listTable
        listContainer.addSubview(listScrollView)

        let topCons = listScrollView.topAnchor.constraint(equalTo: listContainer.topAnchor)
        listScrollTopConstraint = topCons
        NSLayoutConstraint.activate([
            backToAuthorsButton.topAnchor.constraint(equalTo: listContainer.topAnchor, constant: 8),
            backToAuthorsButton.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor, constant: 10),

            topCons,
            listScrollView.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor),
            listScrollView.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor),
            listScrollView.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor)
        ])
        splitView.addArrangedSubview(listContainer)

        // Pane 3: Reader
        let readerContainer = NSView()

        readerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        readerTitleLabel.font = NSFont(name: "STSongti-SC-Bold", size: 22) ?? NSFont.systemFont(ofSize: 22, weight: .semibold)
        readerTitleLabel.lineBreakMode = .byWordWrapping
        readerTitleLabel.maximumNumberOfLines = 3
        readerContainer.addSubview(readerTitleLabel)

        readerMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        readerMetaLabel.font = NSFont.systemFont(ofSize: 12.5)
        readerMetaLabel.textColor = .secondaryLabelColor
        readerContainer.addSubview(readerMetaLabel)

        let readerRule = NSBox()
        readerRule.translatesAutoresizingMaskIntoConstraints = false
        readerRule.boxType = .separator
        readerContainer.addSubview(readerRule)

        readerScrollView.translatesAutoresizingMaskIntoConstraints = false
        readerScrollView.borderType = .noBorder
        readerScrollView.drawsBackground = false
        readerScrollView.hasVerticalScroller = true
        readerTextView.drawsBackground = false
        readerTextView.isEditable = false
        readerTextView.isSelectable = true
        readerTextView.isRichText = true
        readerTextView.textContainerInset = NSSize(width: 4, height: 10)
        readerTextView.isVerticallyResizable = true
        readerTextView.isHorizontallyResizable = false
        readerTextView.textContainer?.widthTracksTextView = true
        scrollViewConfigure(readerScrollView, textView: readerTextView)
        readerContainer.addSubview(readerScrollView)

        let bottomRule = NSBox()
        bottomRule.translatesAutoresizingMaskIntoConstraints = false
        bottomRule.boxType = .separator
        readerContainer.addSubview(bottomRule)

        let actionBar = NSStackView()
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        actionBar.orientation = .horizontal
        actionBar.spacing = 8

        for (btn, sel) in [
            (favButton, #selector(actionFavorite)),
            (copyButton, #selector(actionCopy)),
            (sameAuthorButton, #selector(actionSameAuthor)),
            (rotateAuthorButton, #selector(actionRotateAuthor))
        ] {
            btn.bezelStyle = .rounded
            btn.target = self
            btn.action = sel
            actionBar.addArrangedSubview(btn)
        }

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionBar.addArrangedSubview(spacer)

        showOnDesktopButton.bezelStyle = .rounded
        showOnDesktopButton.keyEquivalent = "\r"
        showOnDesktopButton.target = self
        showOnDesktopButton.action = #selector(actionShowOnDesktop)
        actionBar.addArrangedSubview(showOnDesktopButton)

        readerContainer.addSubview(actionBar)

        NSLayoutConstraint.activate([
            readerTitleLabel.topAnchor.constraint(equalTo: readerContainer.topAnchor, constant: 20),
            readerTitleLabel.leadingAnchor.constraint(equalTo: readerContainer.leadingAnchor, constant: 24),
            readerTitleLabel.trailingAnchor.constraint(equalTo: readerContainer.trailingAnchor, constant: -24),

            readerMetaLabel.topAnchor.constraint(equalTo: readerTitleLabel.bottomAnchor, constant: 6),
            readerMetaLabel.leadingAnchor.constraint(equalTo: readerTitleLabel.leadingAnchor),
            readerMetaLabel.trailingAnchor.constraint(equalTo: readerTitleLabel.trailingAnchor),

            readerRule.topAnchor.constraint(equalTo: readerMetaLabel.bottomAnchor, constant: 12),
            readerRule.leadingAnchor.constraint(equalTo: readerContainer.leadingAnchor, constant: 22),
            readerRule.trailingAnchor.constraint(equalTo: readerContainer.trailingAnchor, constant: -22),

            readerScrollView.topAnchor.constraint(equalTo: readerRule.bottomAnchor, constant: 6),
            readerScrollView.leadingAnchor.constraint(equalTo: readerContainer.leadingAnchor, constant: 20),
            readerScrollView.trailingAnchor.constraint(equalTo: readerContainer.trailingAnchor, constant: -20),
            readerScrollView.bottomAnchor.constraint(equalTo: bottomRule.topAnchor, constant: -8),

            bottomRule.leadingAnchor.constraint(equalTo: readerContainer.leadingAnchor, constant: 22),
            bottomRule.trailingAnchor.constraint(equalTo: readerContainer.trailingAnchor, constant: -22),
            bottomRule.bottomAnchor.constraint(equalTo: actionBar.topAnchor, constant: -10),

            actionBar.leadingAnchor.constraint(equalTo: readerContainer.leadingAnchor, constant: 22),
            actionBar.trailingAnchor.constraint(equalTo: readerContainer.trailingAnchor, constant: -22),
            actionBar.bottomAnchor.constraint(equalTo: readerContainer.bottomAnchor, constant: -14)
        ])
        splitView.addArrangedSubview(readerContainer)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 48),

            searchField.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            searchField.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 14),
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),

            countLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 12),
            countLabel.trailingAnchor.constraint(equalTo: addPoemButton.leadingAnchor, constant: -12),

            addPoemButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            addPoemButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),

            topSep.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            topSep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topSep.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            splitView.topAnchor.constraint(equalTo: topSep.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func scrollViewConfigure(_ scroll: NSScrollView, textView: NSTextView) {
        scroll.documentView = textView
    }

    private func sidebarRowIndex(for section: SidebarSection) -> Int? {
        sidebarRows.firstIndex {
            if case .section(let s) = $0, s == section { return true }
            return false
        }
    }

    private func selectSidebarSection(_ section: SidebarSection) {
        guard let rowIdx = sidebarRowIndex(for: section) else { return }
        isUpdatingSelectionProgrammatically = true
        sidebarTable.selectRowIndexes(IndexSet(integer: rowIdx), byExtendingSelection: false)
        isUpdatingSelectionProgrammatically = false
    }

    func focusSearchField() {
        window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    private func handleEscape() -> Bool {
        if let fr = window?.firstResponder,
           (fr === searchField || fr === searchField.currentEditor()),
           !searchField.stringValue.isEmpty {
            searchField.stringValue = ""
            searchQuery = ""
            refreshData(preserveSelection: false)
            return true
        }
        return false
    }

    func present() {
        refreshData(preserveSelection: true)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        splitView.setPosition(195, ofDividerAt: 0)
        splitView.setPosition(465, ofDividerAt: 1)
    }

    func openAuthor(_ author: String, selectPoemKey: String? = nil, activateApp: Bool = true) {
        currentSection = .byAuthor
        drilledAuthor = author
        searchQuery = ""
        searchField.stringValue = ""
        selectSidebarSection(.byAuthor)
        refreshData(preserveSelection: false, preferredPoemKey: selectPoemKey)
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        splitView.setPosition(195, ofDividerAt: 0)
        splitView.setPosition(465, ofDividerAt: 1)
    }

    func selectSectionForTesting(_ section: SidebarSection, search: String = "", author: String? = nil) {
        currentSection = section
        drilledAuthor = author
        searchQuery = search
        searchField.stringValue = search
        selectSidebarSection(section)
        refreshData(preserveSelection: false)
    }

    func backToAuthorsForTesting() {
        actionBackToAuthors()
    }

    var testingDisplayedPoems: [NormalizedPoem] { displayedPoems }
    var testingDisplayedAuthorsCount: Int { displayedAuthors.count }
    var testingDrilledAuthor: String? { drilledAuthor }
    var testingSelectedPoem: NormalizedPoem? { selectedPoem }

    func refreshData(preserveSelection: Bool = true, preferredPoemKey: String? = nil) {
        let prevKey = preferredPoemKey ?? (preserveSelection ? selectedPoem?.key : nil)
        let qLower = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        sidebarTable.reloadData()
        selectSidebarSection(currentSection)

        let inAuthorDirectoryMode = (currentSection == .byAuthor && drilledAuthor == nil)
        backToAuthorsButton.isHidden = !(currentSection == .byAuthor && drilledAuthor != nil)
        listScrollTopConstraint?.constant = backToAuthorsButton.isHidden ? 0 : 34

        if inAuthorDirectoryMode {
            let authors = engine.authorSummaryList()
            if qLower.isEmpty {
                displayedAuthors = authors
            } else {
                displayedAuthors = authors.filter { $0.author.lowercased().contains(qLower) }
            }
            displayedPoems = []
            countLabel.stringValue = localized("共 %@ 位作者", String(describing: displayedAuthors.count))
            listTable.reloadData()
            if selectedPoem == nil, let first = engine.currentPoem {
                updateReader(with: first)
            }
            return
        }

        displayedAuthors = []
        let basePoems: [NormalizedPoem]
        switch currentSection {
        case .all:
            basePoems = engine.allPoems
        case .favorites:
            basePoems = engine.allPoems.filter { engine.isFavorite($0) }
        case .recent:
            basePoems = engine.recentPoems()
        case .unread:
            basePoems = engine.unreadPoems()
        case .classical:
            basePoems = engine.publicPoems.filter { $0.group == .classical }
        case .modernChinese:
            basePoems = engine.publicPoems.filter { $0.group == .modernChinese }
        case .foreign:
            basePoems = engine.publicPoems.filter { $0.group == .foreign }
        case .privateModern:
            basePoems = engine.privatePoems
        case .songCiMasters:
            basePoems = engine.publicPoems.filter { $0.isSongCiMaster }
        case .byAuthor:
            let au = drilledAuthor ?? ""
            basePoems = engine.allPoems.filter { $0.author == au }
        }

        if qLower.isEmpty {
            displayedPoems = basePoems
        } else {
            let qRaw = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let allowed = Set(basePoems.map(\.key))
            let matchedKeys = Set(engine.searchIndex.filter { allowed.contains($0.poem.key) && $0.matches(qRaw, lowercased: qLower) }.map(\.poem.key))
            displayedPoems = basePoems.filter { matchedKeys.contains($0.key) }
        }

        if let au = drilledAuthor, currentSection == .byAuthor {
            countLabel.stringValue = localized("%@ · %@ 首", String(describing: au), String(describing: displayedPoems.count))
        } else {
            countLabel.stringValue = localized("%@ 首", String(describing: displayedPoems.count))
        }

        listTable.reloadData()

        isUpdatingSelectionProgrammatically = true
        if let prevKey, let idx = displayedPoems.firstIndex(where: { $0.key == prevKey }) {
            listTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            listTable.scrollRowToVisible(idx)
            updateReader(with: displayedPoems[idx])
        } else if !displayedPoems.isEmpty {
            listTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            listTable.scrollRowToVisible(0)
            updateReader(with: displayedPoems[0])
        } else {
            updateReader(with: nil)
        }
        isUpdatingSelectionProgrammatically = false
    }

    private func updateReader(with poem: NormalizedPoem?) {
        selectedPoem = poem
        guard let poem else {
            readerTitleLabel.stringValue = localized("无匹配结果")
            readerMetaLabel.stringValue = ""
            readerTextView.textStorage?.setAttributedString(NSAttributedString(string: ""))
            favButton.isEnabled = false
            copyButton.isEnabled = false
            showOnDesktopButton.isEnabled = false
            sameAuthorButton.isEnabled = false
            rotateAuthorButton.isEnabled = false
            return
        }

        let s = engine.settings
        let fMode = poem.effectiveForeignMode(settings: s)
        let titleParts = poem.displayTitleParts(readingMode: s.readingMode, foreignMode: fMode)
        let locAuthor = poem.localizedAuthor(readingMode: s.readingMode, foreignMode: fMode)

        readerTitleLabel.font = s.importedFont(size: 22) ?? PoemAttributedBuilder.titleFont(style: s.fontStyle, size: 22)
        readerTitleLabel.stringValue = titleParts.mainTitle
        let readFlag = engine.readKeySet.contains(poem.key) ? localized("已读") : localized("未读")
        var metaParts: [String] = []
        if let sub = titleParts.subtitle {
            metaParts.append(sub)
        }
        metaParts.append(locAuthor)
        if !poem.era.isEmpty {
            metaParts.append(poem.era)
        }
        metaParts.append(poem.group.displayName)
        metaParts.append(readFlag)
        readerMetaLabel.stringValue = metaParts.joined(separator: " · ")

        let palette = PoemAttributedBuilder.Palette(
            primary: .labelColor,
            secondary: .secondaryLabelColor,
            parallelEnglish: .secondaryLabelColor,
            edge: .clear,
            divider: .separatorColor,
            useOutline: false,
            strokeWidth: 0,
            shadowBlur: 0,
            shadowAlpha: 0,
            sealDropShadow: false
        )
        var readerSettings = s
        readerSettings.fontSize = max(17.0, s.fontSize)
        let centered = poem.shouldCenterBody(settings: s)
        let bodyAttr = PoemAttributedBuilder.buildBody(poem: poem, settings: readerSettings, palette: palette, centered: centered)
        readerTextView.textStorage?.setAttributedString(bodyAttr)
        readerTextView.scrollToBeginningOfDocument(nil)

        let isFav = engine.isFavorite(poem)
        favButton.isEnabled = true
        favButton.title = isFav ? localized("已收藏 ♥") : localized("收藏")
        copyButton.isEnabled = true
        copyButton.title = localized("复制")
        showOnDesktopButton.isEnabled = true
        sameAuthorButton.isEnabled = true
        rotateAuthorButton.isEnabled = true
    }

    private func sidebarCount(for section: SidebarSection) -> Int {
        switch section {
        case .all: return engine.allPoems.count
        case .favorites: return engine.favoriteKeys.count
        case .recent: return engine.readingState.recentPoemKeys.count
        case .unread: return max(0, engine.allPoems.count - engine.readKeySet.count)
        case .classical: return engine.publicPoems.filter { $0.group == .classical }.count
        case .modernChinese: return engine.publicPoems.filter { $0.group == .modernChinese }.count
        case .foreign: return engine.publicPoems.filter { $0.group == .foreign }.count
        case .privateModern: return engine.privatePoems.count
        case .songCiMasters: return engine.publicPoems.filter { $0.isSongCiMaster }.count
        case .byAuthor: return Set(engine.allPoems.map(\.author)).count
        }
    }

    // MARK: - SearchField & Actions

    func controlTextDidChange(_ obj: Notification) {
        searchDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.searchQuery = self.searchField.stringValue
            self.refreshData(preserveSelection: false)
        }
        searchDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    @objc private func actionAddPoem() { onAddPrivatePoem?() }

    @objc private func actionBackToAuthors() {
        drilledAuthor = nil
        refreshData(preserveSelection: false)
    }

    @objc private func actionListDoubleClick() {
        let row = listTable.clickedRow
        guard row >= 0 else { return }
        if currentSection == .byAuthor && drilledAuthor == nil && row < displayedAuthors.count {
            drilledAuthor = displayedAuthors[row].author
            refreshData(preserveSelection: false)
        } else if row < displayedPoems.count {
            onShowOnDesktop?(displayedPoems[row])
        }
    }

    @objc private func actionFavorite() {
        guard let poem = selectedPoem, let onToggleFavorite else { return }
        let fav = onToggleFavorite(poem)
        favButton.title = fav ? localized("已收藏 ♥") : localized("收藏")
        listTable.reloadData()
    }

    @objc private func actionCopy() {
        guard let poem = selectedPoem else { return }
        onCopyPoem?(poem)
        copyButton.title = localized("已复制 ✓")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.copyButton.title = localized("复制")
        }
    }

    @objc private func actionShowOnDesktop() {
        guard let poem = selectedPoem else { return }
        onShowOnDesktop?(poem)
    }

    @objc private func actionSameAuthor() {
        guard let poem = selectedPoem else { return }
        openAuthor(poem.author, selectPoemKey: poem.key)
    }

    @objc private func actionRotateAuthor() {
        guard let poem = selectedPoem else { return }
        onRotateAuthor?(poem.author)
    }

    func windowWillClose(_ notification: Notification) {
        engine.releaseSearchIndex()
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === sidebarTable {
            return sidebarRows.count
        }
        if currentSection == .byAuthor && drilledAuthor == nil {
            return displayedAuthors.count
        }
        return displayedPoems.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        guard tableView === sidebarTable, row < sidebarRows.count else { return false }
        if case .header = sidebarRows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard tableView === sidebarTable, row < sidebarRows.count else { return true }
        if case .header = sidebarRows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === sidebarTable {
            switch sidebarRows[row] {
            case .header(let title):
                let id = NSUserInterfaceItemIdentifier("sidebarHeader")
                let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView) ?? {
                    let c = NSTableCellView()
                    c.identifier = id
                    let tf = NSTextField(labelWithString: "")
                    tf.translatesAutoresizingMaskIntoConstraints = false
                    tf.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                    tf.textColor = .tertiaryLabelColor
                    c.textField = tf
                    c.addSubview(tf)
                    NSLayoutConstraint.activate([
                        tf.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 8),
                        tf.centerYAnchor.constraint(equalTo: c.centerYAnchor, constant: 2)
                    ])
                    return c
                }()
                cell.textField?.stringValue = title
                return cell

            case .section(let section):
                let id = NSUserInterfaceItemIdentifier("sidebarSectionCell")
                let cell: NSTableCellView
                if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
                    cell = reused
                } else {
                    cell = NSTableCellView()
                    cell.identifier = id

                    let iv = NSImageView()
                    iv.tag = 1
                    iv.translatesAutoresizingMaskIntoConstraints = false
                    iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
                    cell.addSubview(iv)

                    let tf = NSTextField(labelWithString: "")
                    tf.tag = 2
                    tf.translatesAutoresizingMaskIntoConstraints = false
                    tf.font = NSFont.systemFont(ofSize: 13)
                    tf.lineBreakMode = .byTruncatingTail
                    cell.textField = tf
                    cell.addSubview(tf)

                    let cnt = NSTextField(labelWithString: "")
                    cnt.tag = 3
                    cnt.translatesAutoresizingMaskIntoConstraints = false
                    cnt.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                    cnt.textColor = .tertiaryLabelColor
                    cnt.alignment = .right
                    cell.addSubview(cnt)

                    NSLayoutConstraint.activate([
                        iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                        iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                        iv.widthAnchor.constraint(equalToConstant: 16),

                        tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 7),
                        tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),

                        cnt.leadingAnchor.constraint(greaterThanOrEqualTo: tf.trailingAnchor, constant: 6),
                        cnt.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                        cnt.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                    ])
                }
                (cell.viewWithTag(1) as? NSImageView)?.image = NSImage(systemSymbolName: section.symbolName, accessibilityDescription: section.title)
                (cell.viewWithTag(2) as? NSTextField)?.stringValue = section.title
                (cell.viewWithTag(3) as? NSTextField)?.stringValue = "\(sidebarCount(for: section))"
                return cell
            }
        }

        if currentSection == .byAuthor && drilledAuthor == nil {
            let id = NSUserInterfaceItemIdentifier("authorCell")
            let cell: NSTableCellView
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
                cell = reused
            } else {
                cell = NSTableCellView()
                cell.identifier = id
                let nameTF = NSTextField(labelWithString: "")
                nameTF.tag = 1
                nameTF.translatesAutoresizingMaskIntoConstraints = false
                nameTF.font = NSFont.systemFont(ofSize: 13, weight: .medium)
                nameTF.lineBreakMode = .byTruncatingTail
                cell.addSubview(nameTF)

                let statTF = NSTextField(labelWithString: "")
                statTF.tag = 2
                statTF.translatesAutoresizingMaskIntoConstraints = false
                statTF.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                statTF.textColor = .secondaryLabelColor
                cell.addSubview(statTF)

                NSLayoutConstraint.activate([
                    nameTF.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5),
                    nameTF.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                    nameTF.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),

                    statTF.topAnchor.constraint(equalTo: nameTF.bottomAnchor, constant: 2),
                    statTF.leadingAnchor.constraint(equalTo: nameTF.leadingAnchor),
                    statTF.trailingAnchor.constraint(equalTo: nameTF.trailingAnchor)
                ])
            }
            if row < displayedAuthors.count {
                let item = displayedAuthors[row]
                (cell.viewWithTag(1) as? NSTextField)?.stringValue = item.author
                (cell.viewWithTag(2) as? NSTextField)?.stringValue = item.readCount > 0
                    ? localized("%@ 首 · 已读 %@", String(describing: item.count), String(describing: item.readCount))
                    : localized("%@ 首", String(describing: item.count))
            }
            return cell
        }

        let id = NSUserInterfaceItemIdentifier("poemCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = id
            let titleTF = NSTextField(labelWithString: "")
            titleTF.tag = 1
            titleTF.translatesAutoresizingMaskIntoConstraints = false
            titleTF.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            titleTF.lineBreakMode = .byTruncatingTail
            cell.addSubview(titleTF)

            let subTF = NSTextField(labelWithString: "")
            subTF.tag = 2
            subTF.translatesAutoresizingMaskIntoConstraints = false
            subTF.font = NSFont.systemFont(ofSize: 11)
            subTF.textColor = .secondaryLabelColor
            subTF.lineBreakMode = .byTruncatingTail
            cell.addSubview(subTF)

            NSLayoutConstraint.activate([
                titleTF.topAnchor.constraint(equalTo: cell.topAnchor, constant: 5),
                titleTF.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                titleTF.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),

                subTF.topAnchor.constraint(equalTo: titleTF.bottomAnchor, constant: 2),
                subTF.leadingAnchor.constraint(equalTo: titleTF.leadingAnchor),
                subTF.trailingAnchor.constraint(equalTo: titleTF.trailingAnchor)
            ])
        }

        if row < displayedPoems.count {
            let p = displayedPoems[row]
            let s = engine.settings
            let fMode = p.effectiveForeignMode(settings: s)
            let t = p.localizedTitle(readingMode: s.readingMode, foreignMode: fMode)
            let a = p.localizedAuthor(readingMode: s.readingMode, foreignMode: fMode)
            let favMark = engine.isFavorite(p) ? "  ♥" : ""
            (cell.viewWithTag(1) as? NSTextField)?.stringValue = t + favMark
            (cell.viewWithTag(2) as? NSTextField)?.stringValue = p.era.isEmpty ? a : "\(a) · \(p.era)"
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelectionProgrammatically else { return }
        guard let tv = notification.object as? NSTableView else { return }
        let row = tv.selectedRow
        if tv === sidebarTable {
            guard row >= 0, row < sidebarRows.count, case .section(let section) = sidebarRows[row] else { return }
            currentSection = section
            drilledAuthor = nil
            refreshData(preserveSelection: false)
            return
        }
        if tv === listTable {
            guard row >= 0 else { return }
            if currentSection == .byAuthor && drilledAuthor == nil {
                if row < displayedAuthors.count {
                    drilledAuthor = displayedAuthors[row].author
                    refreshData(preserveSelection: false)
                }
            } else if row < displayedPoems.count {
                updateReader(with: displayedPoems[row])
            }
        }
    }
}
