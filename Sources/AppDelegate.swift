import UniformTypeIdentifiers
import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine: RotationEngine
    #if POEMENT_SELF_TESTS
    var testingEngine: RotationEngine { engine }
    var testingDesktopWindow: DesktopPoemWindow { window }
    func testingStatusMenu() -> NSMenu {
        rebuildMenu()
        return menu
    }
    var testingMenuObject: NSMenu { menu }
    var testingStatusItemButtonFrame: NSRect? { statusItem?.button?.window?.frame }
    #endif
    private let window = DesktopPoemWindow()
    private var addPanel: AddPoemPanel?
    private var importPanel: ImportPreviewWindow?
    private var fullReaderPanel: FullPoemReaderPanel?
    private var libraryBrowser: LibraryBrowserWindowController?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var isUnlocked = false
    private var lastPreRestoreSnapshotURL: URL?
    #if POEMENT_SELF_TESTS
    var testingSuppressLanguageRestartPrompt = false
    var testingLanguageRestartPromptObserver: ((NSAlert) -> Void)?
    #endif
    private var updateProgressPanel: UpdateProgressPanel?

    private var launchAgentLabel: String {
        Bundle.main.bundleIdentifier ?? "com.piankeshi.desktop"
    }
    private var launchAgentURL: URL {
        #if POEMENT_SELF_TESTS
        return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("poement-test-launchagents-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            .appendingPathComponent("\(launchAgentLabel).plist")
        #else
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
        #endif
    }
    private var legacyLaunchAgentURL: URL {
        #if POEMENT_SELF_TESTS
        return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("poement-test-launchagents-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            .appendingPathComponent("com.panda.piankeshi.plist")
        #else
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/com.panda.piankeshi.plist")
        #endif
    }

    override init() {
        LibraryStore.bootstrapLibraryIfNeeded()
        let settings = LibraryStore.loadSettings(seedOnly: false)
        self.engine = RotationEngine(settings: settings)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let selfPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != selfPID }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(named: "PoementMenuBarTemplate")
                ?? NSImage(systemSymbolName: "text.book.closed", accessibilityDescription: localized("片刻 · 诗"))
            img?.size = NSSize(width: 18, height: 18)
            img?.accessibilityDescription = localized("片刻 · 诗")
            img?.isTemplate = true
            button.image = img
            button.toolTip = localized("片刻 · 诗")
        }

        menu.delegate = self
        statusItem.menu = menu

        window.onPrevious = { [weak self] in self?.engine.previous() }
        window.onNext = { [weak self] in self?.engine.next(isManual: true) }
        window.onToggleFavorite = { [weak self] in _ = self?.engine.toggleFavoriteCurrent() }
        window.onCopy = { [weak self] in self?.copyCurrentPoem() }
        window.pinStateProvider = { [weak self] in
            guard let self else { return false }
            return self.engine.currentExcerpt == nil && self.engine.isPinnedActive
        }
        window.onTogglePin = { [weak self] in
            guard let self else { return }
            if self.engine.isPinnedActive {
                self.engine.clearPin(save: true)
                self.engine.onPoemChanged?(self.engine.currentPoem, self.engine.warnings, false)
            } else {
                guard self.engine.currentExcerpt == nil, self.engine.currentPoem != nil else { return }
                self.engine.pinCurrentPoem(.untilManual)
            }
        }
        window.onExtractExcerpt = { [weak self] poem, text, type in
            guard let self else { return .failure(ExcerptStoreError.invalidSource) }
            return self.engine.addExcerpt(
                poem: poem,
                selectedText: text,
                textType: type,
                settings: self.engine.settings
            )
        }
        window.onSelectionInteractionChanged = { [weak self] active in
            self?.engine.setSelectionInteractionPaused(active)
        }
        window.onOpenFullReader = { [weak self] in self?.openFullReaderForCurrentPoem() }
        window.onOffsetsSettled = { [weak self] newRight, newTop in
            self?.engine.updateOffsetsOnly(right: newRight, top: newTop)
        }
        window.onHoverChanged = { [weak self] hovering in
            self?.engine.setHoverPaused(hovering)
        }
        window.onUserScrolled = { [weak self] in
            self?.engine.notifyScrollActivity()
        }
        window.contextMenuProvider = { [weak self] poem in
            self?.buildDesktopContextMenu(for: poem)
        }

        engine.onPoemChanged = { [weak self] poem, warnings, isNewPoem in
            guard let self else { return }
            guard self.engine.currentExcerpt == nil else { return }
            self.window.render(
                poem: poem,
                isFavorite: self.engine.isFavorite(poem),
                canGoPrevious: self.engine.canGoPrevious,
                warnings: warnings,
                settings: self.engine.settings,
                isNewPoem: isNewPoem,
                pinNote: self.engine.pinStatusText
            )
            self.window.orderFrontRegardless()
        }

        engine.onRevisitExcerptDisplay = { [weak self] excerpt in
            guard let self, let excerpt else { return }
            let poem = ExcerptDisplayBuilder.poem(for: excerpt)
            self.window.render(
                poem: poem,
                isFavorite: false,
                canGoPrevious: true,
                warnings: [],
                settings: self.engine.settings,
                isNewPoem: true,
                pinNote: localized("偶遇旧摘")
            )
            self.window.orderFrontRegardless()
        }

        engine.onSaveError = { [weak self] msg in
            self?.showWarningAlert(title: localized("保存失败"), message: msg)
        }

        engine.onLibraryReloaded = { [weak self] in
            self?.libraryBrowser?.refreshData(preserveSelection: true)
        }
        engine.onExcerptsChanged = { [weak self] in
            self?.libraryBrowser?.refreshData(preserveSelection: true)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleSystemAppearanceChanged(_:)),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )

        engine.start()
        window.orderFrontRegardless()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        engine.stop()
    }

    @objc private func handleScreenChange(_ note: Notification) {
        window.repositionForScreenChange()
    }

    @objc private func handleSystemAppearanceChanged(_ note: Notification) {
        guard engine.settings.followSystemAppearance else { return }
        DispatchQueue.main.async { [weak self] in
            self?.window.repositionForScreenChange()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let s = engine.settings
        let cur = engine.currentPoem
        let displayedExcerpt = engine.currentExcerpt
        let poolCount = engine.filteredPool().count
        let fMode = cur?.effectiveForeignMode(settings: s) ?? s.foreignDisplayMode

        if !engine.warnings.isEmpty {
            for warn in engine.warnings {
                let wItem = NSMenuItem(title: warn, action: nil, keyEquivalent: "")
                wItem.isEnabled = false
                if let warningImage = PoementVisuals.warningSymbol(accessibilityDescription: localized("警告")) {
                    wItem.image = warningImage
                }
                menu.addItem(wItem)
            }
            if engine.hasPrivateBackup {
                let restoreItem = NSMenuItem(title: localized("恢复最近私人库备份…"), action: #selector(actionRestorePrivateBackup), keyEquivalent: "")
                restoreItem.target = self
                menu.addItem(restoreItem)
            }
            menu.addItem(.separator())
        }

        if let displayedExcerpt {
            let headerItem = NSMenuItem(
                title: localized("私人诗摘 ·《%@》· %@", String(describing: displayedExcerpt.title), String(describing: displayedExcerpt.author)),
                action: nil,
                keyEquivalent: ""
            )
            headerItem.isEnabled = false
            menu.addItem(headerItem)
            let dateItem = NSMenuItem(
                title: ExcerptDateFormatter.excerptedLabel(for: displayedExcerpt.createdAt),
                action: nil,
                keyEquivalent: ""
            )
            dateItem.isEnabled = false
            menu.addItem(dateItem)
            let goToPoem = NSMenuItem(title: localized("回到原诗"), action: #selector(actionGoToExcerptSource), keyEquivalent: "")
            goToPoem.target = self
            goToPoem.isEnabled = engine.excerptSourcePoem(for: displayedExcerpt) != nil
            menu.addItem(goToPoem)
        } else if let cur {
            let titleText = cur.localizedTitle(readingMode: s.readingMode, foreignMode: fMode)
            let authorText = cur.localizedAuthor(readingMode: s.readingMode, foreignMode: fMode)
            let headerItem = NSMenuItem(title: localized("《%@》 · %@", String(describing: titleText), String(describing: authorText)), action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)
        }

        if displayedExcerpt == nil, let pinNote = engine.pinStatusText {
            let pinInfo = NSMenuItem(title: pinNote, action: nil, keyEquivalent: "")
            pinInfo.isEnabled = false
            if let pinImage = PoementVisuals.symbol(
                ["pin", "pin.fill"],
                accessibilityDescription: localized("临时固定当前诗"),
                pointSize: 13,
                weight: .regular
            ) {
                pinInfo.image = pinImage
            }
            menu.addItem(pinInfo)
        }
        menu.addItem(.separator())

        let nextItem = NSMenuItem(title: localized("下一首"), action: #selector(actionNext), keyEquivalent: "n")
        nextItem.target = self
        menu.addItem(nextItem)

        let prevItem = NSMenuItem(title: localized("上一首"), action: #selector(actionPrevious), keyEquivalent: "p")
        prevItem.target = self
        prevItem.isEnabled = engine.canGoPrevious
        menu.addItem(prevItem)

        let isFav = engine.isFavorite(cur)
        let favItem = NSMenuItem(title: isFav ? localized("取消收藏") : localized("收藏此诗"), action: #selector(actionToggleFavorite), keyEquivalent: "f")
        favItem.target = self
        favItem.isEnabled = (cur != nil) && displayedExcerpt == nil
        menu.addItem(favItem)

        let copyItem = NSMenuItem(
            title: displayedExcerpt == nil ? localized("复制全文") : localized("复制摘录"),
            action: #selector(actionCopy),
            keyEquivalent: "c"
        )
        copyItem.target = self
        copyItem.isEnabled = (cur != nil) || displayedExcerpt != nil
        menu.addItem(copyItem)

        let readerItem = NSMenuItem(title: localized("展开全文阅读"), action: #selector(actionOpenFullReader), keyEquivalent: "")
        readerItem.target = self
        readerItem.isEnabled = (cur != nil) && displayedExcerpt == nil
        menu.addItem(readerItem)

        // Pin submenu
        let pinMenu = NSMenu()
        for (title, mins) in [(localized("15 分钟"), 15), (localized("30 分钟"), 30), (localized("60 分钟"), 60)] {
            let item = NSMenuItem(title: title, action: #selector(actionPinMinutes(_:)), keyEquivalent: "")
            item.target = self
            item.tag = mins
            pinMenu.addItem(item)
        }
        let pinToday = NSMenuItem(title: localized("今天不再切换"), action: #selector(actionPinToday), keyEquivalent: "")
        pinToday.target = self
        pinMenu.addItem(pinToday)
        let pinManual = NSMenuItem(title: localized("直到手动解除"), action: #selector(actionPinManual), keyEquivalent: "")
        pinManual.target = self
        pinMenu.addItem(pinManual)
        if engine.isPinnedActive {
            pinMenu.addItem(.separator())
            let unpin = NSMenuItem(title: localized("解除固定"), action: #selector(actionUnpin), keyEquivalent: "")
            unpin.target = self
            pinMenu.addItem(unpin)
        }
        let pinRoot = NSMenuItem(title: localized("临时固定当前诗"), action: nil, keyEquivalent: "")
        pinRoot.isEnabled = (cur != nil) && displayedExcerpt == nil
        pinRoot.submenu = pinMenu
        menu.addItem(pinRoot)

        menu.addItem(.separator())

        let browserItem = NSMenuItem(title: localized("打开诗库…"), action: #selector(actionOpenLibraryBrowser), keyEquivalent: "o")
        browserItem.target = self
        menu.addItem(browserItem)

        // Consolidated Rotation & Scope submenu
        let rotationRootMenu = NSMenu()
        let scopeDesc = (s.scope == .author && !(s.pinnedAuthor ?? "").isEmpty)
            ? localized("仅轮播：%@", String(describing: s.pinnedAuthor!))
            : s.scope.displayName
        let infoItem = NSMenuItem(title: localized("当前范围：%@（%@ 首）", String(describing: scopeDesc), String(describing: poolCount)), action: nil, keyEquivalent: "")
        infoItem.isEnabled = false
        rotationRootMenu.addItem(infoItem)
        rotationRootMenu.addItem(.separator())

        // Scope submenu
        let scopeMenu = NSMenu()
        for scope in PoemScope.menuCases {
            let cnt = engine.count(for: scope)
            let item = NSMenuItem(title: localized("%@（%@）", String(describing: scope.displayName), String(describing: cnt)), action: #selector(actionSelectScope(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = scope.rawValue
            item.state = (s.scope == scope) ? .on : .off
            scopeMenu.addItem(item)
        }
        if s.scope == .author, let pa = s.pinnedAuthor, !pa.isEmpty {
            scopeMenu.addItem(.separator())
            let cnt = engine.count(for: .author)
            let authorItem = NSMenuItem(title: localized("仅轮播：%@（%@）", String(describing: pa), String(describing: cnt)), action: nil, keyEquivalent: "")
            authorItem.state = .on
            scopeMenu.addItem(authorItem)
        }
        let scopeRoot = NSMenuItem(title: localized("诗库范围"), action: nil, keyEquivalent: "")
        scopeRoot.submenu = scopeMenu
        rotationRootMenu.addItem(scopeRoot)

        // Rotation strategy submenu
        let strategyMenu = NSMenu()
        strategyMenu.autoenablesItems = false
        strategyMenu.addItem(NSMenuItem.sectionHeader(title: localized("分类比例")))
        let recommendedRatioText = localized("现当代 40 · 古典 30 · 近代 15 · 外国 15")
        for wm in CategoryWeightMode.allCases {
            let shortName: String
            switch wm {
            case .equal: shortName = localized("四类均衡")
            case .recommended: shortName = localized("推荐比例")
            case .custom: shortName = localized("管理菜单·自定义比例")
            }
            let item = NSMenuItem(title: shortName, action: #selector(actionSelectWeightMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = wm.rawValue
            item.state = (s.categoryWeightMode == wm) ? .on : .off
            if wm == .recommended {
                AppDelegate.configureStrategySubtitle(item, text: recommendedRatioText, subtitleAvailable: true)
            }
            strategyMenu.addItem(item)
        }
        let customWeightsItem = NSMenuItem(title: localized("设置自定义比例…"), action: #selector(actionEditCustomWeights), keyEquivalent: "")
        customWeightsItem.target = self
        strategyMenu.addItem(customWeightsItem)

        strategyMenu.addItem(NSMenuItem.sectionHeader(title: localized("抽选方式")))
        let balCatItem = NSMenuItem(title: localized("按分类权重抽选"), action: #selector(actionToggleBalanceCat), keyEquivalent: "")
        balCatItem.target = self
        balCatItem.state = s.balanceCategories ? .on : .off
        strategyMenu.addItem(balCatItem)

        let balAuthorItem = NSMenuItem(title: localized("均衡不同作者"), action: #selector(actionToggleBalanceAuthor), keyEquivalent: "")
        balAuthorItem.target = self
        balAuthorItem.state = s.balanceAuthors ? .on : .off
        strategyMenu.addItem(balAuthorItem)

        let sqrtItem = NSMenuItem(title: localized("按作品数量适度加权"), action: #selector(actionToggleSqrtAuthor), keyEquivalent: "")
        sqrtItem.target = self
        sqrtItem.state = s.useSqrtAuthorWeight ? .on : .off
        sqrtItem.isEnabled = s.balanceAuthors
        sqrtItem.indentationLevel = 1
        sqrtItem.toolTip = localized("作品较多的作者会获得适当增加的抽选机会，权重按候选作品数量的平方根计算。")
        strategyMenu.addItem(sqrtItem)

        let seasonalItem = NSMenuItem(title: localized("应时选诗"), action: #selector(actionToggleSeasonalSelection), keyEquivalent: "")
        seasonalItem.target = self
        seasonalItem.state = s.seasonalSelection ? .on : .off
        strategyMenu.addItem(seasonalItem)

        strategyMenu.addItem(NSMenuItem.sectionHeader(title: localized("私人诗摘")))
        let revisitItem = NSMenuItem(title: localized("偶遇旧摘"), action: #selector(actionToggleRevisitExcerpts), keyEquivalent: "")
        revisitItem.target = self
        revisitItem.state = s.revisitExcerptsEnabled ? .on : .off
        AppDelegate.configureStrategySubtitle(
            revisitItem,
            text: localized("偶尔展示过去摘下的诗句，可能含私人内容"),
            subtitleAvailable: true
        )
        revisitItem.toolTip = localized("偶尔展示过去摘下的诗句，可能含私人内容。默认关闭。")
        strategyMenu.addItem(revisitItem)

        strategyMenu.addItem(.separator())
        let clearMemItem = NSMenuItem(title: localized("清空最近 300 首去重记忆"), action: #selector(actionClearDedupMemory), keyEquivalent: "")
        clearMemItem.target = self
        strategyMenu.addItem(clearMemItem)

        let strategyRoot = NSMenuItem(title: localized("轮播策略"), action: nil, keyEquivalent: "")
        strategyRoot.submenu = strategyMenu
        rotationRootMenu.addItem(strategyRoot)

        // Interval submenu
        let intervalMenu = NSMenu()
        for mins in [1.0, 3.0, 5.0, 15.0, 30.0, 60.0] {
            let item = NSMenuItem(title: localized("每 %@ 分钟", String(describing: Int(mins))), action: #selector(actionSelectInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mins
            item.state = (!s.paused && abs(s.intervalMinutes - mins) < 0.1) ? .on : .off
            intervalMenu.addItem(item)
        }
        let intervalRoot = NSMenuItem(title: localized("轮播间隔"), action: nil, keyEquivalent: "")
        intervalRoot.submenu = intervalMenu
        rotationRootMenu.addItem(intervalRoot)

        rotationRootMenu.addItem(.separator())
        let pauseItem = NSMenuItem(title: localized("暂停自动换诗"), action: #selector(actionTogglePaused), keyEquivalent: "")
        pauseItem.target = self
        pauseItem.state = s.paused ? .on : .off
        rotationRootMenu.addItem(pauseItem)

        let rotationRoot = NSMenuItem(title: localized("轮播与范围"), action: nil, keyEquivalent: "")
        rotationRoot.submenu = rotationRootMenu
        menu.addItem(rotationRoot)

        // Appearance & Typography submenu
        let styleMenu = NSMenu()

        let themeMenu = NSMenu()
        for theme in VisualTheme.allCases {
            let item = NSMenuItem(title: theme.displayName, action: #selector(actionSelectTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.rawValue
            item.state = (!s.followSystemAppearance && s.visualTheme == theme) ? .on : .off
            themeMenu.addItem(item)
        }
        themeMenu.addItem(.separator())
        let followSysItem = NSMenuItem(title: localized("跟随系统深浅色"), action: #selector(actionToggleFollowSystemAppearance), keyEquivalent: "")
        followSysItem.target = self
        followSysItem.state = s.followSystemAppearance ? .on : .off
        themeMenu.addItem(followSysItem)
        let themeRoot = NSMenuItem(title: localized("外观风格"), action: nil, keyEquivalent: "")
        themeRoot.submenu = themeMenu
        styleMenu.addItem(themeRoot)

        let fontStyleMenu = NSMenu()
        for fs in FontStyle.allCases {
            let item = NSMenuItem(title: fs.displayName, action: #selector(actionSelectFontStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = fs.rawValue
            item.state = (s.activeFontName == nil && s.fontStyle == fs) ? .on : .off
            fontStyleMenu.addItem(item)
        }
        fontStyleMenu.addItem(.separator())
        for name in ImportedFonts.shared.sortedNames() {
            let title = NSFont(name: name, size: 18)?.displayName ?? name
            let item = NSMenuItem(title: title, action: #selector(selectImportedFont(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = s.activeFontName == name ? .on : .off
            fontStyleMenu.addItem(item)
        }
        let importItem = NSMenuItem(title: localized("导入字体…"), action: #selector(importFont), keyEquivalent: "")
        importItem.target = self
        fontStyleMenu.addItem(importItem)
        if !ImportedFonts.shared.names.isEmpty {
            let openFontsItem = NSMenuItem(title: localized("打开字体文件夹"), action: #selector(actionOpenFontsFolder), keyEquivalent: "")
            openFontsItem.target = self
            fontStyleMenu.addItem(openFontsItem)
        }
        let fontStyleRoot = NSMenuItem(title: localized("字体风格"), action: nil, keyEquivalent: "")
        fontStyleRoot.submenu = fontStyleMenu
        styleMenu.addItem(fontStyleRoot)

        let sizeMenu = NSMenu()
        for sz in [15.0, 16.0, 18.0, 20.0, 22.0, 24.0] {
            let item = NSMenuItem(title: "\(Int(sz)) px", action: #selector(actionSelectFontSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sz
            item.state = (abs(s.fontSize - sz) < 0.2) ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeRoot = NSMenuItem(title: localized("字号大小"), action: nil, keyEquivalent: "")
        sizeRoot.submenu = sizeMenu
        styleMenu.addItem(sizeRoot)

        let foreignMenu = NSMenu()
        for fm in ForeignDisplayMode.allCases {
            let item = NSMenuItem(title: fm.displayName, action: #selector(actionSelectForeignMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = fm.rawValue
            item.state = (s.foreignDisplayMode == fm) ? .on : .off
            foreignMenu.addItem(item)
        }
        let foreignRoot = NSMenuItem(title: localized("外国诗显示"), action: nil, keyEquivalent: "")
        foreignRoot.submenu = foreignMenu
        styleMenu.addItem(foreignRoot)

        let longMenu = NSMenu()
        for lm in LongPoemMode.allCases {
            let item = NSMenuItem(title: lm.displayName, action: #selector(actionSelectLongMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lm.rawValue
            item.state = (s.longPoemMode == lm) ? .on : .off
            longMenu.addItem(item)
        }
        let longRoot = NSMenuItem(title: localized("长诗显示"), action: nil, keyEquivalent: "")
        longRoot.submenu = longMenu
        styleMenu.addItem(longRoot)

        let classicalLayoutMenu = NSMenu()
        for mode in ClassicalLayoutMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(actionSelectClassicalLayout(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (s.classicalLayoutMode == mode) ? .on : .off
            classicalLayoutMenu.addItem(item)
        }
        let classicalLayoutRoot = NSMenuItem(title: localized("古诗排版"), action: nil, keyEquivalent: "")
        classicalLayoutRoot.submenu = classicalLayoutMenu
        styleMenu.addItem(classicalLayoutRoot)

        styleMenu.addItem(.separator())

        let toggleItems: [(String, Bool, Selector)] = [
            (localized("极简阅读（隐藏眉标）"), s.minimalMode, #selector(actionToggleMinimalMode)),
            (localized("切换柔和淡入效果"), s.enableFadeTransition, #selector(actionToggleFadeTransition)),
            (localized("悬停与滚动时暂停轮播"), s.pauseOnHoverOrScroll, #selector(actionTogglePauseOnHover)),
            (localized("中文自适应列宽"), s.autoWidth, #selector(actionToggleAutoWidth)),
            (localized("悬停显示快捷按钮"), s.showHoverControls, #selector(actionToggleHoverControls))
        ]
        for (title, checked, sel) in toggleItems {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            styleMenu.addItem(item)
        }

        styleMenu.addItem(.separator())
        let dragInStyleItem = NSMenuItem(title: isUnlocked ? localized("锁定桌面位置") : localized("解锁拖动位置"), action: #selector(actionToggleUnlock), keyEquivalent: "")
        dragInStyleItem.target = self
        styleMenu.addItem(dragInStyleItem)

        let styleRoot = NSMenuItem(title: localized("外观与排版"), action: nil, keyEquivalent: "")
        styleRoot.submenu = styleMenu
        menu.addItem(styleRoot)

        if isUnlocked {
            let lockTopItem = NSMenuItem(title: localized("锁定桌面位置"), action: #selector(actionToggleUnlock), keyEquivalent: "")
            lockTopItem.target = self
            menu.addItem(lockTopItem)
        }

        // Consolidated Library Management submenu
        let libManageMenu = NSMenu()
        let addItem = NSMenuItem(title: localized("添加私人诗…"), action: #selector(actionAddPrivatePoem), keyEquivalent: "")
        addItem.target = self
        libManageMenu.addItem(addItem)

        let importFileItem = NSMenuItem(title: localized("从文件导入诗歌…"), action: #selector(actionImportFromFiles), keyEquivalent: "")
        importFileItem.target = self
        libManageMenu.addItem(importFileItem)

        let importClipItem = NSMenuItem(title: localized("从剪贴板导入诗歌…"), action: #selector(actionImportFromClipboard), keyEquivalent: "")
        importClipItem.target = self
        libManageMenu.addItem(importClipItem)

        if let record = ImportRecord.load(in: engine.libraryDir) {
            let undoImportItem = NSMenuItem(title: localized("撤销上次导入（%@ 首）…", String(record.ids.count)), action: #selector(actionUndoImport), keyEquivalent: "")
            undoImportItem.target = self
            libManageMenu.addItem(undoImportItem)
        }
        libManageMenu.addItem(.separator())

        let reloadItem = NSMenuItem(title: localized("重新加载诗库"), action: #selector(actionReload), keyEquivalent: "r")
        reloadItem.target = self
        libManageMenu.addItem(reloadItem)

        let openDirItem = NSMenuItem(title: localized("打开诗库文件夹"), action: #selector(actionOpenLibraryFolder), keyEquivalent: "")
        openDirItem.target = self
        libManageMenu.addItem(openDirItem)

        libManageMenu.addItem(.separator())
        let publicStatus = LibraryStore.publicLibraryBootstrapResult
        let publicStatusText = publicStatus?.status.shortDescription ?? localized("公版诗库状态未知")
        let publicItem = NSMenuItem(
            title: localized("公版诗库：%@", publicStatusText),
            action: #selector(actionShowPublicLibraryInfo),
            keyEquivalent: ""
        )
        publicItem.target = self
        if publicStatus?.status.needsAttention == true,
           let warningImage = PoementVisuals.warningSymbol(accessibilityDescription: localized("需要处理")) {
            publicItem.image = warningImage
        }
        libManageMenu.addItem(publicItem)

        if publicStatus?.status.needsAttention == true {
            let installPublicItem = NSMenuItem(
                title: localized("用内置官方公版诗库替换（先备份）…"),
                action: #selector(actionInstallBundledPublicLibrary),
                keyEquivalent: ""
            )
            installPublicItem.target = self
            libManageMenu.addItem(installPublicItem)
        }

        let hasSnapshot = (lastPreRestoreSnapshotURL != nil || LibraryStore.latestPreRestoreSnapshot(in: engine.libraryDir) != nil)
        if engine.hasPrivateBackup || hasSnapshot {
            libManageMenu.addItem(.separator())
            if engine.hasPrivateBackup {
                let restoreMenuItem = NSMenuItem(title: localized("恢复最近私人库备份…"), action: #selector(actionRestorePrivateBackup), keyEquivalent: "")
                restoreMenuItem.target = self
                libManageMenu.addItem(restoreMenuItem)
            }
            if hasSnapshot {
                let undoRestoreItem = NSMenuItem(title: localized("撤销上次备份恢复…"), action: #selector(actionUndoRestore), keyEquivalent: "")
                undoRestoreItem.target = self
                libManageMenu.addItem(undoRestoreItem)
            }
        }
        let libManageRoot = NSMenuItem(title: localized("诗库管理"), action: nil, keyEquivalent: "")
        libManageRoot.submenu = libManageMenu
        menu.addItem(libManageRoot)

        let languageMenu = NSMenu()
        languageMenu.autoenablesItems = false
        let selectedLanguage = InterfaceLanguage.selection
        let languageOptions: [(InterfaceLanguageOption, String)] = [
            (.system, localized("跟随系统")),
            (.simplifiedChinese, localized("简体中文")),
            (.english, localized("English"))
        ]
        for (option, title) in languageOptions {
            let item = NSMenuItem(title: title, action: #selector(actionSelectInterfaceLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = selectedLanguage == option ? .on : .off
            languageMenu.addItem(item)
        }
        let languageRoot = NSMenuItem(title: localized("界面语言"), action: nil, keyEquivalent: "")
        languageRoot.submenu = languageMenu
        menu.addItem(languageRoot)

        menu.addItem(.separator())

        let launchItem = NSMenuItem(title: localized("开机自动启动"), action: #selector(actionToggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        let hasLaunch = FileManager.default.fileExists(atPath: launchAgentURL.path)
            || FileManager.default.fileExists(atPath: legacyLaunchAgentURL.path)
        launchItem.state = hasLaunch ? .on : .off
        menu.addItem(launchItem)

        let aboutItem = NSMenuItem(title: localized("关于 Poement"), action: #selector(actionShowAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: localized("退出「片刻 · 诗」"), action: #selector(actionQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    static func configureStrategySubtitle(_ item: NSMenuItem, text: String, subtitleAvailable: Bool) {
        item.toolTip = text
        if subtitleAvailable, #available(macOS 14.4, *) {
            item.subtitle = text
        }
    }

    func buildDesktopContextMenu(for poem: NormalizedPoem?) -> NSMenu? {
        let menu = NSMenu()
        if let excerpt = engine.currentExcerpt {
            let header = NSMenuItem(
                title: localized("私人诗摘 ·《%@》", excerpt.title),
                action: nil,
                keyEquivalent: ""
            )
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(desktopMenuItem(localized("复制摘录"), action: #selector(actionDesktopCopy), key: nil))
            let go = desktopMenuItem(localized("回到原诗"), action: #selector(actionDesktopGoToExcerptSource), key: nil)
            go.isEnabled = engine.excerptSourcePoem(for: excerpt) != nil
            menu.addItem(go)
            menu.addItem(.separator())
            menu.addItem(desktopMenuItem(localized("打开诗库…"), action: #selector(actionDesktopOpenBrowser), key: nil))
            return menu
        }

        guard let poem else {
            menu.addItem(desktopMenuItem(localized("打开诗库…"), action: #selector(actionDesktopOpenBrowser), key: nil))
            return menu
        }

        let fMode = poem.effectiveForeignMode(settings: engine.settings)
        let header = NSMenuItem(
            title: localized("《%@》 · %@", poem.localizedTitle(readingMode: engine.settings.readingMode, foreignMode: fMode), poem.localizedAuthor(readingMode: engine.settings.readingMode, foreignMode: fMode)),
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)

        let fav = desktopMenuItem(
            engine.isFavorite(poem) ? localized("取消收藏") : localized("收藏此诗"),
            action: #selector(actionDesktopFavorite),
            key: poem.key
        )
        menu.addItem(fav)

        let excluded = desktopMenuItem(
            engine.isExcluded(poem) ? localized("恢复轮播") : localized("不再轮播"),
            action: #selector(actionDesktopToggleExclude),
            key: poem.key
        )
        menu.addItem(excluded)

        let hidden = desktopMenuItem(
            engine.isHidden(poem) ? localized("恢复显示") : localized("隐藏此诗"),
            action: #selector(actionDesktopToggleHide),
            key: poem.key
        )
        menu.addItem(hidden)

        menu.addItem(.separator())
        menu.addItem(desktopMenuItem(localized("复制全文"), action: #selector(actionDesktopCopy), key: nil))
        menu.addItem(desktopMenuItem(localized("展开全文阅读"), action: #selector(actionDesktopOpenReader), key: nil))
        menu.addItem(desktopMenuItem(localized("打开诗库…"), action: #selector(actionDesktopOpenBrowser), key: nil))
        return menu
    }

    private func desktopMenuItem(_ title: String, action: Selector, key: String?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = key
        return item
    }

    @objc private func actionDesktopFavorite(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let poem = engine.poemsByKey[key] else { return }
        _ = engine.setFavorite(poem, isFavorite: !engine.isFavorite(poem))
    }

    @objc private func actionDesktopToggleExclude(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let poem = engine.poemsByKey[key] else { return }
        _ = engine.setExcluded([poem], isExcluded: !engine.isExcluded(poem))
    }

    @objc private func actionDesktopToggleHide(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let poem = engine.poemsByKey[key] else { return }
        _ = engine.setHidden([poem], isHidden: !engine.isHidden(poem))
    }

    @objc private func actionDesktopCopy() { copyCurrentPoem() }
    @objc private func actionDesktopOpenReader() { openFullReaderForCurrentPoem() }
    @objc private func actionDesktopOpenBrowser() { ensureLibraryBrowser().present() }
    @objc private func actionDesktopGoToExcerptSource() { actionGoToExcerptSource() }

    private func copyPoem(_ poem: NormalizedPoem) {
        let s = engine.settings
        let fMode = poem.effectiveForeignMode(settings: s)
        let text = poem.copyableText(readingMode: s.readingMode, showTranslation: s.showTranslation, foreignMode: fMode)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private func copyCurrentPoem() {
        if let excerpt = engine.currentExcerpt {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(excerpt.text, forType: .string)
            return
        }
        guard let cur = engine.currentPoem else { return }
        copyPoem(cur)
    }

    private func openFullReaderForCurrentPoem() {
        guard engine.currentExcerpt == nil else {
            showWarningAlert(
                title: localized("当前是私人诗摘"),
                message: localized("旧摘可在桌面卡片中完整滚动阅读；请先切换回正常诗卡，再展开整首原诗。")
            )
            return
        }
        guard let cur = engine.currentPoem else { return }
        if fullReaderPanel == nil {
            let panel = FullPoemReaderPanel()
            panel.onToggleFavorite = { [weak self] poem in
                guard let self else { return false }
                let nextFav = !self.engine.isFavorite(poem)
                switch self.engine.setFavorite(poem, isFavorite: nextFav) {
                case .success(let val): return val
                case .failure: return self.engine.isFavorite(poem)
                }
            }
            panel.onCopy = { [weak self] poem in
                self?.copyPoem(poem)
            }
            panel.onViewAuthor = { [weak self] author, poemKey in
                self?.ensureLibraryBrowser().openAuthor(author, selectPoemKey: poemKey)
            }
            panel.onVisibilityChanged = { [weak self] visible in
                self?.engine.setReaderOpen(visible)
            }
            panel.onExtractExcerpt = { [weak self] poem, text, type in
                guard let self else { return .failure(ExcerptStoreError.invalidSource) }
                return self.engine.addExcerpt(
                    poem: poem,
                    selectedText: text,
                    textType: type,
                    settings: self.engine.settings
                )
            }
            fullReaderPanel = panel
        }
        fullReaderPanel?.showPoem(cur, isFavorite: engine.isFavorite(cur), settings: engine.settings)
    }

    private func ensureLibraryBrowser() -> LibraryBrowserWindowController {
        if let existing = libraryBrowser {
            return existing
        }
        let browser = LibraryBrowserWindowController(engine: engine)
        browser.onAddPrivatePoem = { [weak self] in
            self?.actionAddPrivatePoem()
        }
        browser.onShowOnDesktop = { [weak self] poem in
            self?.engine.showSpecificPoem(poem)
        }
        browser.onRotateAuthor = { [weak self] author in
            self?.engine.updateSettings { s in
                s.pinnedAuthor = author
                s.scope = .author
            }
        }
        browser.onToggleFavorite = { [weak self] poem in
            guard let self else { return false }
            let nextFav = !self.engine.isFavorite(poem)
            switch self.engine.setFavorite(poem, isFavorite: nextFav) {
            case .success(let val): return val
            case .failure: return self.engine.isFavorite(poem)
            }
        }
        browser.onCopyPoem = { [weak self] poem in
            self?.copyPoem(poem)
        }
        browser.onExtractExcerpt = { [weak self] poem, text, type in
            guard let self else { return .failure(ExcerptStoreError.invalidSource) }
            return self.engine.addExcerpt(
                poem: poem,
                selectedText: text,
                textType: type,
                settings: self.engine.settings
            )
        }
        libraryBrowser = browser
        return browser
    }

    private func showWarningAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: localized("确定"))
        alert.runModal()
    }

    @objc private func actionNext() { engine.next(isManual: true) }
    @objc private func actionPrevious() { engine.previous() }
    @objc private func actionToggleFavorite() {
        guard engine.currentExcerpt == nil else { return }
        _ = engine.toggleFavoriteCurrent()
    }
    @objc private func actionCopy() { copyCurrentPoem() }
    @objc private func actionOpenFullReader() { openFullReaderForCurrentPoem() }
    @objc private func actionOpenLibraryBrowser() { ensureLibraryBrowser().present() }

    @objc private func actionPinMinutes(_ sender: NSMenuItem) {
        guard engine.currentExcerpt == nil else { return }
        engine.pinCurrentPoem(.minutes(sender.tag))
    }
    @objc private func actionPinToday() {
        guard engine.currentExcerpt == nil else { return }
        engine.pinCurrentPoem(.untilEndOfToday)
    }
    @objc private func actionPinManual() {
        guard engine.currentExcerpt == nil else { return }
        engine.pinCurrentPoem(.untilManual)
    }
    @objc private func actionUnpin() {
        engine.clearPin(save: true)
        engine.onPoemChanged?(engine.currentPoem, engine.warnings, false)
    }

    @objc private func actionSelectScope(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let scope = PoemScope(rawValue: raw) else { return }
        engine.updateSettings { s in
            s.scope = scope
            if scope != .author {
                s.pinnedAuthor = nil
            }
        }
    }

    @objc private func actionSelectWeightMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let wm = CategoryWeightMode(rawValue: raw) else { return }
        engine.updateSettings { $0.categoryWeightMode = wm }
    }

    @objc private func actionEditCustomWeights() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = localized("自定义四类诗歌轮播比例")
        alert.informativeText = localized("请输入各分类的相对权重（支持任意正数，设为 0 则不参与随机抽取）：")
        alert.addButton(withTitle: localized("保存并启用"))
        alert.addButton(withTitle: localized("取消"))

        let grid = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 112))
        let w = engine.settings.categoryWeights
        let rows: [(String, Double)] = [
            (localized("古典诗词"), w.classical),
            (localized("近现代公版"), w.modernChinese),
            (localized("私人现当代"), w.privateModern),
            (localized("外国诗歌"), w.foreign)
        ]
        var fields: [NSTextField] = []
        for (idx, item) in rows.enumerated() {
            let y = CGFloat(84 - idx * 28)
            let lbl = NSTextField(labelWithString: item.0)
            lbl.frame = NSRect(x: 0, y: y + 2, width: 110, height: 18)
            grid.addSubview(lbl)
            let tf = NSTextField(string: String(Int(item.1)))
            tf.frame = NSRect(x: 120, y: y, width: 150, height: 22)
            grid.addSubview(tf)
            fields.append(tf)
        }
        alert.accessoryView = grid

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let nums = fields.map { max(0.0, Double($0.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0.0) }
        guard nums.reduce(0, +) > 0 else {
            showWarningAlert(title: localized("无效比例"), message: localized("至少需要一个分类权重大于 0。"))
            return
        }
        engine.updateSettings { s in
            s.categoryWeights = CategoryWeights(
                classical: nums[0],
                modernChinese: nums[1],
                privateModern: nums[2],
                foreign: nums[3]
            )
            s.categoryWeightMode = .custom
            s.balanceCategories = true
        }
    }

    @objc private func actionSelectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let theme = VisualTheme(rawValue: raw) else { return }
        engine.updateSettings { s in
            s.followSystemAppearance = false
            s.visualTheme = theme
            if theme.isDarkTheme {
                s.darkTheme = theme
            } else {
                s.lightTheme = theme
            }
        }
    }

    @objc private func actionToggleFollowSystemAppearance() {
        engine.updateSettings { s in
            s.followSystemAppearance.toggle()
            if s.followSystemAppearance && !s.visualTheme.isDarkTheme {
                s.lightTheme = s.visualTheme
            }
        }
    }

    @objc private func actionSelectFontStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let fs = FontStyle(rawValue: raw) else { return }
        applyFont(nil, builtIn: fs)
    }

    private func refreshOpenReadingWindows() {
        fullReaderPanel?.refreshTypography(engine.settings, favorite: engine.isFavorite)
        libraryBrowser?.refreshData(preserveSelection: true)
    }

    private func applyFont(_ name: String?, builtIn: FontStyle? = nil) {
        engine.updateSettings {
            $0.importedFontName = name
            if let builtIn { $0.fontStyle = builtIn }
        }
        refreshOpenReadingWindows()
    }

    @objc private func selectImportedFont(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        applyFont(name)
    }

    @objc private func actionOpenFontsFolder() {
        let dir = ImportedFonts.shared.directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func importFont() {
        let panel = NSOpenPanel()
        panel.title = localized("导入字体…")
        panel.message = localized("仅供 Poement 使用，支持 TTF、OTF、TTC 和 OTC。")
        panel.allowedContentTypes = ImportedFonts.extensions.compactMap { UTType(filenameExtension: $0) }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            applyFont(try ImportedFonts.shared.add(url))
        } catch {
            showWarningAlert(title: localized("字体导入失败"), message: error.localizedDescription)
        }
    }

    @objc private func actionSelectFontSize(_ sender: NSMenuItem) {
        guard let sz = sender.representedObject as? Double else { return }
        engine.updateSettings { s in
            s.fontSize = sz
            s.titleFontSize = sz + 2.0
        }
        refreshOpenReadingWindows()
    }

    @objc private func actionSelectForeignMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let fm = ForeignDisplayMode(rawValue: raw) else { return }
        engine.updateSettings({ s in
            s.foreignDisplayMode = fm
            s.readingMode = (fm == .originalOnly) ? "original" : "zh-first"
            s.showTranslation = (fm != .originalOnly)
        }, advanceIfOutOfScope: true)
        refreshOpenReadingWindows()
    }

    @objc private func actionSelectLongMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let lm = LongPoemMode(rawValue: raw) else { return }
        engine.updateSettings { $0.longPoemMode = lm }
    }

    @objc private func actionSelectInterval(_ sender: NSMenuItem) {
        guard let mins = sender.representedObject as? Double else { return }
        engine.updateSettings { s in
            s.intervalMinutes = mins
            s.paused = false
        }
    }

    @objc private func actionTogglePaused() {
        engine.updateSettings { $0.paused.toggle() }
    }

    @objc private func actionToggleBalanceCat() {
        engine.updateSettings { $0.balanceCategories.toggle() }
    }

    @objc private func actionToggleBalanceAuthor() {
        engine.updateSettings { $0.balanceAuthors.toggle() }
    }

    @objc private func actionToggleSqrtAuthor() {
        engine.updateSettings { $0.useSqrtAuthorWeight.toggle() }
    }

    @objc private func actionToggleSeasonalSelection() {
        engine.updateSettings { $0.seasonalSelection.toggle() }
    }

    @objc private func actionToggleRevisitExcerpts() {
        engine.updateSettings { $0.revisitExcerptsEnabled.toggle() }
    }

    @objc private func actionSelectInterfaceLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = InterfaceLanguageOption(rawValue: raw) else { return }
        InterfaceLanguage.setSelection(option)
        if InterfaceLanguage.preferredLanguageCode != InterfaceLanguage.activeLanguageCode {
            showInterfaceLanguageRestartPrompt()
        }
    }

    private func showInterfaceLanguageRestartPrompt() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = localized("重新启动 Poement 以应用语言")
        alert.informativeText = localized("界面语言将在下次启动时生效。你可以继续使用当前窗口，稍后手动重新打开 Poement。")
        alert.addButton(withTitle: localized("稍后重启"))
        #if POEMENT_SELF_TESTS
        testingLanguageRestartPromptObserver?(alert)
        if testingSuppressLanguageRestartPrompt { return }
        #endif
        NSApp.activate(ignoringOtherApps: true)
        _ = alert.runModal()
    }

    @objc private func actionGoToExcerptSource() {
        guard let excerpt = engine.currentExcerpt else { return }
        guard let poem = engine.excerptSourcePoem(for: excerpt) else {
            showWarningAlert(
                title: localized("原诗暂不可用"),
                message: localized("这首原诗已被删除或不再位于当前诗库中；摘录本身仍保留。")
            )
            return
        }
        if engine.isHidden(poem) {
            ensureLibraryBrowser().openManagement(.hidden, selectPoemKey: poem.key)
            return
        }
        engine.showSpecificPoem(poem)
    }

    @objc private func actionClearDedupMemory() {
        engine.clearDedupMemory()
    }

    @objc private func actionSelectClassicalLayout(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = ClassicalLayoutMode(rawValue: raw) else { return }
        engine.updateSettings { s in
            s.classicalLayoutMode = mode
            s.classicalCentered = (mode == .centered)
        }
        refreshOpenReadingWindows()
    }

    @objc private func actionToggleMinimalMode() {
        engine.updateSettings { $0.minimalMode.toggle() }
    }

    @objc private func actionToggleFadeTransition() {
        engine.updateSettings { $0.enableFadeTransition.toggle() }
    }

    @objc private func actionTogglePauseOnHover() {
        engine.updateSettings { $0.pauseOnHoverOrScroll.toggle() }
    }

    @objc private func actionToggleAutoWidth() {
        engine.updateSettings { $0.autoWidth.toggle() }
    }

    @objc private func actionToggleHoverControls() {
        engine.updateSettings { $0.showHoverControls.toggle() }
    }

    @objc private func actionToggleUnlock() {
        isUnlocked.toggle()
        window.setUnlocked(isUnlocked)
    }

    @objc private func actionAddPrivatePoem() {
        if addPanel == nil {
            let panel = AddPoemPanel()
            panel.onSave = { [weak self] title, author, era, text in
                guard let self else { return .success(()) }
                do {
                    let added = try LibraryStore.appendPrivatePoem(
                        title: title,
                        author: author,
                        era: era,
                        text: text,
                        in: self.engine.libraryDir
                    )
                    self.engine.reloadLibraries(advanceIfNeeded: false)
                    self.engine.showSpecificPoem(added)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }
            addPanel = panel
        }
        addPanel?.present()
    }

    @objc private func actionReload() {
        engine.reloadLibraries(advanceIfNeeded: false)
    }

    @objc private func actionShowPublicLibraryInfo() {
        let alert = NSAlert()
        alert.messageText = localized("公版诗库")
        if let result = LibraryStore.publicLibraryBootstrapResult {
            alert.informativeText = PublicLibraryManager.describe(result: result)
        } else {
            alert.informativeText = localized("尚未初始化公版诗库。")
        }
        alert.addButton(withTitle: localized("好"))
        alert.addButton(withTitle: localized("打开诗库文件夹"))
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(engine.libraryDir)
        }
    }

    @objc private func actionInstallBundledPublicLibrary() {
        let alert = NSAlert()
        alert.messageText = localized("用内置官方公版诗库替换？")
        alert.informativeText = localized("当前公版诗库会先完整备份到 public-library-backups，然后用应用内置的公版诗库替换。私人诗库、收藏、阅读历史和设置不会改动。")
        alert.addButton(withTitle: localized("替换并备份"))
        alert.addButton(withTitle: localized("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let result = PublicLibraryManager.installBundledLibrary(force: true)
        LibraryStore.publicLibraryBootstrapResult = result
        engine.reloadLibraries(advanceIfNeeded: false)

        let info = NSAlert()
        info.messageText = result.status.shortDescription
        info.informativeText = PublicLibraryManager.describe(result: result)
        info.addButton(withTitle: localized("好"))
        info.runModal()
    }

    @objc private func actionImportFromFiles() {
        let panel = NSOpenPanel()
        panel.title = localized("从文件导入诗歌…")
        panel.message = localized("支持 JSON、TXT 与 Markdown，可多选。导入前会先预览并去重。")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        var allowedTypes: [UTType] = [.json, .plainText]
        for ext in PoemImporter.supportedExtensions {
            if let ut = UTType(filenameExtension: ext), !allowedTypes.contains(ut) {
                allowedTypes.append(ut)
            }
        }
        panel.allowedContentTypes = allowedTypes
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var drafts: [ImportDraft] = []
        var warnings: [String] = []
        for url in panel.urls {
            do {
                drafts.append(contentsOf: try PoemImporter.parseFile(url))
            } catch {
                warnings.append(error.localizedDescription)
            }
        }
        let name = panel.urls.count == 1 ? panel.urls[0].lastPathComponent : localized("%@ 个文件", String(panel.urls.count))
        guard !drafts.isEmpty else {
            showWarningAlert(title: localized("没有可导入的诗歌"), message: warnings.joined(separator: "\n"))
            return
        }
        presentImportPreview(drafts: drafts, sourceName: name, warnings: warnings)
    }

    @objc private func actionImportFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let drafts = text.isEmpty ? [] : PoemImporter.parse(text: text, sourceName: localized("剪贴板"))
        guard !drafts.isEmpty else {
            showWarningAlert(
                title: localized("剪贴板中没有识别到诗歌"),
                message: localized("请复制文本或 JSON。每首诗第一行为诗名、第二行为作者，多首之间用 --- 或两个空行分隔。")
            )
            return
        }
        presentImportPreview(drafts: drafts, sourceName: localized("剪贴板"), warnings: [])
    }

    private func presentImportPreview(drafts: [ImportDraft], sourceName: String, warnings: [String]) {
        if importPanel == nil {
            let panel = ImportPreviewWindow()
            panel.onImport = { [weak self] chosen, source in
                guard let self else { return .success(0) }
                do {
                    let result = try LibraryStore.appendPrivatePoems(
                        chosen.map(PoemImporter.privateDraft(from:)),
                        idPrefix: PoemImporter.batchIDPrefix(),
                        in: self.engine.libraryDir
                    )
                    let count = String(result.added.count)
                    let message: String
                    do {
                        try ImportRecord(date: Date(), source: source, ids: result.added.map(\.id)).save(in: self.engine.libraryDir)
                        message = localized("已导入 %@ 首到私人诗库。可在「诗库管理」中撤销本次导入。", count)
                    } catch {
                        message = localized("已导入 %@ 首，但无法保存撤销记录。请勿重复导入。「撤销上次导入」可能仍指向之前的批次。", count)
                    }
                    self.engine.reloadLibraries(advanceIfNeeded: false)
                    if let first = result.added.first {
                        self.engine.showSpecificPoem(first)
                    }
                    self.libraryBrowser?.refreshData(preserveSelection: true)
                    self.showWarningAlert(
                        title: localized("导入完成"),
                        message: message
                    )
                    return .success(result.added.count)
                } catch {
                    return .failure(error)
                }
            }
            importPanel = panel
        }
        importPanel?.present(drafts: drafts, sourceName: sourceName, warnings: warnings) { [weak self] in
            guard let self else { return [] }
            return self.engine.publicPoems + self.engine.privatePoems
        }
    }

    @objc private func actionUndoImport() {
        let dir = engine.libraryDir
        guard let record = ImportRecord.load(in: dir) else {
            showWarningAlert(title: localized("没有可撤销的导入"), message: localized("未找到上次导入记录。"))
            return
        }
        let ids = Set(record.ids)
        let present = engine.privatePoems.filter { ids.contains($0.id) }.count
        let fmt = DateFormatter()
        fmt.dateStyle = .medium
        fmt.timeStyle = .short
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = localized("撤销上次导入")
        alert.informativeText = localized("来源：%@\n时间：%@\n将从私人诗库移除本次导入的 %@ 首（导入后另行添加的诗不受影响）。\n\n移除前会自动备份当前诗库。", record.source, fmt.string(from: record.date), String(present))
        alert.addButton(withTitle: localized("撤销导入"))
        alert.addButton(withTitle: localized("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let removed = try LibraryStore.removePrivatePoems(ids: ids, in: dir)
            let keys = Set(ids.map { "private:\($0)" })
            if case .failure(let error) = engine.detachExcerptsForPrivateRemoval(poemKeys: keys) {
                showWarningAlert(title: localized("诗摘来源关联保存失败"), message: error.localizedDescription)
            }
            ImportRecord.clear(in: dir)
            engine.reloadLibraries(advanceIfNeeded: true)
            libraryBrowser?.refreshData(preserveSelection: false)
            showWarningAlert(title: localized("已撤销导入"), message: localized("已移除 %@ 首。", String(removed)))
        } catch {
            showWarningAlert(title: localized("撤销失败"), message: error.localizedDescription)
        }
    }

    @objc private func actionOpenLibraryFolder() {
        NSWorkspace.shared.open(engine.libraryDir)
    }

    @objc private func actionRestorePrivateBackup() {
        guard let backup = LibraryStore.latestPrivateBackup(in: engine.libraryDir) else {
            showWarningAlert(title: localized("未找到备份"), message: localized("当前诗库目录下没有可恢复的私人诗库备份。"))
            return
        }
        let currentCount = engine.privatePoems.count
        let backupCount: Int
        do {
            backupCount = try LibraryStore.loadLibrary(from: backup, origin: .privateLib).count
        } catch {
            showWarningAlert(title: localized("备份文件损坏"), message: localized("%@ 校验失败：%@", String(describing: backup.lastPathComponent), String(describing: error.localizedDescription)))
            return
        }
        let delta = backupCount - currentCount
        let deltaDesc = delta == 0 ? localized("数量无变化") : (delta < 0 ? localized("预计减少 %@ 首", String(describing: -delta)) : localized("预计增加 %@ 首", String(describing: delta)))

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = localized("恢复私人诗库")
        alert.informativeText = localized("当前诗库：%@ 首\n备份诗库：%@ 首（%@）\n备份文件：%@\n\n恢复前将自动保存当前版本快照，可在菜单栏撤销恢复。", String(describing: currentCount), String(describing: backupCount), String(describing: deltaDesc), String(describing: backup.lastPathComponent))
        alert.addButton(withTitle: localized("恢复"))
        alert.addButton(withTitle: localized("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let result = try LibraryStore.restorePrivateBackup(from: backup, in: engine.libraryDir)
            lastPreRestoreSnapshotURL = result.preRestoreSnapshot
            engine.reloadLibraries(advanceIfNeeded: false)
            showWarningAlert(title: localized("恢复成功"), message: localized("已恢复 %@ 首私人诗歌。", String(describing: result.restoredCount)))
        } catch {
            showWarningAlert(title: localized("恢复失败"), message: error.localizedDescription)
        }
    }

    @objc private func actionUndoRestore() {
        guard let snap = lastPreRestoreSnapshotURL ?? LibraryStore.latestPreRestoreSnapshot(in: engine.libraryDir) else {
            showWarningAlert(title: localized("未找到恢复前快照"), message: localized("没有可撤销的恢复前快照。"))
            return
        }
        do {
            let result = try LibraryStore.restorePrivateBackup(from: snap, in: engine.libraryDir)
            lastPreRestoreSnapshotURL = nil
            engine.reloadLibraries(advanceIfNeeded: false)
            showWarningAlert(title: localized("已撤销恢复"), message: localized("已回到恢复前状态（%@ 首）。", String(describing: result.restoredCount)))
        } catch {
            showWarningAlert(title: localized("撤销失败"), message: error.localizedDescription)
        }
    }

    private func runLaunchctl(_ args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    @objc private func actionToggleLaunchAtLogin() {
        let fm = FileManager.default
        let uid = getuid()
        let exists = fm.fileExists(atPath: launchAgentURL.path) || fm.fileExists(atPath: legacyLaunchAgentURL.path)
        if exists {
            runLaunchctl(["bootout", "gui/\(uid)/\(launchAgentLabel)"])
            runLaunchctl(["bootout", "gui/\(uid)/com.panda.piankeshi"])
            try? fm.removeItem(at: launchAgentURL)
            try? fm.removeItem(at: legacyLaunchAgentURL)
        } else {
            runLaunchctl(["bootout", "gui/\(uid)/com.panda.piankeshi"])
            try? fm.removeItem(at: legacyLaunchAgentURL)
            guard let execPath = Bundle.main.executablePath else { return }
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            do {
                try fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: launchAgentURL, options: .atomic)
                runLaunchctl(["bootstrap", "gui/\(uid)", launchAgentURL.path])
            } catch {
                NSLog("Poement LaunchAgent error: %@", error.localizedDescription)
            }
        }
    }

    private func openExternalURL(_ url: URL) {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "github.com" || host.hasSuffix(".github.com") || host == "objects.githubusercontent.com" else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func actionShowAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Poement · 片刻 · 诗"
        alert.informativeText = localized(
            "版本 %@\nA poem. A moment.\n\n© 2026 Poement Contributors · MIT License\n\nPoement 仅在您主动检查更新时访问 GitHub。",
            UpdateChecker.currentVersion()
        )
        alert.addButton(withTitle: localized("检查更新…"))
        alert.addButton(withTitle: localized("安装与更新说明"))
        alert.addButton(withTitle: localized("GitHub 仓库"))
        alert.addButton(withTitle: localized("关闭"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            actionCheckForUpdates()
        case .alertSecondButtonReturn:
            openExternalURL(UpdateChecker.installGuideURL)
        case .alertThirdButtonReturn:
            openExternalURL(UpdateChecker.repositoryURL)
        default:
            break
        }
    }

    @objc private func actionCheckForUpdates() {
        guard updateProgressPanel == nil else { return }
        let hud = UpdateProgressPanel()
        updateProgressPanel = hud
        hud.present()
        let started = Date()
        UpdateChecker.fetchLatest { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                let finish = { [weak self] in
                    guard let self else { return }
                    hud.dismiss()
                    self.updateProgressPanel = nil
                    self.presentUpdateResult(result)
                }
                let elapsed = Date().timeIntervalSince(started)
                if elapsed < 0.55 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + (0.55 - elapsed), execute: finish)
                } else {
                    finish()
                }
            }
        }
    }

    private func presentUpdateResult(_ result: Result<UpdateRelease, Error>) {
        switch result {
        case .failure(let error):
            showWarningAlert(title: localized("检查更新失败"), message: error.localizedDescription)
        case .success(let release):
            let current = UpdateChecker.currentVersion()
            guard UpdateChecker.isNewer(release.version, than: current) else {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = localized("已是最新版本")
                alert.informativeText = localized("当前版本 %@ 已是最新版本。\n\nPoement 仅在您主动检查时访问 GitHub。", current)
                alert.addButton(withTitle: localized("好"))
                alert.runModal()
                return
            }

            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = localized("发现新版本 %@", release.version)
            var info = localized("当前版本 %@，最新版本 %@。", current, release.version)
            info += "\n\n" + localized("下载完成后，打开 DMG 并将 Poement 拖入「应用程序」。")
            alert.informativeText = info

            if let download = release.downloadURL {
                alert.addButton(withTitle: localized("下载 DMG"))
                alert.addButton(withTitle: localized("稍后"))
                if alert.runModal() == .alertFirstButtonReturn {
                    openExternalURL(download)
                }
            } else {
                alert.addButton(withTitle: localized("查看发布页"))
                alert.addButton(withTitle: localized("稍后"))
                if alert.runModal() == .alertFirstButtonReturn {
                    openExternalURL(release.htmlURL)
                }
            }
        }
    }

    @objc private func actionQuit() {
        NSApp.terminate(nil)
    }
}
