import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine: RotationEngine
    private let window = DesktopPoemWindow()
    private var addPanel: AddPoemPanel?
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var isUnlocked = false

    private var launchAgentLabel: String {
        Bundle.main.bundleIdentifier ?? "com.piankeshi.desktop"
    }
    private var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    override init() {
        LibraryStore.bootstrapLibraryIfNeeded()
        let settings = LibraryStore.loadSettings(seedOnly: false)
        self.engine = RotationEngine(settings: settings, persistChanges: true)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "text.book.closed", accessibilityDescription: localized("片刻 · 诗"))
            img?.isTemplate = true
            button.image = img
            button.toolTip = localized("片刻 · 诗")
        }

        menu.delegate = self
        statusItem.menu = menu

        window.onPrevious = { [weak self] in self?.engine.previous() }
        window.onNext = { [weak self] in self?.engine.next() }
        window.onToggleFavorite = { [weak self] in _ = self?.engine.toggleFavoriteCurrent() }
        window.onCopy = { [weak self] in self?.copyCurrentPoem() }
        window.onMovedOffsets = { [weak self] newRight, newTop in
            self?.engine.updateSettings { s in
                s.right = newRight
                s.top = newTop
            }
        }

        engine.onPoemChanged = { [weak self] poem, warnings in
            guard let self else { return }
            self.window.render(
                poem: poem,
                isFavorite: self.engine.isFavorite(poem),
                canGoPrevious: self.engine.canGoPrevious,
                warnings: warnings,
                settings: self.engine.settings
            )
            self.window.orderFrontRegardless()
        }

        engine.start()
        window.orderFrontRegardless()
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let s = engine.settings
        let cur = engine.currentPoem
        let poolCount = engine.filteredPool().count

        if let cur {
            let titleText = cur.localizedTitle(readingMode: s.readingMode)
            let authorText = cur.localizedAuthor(readingMode: s.readingMode)
            let headerItem = NSMenuItem(title: localized("《%@》 · %@", String(describing: titleText), String(describing: authorText)), action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)
        }
        let infoItem = NSMenuItem(title: localized("当前范围：%@（%@ 首）", String(describing: s.scope.displayName), String(describing: poolCount)), action: nil, keyEquivalent: "")
        infoItem.isEnabled = false
        menu.addItem(infoItem)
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

        menu.addItem(.separator())

        // Scope submenu
        let scopeMenu = NSMenu()
        for scope in PoemScope.allCases {
            let cnt = engine.count(for: scope)
            let item = NSMenuItem(title: localized("%@（%@）", String(describing: scope.displayName), String(describing: cnt)), action: #selector(actionSelectScope(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = scope.rawValue
            item.state = (s.scope == scope) ? .on : .off
            scopeMenu.addItem(item)
        }
        let scopeRoot = NSMenuItem(title: localized("诗库范围"), action: nil, keyEquivalent: "")
        scopeRoot.submenu = scopeMenu
        menu.addItem(scopeRoot)

        // Visual theme submenu
        let themeMenu = NSMenu()
        for theme in VisualTheme.allCases {
            let item = NSMenuItem(title: theme.displayName, action: #selector(actionSelectTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = theme.rawValue
            item.state = (s.visualTheme == theme) ? .on : .off
            themeMenu.addItem(item)
        }
        let themeRoot = NSMenuItem(title: localized("外观风格"), action: nil, keyEquivalent: "")
        themeRoot.submenu = themeMenu
        menu.addItem(themeRoot)

        // Font style submenu
        let fontStyleMenu = NSMenu()
        for fs in FontStyle.allCases {
            let item = NSMenuItem(title: fs.displayName, action: #selector(actionSelectFontStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = fs.rawValue
            item.state = (s.fontStyle == fs) ? .on : .off
            fontStyleMenu.addItem(item)
        }
        let fontStyleRoot = NSMenuItem(title: localized("字体风格"), action: nil, keyEquivalent: "")
        fontStyleRoot.submenu = fontStyleMenu
        menu.addItem(fontStyleRoot)

        // Font size submenu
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
        menu.addItem(sizeRoot)

        // Interval submenu
        let intervalMenu = NSMenu()
        for mins in [1.0, 3.0, 5.0, 15.0, 30.0, 60.0] {
            let item = NSMenuItem(title: localized("每 %@ 分钟", String(describing: Int(mins))), action: #selector(actionSelectInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mins
            item.state = (!s.paused && abs(s.intervalMinutes - mins) < 0.1) ? .on : .off
            intervalMenu.addItem(item)
        }
        intervalMenu.addItem(.separator())
        let pauseItem = NSMenuItem(title: localized("暂停自动换诗"), action: #selector(actionTogglePaused), keyEquivalent: "")
        pauseItem.target = self
        pauseItem.state = s.paused ? .on : .off
        intervalMenu.addItem(pauseItem)
        let intervalRoot = NSMenuItem(title: localized("轮播间隔"), action: nil, keyEquivalent: "")
        intervalRoot.submenu = intervalMenu
        menu.addItem(intervalRoot)

        // Reading & Balance submenu
        let readingMenu = NSMenu()
        let toggleItems: [(String, Bool, Selector)] = [
            (localized("中文优先（逐行对照）"), s.readingMode != "original", #selector(actionToggleZhFirst)),
            (localized("分类均衡抽选"), s.balanceCategories, #selector(actionToggleBalanceCat)),
            (localized("作者均衡抽选"), s.balanceAuthors, #selector(actionToggleBalanceAuthor)),
            (localized("中文自适应列宽"), s.autoWidth, #selector(actionToggleAutoWidth)),
            ("显示中文译文", s.showTranslation, #selector(actionToggleTranslation)),
            (localized("悬停显示快捷按钮"), s.showHoverControls, #selector(actionToggleHoverControls))
        ]
        for (title, checked, sel) in toggleItems {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            readingMenu.addItem(item)
        }
        let readingRoot = NSMenuItem(title: localized("阅读与均衡"), action: nil, keyEquivalent: "")
        readingRoot.submenu = readingMenu
        menu.addItem(readingRoot)

        menu.addItem(.separator())

        let dragItem = NSMenuItem(title: isUnlocked ? localized("锁定桌面位置") : localized("解锁拖动位置"), action: #selector(actionToggleUnlock), keyEquivalent: "")
        dragItem.target = self
        menu.addItem(dragItem)

        let addItem = NSMenuItem(title: localized("添加私人诗…"), action: #selector(actionAddPrivatePoem), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)

        let reloadItem = NSMenuItem(title: localized("重新加载诗库"), action: #selector(actionReload), keyEquivalent: "r")
        reloadItem.target = self
        menu.addItem(reloadItem)

        let openDirItem = NSMenuItem(title: localized("打开诗库文件夹"), action: #selector(actionOpenLibraryFolder), keyEquivalent: "")
        openDirItem.target = self
        menu.addItem(openDirItem)

        menu.addItem(.separator())

        let launchItem = NSMenuItem(title: localized("开机自动启动"), action: #selector(actionToggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
        menu.addItem(launchItem)

        let quitItem = NSMenuItem(title: localized("退出「片刻 · 诗」"), action: #selector(actionQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func copyCurrentPoem() {
        guard let cur = engine.currentPoem else { return }
        let text = cur.copyableText(readingMode: engine.settings.readingMode, showTranslation: engine.settings.showTranslation)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    @objc private func actionNext() { engine.next() }
    @objc private func actionPrevious() { engine.previous() }
    @objc private func actionToggleFavorite() { _ = engine.toggleFavoriteCurrent() }
    @objc private func actionCopy() { copyCurrentPoem() }

    @objc private func actionSelectScope(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let scope = PoemScope(rawValue: raw) else { return }
        engine.updateSettings { $0.scope = scope }
    }

    @objc private func actionSelectTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let theme = VisualTheme(rawValue: raw) else { return }
        engine.updateSettings { $0.visualTheme = theme }
    }

    @objc private func actionSelectFontStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let fs = FontStyle(rawValue: raw) else { return }
        engine.updateSettings { $0.fontStyle = fs }
    }

    @objc private func actionSelectFontSize(_ sender: NSMenuItem) {
        guard let sz = sender.representedObject as? Double else { return }
        engine.updateSettings { s in
            s.fontSize = sz
            s.titleFontSize = sz + 2.0
        }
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

    @objc private func actionToggleZhFirst() {
        engine.updateSettings { $0.readingMode = ($0.readingMode == "original" ? "zh-first" : "original") }
    }

    @objc private func actionToggleBalanceCat() {
        engine.updateSettings { $0.balanceCategories.toggle() }
    }

    @objc private func actionToggleBalanceAuthor() {
        engine.updateSettings { $0.balanceAuthors.toggle() }
    }

    @objc private func actionToggleAutoWidth() {
        engine.updateSettings { $0.autoWidth.toggle() }
    }

    @objc private func actionToggleTranslation() {
        engine.updateSettings({ $0.showTranslation.toggle() }, advanceIfOutOfScope: true)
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

    @objc private func actionOpenLibraryFolder() {
        NSWorkspace.shared.open(engine.libraryDir)
    }

    @objc private func actionToggleLaunchAtLogin() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentURL.path) {
            try? fm.removeItem(at: launchAgentURL)
        } else {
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
            } catch {
                NSLog("Poement LaunchAgent error: %@", error.localizedDescription)
            }
        }
    }

    @objc private func actionQuit() {
        NSApp.terminate(nil)
    }
}
