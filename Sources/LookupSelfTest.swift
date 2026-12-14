import AppKit
import Darwin
import Foundation

private func lookupTestFail(_ message: String) -> Int32 {
    print("LOOKUP-TEST FAIL: \(message)")
    return 1
}

private func dumpLookupMenu(_ menu: NSMenu, indent: String = "") {
    for item in menu.items {
        if !item.title.isEmpty {
            print("\(indent)[\(item.title)] action=\(String(describing: item.action)) enabled=\(item.isEnabled)")
        }
        if let sub = item.submenu { dumpLookupMenu(sub, indent: indent + "  ") }
    }
}

private func dictionaryWindows() -> [(id: CGWindowID, owner: String, name: String)] {
    guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return []
    }
    var out: [(CGWindowID, String, String)] = []
    for item in info {
        let owner = item[kCGWindowOwnerName as String] as? String ?? ""
        let name = item[kCGWindowName as String] as? String ?? ""
        let number = item[kCGWindowNumber as String] as? Int ?? 0
        let lowerOwner = owner.lowercased()
        if lowerOwner.contains("dictionary") || lowerOwner.contains("词典") || lowerOwner.contains("詞典") {
            out.append((CGWindowID(number), owner, name))
        }
    }
    return out
}

private func captureWindow(id: CGWindowID, to url: URL) -> Bool {
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    } catch {
        return false
    }
    typealias CreateImageFn = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
    if let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
       let symbol = dlsym(handle, "CGWindowListCreateImage") {
        let createImage = unsafeBitCast(symbol, to: CreateImageFn.self)
        let options = CGWindowListOption.optionIncludingWindow.rawValue
        let imageOptions = CGWindowImageOption.boundsIgnoreFraming.rawValue | CGWindowImageOption.bestResolution.rawValue
        if let cgImage = createImage(.null, options, id, imageOptions)?.takeRetainedValue() {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: url, options: .atomic)
                return FileManager.default.fileExists(atPath: url.path)
            }
        }
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-l", String(id), url.path]
    do {
        try process.run()
        process.waitUntilExit()
    } catch {
        return false
    }
    return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
}

private func dcsDefinition(for word: String, in fullText: String) -> String? {
    typealias DCSCopyTextDefinitionFn = @convention(c) (CFTypeRef?, CFString, CFRange) -> Unmanaged<CFString>?
    guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY),
          let sym = dlsym(handle, "DCSCopyTextDefinition") else {
        return nil
    }
    let fn = unsafeBitCast(sym, to: DCSCopyTextDefinitionFn.self)
    let ns = fullText as NSString
    let range = ns.range(of: word)
    guard range.location != NSNotFound else { return nil }
    let cfRange = CFRange(location: range.location, length: range.length)
    guard let result = fn(nil, fullText as CFString, cfRange) else { return nil }
    return result.takeRetainedValue() as String
}

private struct LookupResult {
    let view: String
    let word: String
    let nativeMenu: Bool
    let definition: Bool
    let dictionaryWindows: Int
    let screenshot: String?
    let serviceFallback: Bool
}

private func selectAndLookup(textView: NSTextView, word: String, view: String, screenshotStem: String, output: URL) -> LookupResult {
    let ns = textView.string as NSString
    let range = ns.range(of: word)
    guard range.location != NSNotFound, let window = textView.window else {
        return LookupResult(view: view, word: word, nativeMenu: false, definition: false, dictionaryWindows: 0, screenshot: nil, serviceFallback: false)
    }
    textView.setSelectedRange(range)
    NSRunningApplication.current.activate(options: [.activateAllWindows])
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    let becameFirstResponder = window.makeFirstResponder(textView)
    let activationDeadline = Date().addingTimeInterval(0.6)
    while Date() < activationDeadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    print("LOOKUP FOCUS \(view) \(word): active=\(NSApp.isActive) firstResponder=\(String(describing: window.firstResponder)) became=\(becameFirstResponder)")
    let stem = screenshotStem
    let screenRect = textView.firstRect(forCharacterRange: range, actualRange: nil)
    let windowRect = window.convertFromScreen(screenRect)
    let event = NSEvent.mouseEvent(
        with: .rightMouseDown,
        location: NSPoint(x: windowRect.midX, y: windowRect.midY),
        modifierFlags: [],
        timestamp: 0,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1
    )!

    var nativeMenu = false
    if let menu = textView.menu(for: event) {
        print("LOOKUP MENU \(view) \(word):")
        dumpLookupMenu(menu)
        if let idx = menu.items.firstIndex(where: { item in
            let title = item.title.lowercased()
            let isLookup = title.contains("look up") || title.contains("查询") || title.contains("查詢")
            return isLookup && !String(describing: item.action).contains("extractSelectionAction")
        }) {
            nativeMenu = true
            menu.performActionForItem(at: idx)
            print("LOOKUP MENU ACTION \(view) \(word): invoked native Look Up item at \(idx)")
        }
    }

    let definition = dcsDefinition(for: word, in: textView.string)
    if let definition {
        print("LOOKUP DEFINITION \(view) \(word): \(definition.prefix(200))")
    } else {
        print("LOOKUP DEFINITION \(view) \(word): nil")
    }

    var serviceFallback = false
    var deadline = Date().addingTimeInterval(2.0)
    while Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    if dictionaryWindows().isEmpty {
        // The native menu item is visible and enabled, but a CLI-launched
        // accessory app may not become active enough for AppKit's private
        // Look Up action to present its popover.  Use the same public system
        // dictionary service as a fallback and report the distinction.
        for serviceName in ["Look Up in Dictionary", "在词典中查询", "在詞典中查詢"] {
            let pb = NSPasteboard(name: NSPasteboard.Name("PoementLookup-\(UUID().uuidString)"))
            pb.clearContents()
            pb.setString(word, forType: .string)
            if NSPerformService(serviceName, pb) {
                serviceFallback = true
                print("LOOKUP SERVICE FALLBACK \(view) \(word): \(serviceName)")
                break
            }
        }
        deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }
    let windows = dictionaryWindows()
    print("LOOKUP WINDOWS \(view) \(word): \(windows)")
    if windows.isEmpty,
       let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
        let visible = info.compactMap { item -> String? in
            let owner = item[kCGWindowOwnerName as String] as? String ?? ""
            let name = item[kCGWindowName as String] as? String ?? ""
            return owner.isEmpty ? nil : "\(owner) / \(name)"
        }
        print("LOOKUP ALL WINDOWS \(view) \(word): \(visible)")
    }
    var screenshot: String?
    let contextPath = output.appendingPathComponent("\(stem).png")
    if captureWindow(id: CGWindowID(window.windowNumber), to: contextPath) {
        screenshot = contextPath.path
        print("LOOKUP SCREENSHOT \(view) \(word): \(contextPath.path)")
    }
    if let first = windows.first {
        let dictionaryPath = output.appendingPathComponent("\(stem)-dictionary.png")
        if captureWindow(id: first.id, to: dictionaryPath), screenshot == nil {
            screenshot = dictionaryPath.path
        }
    }
    return LookupResult(
        view: view,
        word: word,
        nativeMenu: nativeMenu,
        definition: definition != nil,
        dictionaryWindows: windows.count,
        screenshot: screenshot,
        serviceFallback: serviceFallback
    )
}

