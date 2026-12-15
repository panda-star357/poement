import AppKit
import Foundation

final class LibraryBrowserNSWindow: NSWindow {
    var onCommandF: (() -> Void)?
    var onEscapeKey: (() -> Bool)?
    var onUndo: (() -> Bool)?
    var onSelectAll: (() -> Bool)?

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
            if flags == .command && chars == "z" {
                if onUndo?() == true {
                    return true
                }
            }
            if flags == .command && chars == "a" {
                if onSelectAll?() == true {
                    return true
                }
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

final class PoemListTableView: NSTableView {
    var onMenuForEvent: ((NSEvent) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenuForEvent?(event) ?? super.menu(for: event)
    }
}

private enum ManagementContextAction {
    case favorite(Bool)
    case exclude(Bool)
    case hide(Bool)
    case moveToTrash
    case restoreTrash
    case permanentDelete
    case emptyTrash
    case copyPoems
    case showOnDesktop
    case copyExcerpt
    case goToExcerpt
    case removeExcerpt
}

private final class ManagementContextPayload: NSObject {
    let action: ManagementContextAction
    let poemKeys: [String]
    let entryIDs: [String]
    init(action: ManagementContextAction, poemKeys: [String] = [], entryIDs: [String] = []) {
        self.action = action
        self.poemKeys = poemKeys
        self.entryIDs = entryIDs
    }
}

#if POEMENT_SELF_TESTS
/// Read-only view of a menu item's payload for regression tests.
struct ManagementContextPayloadInfo: Equatable {
    let action: String
    let poemKeys: [String]
    let entryIDs: [String]
}
#endif

private final class ManagementUndoPayload: NSObject {
    let name: String
    let action: () -> Void
    init(name: String, action: @escaping () -> Void) {
        self.name = name
        self.action = action
    }
}

final class LibraryBrowserWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    enum SidebarSection: Int, CaseIterable {
        case all = 0
        case favorites
        case excerpts
        case recent
        case unread
        case classical
        case modernChinese
        case foreign
        case privateModern
        case songCiMasters
        case byAuthor
        case excluded
        case hidden
        case trash

        var title: String {
            switch self {
            case .all: return localized("全部诗歌")
            case .favorites: return localized("我的收藏")
            case .excerpts: return localized("私人诗摘")
            case .recent: return localized("最近读过")
            case .unread: return localized("尚未读过")
            case .classical: return localized("古典诗词")
            case .modernChinese: return localized("近现代公版")
            case .foreign: return localized("外国诗歌")
            case .privateModern: return localized("私人现当代")
            case .songCiMasters: return localized("宋词六大家")
            case .byAuthor: return localized("按作者浏览")
            case .excluded: return localized("不再轮播")
            case .hidden: return localized("已隐藏")
            case .trash: return localized("回收站")
            }
        }

        var symbolName: String {
            switch self {
            case .all: return "books.vertical"
            case .favorites: return "heart"
            case .excerpts: return "text.quote"
            case .recent: return "clock"
            case .unread: return "circle.dashed"
            case .classical: return "scroll"
            case .modernChinese: return "book.pages"
            case .foreign: return "globe"
            case .privateModern: return "bookmark"
            case .songCiMasters: return "sparkles"
            case .byAuthor: return "person.2"
            case .excluded: return "pause.circle"
            case .hidden: return "eye.slash"
            case .trash: return "trash"
            }
        }

        /// First available symbol wins; keeps excerpts (`text.quote`) and
        /// modern/contemporary public-domain poetry (`book.pages`) distinct,
        /// and safely degrades if a symbol is unavailable on the OS.
        var symbolCandidates: [String] {
            switch self {
            case .excerpts: return ["text.quote", "quote.bubble", "book.closed"]
            case .modernChinese: return ["book.pages", "book.closed", "text.quote"]
            case .excluded: return ["pause.circle", "pause"]
            case .favorites: return ["heart", "heart.fill"]
            default: return [symbolName]
            }
        }

        var isManagement: Bool {
            self == .excluded || self == .hidden || self == .trash
        }
    }

    private enum SidebarRow {
        case header(String)
        case managementHeader
        case section(SidebarSection)
    }

    private var managementExpanded = true

    private var sidebarRows: [SidebarRow] {
        var rows: [SidebarRow] = [
            .header(localized("个人")),
            .section(.favorites),
            .section(.excerpts),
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
            .section(.byAuthor),
            .managementHeader
        ]
        if managementExpanded {
            rows.append(contentsOf: [.section(.excluded), .section(.hidden), .section(.trash)])
        }
        return rows
    }

    private let engine: RotationEngine

    private let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let feedbackLabel = NSTextField(labelWithString: "")
    private var feedbackWork: DispatchWorkItem?
    private var copyFeedbackWork: DispatchWorkItem?
    private let addPoemButton = NSButton(title: localized("添加私人诗…"), target: nil, action: nil)

    private let splitView = NSSplitView()
    private let sidebarTable = NSTableView()
    private let listTable = PoemListTableView()
    private let backToAuthorsButton = NSButton(title: localized("← 返回作者列表"), target: nil, action: nil)
    private let listContainer = NSView()
    private let listScrollView = NSScrollView()
    private var listScrollTopConstraint: NSLayoutConstraint?

    private let readerTitleLabel = NSTextField(labelWithString: "")
    private let readerMetaLabel = NSTextField(labelWithString: "")
    private let readerRule = NSBox()
    private let readerScrollView = NSScrollView()
    private let readerTextView = ExcerptTextView()
    private let bottomRule = NSBox()
    private let actionBar = NSStackView()
    private let multiSelectContainer = NSView()
    private let multiSelectTitle = NSTextField(labelWithString: "")
    private let multiSelectSubtitle = NSTextField(labelWithString: "")
    private var isMultiSelectActive = false
    private let favButton = NSButton(title: localized("收藏"), target: nil, action: nil)
    private let copyButton = NSButton(title: localized("复制"), target: nil, action: nil)
    private let showOnDesktopButton = NSButton(title: localized("在桌面显示"), target: nil, action: nil)
    private let sameAuthorButton = NSButton(title: localized("同作者"), target: nil, action: nil)
    private let rotateAuthorButton = NSButton(title: localized("仅轮播该作者"), target: nil, action: nil)
    private let goToPoemButton = NSButton(title: localized("回到原诗"), target: nil, action: nil)
    private let removeExcerptButton = NSButton(title: localized("移除摘录"), target: nil, action: nil)
    private let undoRemoveButton = NSButton(title: localized("撤销移除"), target: nil, action: nil)
    private let restoreTrashButton = NSButton(title: localized("恢复"), target: nil, action: nil)
    private let deleteTrashButton = NSButton(title: localized("永久删除…"), target: nil, action: nil)
    private let emptyTrashButton = NSButton(title: localized("清空回收站…"), target: nil, action: nil)

    private var currentSection: SidebarSection = .all
    private var drilledAuthor: String? = nil
    private var searchQuery: String = ""
    private var searchDebounceWork: DispatchWorkItem?
    private var isUpdatingSelectionProgrammatically = false

    private var displayedPoems: [NormalizedPoem] = []
    private var displayedAuthors: [(author: String, count: Int, readCount: Int)] = []
    private var displayedExcerpts: [PoemExcerpt] = []
    private var displayedTrash: [RecycleEntry] = []
    private var selectedPoem: NormalizedPoem? = nil
    private var selectedExcerpt: PoemExcerpt? = nil
    private var selectedTrash: RecycleEntry? = nil
    private let managementUndoManager = UndoManager()
    #if POEMENT_SELF_TESTS
    private(set) var testingDestructiveEscUsed = false
    /// Test-only observer invoked just before a destructive confirmation
    /// becomes modal.  It may inspect or capture the real alert window and
    /// schedule a key event; it must not replace the confirmation path.
    var testingDestructiveAlertObserver: ((NSAlert) -> Void)?
    #endif
    private var pendingExtract: (poem: NormalizedPoem, text: String, type: ExcerptTextType)?
    private var pendingExcerptLocation: PoemExcerpt?

    var onAddPrivatePoem: (() -> Void)?
    var onShowOnDesktop: ((NormalizedPoem) -> Void)?
    var onRotateAuthor: ((String) -> Void)?
    var onToggleFavorite: ((NormalizedPoem) -> Bool)?
    var onCopyPoem: ((NormalizedPoem) -> Void)?
    var onExtractExcerpt: ((NormalizedPoem, String, ExcerptTextType) -> Result<PoemExcerpt, Error>)?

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
        win.onUndo = { [weak self] in self?.performManagementUndoIfPossible() ?? false }
        win.onSelectAll = { [weak self] in self?.performSelectAllIfAppropriate() ?? false }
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

        feedbackLabel.translatesAutoresizingMaskIntoConstraints = false
        feedbackLabel.font = NSFont.systemFont(ofSize: 11.5)
        feedbackLabel.textColor = .secondaryLabelColor
        feedbackLabel.lineBreakMode = .byTruncatingTail
        feedbackLabel.isHidden = true
        feedbackLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        topBar.addSubview(feedbackLabel)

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
        listTable.allowsMultipleSelection = true
        listTable.allowsEmptySelection = true
        listTable.dataSource = self
        listTable.delegate = self
        listTable.target = self
        listTable.doubleAction = #selector(actionListDoubleClick)
        listTable.onMenuForEvent = { [weak self] event in self?.buildListContextMenu(for: event) }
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
        readerMetaLabel.lineBreakMode = .byTruncatingTail
        readerMetaLabel.usesSingleLineMode = true
        readerMetaLabel.maximumNumberOfLines = 1
        readerMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        readerMetaLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        readerContainer.addSubview(readerMetaLabel)

        readerRule.translatesAutoresizingMaskIntoConstraints = false
        readerRule.boxType = .separator
        readerContainer.addSubview(readerRule)

        readerScrollView.translatesAutoresizingMaskIntoConstraints = false
        readerScrollView.borderType = .noBorder
        readerScrollView.drawsBackground = false
        readerScrollView.hasVerticalScroller = true
        readerScrollView.autohidesScrollers = true
        readerTextView.configureReaderDocument(initialWidth: 400, insets: NSSize(width: 4, height: 10))
        readerTextView.onPrepareExtract = { [weak self] text in self?.prepareExtractFromReader(text: text) ?? false }
        readerTextView.onExtractSelection = { [weak self] in self?.performExtractFromReader() }
        scrollViewConfigure(readerScrollView, textView: readerTextView)
        readerContainer.addSubview(readerScrollView)

        bottomRule.translatesAutoresizingMaskIntoConstraints = false
        bottomRule.boxType = .separator
        readerContainer.addSubview(bottomRule)

        actionBar.translatesAutoresizingMaskIntoConstraints = false
        actionBar.orientation = .horizontal
        actionBar.spacing = 8

        for (btn, sel) in [
            (favButton, #selector(actionFavorite)),
            (copyButton, #selector(actionCopy)),
            (sameAuthorButton, #selector(actionSameAuthor)),
            (rotateAuthorButton, #selector(actionRotateAuthor)),
            (goToPoemButton, #selector(actionGoToPoem)),
            (removeExcerptButton, #selector(actionRemoveExcerpt)),
            (undoRemoveButton, #selector(actionUndoRemoveExcerpt)),
            (restoreTrashButton, #selector(actionRestoreTrashButton)),
            (deleteTrashButton, #selector(actionDeleteTrashButton)),
            (emptyTrashButton, #selector(actionEmptyTrashButton))
        ] {
            btn.bezelStyle = .rounded
            btn.target = self
            btn.action = sel
            actionBar.addArrangedSubview(btn)
        }
        goToPoemButton.isHidden = true
        removeExcerptButton.isHidden = true
        undoRemoveButton.isHidden = true
        restoreTrashButton.isHidden = true
        deleteTrashButton.isHidden = true
        emptyTrashButton.isHidden = true
        // Permanent deletion actions are marked as destructive so AppKit and
        // assistive technologies present them distinctly from Restore.
        deleteTrashButton.hasDestructiveAction = true
        emptyTrashButton.hasDestructiveAction = true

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

        multiSelectContainer.translatesAutoresizingMaskIntoConstraints = false
        multiSelectContainer.isHidden = true
        multiSelectTitle.translatesAutoresizingMaskIntoConstraints = false
        multiSelectTitle.font = NSFont.systemFont(ofSize: 17, weight: .medium)
        multiSelectTitle.textColor = .secondaryLabelColor
        multiSelectTitle.alignment = .center
        multiSelectTitle.lineBreakMode = .byWordWrapping
        multiSelectTitle.maximumNumberOfLines = 0
        multiSelectSubtitle.translatesAutoresizingMaskIntoConstraints = false
        multiSelectSubtitle.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        multiSelectSubtitle.textColor = .tertiaryLabelColor
        multiSelectSubtitle.alignment = .center
        multiSelectSubtitle.lineBreakMode = .byWordWrapping
        multiSelectSubtitle.maximumNumberOfLines = 0
        multiSelectContainer.addSubview(multiSelectTitle)
        multiSelectContainer.addSubview(multiSelectSubtitle)
        readerContainer.addSubview(multiSelectContainer)
        NSLayoutConstraint.activate([
            multiSelectContainer.centerXAnchor.constraint(equalTo: readerContainer.centerXAnchor),
            multiSelectContainer.centerYAnchor.constraint(equalTo: readerContainer.centerYAnchor),
            multiSelectContainer.leadingAnchor.constraint(greaterThanOrEqualTo: readerContainer.leadingAnchor, constant: 40),
            multiSelectContainer.trailingAnchor.constraint(lessThanOrEqualTo: readerContainer.trailingAnchor, constant: -40),
            multiSelectTitle.topAnchor.constraint(equalTo: multiSelectContainer.topAnchor),
            multiSelectTitle.leadingAnchor.constraint(equalTo: multiSelectContainer.leadingAnchor),
            multiSelectTitle.trailingAnchor.constraint(equalTo: multiSelectContainer.trailingAnchor),
            multiSelectSubtitle.topAnchor.constraint(equalTo: multiSelectTitle.bottomAnchor, constant: 8),
            multiSelectSubtitle.leadingAnchor.constraint(equalTo: multiSelectContainer.leadingAnchor),
            multiSelectSubtitle.trailingAnchor.constraint(equalTo: multiSelectContainer.trailingAnchor),
            multiSelectSubtitle.bottomAnchor.constraint(equalTo: multiSelectContainer.bottomAnchor)
        ])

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
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: feedbackLabel.leadingAnchor, constant: -10),

            feedbackLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            feedbackLabel.trailingAnchor.constraint(equalTo: addPoemButton.leadingAnchor, constant: -12),
            feedbackLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 280),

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
        if section.isManagement && !managementExpanded {
            managementExpanded = true
            sidebarTable.reloadData()
        }
        guard let rowIdx = sidebarRowIndex(for: section) else { return }
        isUpdatingSelectionProgrammatically = true
        sidebarTable.selectRowIndexes(IndexSet(integer: rowIdx), byExtendingSelection: false)
        isUpdatingSelectionProgrammatically = false
    }

    @objc private func actionToggleManagement() {
        managementExpanded.toggle()
        if !managementExpanded && currentSection.isManagement {
            currentSection = .all
        }
        sidebarTable.reloadData()
        selectSidebarSection(currentSection)
        refreshData(preserveSelection: false)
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
        window?.contentView?.layoutSubtreeIfNeeded()
        readerTextView.layoutReaderDocument(in: readerScrollView, scroll: .preserveOriginClamped)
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

    func openManagement(_ section: SidebarSection, selectPoemKey: String? = nil, activateApp: Bool = true) {
        currentSection = section
        drilledAuthor = nil
        searchQuery = ""
        searchField.stringValue = ""
        selectSidebarSection(section)
        refreshData(preserveSelection: false, preferredPoemKey: selectPoemKey)
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        splitView.setPosition(195, ofDividerAt: 0)
        splitView.setPosition(465, ofDividerAt: 1)
    }

    #if POEMENT_SELF_TESTS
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
    var testingDisplayedExcerpts: [PoemExcerpt] { displayedExcerpts }
    var testingListTable: NSTableView { listTable }
    var testingReaderTextView: NSTextView { readerTextView }
    var testingDisplayedAuthorsCount: Int { displayedAuthors.count }
    var testingDrilledAuthor: String? { drilledAuthor }
    var testingSelectedPoem: NormalizedPoem? { selectedPoem }
    var testingSelectedExcerpt: PoemExcerpt? { selectedExcerpt }
    var testingCurrentSection: SidebarSection { currentSection }

    func testingCopySelectedExcerpt() -> String? {
        actionCopy()
        return NSPasteboard.general.string(forType: .string)
    }

    func testingSelectExcerpt(id: String) -> Bool {
        guard let idx = displayedExcerpts.firstIndex(where: { $0.id == id }) else { return false }
        listTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        updateReader(withExcerpt: displayedExcerpts[idx])
        return true
    }

    func testingGoToPoem() {
        actionGoToPoem()
    }
    #endif

    // MARK: - Selection, context menu and undo

    private func selectedPoemKeys() -> Set<String> {
        guard currentSection != .excerpts, currentSection != .trash,
              !(currentSection == .byAuthor && drilledAuthor == nil) else { return [] }
        return Set(listTable.selectedRowIndexes.compactMap { row in
            row < displayedPoems.count ? displayedPoems[row].key : nil
        })
    }

    #if POEMENT_SELF_TESTS
    var testingSelectedPoemKeys: [String] {
        Array(selectedPoemKeys()).sorted()
    }
    #endif

    private func selectedTrashEntryIDs() -> Set<String> {
        guard currentSection == .trash else { return [] }
        return Set(listTable.selectedRowIndexes.compactMap { row in
            row < displayedTrash.count ? displayedTrash[row].entryID : nil
        })
    }

    #if POEMENT_SELF_TESTS
    func testingSelectPoemKeys(_ keys: [String]) {
        let indexes = IndexSet(displayedPoems.enumerated().compactMap { keys.contains($0.element.key) ? $0.offset : nil })
        listTable.selectRowIndexes(indexes, byExtendingSelection: false)
        syncReaderForSelectedRows()
    }

    var testingIsMultiSelectActive: Bool { isMultiSelectActive }
    var testingMultiSelectTitle: String { isMultiSelectActive ? multiSelectTitle.stringValue : "" }
    var testingMultiSelectSubtitle: String { isMultiSelectActive ? multiSelectSubtitle.stringValue : "" }
    var testingActionBarHidden: Bool { actionBar.isHidden }
    var testingFavButton: NSButton { favButton }
    var testingCopyButton: NSButton { copyButton }
    var testingDeleteTrashButton: NSButton { deleteTrashButton }
    var testingEmptyTrashButton: NSButton { emptyTrashButton }
    var testingReaderTitleHidden: Bool { readerTitleLabel.isHidden }
    var testingReaderScrollHidden: Bool { readerScrollView.isHidden }
    var testingReaderScrollView: NSScrollView { readerScrollView }
    var testingReaderMetaText: String { readerMetaLabel.stringValue }
    var testingReaderTitleText: String { readerTitleLabel.stringValue }
    var testingReaderMetaLineBreak: NSLineBreakMode { readerMetaLabel.lineBreakMode }
    var testingReaderMetaCompression: NSLayoutConstraint.Priority { readerMetaLabel.contentCompressionResistancePriority(for: .horizontal) }
    var testingMultiSelectContainerHidden: Bool { multiSelectContainer.isHidden }

    func testingSelectTrashIDs(_ ids: [String]) {
        let indexes = IndexSet(displayedTrash.enumerated().compactMap { ids.contains($0.element.entryID) ? $0.offset : nil })
        listTable.selectRowIndexes(indexes, byExtendingSelection: false)
    }

    var testingDisplayedTrash: [RecycleEntry] { displayedTrash }
    var testingCanUndoManagement: Bool { managementUndoManager.canUndo }

    func testingUndoManagement() -> Bool {
        guard managementUndoManager.canUndo else { return false }
        managementUndoManager.undo()
        return true
    }

    func testingContextMenu(forRow row: Int) -> NSMenu? {
        guard row >= 0, row < listTable.numberOfRows else { return nil }
        let rect = listTable.rect(ofRow: row)
        let point = NSPoint(x: rect.midX, y: rect.midY)
        let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: listTable.convert(point, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        return buildListContextMenu(for: event)
    }

    func testingPerformContextItem(_ menu: NSMenu, titleContains needle: String) -> Bool {
        guard let index = menu.items.firstIndex(where: { $0.title.contains(needle) }) else { return false }
        menu.performActionForItem(at: index)
        return true
    }

    func testingPerformContextItem(_ menu: NSMenu, exactTitle title: String) -> Bool {
        guard let index = menu.items.firstIndex(where: { !$0.isSeparatorItem && !$0.isSectionHeader && $0.title == title }) else { return false }
        menu.performActionForItem(at: index)
        return true
    }

    func testingContextPayload(_ item: NSMenuItem) -> ManagementContextPayloadInfo? {
        guard let payload = item.representedObject as? ManagementContextPayload else { return nil }
        let action: String
        switch payload.action {
        case .favorite(let value): action = value ? "favorite:true" : "favorite:false"
        case .exclude(let value): action = value ? "exclude:true" : "exclude:false"
        case .hide(let value): action = value ? "hide:true" : "hide:false"
        case .moveToTrash: action = "moveToTrash"
        case .restoreTrash: action = "restoreTrash"
        case .permanentDelete: action = "permanentDelete"
        case .emptyTrash: action = "emptyTrash"
        case .copyPoems: action = "copyPoems"
        case .showOnDesktop: action = "showOnDesktop"
        case .copyExcerpt: action = "copyExcerpt"
        case .goToExcerpt: action = "goToExcerpt"
        case .removeExcerpt: action = "removeExcerpt"
        }
        return ManagementContextPayloadInfo(action: action, poemKeys: payload.poemKeys.sorted(), entryIDs: payload.entryIDs.sorted())
    }

    var testingSearchQuery: String { searchQuery }

    var testingEmptyTrashButtonFrameInScreen: NSRect? {
        guard !emptyTrashButton.isHidden, let window else { return nil }
        let rect = emptyTrashButton.convert(emptyTrashButton.bounds, to: nil)
        return window.convertToScreen(rect)
    }
    #endif

    private func performSelectAllIfAppropriate() -> Bool {
        guard let responder = window?.firstResponder, responder === listTable else { return false }
        listTable.selectAll(nil)
        return true
    }

    private func performManagementUndoIfPossible() -> Bool {
        guard let responder = window?.firstResponder, !(responder is NSTextView) else { return false }
        guard managementUndoManager.canUndo else { return false }
        let name = managementUndoManager.undoActionName
        managementUndoManager.undo()
        if !name.isEmpty {
            showFeedback(localized("已撤销：%@", name))
        }
        return true
    }

    @objc private func performManagementUndo(_ payload: Any?) {
        guard let payload = payload as? ManagementUndoPayload else { return }
        payload.action()
    }

    private func registerManagementUndo(_ name: String, action: @escaping () -> Void) {
        let payload = ManagementUndoPayload(name: name, action: action)
        managementUndoManager.registerUndo(withTarget: self, selector: #selector(performManagementUndo(_:)), object: payload)
        managementUndoManager.setActionName(name)
    }

    private func makeContextItem(
        _ title: String,
        action: ManagementContextAction,
        poemKeys: [String] = [],
        entryIDs: [String] = [],
        enabled: Bool = true,
        systemImage: String? = nil,
        toolTip: String? = nil,
        subtitle: String? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(actionManagementContext(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = ManagementContextPayload(action: action, poemKeys: poemKeys, entryIDs: entryIDs)
        item.isEnabled = enabled
        if let systemImage {
            let candidates: [String]
            switch systemImage {
            case "doc.on.doc": candidates = ["doc.on.doc", "doc.on.clipboard"]
            case "heart.slash": candidates = ["heart.slash", "heart"]
            case "pause.circle": candidates = ["pause.circle", "pause"]
            case "play.circle": candidates = ["play.circle", "play"]
            case "eye.slash": candidates = ["eye.slash", "eye"]
            case "trash": candidates = ["trash", "trash.fill"]
            default: candidates = [systemImage]
            }
            if let image = PoementVisuals.symbol(candidates, accessibilityDescription: title, pointSize: 13, weight: .regular) {
                item.image = image
            }
        }
        if let toolTip {
            item.toolTip = toolTip
        }
        if let subtitle {
            if #available(macOS 14.4, *) {
                item.subtitle = subtitle
            }
        }
        return item
    }

    private func mixedCountTitle(one: String, many: String, count: Int) -> String {
        count == 1 ? localized(one) : localized(many, String(count))
    }

    private func buildListContextMenu(for event: NSEvent) -> NSMenu? {
        let point = listTable.convert(event.locationInWindow, from: nil)
        let row = listTable.row(at: point)
        guard row >= 0 else { return nil }
        if !listTable.selectedRowIndexes.contains(row) {
            listTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }

        let menu = NSMenu()
        if currentSection == .excerpts {
            guard row < displayedExcerpts.count else { return nil }
            let excerpt = displayedExcerpts[row]
            menu.addItem(makeContextItem(localized("复制摘录"), action: .copyExcerpt))
            let go = makeContextItem(
                localized("回到原诗"),
                action: .goToExcerpt,
                enabled: engine.excerptSourcePoem(for: excerpt) != nil
            )
            menu.addItem(go)
            menu.addItem(makeContextItem(localized("移除摘录"), action: .removeExcerpt))
            return menu
        }

        if currentSection == .trash {
            let ids = Array(selectedTrashEntryIDs())
            guard !ids.isEmpty else { return nil }
            menu.addItem(makeContextItem(localized("恢复（%@ 件）", String(ids.count)), action: .restoreTrash, entryIDs: ids))
            menu.addItem(.separator())
            menu.addItem(makeContextItem(localized("永久删除（%@ 件）…", String(ids.count)), action: .permanentDelete, entryIDs: ids))
            if !engine.recycleEntries.isEmpty {
                menu.addItem(makeContextItem(
                    localized("清空回收站（%@ 件）…", String(engine.recycleEntries.count)),
                    action: .emptyTrash
                ))
            }
            menu.addItem(.separator())
            menu.addItem(makeContextItem(localized("复制所选记录"), action: .copyPoems))
            return menu
        }

        if currentSection == .byAuthor && drilledAuthor == nil {
            return nil
        }

        let keys = Array(selectedPoemKeys())
        guard !keys.isEmpty else { return nil }
        let poems = keys.compactMap { engine.poemsByKey[$0] }
        guard !poems.isEmpty else { return nil }

        menu.autoenablesItems = false
        let headerTitle: String
        if poems.count == 1 {
            let poem = poems[0]
            let title = poem.localizedTitle(
                readingMode: engine.settings.readingMode,
                foreignMode: poem.effectiveForeignMode(settings: engine.settings)
            )
            headerTitle = title.count > 16 ? String(title.prefix(16)) + "…" : title
        } else {
            headerTitle = localized("已选 %@ 首", String(poems.count))
        }
        menu.addItem(NSMenuItem.sectionHeader(title: headerTitle))

        if poems.count == 1 {
            menu.addItem(makeContextItem(
                localized("管理菜单·复制全文"),
                action: .copyPoems,
                poemKeys: keys,
                systemImage: "doc.on.doc"
            ))
            menu.addItem(makeContextItem(
                localized("在桌面显示"),
                action: .showOnDesktop,
                poemKeys: keys,
                systemImage: "macwindow"
            ))
        } else {
            menu.addItem(makeContextItem(
                localized("复制所选诗歌"),
                action: .copyPoems,
                poemKeys: keys,
                systemImage: "doc.on.doc"
            ))
        }

        menu.addItem(.separator())

        let favoritePoems = poems.filter { engine.isFavorite($0) }
        let unfavoritePoems = poems.filter { !engine.isFavorite($0) }
        if unfavoritePoems.isEmpty {
            menu.addItem(makeContextItem(
                localized("取消收藏"),
                action: .favorite(false),
                poemKeys: favoritePoems.map(\.key),
                systemImage: "heart.slash"
            ))
        } else if favoritePoems.isEmpty {
            menu.addItem(makeContextItem(
                localized("收藏"),
                action: .favorite(true),
                poemKeys: unfavoritePoems.map(\.key),
                systemImage: "heart"
            ))
        } else {
            menu.addItem(makeContextItem(
                mixedCountTitle(one: "收藏其余 1 首", many: "收藏其余 %@ 首", count: unfavoritePoems.count),
                action: .favorite(true),
                poemKeys: unfavoritePoems.map(\.key),
                systemImage: "heart"
            ))
            menu.addItem(makeContextItem(
                mixedCountTitle(one: "取消收藏 1 首", many: "取消收藏 %@ 首", count: favoritePoems.count),
                action: .favorite(false),
                poemKeys: favoritePoems.map(\.key),
                systemImage: "heart.slash"
            ))
        }

        let excludedPoems = poems.filter { engine.isExcluded($0) }
        let includedPoems = poems.filter { !engine.isExcluded($0) }
        if excludedPoems.isEmpty {
            menu.addItem(makeContextItem(
                localized("不再轮播"),
                action: .exclude(true),
                poemKeys: includedPoems.map(\.key),
                systemImage: "pause.circle"
            ))
        } else if includedPoems.isEmpty {
            menu.addItem(makeContextItem(
                localized("恢复轮播"),
                action: .exclude(false),
                poemKeys: excludedPoems.map(\.key),
                systemImage: "play.circle"
            ))
        } else {
            menu.addItem(makeContextItem(
                mixedCountTitle(one: "不再轮播其余 1 首", many: "不再轮播其余 %@ 首", count: includedPoems.count),
                action: .exclude(true),
                poemKeys: includedPoems.map(\.key),
                systemImage: "pause.circle"
            ))
            menu.addItem(makeContextItem(
                mixedCountTitle(one: "恢复轮播 1 首", many: "恢复轮播 %@ 首", count: excludedPoems.count),
                action: .exclude(false),
                poemKeys: excludedPoems.map(\.key),
                systemImage: "play.circle"
            ))
        }

        let hiddenPoems = poems.filter { engine.isHidden($0) }
        let visiblePoems = poems.filter { !engine.isHidden($0) }
        if hiddenPoems.isEmpty {
            menu.addItem(makeContextItem(
                localized("隐藏"),
                action: .hide(true),
                poemKeys: visiblePoems.map(\.key),
                systemImage: "eye.slash"
            ))
        } else if visiblePoems.isEmpty {
            menu.addItem(makeContextItem(
                localized("管理菜单·恢复显示"),
                action: .hide(false),
                poemKeys: hiddenPoems.map(\.key),
                systemImage: "eye"
            ))
        } else {
            menu.addItem(makeContextItem(
                mixedCountTitle(one: "隐藏其余 1 首", many: "隐藏其余 %@ 首", count: visiblePoems.count),
                action: .hide(true),
                poemKeys: visiblePoems.map(\.key),
                systemImage: "eye.slash"
            ))
            menu.addItem(makeContextItem(
                mixedCountTitle(one: "恢复显示 1 首", many: "恢复显示 %@ 首", count: hiddenPoems.count),
                action: .hide(false),
                poemKeys: hiddenPoems.map(\.key),
                systemImage: "eye"
            ))
        }

        menu.addItem(.separator())

        let privatePoems = poems.filter { $0.origin == .privateLib }
        let publicPoemCount = poems.count - privatePoems.count
        if publicPoemCount == 0 {
            menu.addItem(makeContextItem(
                localized("移到回收站…"),
                action: .moveToTrash,
                poemKeys: keys,
                systemImage: "trash"
            ))
        } else {
            let reason = privatePoems.isEmpty
                ? localized("公版诗不能删除")
                : (publicPoemCount == 1
                    ? localized("含 1 首公版诗，不能删除")
                    : localized("含 %@ 首公版诗，不能删除", String(publicPoemCount)))
            menu.addItem(makeContextItem(
                localized("移到回收站…"),
                action: .moveToTrash,
                poemKeys: keys,
                enabled: false,
                systemImage: "trash",
                toolTip: reason,
                subtitle: reason
            ))
        }
        return menu
    }

    @objc private func actionManagementContext(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? ManagementContextPayload else { return }
        switch payload.action {
        case .favorite(let value):
            performFavorite(value, keys: payload.poemKeys)
        case .exclude(let value):
            performExclude(value, keys: payload.poemKeys)
        case .hide(let value):
            performHide(value, keys: payload.poemKeys)
        case .moveToTrash:
            performMoveToTrash(keys: payload.poemKeys)
        case .restoreTrash:
            performRestoreTrash(entryIDs: Set(payload.entryIDs))
        case .permanentDelete:
            performPermanentDelete(entryIDs: Set(payload.entryIDs))
        case .emptyTrash:
            performEmptyTrash()
        case .copyPoems:
            performCopyPoems(keys: payload.poemKeys)
        case .showOnDesktop:
            if let key = payload.poemKeys.first, let poem = engine.poemsByKey[key] {
                onShowOnDesktop?(poem)
            }
        case .copyExcerpt:
            actionCopy()
        case .goToExcerpt:
            actionGoToPoem()
        case .removeExcerpt:
            actionRemoveExcerpt()
        }
    }

    private func poems(for keys: [String]) -> [NormalizedPoem] {
        keys.compactMap { engine.poemsByKey[$0] }
    }

    private func performFavorite(_ value: Bool, keys: [String]) {
        let selected = poems(for: keys)
        let changed = selected.filter { engine.isFavorite($0) != value }
        guard !changed.isEmpty else { return }
        let previous = changed.map { ($0, engine.isFavorite($0)) }
        switch engine.setFavorites(changed, isFavorite: value) {
        case .success(let count):
            let name = value ? localized("收藏") : localized("取消收藏")
            registerManagementUndo(name) { [weak self] in
                guard let self else { return }
                for (poem, prev) in previous {
                    _ = self.engine.setFavorites([poem], isFavorite: prev)
                }
                self.refreshData(preserveSelection: false)
            }
            showFeedback(localized("%@ %@ 首", name, String(count)))
            refreshData(preserveSelection: true)
        case .failure(let error):
            showAlert(localized("操作失败"), error.localizedDescription)
        }
    }

    private func performExclude(_ value: Bool, keys: [String]) {
        let selected = poems(for: keys)
        let changed = selected.filter { engine.isExcluded($0) != value }
        guard !changed.isEmpty else { return }
        let previous = changed.map { ($0, engine.isExcluded($0)) }
        switch engine.setExcluded(changed, isExcluded: value) {
        case .success(let count):
            let name = value ? localized("不再轮播") : localized("恢复轮播")
            registerManagementUndo(name) { [weak self] in
                guard let self else { return }
                for (poem, prev) in previous {
                    _ = self.engine.setExcluded([poem], isExcluded: prev, switchAwayIfCurrent: false)
                }
                self.refreshData(preserveSelection: false)
            }
            showFeedback(localized("%@ %@ 首", name, String(count)))
            refreshData(preserveSelection: true)
        case .failure(let error):
            showAlert(localized("操作失败"), error.localizedDescription)
        }
    }

    private func performHide(_ value: Bool, keys: [String]) {
        let selected = poems(for: keys)
        let changed = selected.filter { engine.isHidden($0) != value }
        guard !changed.isEmpty else { return }
        let previous = changed.map { ($0, engine.isHidden($0)) }
        switch engine.setHidden(changed, isHidden: value) {
        case .success(let count):
            let name = value ? localized("隐藏此诗") : localized("恢复显示")
            registerManagementUndo(name) { [weak self] in
                guard let self else { return }
                for (poem, prev) in previous {
                    _ = self.engine.setHidden([poem], isHidden: prev)
                }
                self.refreshData(preserveSelection: false)
            }
            showFeedback(localized("%@ %@ 首", name, String(count)))
            refreshData(preserveSelection: true)
        case .failure(let error):
            showAlert(localized("操作失败"), error.localizedDescription)
        }
    }

    private func performMoveToTrash(keys: [String]) {
        let selected = poems(for: keys)
        guard !selected.isEmpty else { return }
        switch engine.movePoemsToTrash(poemKeys: Set(keys)) {
        case .success(let entries):
            registerManagementUndo(localized("移到回收站")) { [weak self] in
                guard let self else { return }
                _ = self.engine.restoreTrashEntries(entryIDs: Set(entries.map(\.entryID)))
                self.refreshData(preserveSelection: false)
            }
            showFeedback(localized("已移入回收站 %@ 首", String(entries.count)))
            refreshData(preserveSelection: false)
        case .failure(let error):
            showAlert(localized("移入回收站失败"), error.localizedDescription)
        }
    }

    private func performRestoreTrash(entryIDs: Set<String>) {
        guard !entryIDs.isEmpty else { return }
        switch engine.restoreTrashEntries(entryIDs: entryIDs) {
        case .success(let entries):
            registerManagementUndo(localized("从回收站恢复")) { [weak self] in
                guard let self else { return }
                _ = self.engine.movePoemsToTrash(poemKeys: Set(entries.map(\.poemKey)))
                self.refreshData(preserveSelection: false)
            }
            showFeedback(localized("已恢复 %@ 件", String(entries.count)))
            refreshData(preserveSelection: false)
        case .failure(let error):
            showAlert(localized("恢复失败"), error.localizedDescription)
        }
    }

    private func selectedDeleteConfirmationTitle(_ count: Int) -> String {
        count == 1 ? localized("永久删除所选的 1 首诗？") : localized("永久删除所选的 %@ 首诗？", String(count))
    }

    private func emptyTrashConfirmationTitle(_ count: Int) -> String {
        count == 1 ? localized("永久删除回收站中的 1 首诗？") : localized("永久删除回收站中的 %@ 首诗？", String(count))
    }

    private func normalDeleteConfirmationMessage() -> String {
        localized("此操作无法撤销。私人诗摘和已有备份将保留。")
    }

    private func filteredEmptyTrashConfirmationMessage(hiddenCount: Int) -> String {
        hiddenCount == 1
            ? localized("其中包含当前未显示的 1 首。此操作无法撤销，私人诗摘和已有备份将保留。")
            : localized("其中包含当前未显示的 %@ 首。此操作无法撤销，私人诗摘和已有备份将保留。", String(hiddenCount))
    }

    private func performPermanentDelete(entryIDs: Set<String>, confirm: Bool = true) {
        guard !entryIDs.isEmpty else { return }
        let count = entryIDs.count
        if confirm {
            guard confirmDestructive(
                title: selectedDeleteConfirmationTitle(count),
                message: normalDeleteConfirmationMessage(),
                confirmTitle: localized("永久删除")
            ) else { return }
        }
        switch engine.permanentlyDeleteTrashEntries(entryIDs: entryIDs) {
        case .success(let entries):
            managementUndoManager.removeAllActions()
            showFeedback(localized("已永久删除 %@ 件", String(entries.count)))
            refreshData(preserveSelection: false)
        case .failure(let error):
            showAlert(localized("永久删除失败"), error.localizedDescription)
        }
    }

    private func performEmptyTrash() {
        let allEntryIDs = Set(engine.recycleEntries.map(\.entryID))
        let count = allEntryIDs.count
        guard count > 0 else { return }
        let visibleEntryIDs = Set(displayedTrash.map(\.entryID))
        let hiddenCount = allEntryIDs.subtracting(visibleEntryIDs).count
        let filterActive = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let message = (filterActive && hiddenCount > 0)
            ? filteredEmptyTrashConfirmationMessage(hiddenCount: hiddenCount)
            : normalDeleteConfirmationMessage()
        guard confirmDestructive(
            title: emptyTrashConfirmationTitle(count),
            message: message,
            confirmTitle: localized("永久删除")
        ) else { return }
        switch engine.emptyRecycleBin() {
        case .success(let entries):
            managementUndoManager.removeAllActions()
            showFeedback(localized("已清空 %@ 件", String(entries.count)))
            refreshData(preserveSelection: false)
        case .failure(let error):
            showAlert(localized("清空回收站失败"), error.localizedDescription)
        }
    }

    private func performCopyPoems(keys: [String]) {
        let selected = poems(for: keys)
        guard !selected.isEmpty else { return }
        let s = engine.settings
        let text = selected.map {
            $0.copyableText(
                readingMode: s.readingMode,
                showTranslation: s.showTranslation,
                foreignMode: $0.effectiveForeignMode(settings: s)
            )
        }.joined(separator: "\n\n---\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showFeedback(localized("已复制 %@ 首", String(selected.count)))
    }

    func makeDestructiveAlert(title: String, message: String, confirmTitle: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        let cancel = alert.addButton(withTitle: localized("取消"))
        let destructive = alert.addButton(withTitle: confirmTitle)
        cancel.keyEquivalent = "\r"
        // Do not let Escape trigger the destructive button.
        destructive.keyEquivalent = ""
        destructive.hasDestructiveAction = true
        return alert
    }

    private func confirmDestructive(title: String, message: String, confirmTitle: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = makeDestructiveAlert(title: title, message: message, confirmTitle: confirmTitle)
        #if POEMENT_SELF_TESTS
        testingDestructiveAlertObserver?(alert)
        testingDestructiveEscUsed = false
        #endif
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                #if POEMENT_SELF_TESTS
                self?.testingDestructiveEscUsed = true
                #endif
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
                return nil
            }
            return event
        }
        let response = alert.runModal()
        if let monitor { NSEvent.removeMonitor(monitor) }
        return response == .alertSecondButtonReturn
    }

    #if POEMENT_SELF_TESTS
    func testingShowDestructiveAlert() -> NSAlert {
        let count = max(1, Set(engine.recycleEntries.map(\.entryID)).count)
        let alert = makeDestructiveAlert(
            title: emptyTrashConfirmationTitle(count),
            message: normalDeleteConfirmationMessage(),
            confirmTitle: localized("永久删除")
        )
        NSApp.activate(ignoringOtherApps: true)
        alert.window.orderFrontRegardless()
        alert.window.makeKey()
        return alert
    }

    func testingPermanentlyDelete(entryIDs: Set<String>) {
        performPermanentDelete(entryIDs: entryIDs, confirm: false)
    }

    func testingConfirmPermanentDelete(entryIDs: Set<String>) -> Bool {
        let before = engine.recycleEntries.count
        performPermanentDelete(entryIDs: entryIDs, confirm: true)
        return engine.recycleEntries.count != before
    }

    func testingConfirmEmptyTrash() -> Bool {
        let before = engine.recycleEntries.count
        performEmptyTrash()
        return engine.recycleEntries.count != before
    }
    #endif

    @objc private func actionRestoreTrashButton() {
        performRestoreTrash(entryIDs: selectedTrashEntryIDs())
    }

    @objc private func actionDeleteTrashButton() {
        performPermanentDelete(entryIDs: selectedTrashEntryIDs())
    }

    @objc private func actionEmptyTrashButton() {
        performEmptyTrash()
    }

    func refreshData(preserveSelection: Bool = true, preferredPoemKey: String? = nil) {
        let prevKeys = preserveSelection ? selectedPoemKeys() : []
        let prevKey = preferredPoemKey ?? (preserveSelection ? selectedPoem?.key : nil)
        let prevExcerptID = preserveSelection ? selectedExcerpt?.id : nil
        let prevTrashIDs = preserveSelection ? selectedTrashEntryIDs() : []
        let qLower = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        sidebarTable.reloadData()
        selectSidebarSection(currentSection)
        emptyTrashButton.isHidden = true

        if currentSection == .excerpts {
            backToAuthorsButton.isHidden = true
            listScrollTopConstraint?.constant = 0
            displayedPoems = []
            displayedAuthors = []
            displayedTrash = []
            let sorted = engine.excerpts.sorted { $0.createdAt > $1.createdAt }
            if qLower.isEmpty {
                displayedExcerpts = sorted
            } else {
                let qRaw = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                displayedExcerpts = sorted.filter { excerpt in
                    excerpt.text.range(of: qRaw, options: .caseInsensitive) != nil
                        || excerpt.title.range(of: qRaw, options: .caseInsensitive) != nil
                        || excerpt.author.range(of: qRaw, options: .caseInsensitive) != nil
                        || (excerpt.translator?.range(of: qRaw, options: .caseInsensitive) != nil)
                }
            }
            countLabel.stringValue = localized("%@ 条摘录", String(describing: displayedExcerpts.count))
            listTable.reloadData()
            isUpdatingSelectionProgrammatically = true
            if let prevExcerptID, let idx = displayedExcerpts.firstIndex(where: { $0.id == prevExcerptID }) {
                listTable.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
                listTable.scrollRowToVisible(idx)
                updateReader(withExcerpt: displayedExcerpts[idx])
            } else if !displayedExcerpts.isEmpty {
                listTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                listTable.scrollRowToVisible(0)
                updateReader(withExcerpt: displayedExcerpts[0])
            } else {
                updateEmptyExcerptReader()
            }
            isUpdatingSelectionProgrammatically = false
            return
        }

        displayedExcerpts = []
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
            displayedTrash = []
            countLabel.stringValue = localized("共 %@ 位作者", String(describing: displayedAuthors.count))
            listTable.reloadData()
            if selectedPoem == nil {
                updateReader(with: engine.currentPoem)
            }
            return
        }

        displayedAuthors = []

        if currentSection == .trash {
            displayedPoems = []
            let sorted = engine.recycleEntries.sorted { $0.deletedAt > $1.deletedAt }
            if qLower.isEmpty {
                displayedTrash = sorted
            } else {
                let qRaw = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                displayedTrash = sorted.filter { entry in
                    entry.title.range(of: qRaw, options: .caseInsensitive) != nil
                        || entry.author.range(of: qRaw, options: .caseInsensitive) != nil
                        || entry.rawObjectJSON.range(of: qRaw, options: .caseInsensitive) != nil
                }
            }
            countLabel.stringValue = localized("%@ 件回收站记录", String(describing: displayedTrash.count))
            listTable.reloadData()
            isUpdatingSelectionProgrammatically = true
            let indexes = IndexSet(displayedTrash.enumerated().compactMap { prevTrashIDs.contains($0.element.entryID) ? $0.offset : nil })
            if !indexes.isEmpty {
                listTable.selectRowIndexes(indexes, byExtendingSelection: false)
                if let first = indexes.first { updateReader(withTrash: displayedTrash[first]) }
            } else if !displayedTrash.isEmpty {
                listTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                updateReader(withTrash: displayedTrash[0])
            } else {
                updateReader(with: nil)
            }
            isUpdatingSelectionProgrammatically = false
            emptyTrashButton.isHidden = engine.recycleEntries.isEmpty
            return
        }

        displayedTrash = []
        let basePoems: [NormalizedPoem]
        switch currentSection {
        case .excerpts, .trash:
            basePoems = []
        case .all:
            basePoems = engine.browsablePool(for: .all)
        case .favorites:
            basePoems = engine.browsablePool(for: .favorites)
        case .recent:
            basePoems = engine.recentPoems()
        case .unread:
            basePoems = engine.unreadPoems()
        case .classical:
            basePoems = engine.browsablePool(for: .classical)
        case .modernChinese:
            basePoems = engine.browsablePool(for: .modernAndContemporary).filter { $0.group == .modernChinese }
        case .foreign:
            basePoems = engine.browsablePool(for: .foreign)
        case .privateModern:
            basePoems = engine.browsablePool(for: .privateOnly)
        case .songCiMasters:
            basePoems = engine.browsablePool(for: .songCiMasters)
        case .byAuthor:
            basePoems = engine.browsablePool(for: .author, authorOverride: drilledAuthor ?? "")
        case .excluded:
            basePoems = engine.allPoems.filter { !engine.isHidden($0) && engine.isExcluded($0) }
        case .hidden:
            basePoems = engine.allPoems.filter { engine.isHidden($0) }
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
        var selectedIndexes = IndexSet()
        if !prevKeys.isEmpty {
            selectedIndexes = IndexSet(displayedPoems.enumerated().compactMap { prevKeys.contains($0.element.key) ? $0.offset : nil })
        }
        if selectedIndexes.isEmpty, let prevKey, let idx = displayedPoems.firstIndex(where: { $0.key == prevKey }) {
            selectedIndexes.insert(idx)
        }
        if selectedIndexes.isEmpty && !displayedPoems.isEmpty {
            selectedIndexes.insert(0)
        }
        if !selectedIndexes.isEmpty {
            listTable.selectRowIndexes(selectedIndexes, byExtendingSelection: false)
            if let first = selectedIndexes.first {
                listTable.scrollRowToVisible(first)
            }
        }
        isUpdatingSelectionProgrammatically = false
        syncReaderForSelectedRows()
    }

    // MARK: - Multi-select summary and reader state

    /// Switches the right-hand pane between the ordinary single-poem reader
    /// and the soft multi-select summary.  Single-poem actions are hidden while
    /// multiple rows are selected so they cannot be mistaken for batch actions.
    private func setMultiSelectPresentation(_ active: Bool, count: Int = 0) {
        if active {
            isMultiSelectActive = true
            selectedPoem = nil
            selectedExcerpt = nil
            selectedTrash = nil
            multiSelectTitle.stringValue = localized("已选中 %@ 首诗歌", String(count))
            multiSelectSubtitle.stringValue = localized("右键可批量管理")
            readerTitleLabel.isHidden = true
            readerMetaLabel.isHidden = true
            readerRule.isHidden = true
            readerScrollView.isHidden = true
            bottomRule.isHidden = true
            actionBar.isHidden = true
            multiSelectContainer.isHidden = false
        } else if isMultiSelectActive {
            isMultiSelectActive = false
            multiSelectContainer.isHidden = true
            readerTitleLabel.isHidden = false
            readerMetaLabel.isHidden = false
            readerRule.isHidden = false
            readerScrollView.isHidden = false
            bottomRule.isHidden = false
            actionBar.isHidden = false
        }
    }

    private func syncReaderForSelectedRows() {
        guard currentSection != .excerpts, currentSection != .trash,
              !(currentSection == .byAuthor && drilledAuthor == nil) else { return }
        let keys = selectedPoemKeys()
        if keys.count >= 2 {
            setMultiSelectPresentation(true, count: keys.count)
            return
        }
        if let key = keys.first, let poem = engine.poemsByKey[key] {
            updateReader(with: poem)
        } else {
            updateReader(with: nil)
        }
    }

    private func updateFavoriteButton(isFavorite: Bool) {
        let title = isFavorite ? localized("已收藏") : localized("收藏")
        let actionDesc = isFavorite ? localized("取消收藏") : localized("收藏")
        PoementVisuals.applySymbol(
            to: favButton,
            names: isFavorite ? ["heart.fill"] : ["heart"],
            title: title,
            accessibilityDescription: actionDesc,
            pointSize: 12.5,
            weight: .semibold,
            tint: isFavorite ? PoementVisuals.heartDynamic : NSColor.secondaryLabelColor
        )
    }

    private func setCopyButton(copied: Bool, normalTitle: String) {
        let title = copied ? localized("已复制") : normalTitle
        let desc = copied ? localized("已复制") : normalTitle
        PoementVisuals.applySymbol(
            to: copyButton,
            names: copied ? ["checkmark"] : ["doc.on.doc", "doc.on.clipboard"],
            title: title,
            accessibilityDescription: desc,
            pointSize: 12,
            weight: copied ? .semibold : .medium,
            tint: copied ? NSColor.systemGreen : nil
        )
    }

    private func flashCopyCheckmark(resetTitle: @escaping () -> String) {
        copyFeedbackWork?.cancel()
        setCopyButton(copied: true, normalTitle: resetTitle())
        let work = DispatchWorkItem { [weak self] in
            self?.setCopyButton(copied: false, normalTitle: resetTitle())
        }
        copyFeedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func updateReader(with poem: NormalizedPoem?) {
        copyFeedbackWork?.cancel()
        setMultiSelectPresentation(false)
        selectedPoem = poem
        selectedExcerpt = nil
        selectedTrash = nil
        goToPoemButton.isHidden = true
        removeExcerptButton.isHidden = true
        undoRemoveButton.isHidden = true
        restoreTrashButton.isHidden = true
        deleteTrashButton.isHidden = true
        emptyTrashButton.isHidden = true
        favButton.isHidden = false
        sameAuthorButton.isHidden = false
        rotateAuthorButton.isHidden = false
        showOnDesktopButton.isHidden = false
        guard let poem else {
            readerTitleLabel.stringValue = localized("无匹配结果")
            readerMetaLabel.stringValue = ""
            readerTextView.setReaderText(NSAttributedString(string: ""), in: readerScrollView, scroll: .top)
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
        readerTextView.setReaderText(bodyAttr, in: readerScrollView, scroll: .top)

        let isFav = engine.isFavorite(poem)
        favButton.isEnabled = true
        updateFavoriteButton(isFavorite: isFav)
        copyButton.isEnabled = true
        setCopyButton(copied: false, normalTitle: localized("复制"))
        showOnDesktopButton.isEnabled = true
        sameAuthorButton.isEnabled = true
        rotateAuthorButton.isEnabled = true
        locatePendingExcerpt(in: poem)
    }

    private func updateEmptyExcerptReader() {
        setMultiSelectPresentation(false)
        selectedPoem = nil
        selectedExcerpt = nil
        selectedTrash = nil
        restoreTrashButton.isHidden = true
        deleteTrashButton.isHidden = true
        emptyTrashButton.isHidden = true
        readerTitleLabel.stringValue = localized("还没有私人诗摘")
        readerMetaLabel.stringValue = localized("在全文阅读或诗库阅读中选中诗句，右键「摘录选文」。")
        readerTextView.setReaderText(NSAttributedString(string: ""), in: readerScrollView, scroll: .top)
        favButton.isHidden = true
        sameAuthorButton.isHidden = true
        rotateAuthorButton.isHidden = true
        showOnDesktopButton.isHidden = true
        goToPoemButton.isHidden = true
        removeExcerptButton.isHidden = true
        copyButton.isEnabled = false
        copyFeedbackWork?.cancel()
        setCopyButton(copied: false, normalTitle: localized("复制"))
        undoRemoveButton.isHidden = !engine.canUndoExcerptRemoval
    }

    private func updateReader(withExcerpt excerpt: PoemExcerpt) {
        copyFeedbackWork?.cancel()
        setMultiSelectPresentation(false)
        selectedPoem = nil
        selectedExcerpt = excerpt
        selectedTrash = nil
        restoreTrashButton.isHidden = true
        deleteTrashButton.isHidden = true
        emptyTrashButton.isHidden = true
        let s = engine.settings
        readerTitleLabel.font = s.importedFont(size: 22) ?? PoemAttributedBuilder.titleFont(style: s.fontStyle, size: 22)
        readerTitleLabel.stringValue = excerpt.title
        readerMetaLabel.stringValue = ExcerptDisplayBuilder.metaText(for: excerpt, includeTitle: false)

        let font: NSFont
        if excerpt.textType == .translation || excerpt.textType == .parallel {
            font = s.importedFont(size: max(17.0, s.fontSize)) ?? PoemAttributedBuilder.chineseBodyFont(style: s.fontStyle, size: max(17.0, s.fontSize))
        } else if excerpt.language == "en" {
            font = s.importedFont(size: max(17.0, s.fontSize)) ?? PoemAttributedBuilder.englishFont(style: s.fontStyle, size: max(17.0, s.fontSize))
        } else {
            font = s.importedFont(size: max(17.0, s.fontSize)) ?? PoemAttributedBuilder.chineseBodyFont(style: s.fontStyle, size: max(17.0, s.fontSize))
        }
        let para = NSMutableParagraphStyle()
        para.lineSpacing = font.pointSize * 0.38
        let attr = NSAttributedString(string: excerpt.text, attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: para
        ])
        readerTextView.setReaderText(attr, in: readerScrollView, scroll: .top)

        favButton.isHidden = true
        sameAuthorButton.isHidden = true
        rotateAuthorButton.isHidden = true
        showOnDesktopButton.isHidden = true
        goToPoemButton.isHidden = false
        goToPoemButton.isEnabled = engine.excerptSourcePoem(for: excerpt) != nil
        removeExcerptButton.isHidden = false
        undoRemoveButton.isHidden = !engine.canUndoExcerptRemoval
        copyButton.isEnabled = true
        setCopyButton(copied: false, normalTitle: localized("复制摘录"))
    }

    private func trashText(for entry: RecycleEntry) -> String {
        guard let data = entry.rawObjectJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "\(entry.title)\n\(entry.author)"
        }
        let title = object["title"] as? String ?? entry.title
        let author = object["author"] as? String ?? entry.author
        let era = object["era"] as? String ?? ""
        let text = object["text"] as? String ?? ""
        let header = era.isEmpty ? "\(title)\n\(author)" : "\(title)\n\(author) · \(era)"
        return "\(header)\n\n\(text)"
    }

    private func updateReader(withTrash entry: RecycleEntry) {
        copyFeedbackWork?.cancel()
        setMultiSelectPresentation(false)
        selectedPoem = nil
        selectedExcerpt = nil
        selectedTrash = entry
        let s = engine.settings
        readerTitleLabel.font = s.importedFont(size: 22) ?? PoemAttributedBuilder.titleFont(style: s.fontStyle, size: 22)
        readerTitleLabel.stringValue = entry.title
        readerMetaLabel.stringValue = localized(
            "回收站 · %@ · %@",
            entry.author.isEmpty ? localized("佚名") : entry.author,
            ExcerptDateFormatter.displayDate(entry.deletedAt)
        )
        let text: String
        if let data = entry.rawObjectJSON.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let body = object["text"] as? String {
            text = body
        } else {
            text = localized("无法读取这条回收站记录的正文。")
        }
        let font = s.importedFont(size: max(17.0, s.fontSize)) ?? PoemAttributedBuilder.chineseBodyFont(style: s.fontStyle, size: max(17.0, s.fontSize))
        let para = NSMutableParagraphStyle()
        para.lineSpacing = font.pointSize * 0.38
        let attr = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: para
        ])
        readerTextView.setReaderText(attr, in: readerScrollView, scroll: .top)

        favButton.isHidden = true
        sameAuthorButton.isHidden = true
        rotateAuthorButton.isHidden = true
        showOnDesktopButton.isHidden = true
        goToPoemButton.isHidden = true
        removeExcerptButton.isHidden = true
        undoRemoveButton.isHidden = true
        copyButton.isEnabled = true
        setCopyButton(copied: false, normalTitle: localized("复制"))
        restoreTrashButton.isHidden = false
        deleteTrashButton.isHidden = false
        emptyTrashButton.isHidden = engine.recycleEntries.isEmpty
    }

    private func sidebarCount(for section: SidebarSection) -> Int {
        switch section {
        case .all: return engine.browsableCount(for: .all)
        case .favorites: return engine.browsableCount(for: .favorites)
        case .excerpts: return engine.excerpts.count
        case .recent: return engine.recentPoems().count
        case .unread: return engine.unreadPoems().count
        case .classical: return engine.browsableCount(for: .classical)
        case .modernChinese: return engine.browsablePool(for: .modernAndContemporary).filter { $0.group == .modernChinese }.count
        case .foreign: return engine.browsableCount(for: .foreign)
        case .privateModern: return engine.browsableCount(for: .privateOnly)
        case .songCiMasters: return engine.browsableCount(for: .songCiMasters)
        case .byAuthor: return engine.authorSummaryList().count
        case .excluded: return engine.allPoems.filter { !engine.isHidden($0) && engine.isExcluded($0) }.count
        case .hidden: return engine.allPoems.filter { engine.isHidden($0) }.count
        case .trash: return engine.recycleEntries.count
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
        if currentSection == .excerpts {
            if row < displayedExcerpts.count {
                updateReader(withExcerpt: displayedExcerpts[row])
                actionGoToPoem()
            }
            return
        }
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
        updateFavoriteButton(isFavorite: fav)
        listTable.reloadData()
    }

    @objc private func actionCopy() {
        let resetTitle: () -> String = { [weak self] in
            self?.selectedExcerpt != nil ? localized("复制摘录") : localized("复制")
        }
        if let excerpt = selectedExcerpt {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(excerpt.text, forType: .string)
            flashCopyCheckmark(resetTitle: resetTitle)
            return
        }
        if let entry = selectedTrash {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(trashText(for: entry), forType: .string)
            flashCopyCheckmark(resetTitle: resetTitle)
            return
        }
        guard let poem = selectedPoem else { return }
        onCopyPoem?(poem)
        flashCopyCheckmark(resetTitle: resetTitle)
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

    @discardableResult
    private func prepareExtractFromReader(text: String) -> Bool {
        guard let poem = selectedPoem else { return false }
        let normalized = ExcerptTextNormalizer.normalizeLineEndings(text)
        guard !ExcerptTextNormalizer.isBlank(normalized) else { return false }
        pendingExtract = (poem, normalized, ExcerptTextClassifier.classify(selection: normalized, poem: poem))
        return true
    }

    private func performExtractFromReader() {
        guard let pending = pendingExtract else { return }
        pendingExtract = nil
        guard let onExtractExcerpt else { return }
        switch onExtractExcerpt(pending.poem, pending.text, pending.type) {
        case .success:
            showFeedback(localized("已摘录"))
        case .failure(let error):
            if let storeError = error as? ExcerptStoreError, case .duplicate = storeError {
                showFeedback(localized("已在私人诗摘中"))
            } else {
                showFeedback(localized("摘录失败：%@", String(describing: error.localizedDescription)))
            }
        }
    }

    private func showFeedback(_ text: String) {
        feedbackWork?.cancel()
        feedbackLabel.stringValue = text
        feedbackLabel.isHidden = false
        let work = DispatchWorkItem { [weak self] in
            self?.feedbackLabel.isHidden = true
        }
        feedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: localized("好"))
        alert.runModal()
    }

    @objc private func actionGoToPoem() {
        guard let excerpt = selectedExcerpt else { return }
        guard let poem = engine.excerptSourcePoem(for: excerpt) else {
            showAlert(localized("原诗暂不可用"), localized("这首原诗已被删除或不再位于当前诗库中；摘录本身仍保留。"))
            return
        }
        pendingExcerptLocation = excerpt
        if engine.isHidden(poem) {
            // Hidden poems stay hidden; guide to Manage → Hidden instead of
            // silently restoring them.  The excerpt snapshot remains intact.
            currentSection = .hidden
            drilledAuthor = nil
            searchQuery = ""
            searchField.stringValue = ""
            selectSidebarSection(.hidden)
            refreshData(preserveSelection: false, preferredPoemKey: poem.key)
            showFeedback(localized("原诗已隐藏，可在「管理 → 已隐藏」中恢复显示"))
            return
        }
        currentSection = .all
        drilledAuthor = nil
        searchQuery = ""
        searchField.stringValue = ""
        selectSidebarSection(.all)
        refreshData(preserveSelection: false, preferredPoemKey: poem.key)
    }

    @objc private func actionRemoveExcerpt() {
        guard let excerpt = selectedExcerpt else { return }
        switch engine.removeExcerpt(id: excerpt.id) {
        case .success:
            showFeedback(localized("已移除摘录"))
            refreshData(preserveSelection: false)
        case .failure(let error):
            showAlert(localized("移除失败"), error.localizedDescription)
        }
    }

    @objc private func actionUndoRemoveExcerpt() {
        switch engine.undoLastExcerptRemoval() {
        case .success:
            showFeedback(localized("已恢复摘录"))
            refreshData(preserveSelection: false)
        case .failure(let error):
            showAlert(localized("撤销失败"), error.localizedDescription)
        }
    }

    private func locatePendingExcerpt(in poem: NormalizedPoem) {
        guard let pending = pendingExcerptLocation, pending.poemKey == poem.key else { return }
        pendingExcerptLocation = nil
        let text = readerTextView.string as NSString
        var candidates: [String] = [pending.text]
        if let first = pending.text.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            if first != pending.text { candidates.append(first) }
        }
        for candidate in candidates where !candidate.isEmpty {
            let range = text.range(of: candidate)
            if range.location != NSNotFound {
                readerTextView.setSelectedRange(range)
                readerTextView.scrollRangeToVisible(range)
                return
            }
        }
        showFeedback(localized("原文已更新，摘录快照仍保留"))
    }

    func windowWillClose(_ notification: Notification) {
        engine.releaseSearchIndex()
    }

    func windowDidResize(_ notification: Notification) {
        readerTextView.layoutReaderDocument(in: readerScrollView, scroll: .preserveOriginClamped)
    }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === sidebarTable {
            return sidebarRows.count
        }
        if currentSection == .byAuthor && drilledAuthor == nil {
            return displayedAuthors.count
        }
        if currentSection == .excerpts {
            return displayedExcerpts.count
        }
        if currentSection == .trash {
            return displayedTrash.count
        }
        return displayedPoems.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        guard tableView === sidebarTable, row < sidebarRows.count else { return false }
        switch sidebarRows[row] {
        case .header, .managementHeader: return true
        case .section: return false
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard tableView === sidebarTable, row < sidebarRows.count else { return true }
        switch sidebarRows[row] {
        case .header, .managementHeader: return false
        case .section: return true
        }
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

            case .managementHeader:
                let id = NSUserInterfaceItemIdentifier("managementHeaderCell")
                let cell: NSTableCellView
                if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
                    cell = reused
                } else {
                    cell = NSTableCellView()
                    cell.identifier = id
                    let button = NSButton()
                    button.tag = 1
                    button.translatesAutoresizingMaskIntoConstraints = false
                    button.isBordered = false
                    button.bezelStyle = .inline
                    button.target = self
                    button.action = #selector(actionToggleManagement)
                    cell.addSubview(button)
                    let label = NSTextField(labelWithString: localized("管理"))
                    label.tag = 2
                    label.translatesAutoresizingMaskIntoConstraints = false
                    label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                    label.textColor = .tertiaryLabelColor
                    cell.textField = label
                    cell.addSubview(label)
                    NSLayoutConstraint.activate([
                        button.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                        button.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: 2),
                        button.widthAnchor.constraint(equalToConstant: 18),
                        label.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: 2),
                        label.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: 2)
                    ])
                }
                let image = NSImage(
                    systemSymbolName: managementExpanded ? "chevron.down" : "chevron.right",
                    accessibilityDescription: localized("管理")
                )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
                (cell.viewWithTag(1) as? NSButton)?.image = image
                (cell.viewWithTag(2) as? NSTextField)?.stringValue = localized("管理")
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
                let symbolImage = PoementVisuals.symbol(
                    section.symbolCandidates,
                    accessibilityDescription: section.title,
                    pointSize: 12.5,
                    weight: .regular
                )
                let imageView = cell.viewWithTag(1) as? NSImageView
                imageView?.image = symbolImage
                imageView?.setAccessibilityLabel(section.title)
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

        if currentSection == .excerpts {
            let id = NSUserInterfaceItemIdentifier("excerptCell")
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
            if row < displayedExcerpts.count {
                let excerpt = displayedExcerpts[row]
                let firstLine = excerpt.text.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? excerpt.text
                (cell.viewWithTag(1) as? NSTextField)?.stringValue = firstLine
                (cell.viewWithTag(2) as? NSTextField)?.stringValue = "\(excerpt.title) · \(excerpt.author) · \(ExcerptDateFormatter.excerptedLabel(for: excerpt.createdAt))"
            }
            return cell
        }

        if currentSection == .trash {
            let id = NSUserInterfaceItemIdentifier("trashCell")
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
            if row < displayedTrash.count {
                let entry = displayedTrash[row]
                (cell.viewWithTag(1) as? NSTextField)?.stringValue = "《\(entry.title)》"
                (cell.viewWithTag(2) as? NSTextField)?.stringValue = "\(entry.author) · \(ExcerptDateFormatter.displayDate(entry.deletedAt))"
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
            if currentSection == .excerpts {
                if row >= 0 && row < displayedExcerpts.count {
                    updateReader(withExcerpt: displayedExcerpts[row])
                } else if row < 0 {
                    updateEmptyExcerptReader()
                }
                return
            }
            if currentSection == .trash {
                if row >= 0 && row < displayedTrash.count {
                    updateReader(withTrash: displayedTrash[row])
                } else if row < 0 {
                    updateReader(with: nil)
                }
                return
            }
            if currentSection == .byAuthor && drilledAuthor == nil {
                if row >= 0 && row < displayedAuthors.count {
                    drilledAuthor = displayedAuthors[row].author
                    refreshData(preserveSelection: false)
                }
                return
            }
            syncReaderForSelectedRows()
        }
    }
}
