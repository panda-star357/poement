import UniformTypeIdentifiers
import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine: RotationEngine
    private let window = DesktopPoemWindow()
    private var addPanel: AddPoemPanel?
    private var importPanel: ImportPreviewWindow?
    private var fullReaderPanel: FullPoemReaderPanel?
    private var libraryBrowser: LibraryBrowserWindowController?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var isUnlocked = false
    private var lastPreRestoreSnapshotURL: URL?
    private var updateProgressPanel: UpdateProgressPanel?

    private var launchAgentLabel: String {
        Bundle.main.bundleIdentifier ?? "com.piankeshi.desktop"
    }
    private var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }
    private var legacyLaunchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/com.panda.piankeshi.plist")
    }

    override init() {
        LibraryStore.bootstrapLibraryIfNeeded()
        let settings = LibraryStore.loadSettings(seedOnly: false)
        self.engine = RotationEngine(settings: settings, persistChanges: true)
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

        engine.onPoemChanged = { [weak self] poem, warnings, isNewPoem in
            guard let self else { return }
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

        engine.onSaveError = { [weak self] msg in
            self?.showWarningAlert(title: localized("保存失败"), message: msg)
        }

        engine.onLibraryReloaded = { [weak self] in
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
        let poolCount = engine.filteredPool().count
        let fMode = cur?.effectiveForeignMode(settings: s) ?? s.foreignDisplayMode

        if !engine.warnings.isEmpty {
            for warn in engine.warnings {
                let wItem = NSMenuItem(title: "⚠ \(warn)", action: nil, keyEquivalent: "")
                wItem.isEnabled = false
                menu.addItem(wItem)
            }
            if engine.hasPrivateBackup {
                let restoreItem = NSMenuItem(title: localized("恢复最近私人库备份…"), action: #selector(actionRestorePrivateBackup), keyEquivalent: "")
                restoreItem.target = self
                menu.addItem(restoreItem)
            }
            menu.addItem(.separator())
        }

        if let cur {
            let titleText = cur.localizedTitle(readingMode: s.readingMode, foreignMode: fMode)
            let authorText = cur.localizedAuthor(readingMode: s.readingMode, foreignMode: fMode)
            let headerItem = NSMenuItem(title: localized("《%@》 · %@", String(describing: titleText), String(describing: authorText)), action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)
        }

        if let pinNote = engine.pinStatusText {
            let pinInfo = NSMenuItem(title: "📌 \(pinNote)", action: nil, keyEquivalent: "")
            pinInfo.isEnabled = false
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
        favItem.isEnabled = (cur != nil)
        menu.addItem(favItem)

        let copyItem = NSMenuItem(title: localized("复制全文"), action: #selector(actionCopy), keyEquivalent: "c")
        copyItem.target = self
        copyItem.isEnabled = (cur != nil)
        menu.addItem(copyItem)

        let readerItem = NSMenuItem(title: localized("展开全文阅读"), action: #selector(actionOpenFullReader), keyEquivalent: "")
        readerItem.target = self
        readerItem.isEnabled = (cur != nil)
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
        pinRoot.isEnabled = (cur != nil)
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
        for wm in CategoryWeightMode.allCases {
            let item = NSMenuItem(title: wm.displayName, action: #selector(actionSelectWeightMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = wm.rawValue
            item.state = (s.categoryWeightMode == wm) ? .on : .off
            strategyMenu.addItem(item)
        }
        let customWeightsItem = NSMenuItem(title: localized("设置自定义分类比例…"), action: #selector(actionEditCustomWeights), keyEquivalent: "")
        customWeightsItem.target = self
        strategyMenu.addItem(customWeightsItem)
        strategyMenu.addItem(.separator())

        let balCatItem = NSMenuItem(title: localized("按分类权重抽选"), action: #selector(actionToggleBalanceCat), keyEquivalent: "")
        balCatItem.target = self
        balCatItem.state = s.balanceCategories ? .on : .off
        strategyMenu.addItem(balCatItem)

        let balAuthorItem = NSMenuItem(title: localized("作者均衡抽选"), action: #selector(actionToggleBalanceAuthor), keyEquivalent: "")
        balAuthorItem.target = self
        balAuthorItem.state = s.balanceAuthors ? .on : .off
        strategyMenu.addItem(balAuthorItem)

        let sqrtItem = NSMenuItem(title: localized("作者按作品数平方根（√N）加权"), action: #selector(actionToggleSqrtAuthor), keyEquivalent: "")
        sqrtItem.target = self
        sqrtItem.state = s.useSqrtAuthorWeight ? .on : .off
        sqrtItem.isEnabled = s.balanceAuthors
        strategyMenu.addItem(sqrtItem)

        let seasonalItem = NSMenuItem(title: localized("应时选诗"), action: #selector(actionToggleSeasonalSelection), keyEquivalent: "")
        seasonalItem.target = self
        seasonalItem.state = s.seasonalSelection ? .on : .off
        strategyMenu.addItem(seasonalItem)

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

    private func copyPoem(_ poem: NormalizedPoem) {
        let s = engine.settings
        let fMode = poem.effectiveForeignMode(settings: s)
        let text = poem.copyableText(readingMode: s.readingMode, showTranslation: s.showTranslation, foreignMode: fMode)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private func copyCurrentPoem() {
        guard let cur = engine.currentPoem else { return }
        copyPoem(cur)
    }

    private func openFullReaderForCurrentPoem() {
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
    @objc private func actionToggleFavorite() { _ = engine.toggleFavoriteCurrent() }
    @objc private func actionCopy() { copyCurrentPoem() }
    @objc private func actionOpenFullReader() { openFullReaderForCurrentPoem() }
    @objc private func actionOpenLibraryBrowser() { ensureLibraryBrowser().present() }

    @objc private func actionPinMinutes(_ sender: NSMenuItem) {
        engine.pinCurrentPoem(.minutes(sender.tag))
    }
    @objc private func actionPinToday() {
        engine.pinCurrentPoem(.untilEndOfToday)
    }
    @objc private func actionPinManual() {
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
                    try? ImportRecord(date: Date(), source: source, ids: result.added.map(\.id)).save(in: self.engine.libraryDir)
                    self.engine.reloadLibraries(advanceIfNeeded: false)
                    if let first = result.added.first {
                        self.engine.showSpecificPoem(first)
                    }
                    self.libraryBrowser?.refreshData(preserveSelection: true)
                    self.showWarningAlert(
                        title: localized("导入完成"),
                        message: localized("已导入 %@ 首到私人诗库。导入前的诗库已自动备份，可在「诗库管理」中撤销本次导入。", String(result.added.count))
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