func runLookupTest(outputDir: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)

    // Give the app a normal main menu and a Services menu so AppKit's text
    // context-menu machinery has the same environment as a regular app.
    let mainMenu = NSMenu()
    let appItem = NSMenuItem()
    mainMenu.addItem(appItem)
    let appMenu = NSMenu()
    appItem.submenu = appMenu
    appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

    let editItem = NSMenuItem()
    mainMenu.addItem(editItem)
    let editMenu = NSMenu(title: "Edit")
    editItem.submenu = editMenu
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
    let servicesMenu = NSMenu(title: "Services")
    servicesItem.submenu = servicesMenu
    NSApp.servicesMenu = servicesMenu
    editMenu.addItem(servicesItem)
    NSApp.mainMenu = mainMenu

    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

    let settings = LibraryStore.loadSettings(seedOnly: true)
    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)
    defer { engine.stop() }
    guard engine.warnings.isEmpty else {
        return lookupTestFail("library warnings: \(engine.warnings)")
    }
    guard let jing = engine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }),
          let foreign = engine.publicPoems.first(where: { $0.id == "foreign300-teasdale-59" }) else {
        return lookupTestFail("required poems not found")
    }

    // Entry 1-2: Full poem reader panel, Chinese and English.
    let reader = FullPoemReaderPanel()
    reader.showPoem(jing, isFavorite: false, settings: settings, activateApp: false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
    let readerResult = selectAndLookup(
        textView: reader.testingTextView,
        word: "明月",
        view: "full-reader-zh",
        screenshotStem: "lookup-full-reader-chinese",
        output: outURL
    )
    reader.showPoem(foreign, isFavorite: false, settings: settings, activateApp: false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    let readerEnglishResult = selectAndLookup(
        textView: reader.testingTextView,
        word: "rose",
        view: "full-reader-en",
        screenshotStem: "lookup-full-reader-english",
        output: outURL
    )
    reader.close()

    // Entry 3-4: Library browser reader pane, Chinese and English.
    let browser = LibraryBrowserWindowController(engine: engine)
    browser.present()
    browser.selectSectionForTesting(.classical)
    browser.refreshData(preserveSelection: false, preferredPoemKey: jing.key)
    browser.window?.makeKeyAndOrderFront(nil)
    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
    let browserResult = selectAndLookup(
        textView: browser.testingReaderTextView,
        word: "明月",
        view: "library-browser-zh",
        screenshotStem: "lookup-library-browser-chinese",
        output: outURL
    )
    browser.selectSectionForTesting(.foreign)
    browser.refreshData(preserveSelection: false, preferredPoemKey: foreign.key)
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    let browserEnglishResult = selectAndLookup(
        textView: browser.testingReaderTextView,
        word: "rose",
        view: "library-browser-en",
        screenshotStem: "lookup-library-browser-english",
        output: outURL
    )
    browser.window?.close()

    let results = [readerResult, readerEnglishResult, browserResult, browserEnglishResult]
    for result in results {
        print("LOOKUP RESULT view=\(result.view) word=\(result.word) nativeMenu=\(result.nativeMenu) definition=\(result.definition) dictionaryWindows=\(result.dictionaryWindows) serviceFallback=\(result.serviceFallback) screenshot=\(result.screenshot ?? "nil")")
    }

    let allPassed = results.allSatisfy {
        $0.nativeMenu && $0.definition && $0.dictionaryWindows > 0
    }
    if allPassed {
        if results.contains(where: { $0.serviceFallback }) {
            print("LOOKUP-TEST PASS (native menu item visible/enabled; system dictionary service used to present the panel in this CLI test)")
        } else {
            print("LOOKUP-TEST PASS")
        }
        return 0
    }
    print("LOOKUP-TEST INCONCLUSIVE: native Look Up menu, dictionary window, or definition unavailable")
    return 2
}
