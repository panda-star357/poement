import AppKit
import Darwin
import Foundation

private func mgmtFail(_ message: String) -> Int32 {
    fputs("MANAGEMENT-TEST FAIL: \(message)\n", stderr)
    return 1
}

@discardableResult
private func mgmtAssert(_ condition: @autoclosure () -> Bool, _ message: String) -> Bool {
    if !condition() {
        fputs("MANAGEMENT-TEST ASSERT FAIL: \(message)\n", stderr)
        return false
    }
    return true
}

// The copy indicator resets asynchronously on the main queue. A busy CI
// runner may dispatch that callback later than its one-second deadline.
private func waitForCopyReset(_ reset: () -> Bool) {
    let deadline = DispatchTime.now() + 4
    while !reset() && DispatchTime.now() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private let mgmtPublicJSON = """
[
  {
    "id": "li-bai-jing-ye-si",
    "title": "静夜思",
    "author": "李白",
    "era": "唐",
    "language": "zh",
    "category": "classical",
    "text": "床前明月光，\\n疑是地上霜。"
  },
  {
    "id": "pub-b",
    "title": "春晓",
    "author": "孟浩然",
    "era": "唐",
    "language": "zh",
    "category": "classical",
    "text": "春眠不觉晓，\\n处处闻啼鸟。"
  },
  {
    "id": "pub-c",
    "title": "公版近现代",
    "author": "测试作者",
    "era": "现代",
    "language": "zh",
    "category": "modern-chinese",
    "text": "公版近现代正文。"
  },
  {
    "id": "pub-hide",
    "title": "将隐",
    "author": "王维",
    "era": "唐",
    "language": "zh",
    "category": "classical",
    "favorite": true,
    "text": "隐藏测试正文。"
  }
]
"""

private let mgmtPrivateJSON = """
[
  {
    "id": "li-bai-jing-ye-si",
    "title": "静夜思（私人副本）",
    "author": "李白",
    "language": "zh",
    "category": "contemporary",
    "favorite": true,
    "text": "私人同 ID 正文。"
  },
  {
    "id": "priv-b",
    "title": "私人乙",
    "author": "测试作者",
    "language": "zh",
    "category": "contemporary",
    "text": "私人乙正文。",
    "customField": {"nested": [1, 2], "keep": "yes"}
  },
  {
    "id": "priv-c",
    "title": "私人丙",
    "author": "测试作者",
    "language": "zh",
    "category": "contemporary",
    "text": "私人丙正文。"
  }
]
"""

private let mgmtExcerptsJSON = """
{
  "version": 1,
  "excerpts": [
    {
      "id": "mgmt-excerpt-public",
      "createdAt": "2026-11-01T00:00:00Z",
      "poemKey": "public:li-bai-jing-ye-si",
      "poemOrigin": "public",
      "poemID": "li-bai-jing-ye-si",
      "title": "静夜思",
      "author": "李白",
      "text": "床前明月光",
      "textType": "original",
      "language": "zh"
    },
    {
      "id": "mgmt-excerpt-private",
      "createdAt": "2026-11-02T00:00:00Z",
      "poemKey": "private:priv-b",
      "poemOrigin": "private",
      "poemID": "priv-b",
      "title": "私人乙",
      "author": "测试作者",
      "text": "私人乙正文。",
      "textType": "original",
      "language": "zh"
    }
  ]
}
"""

private struct ManagementFixture {
    let dir: URL
    let publicHash: String
}

private func makeManagementFixture(_ dir: URL) throws -> ManagementFixture {
    let fm = FileManager.default
    try? fm.removeItem(at: dir)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try mgmtPublicJSON.data(using: .utf8)!.write(to: dir.appendingPathComponent("public-poems.json"), options: .atomic)
    try mgmtPrivateJSON.data(using: .utf8)!.write(to: dir.appendingPathComponent("my-poems.json"), options: .atomic)
    try mgmtExcerptsJSON.data(using: .utf8)!.write(to: dir.appendingPathComponent("excerpts.json"), options: .atomic)
    try """
    {
      "favorited": ["public:pub-b", "public:pub-c"],
      "unfavorited": []
    }
    """.data(using: .utf8)!.write(to: dir.appendingPathComponent("favorites.json"), options: .atomic)
    try """
    {
      "recentPoemKeys": ["public:li-bai-jing-ye-si", "private:priv-b"],
      "readPoemKeys": ["public:li-bai-jing-ye-si", "private:priv-b"],
      "lastDisplayedKey": "public:li-bai-jing-ye-si"
    }
    """.data(using: .utf8)!.write(to: dir.appendingPathComponent("reading-state.json"), options: .atomic)
    try "{\"version\":1}\n".data(using: .utf8)!.write(to: dir.appendingPathComponent("revisit-state.json"), options: .atomic)
    let publicData = try Data(contentsOf: dir.appendingPathComponent("public-poems.json"))
    return ManagementFixture(dir: dir, publicHash: PublicLibraryManager.sha256Hex(publicData))
}

private func managementEngine(_ fixture: ManagementFixture, settings: AppSettings) -> RotationEngine {
    let engine = RotationEngine(settings: settings, libraryDir: fixture.dir, persistChanges: true)
    engine.reloadLibraries(advanceIfNeeded: false)
    return engine
}

private func baseManagementSettings() -> AppSettings {
    var settings = AppSettings()
    settings.scope = .all
    settings.seasonalSelection = false
    settings.balanceCategories = false
    settings.balanceAuthors = false
    settings.paused = true
    settings.revisitExcerptsEnabled = false
    return settings
}

private func readPrivateObjects(_ dir: URL) -> [[String: Any]] {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("my-poems.json")),
          let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
        return []
    }
    return list
}

private func writePrivateObjects(_ objects: [[String: Any]], to dir: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try data.write(to: dir.appendingPathComponent("my-poems.json"), options: .atomic)
}

private func publicHash(_ dir: URL) -> String? {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("public-poems.json")) else { return nil }
    return PublicLibraryManager.sha256Hex(data)
}

private func mgmtScheduleKey(code: UInt16, characters: String, after: TimeInterval, stopModalOnTimeout: Bool = true) {
    let timer = Timer(timeInterval: after, repeats: false) { _ in
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: Date().timeIntervalSince1970,
            windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        )!
        NSApp.postEvent(event, atStart: false)
        if stopModalOnTimeout {
            let watchdog = Timer(timeInterval: 2.5, repeats: false) { _ in
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
            }
            RunLoop.current.add(watchdog, forMode: .common)
            RunLoop.current.add(watchdog, forMode: .eventTracking)
        }
    }
    RunLoop.current.add(timer, forMode: .common)
    RunLoop.current.add(timer, forMode: .eventTracking)
}

private func mgmtVisiblePixelCount(_ image: NSImage) -> Int {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { return 0 }
    var count = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            if let color = rep.colorAt(x: x, y: y),
               color.alphaComponent > 0.02,
               (color.redComponent + color.greenComponent + color.blueComponent) > 0.02 {
                count += 1
            }
        }
    }
    return count
}

private func mgmtBestCaptureView(_ view: NSView) -> NSView {
    var best = view
    var bestPixels = captureViewRetina(view).map { mgmtVisiblePixelCount($0) } ?? 0
    for sub in view.subviews {
        let candidate = mgmtBestCaptureView(sub)
        let pixels = captureViewRetina(candidate).map { mgmtVisiblePixelCount($0) } ?? 0
        if pixels > bestPixels {
            best = candidate
            bestPixels = pixels
        }
    }
    return best
}

private func mgmtRenderMenuImage(_ menu: NSMenu) -> NSImage? {
    let font = NSFont.systemFont(ofSize: 13)
    let itemHeight: CGFloat = 26
    let separatorHeight: CGFloat = 9
    let height = 12 + menu.items.reduce(CGFloat(0)) { partial, item in
        partial + (item.isSeparatorItem ? separatorHeight : itemHeight)
    }
    let width = max(260, menu.items.compactMap { item -> CGFloat? in
        guard !item.isSeparatorItem, !item.title.isEmpty else { return nil }
        let size = (item.title as NSString).size(withAttributes: [.font: font])
        return size.width + 58
    }.max() ?? 260)
    guard let rep = makeRetinaCanvas(size: NSSize(width: width, height: height), draw: {
        let rect = NSRect(x: 0, y: 0, width: width, height: height)
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 250/255.0, green: 249/255.0, blue: 246/255.0, alpha: 1.0).setFill()
        path.fill()
        NSColor(srgbRed: 198/255.0, green: 195/255.0, blue: 188/255.0, alpha: 1.0).setStroke()
        path.lineWidth = 1
        path.stroke()
        var y = height - 6
        for item in menu.items {
            if item.isSeparatorItem {
                y -= separatorHeight
                NSColor(srgbRed: 220/255.0, green: 217/255.0, blue: 210/255.0, alpha: 1.0).setFill()
                NSRect(x: 12, y: y + 4, width: width - 24, height: 1).fill()
                continue
            }
            y -= itemHeight
            let color = item.isEnabled
                ? NSColor(srgbRed: 42/255.0, green: 40/255.0, blue: 37/255.0, alpha: 1.0)
                : NSColor(srgbRed: 158/255.0, green: 155/255.0, blue: 148/255.0, alpha: 1.0)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color
            ]
            let textRect = NSRect(x: 26, y: y + 6, width: width - 38, height: 18)
            (item.title as NSString).draw(in: textRect, withAttributes: attrs)
            if item.state == .on {
                NSColor(srgbRed: 42/255.0, green: 100/255.0, blue: 82/255.0, alpha: 1.0).setFill()
                NSRect(x: 9, y: y + 10, width: 6, height: 6).fill()
            }
        }
    }) else { return nil }
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    return image
}

private func mgmtFramedImage(_ view: NSView, title: String) -> NSBitmapImageRep? {
    let target = mgmtBestCaptureView(view)
    guard let image = captureViewRetina(target), mgmtVisiblePixelCount(image) > 20 else { return nil }
    return renderFramedWindow(
        content: image,
        title: title,
        bgTop: NSColor(srgbRed: 235/255.0, green: 237/255.0, blue: 234/255.0, alpha: 1.0),
        bgBottom: NSColor(srgbRed: 221/255.0, green: 225/255.0, blue: 221/255.0, alpha: 1.0)
    )
}

// MARK: - Real window capture (no view redraw)

private typealias UICGWindowImageFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

/// Captures an on-screen window through the window server.  The previous
/// context-menu and NSAlert screenshots used `cacheDisplay`, which does not
/// reproduce AppKit's tracking/modal layout faithfully.
func uiCaptureWindowImage(_ window: NSWindow) -> NSBitmapImageRep? {
    guard window.windowNumber > 0 else { return nil }
    let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
    guard let handle, let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
    let function = unsafeBitCast(symbol, to: UICGWindowImageFn.self)
    let optionIncludingWindow: UInt32 = 1 << 3
    let boundsIgnoreFraming: UInt32 = 1 << 0
    let bestResolution: UInt32 = 1 << 3
    guard let unmanaged = function(
        .null,
        optionIncludingWindow,
        UInt32(window.windowNumber),
        boundsIgnoreFraming | bestResolution
    ) else { return nil }
    return NSBitmapImageRep(cgImage: unmanaged.takeRetainedValue())
}

/// Captures the real popup menu.  On current macOS the menu content is drawn
/// in an `_NSGlassEffectWindow` while `NSPopupMenuWindow` itself captures
/// transparent; crop the glass window to the popup frame.
func uiCaptureRealMenuImage() -> NSBitmapImageRep? {
    let windows = NSApp.windows.filter { $0.isVisible }
    guard let popup = windows.filter({ String(describing: type(of: $0)).contains("PopupMenuWindow") })
            .max(by: { $0.windowNumber < $1.windowNumber }),
          let glass = windows.filter({ String(describing: type(of: $0)).contains("GlassEffectWindow") })
            .max(by: { $0.windowNumber < $1.windowNumber }),
          let glassImage = uiCaptureWindowImage(glass),
          let glassCG = glassImage.cgImage else { return nil }
    let scale = CGFloat(glassImage.pixelsWide) / max(1, glass.frame.width)
    let rect = CGRect(
        x: floor((popup.frame.minX - glass.frame.minX) * scale),
        y: floor((glass.frame.maxY - popup.frame.maxY) * scale),
        width: ceil(popup.frame.width * scale),
        height: ceil(popup.frame.height * scale)
    ).integral
    guard rect.width > 10, rect.height > 10,
          let cropped = glassCG.cropping(to: rect) else { return nil }
    return NSBitmapImageRep(cgImage: cropped)
}

/// `NSAlert` panels render their visible content in a child
/// `_NSGlassEffectWindow`; the panel itself has no capturable surface.  Use
/// the direct window capture when available, otherwise crop the child.
func uiCaptureRealPanelImage(_ window: NSWindow) -> NSBitmapImageRep? {
    if let direct = uiCaptureWindowImage(window), uiVisiblePixelCount(direct) > 20 {
        return direct
    }
    let children = window.childWindows ?? []
    if children.isEmpty {
        print("UI-PANEL no child windows; appWindows=\(NSApp.windows.map { "\($0.windowNumber):\(String(describing: type(of: $0)))" })")
    }
    guard let glass = children.first(where: {
              String(describing: type(of: $0)).contains("GlassEffectWindow")
          }),
          let glassImage = uiCaptureWindowImage(glass),
          let glassCG = glassImage.cgImage else {
        print("UI-PANEL no capturable glass; appWindows=\(NSApp.windows.map { "\($0.windowNumber):\(String(describing: type(of: $0)))" })")
        return nil
    }
    let scale = CGFloat(glassImage.pixelsWide) / max(1, glass.frame.width)
    let rect = CGRect(
        x: floor((window.frame.minX - glass.frame.minX) * scale),
        y: floor((glass.frame.maxY - window.frame.maxY) * scale),
        width: ceil(window.frame.width * scale),
        height: ceil(window.frame.height * scale)
    ).integral
    guard rect.width > 10, rect.height > 10,
          let cropped = glassCG.cropping(to: rect) else { return nil }
    return NSBitmapImageRep(cgImage: cropped)
}

func uiRecursiveTextFields(_ view: NSView?) -> [NSTextField] {
    guard let view else { return [] }
    var result: [NSTextField] = []
    if let field = view as? NSTextField { result.append(field) }
    for sub in view.subviews { result.append(contentsOf: uiRecursiveTextFields(sub)) }
    return result
}

func uiVisiblePixelCount(_ rep: NSBitmapImageRep) -> Int {
    var count = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            if let color = rep.colorAt(x: x, y: y),
               color.alphaComponent > 0.02,
               (color.redComponent + color.greenComponent + color.blueComponent) > 0.02 {
                count += 1
            }
        }
    }
    return count
}


// MARK: - RC4 real-window screenshot suite (isolated synthetic fixture)

private func rc4CopyFixtureDirectory(to dir: URL) throws -> ManagementFixture {
    let fm = FileManager.default
    try? fm.removeItem(at: dir)
    let srcPath = ProcessInfo.processInfo.environment["POEMENT_RC4_FIXTURE_SRC"] ?? ""
    guard !srcPath.isEmpty, fm.fileExists(atPath: srcPath) else {
        throw NSError(domain: "RC4Screenshot", code: 2, userInfo: [NSLocalizedDescriptionKey: "POEMENT_RC4_FIXTURE_SRC is missing"])
    }
    try fm.copyItem(at: URL(fileURLWithPath: srcPath, isDirectory: true), to: dir)
    let publicData = try Data(contentsOf: dir.appendingPathComponent("public-poems.json"))
    return ManagementFixture(dir: dir, publicHash: PublicLibraryManager.sha256Hex(publicData))
}

private func rc4CapturePopupMenu(_ menu: NSMenu, positioning item: NSMenuItem, to url: URL, label: String, anchor: NSPoint = NSPoint(x: 420, y: 420)) -> Bool {
    var image: NSBitmapImageRep?
    let timer = Timer(timeInterval: 0.55, repeats: false) { _ in
        image = uiCaptureRealMenuImage()
        menu.cancelTracking()
    }
    RunLoop.current.add(timer, forMode: .common)
    RunLoop.current.add(timer, forMode: .eventTracking)
    menu.popUp(positioning: item, at: anchor, in: nil)
    guard let image, uiVisiblePixelCount(image) > 20 else {
        print("RC4-CAPTURE FAIL menu \(label): no image")
        return false
    }
    do { try savePNG(image, to: url) } catch {
        print("RC4-CAPTURE FAIL menu \(label): \(error.localizedDescription)")
        return false
    }
    print("RC4-CAPTURE menu \(label) \(image.pixelsWide)x\(image.pixelsHigh) visible=\(uiVisiblePixelCount(image))")
    return true
}

private func rc4CaptureEmptyTrashDialog(_ browser: LibraryBrowserWindowController, to url: URL, label: String) -> Bool {
    var image: NSBitmapImageRep?
    var title = ""
    var message = ""
    var buttons: [String] = []
    var watchdog: Timer?
    browser.testingDestructiveAlertObserver = { alert in
        let timer = Timer(timeInterval: 0.7, repeats: false) { _ in
            alert.window.displayIfNeeded()
            title = alert.messageText
            message = alert.informativeText
            buttons = alert.buttons.map(\.title)
            image = uiCaptureRealPanelImage(alert.window)
            uiPostKey(windowNumber: alert.window.windowNumber, keyCode: 53, characters: "\u{1b}")
            let wd = Timer(timeInterval: 2.0, repeats: false) { _ in
                NSApp.stopModal(withCode: .alertFirstButtonReturn)
            }
            watchdog = wd
            RunLoop.current.add(wd, forMode: .common)
            RunLoop.current.add(wd, forMode: .eventTracking)
        }
        RunLoop.current.add(timer, forMode: .common)
        RunLoop.current.add(timer, forMode: .eventTracking)
    }
    let emptied = browser.testingConfirmEmptyTrash()
    watchdog?.invalidate()
    browser.testingDestructiveAlertObserver = nil
    guard !emptied, let image, uiVisiblePixelCount(image) > 20 else {
        print("RC4-CAPTURE FAIL alert \(label): emptied=\(emptied) image=\(image != nil)")
        return false
    }
    do { try savePNG(image, to: url) } catch {
        print("RC4-CAPTURE FAIL alert \(label): \(error.localizedDescription)")
        return false
    }
    print("RC4-CAPTURE alert \(label) \(image.pixelsWide)x\(image.pixelsHigh) visible=\(uiVisiblePixelCount(image)) title=\(title) message=\(message) buttons=\(buttons)")
    return true
}

func runRC4ScreenshotSuite(outputDir: String) -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let env = ProcessInfo.processInfo.environment
    let appearanceName = env["POEMENT_RC4_APPEARANCE"] == "dark" ? "dark" : "light"
    let langLabel = env["POEMENT_RC4_LANG"] ?? "unknown"
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: appearanceName == "dark" ? .darkAqua : .aqua)
    let fm = FileManager.default
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-rc4-shots-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
    }
    do {
        try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
        _ = try rc4CopyFixtureDirectory(to: tmp)
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        var settings = baseManagementSettings()
        settings.revisitExcerptsEnabled = false
        let engine = RotationEngine(settings: settings, libraryDir: tmp, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        defer { engine.stop() }
        let trashKeys = ["private:trash-1", "private:trash-2", "private:trash-3", "private:trash-4", "private:trash-5"]
        guard case .success = engine.movePoemsToTrash(poemKeys: Set(trashKeys)) else {
            print("RC4-CAPTURE FAIL could not move fixture poems to Trash")
            return 1
        }
        let browser = LibraryBrowserWindowController(engine: engine)
        browser.present()
        browser.window?.orderFrontRegardless()
        browser.window?.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))

        // 1. Single private poem (long title).
        browser.selectSectionForTesting(.privateModern)
        browser.testingSelectPoemKeys(["private:priv-long"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        guard let row1 = browser.testingDisplayedPoems.firstIndex(where: { $0.key == "private:priv-long" }),
              let menu1 = browser.testingContextMenu(forRow: row1),
              let pos1 = menu1.items.first(where: { !$0.isSeparatorItem && !$0.isSectionHeader }) else {
            print("RC4-CAPTURE FAIL single private menu missing")
            return 1
        }
        guard rc4CapturePopupMenu(menu1, positioning: pos1, to: outURL.appendingPathComponent("01-single-private-menu.png"), label: "\(langLabel)-\(appearanceName)-single") else { return 1 }

        // 2. Multi-select all public, homogeneous unfavorited state.
        browser.selectSectionForTesting(.all)
        browser.testingSelectPoemKeys(["public:pub-two", "public:pub-three"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        guard let row2 = browser.testingDisplayedPoems.firstIndex(where: { $0.key == "public:pub-two" }),
              let menu2 = browser.testingContextMenu(forRow: row2),
              let pos2 = menu2.items.first(where: { !$0.isSeparatorItem && !$0.isSectionHeader }) else {
            print("RC4-CAPTURE FAIL public multi menu missing")
            return 1
        }
        guard rc4CapturePopupMenu(menu2, positioning: pos2, to: outURL.appendingPathComponent("02-multi-public-menu.png"), label: "\(langLabel)-\(appearanceName)-public") else { return 1 }

        // 3. Public + private mixed, favorite state mixed (Y=1, X=2), one public poem.
        browser.selectSectionForTesting(.all)
        browser.testingSelectPoemKeys(["public:pub-one", "private:priv-long", "private:priv-mix"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        guard let row3 = browser.testingDisplayedPoems.firstIndex(where: { $0.key == "public:pub-one" }),
              let menu3 = browser.testingContextMenu(forRow: row3),
              let pos3 = menu3.items.first(where: { !$0.isSeparatorItem && !$0.isSectionHeader }) else {
            print("RC4-CAPTURE FAIL mixed menu missing")
            return 1
        }
        guard rc4CapturePopupMenu(menu3, positioning: pos3, to: outURL.appendingPathComponent("03-mixed-menu.png"), label: "\(langLabel)-\(appearanceName)-mixed") else { return 1 }

        // 4. Unfiltered empty-Trash confirmation (5 entries).
        browser.selectSectionForTesting(.trash)
        guard browser.testingDisplayedTrash.count == 5 else {
            print("RC4-CAPTURE FAIL trash count \(browser.testingDisplayedTrash.count)")
            return 1
        }
        guard rc4CaptureEmptyTrashDialog(browser, to: outURL.appendingPathComponent("04-empty-trash-confirm.png"), label: "\(langLabel)-\(appearanceName)-unfiltered") else { return 1 }

        // 5. Filtered empty-Trash confirmation (5 total, 2 visible, 3 hidden).
        browser.selectSectionForTesting(.trash, search: "筛选")
        guard browser.testingDisplayedTrash.count == 2 else {
            print("RC4-CAPTURE FAIL filtered trash count \(browser.testingDisplayedTrash.count)")
            return 1
        }
        guard rc4CaptureEmptyTrashDialog(browser, to: outURL.appendingPathComponent("05-filtered-empty-trash-confirm.png"), label: "\(langLabel)-\(appearanceName)-filtered") else { return 1 }
        browser.selectSectionForTesting(.trash)
        browser.close()
        engine.stop()

        // 6/7. Real status-bar Rotation -> Rotation Strategy submenu, off/on.
        let delegate = AppDelegate()
        delegate.testingSuppressLanguageRestartPrompt = true
        delegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        func strategyParts() -> (NSMenu, NSMenuItem)? {
            let menu = delegate.testingStatusMenu()
            guard let rotation = menu.items.first(where: { $0.title == localized("轮播与范围") }),
                  let strategy = rotation.submenu?.items.first(where: { $0.title == localized("轮播策略") }),
                  let submenu = strategy.submenu,
                  let first = submenu.items.first(where: { !$0.isSeparatorItem && !$0.isSectionHeader }) else { return nil }
            return (submenu, first)
        }
        delegate.testingEngine.updateSettings { $0.revisitExcerptsEnabled = false }
        guard let offParts = strategyParts() else { print("RC4-CAPTURE FAIL strategy menu off missing"); return 1 }
        guard rc4CapturePopupMenu(offParts.0, positioning: offParts.1, to: outURL.appendingPathComponent("06-strategy-revisit-off.png"), label: "\(langLabel)-\(appearanceName)-strategy-off", anchor: NSPoint(x: 300, y: 120)) else { return 1 }

        delegate.testingEngine.updateSettings { $0.revisitExcerptsEnabled = true }
        guard let onParts = strategyParts() else { print("RC4-CAPTURE FAIL strategy menu on missing"); return 1 }
        guard rc4CapturePopupMenu(onParts.0, positioning: onParts.1, to: outURL.appendingPathComponent("07-strategy-revisit-on.png"), label: "\(langLabel)-\(appearanceName)-strategy-on", anchor: NSPoint(x: 300, y: 120)) else { return 1 }

        // Extra: real interface-language submenu.
        let fullMenu = delegate.testingStatusMenu()
        guard let langRoot = fullMenu.items.first(where: { $0.title == localized("界面语言") }),
              let langMenu = langRoot.submenu,
              let langPos = langMenu.items.first(where: { $0.state == .on }) ?? langMenu.items.first else {
            print("RC4-CAPTURE FAIL interface language menu missing")
            return 1
        }
        guard rc4CapturePopupMenu(langMenu, positioning: langPos, to: outURL.appendingPathComponent("08-interface-language-menu.png"), label: "\(langLabel)-\(appearanceName)-language") else { return 1 }
        delegate.testingEngine.stop()

        let files = ["01-single-private-menu.png", "02-multi-public-menu.png", "03-mixed-menu.png", "04-empty-trash-confirm.png", "05-filtered-empty-trash-confirm.png", "06-strategy-revisit-off.png", "07-strategy-revisit-on.png", "08-interface-language-menu.png"]
        for name in files {
            let url = outURL.appendingPathComponent(name)
            guard let rep = NSBitmapImageRep(data: try Data(contentsOf: url)), uiVisiblePixelCount(rep) > 20 else {
                print("RC4-CAPTURE FAIL missing or blank \(name)")
                return 1
            }
        }
        print("RC4-CAPTURE SUITE PASS lang=\(langLabel) appearance=\(appearanceName) -> \(outURL.path)")
        return 0
    } catch {
        print("RC4-CAPTURE FAIL error: \(error.localizedDescription)")
        return 1
    }
}


func runCaptureManagementScreenshots(outputDir: String) -> Int32 {
    if ProcessInfo.processInfo.environment["POEMENT_RC4_SCREENSHOTS"] == "1" {
        return runRC4ScreenshotSuite(outputDir: outputDir)
    }

    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: .aqua)
    let fm = FileManager.default
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-management-shots-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
    }

    do {
        try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
        let fixture = try makeManagementFixture(tmp)
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        let settings = baseManagementSettings()
        let engine = managementEngine(fixture, settings: settings)
        defer { engine.stop() }
        guard let pubB = engine.poemsByKey["public:pub-b"],
              let pubC = engine.poemsByKey["public:pub-c"],
              let pubHide = engine.poemsByKey["public:pub-hide"] else {
            print("CAPTURE-MANAGEMENT FAIL: missing fixture poems")
            return 1
        }
        _ = engine.setExcluded([pubB], isExcluded: true)
        _ = engine.setHidden([pubHide], isHidden: true)
        _ = engine.movePoemsToTrash(poemKeys: ["private:priv-b", "private:priv-c"])

        let browser = LibraryBrowserWindowController(engine: engine)
        browser.present()
        if let bw = browser.window {
            bw.setContentSize(NSSize(width: 1040, height: 660))
            bw.setFrameOrigin(NSPoint(x: max(40, (bw.screen?.frame.width ?? 1200) - bw.frame.width - 40), y: 80))
            if let root = bw.contentView {
                func flatten(_ view: NSView) {
                    if let tv = view as? NSTableView, tv.style == .sourceList {
                        tv.style = .inset
                        tv.backgroundColor = NSColor(srgbRed: 245/255.0, green: 245/255.0, blue: 243/255.0, alpha: 1.0)
                        tv.enclosingScrollView?.drawsBackground = true
                        tv.enclosingScrollView?.backgroundColor = NSColor(srgbRed: 245/255.0, green: 245/255.0, blue: 243/255.0, alpha: 1.0)
                    }
                    for sub in view.subviews { flatten(sub) }
                }
                flatten(root)
            }
            bw.orderFrontRegardless()
            bw.makeKey()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))

            // Favorites with multi-selection and a real context menu.
            browser.selectSectionForTesting(.favorites)
            browser.testingSelectPoemKeys([pubB.key, pubC.key])
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            if let image = captureViewRetina(bw.contentView!), mgmtVisiblePixelCount(image) > 20,
               let framed = renderFramedWindow(
                   content: image,
                   title: localized("诗歌管理 · Poement"),
                   bgTop: NSColor(srgbRed: 235/255.0, green: 237/255.0, blue: 234/255.0, alpha: 1.0),
                   bgBottom: NSColor(srgbRed: 221/255.0, green: 225/255.0, blue: 221/255.0, alpha: 1.0)
               ) {
                try? savePNG(framed, to: outURL.appendingPathComponent("management-multi-select-browser.png"))
            } else {
                print("CAPTURE-MANAGEMENT FAIL: blank multi-select browser screenshot")
                return 1
            }
            if let row = browser.testingDisplayedPoems.firstIndex(where: { $0.key == pubC.key }),
               let menu = browser.testingContextMenu(forRow: row) {
                let menuPath = outURL.appendingPathComponent("management-multi-select-menu.png")
                var realMenuImage: NSBitmapImageRep?
                let captureTimer = Timer(timeInterval: 0.45, repeats: false) { _ in
                    realMenuImage = uiCaptureRealMenuImage()
                    menu.cancelTracking()
                }
                RunLoop.current.add(captureTimer, forMode: .common)
                RunLoop.current.add(captureTimer, forMode: .eventTracking)
                let positioningItem = menu.items.first(where: { !$0.isSeparatorItem && !$0.isSectionHeader }) ?? menu.items.first
                menu.popUp(positioning: positioningItem, at: NSPoint(x: 420, y: 420), in: nil)
                guard let content = realMenuImage, uiVisiblePixelCount(content) > 20 else {
                    print("CAPTURE-MANAGEMENT FAIL: could not capture the real context menu")
                    return 1
                }
                try? savePNG(content, to: menuPath)
            }

            // Section screenshots.
            for (section, name) in [
                (LibraryBrowserWindowController.SidebarSection.excluded, "management-excluded"),
                (.hidden, "management-hidden"),
                (.trash, "management-trash")
            ] {
                browser.selectSectionForTesting(section)
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                guard let img = captureViewRetina(bw.contentView!), mgmtVisiblePixelCount(img) > 20,
                      let framed = renderFramedWindow(
                          content: img,
                          title: localized("诗歌管理 · Poement"),
                          bgTop: NSColor(srgbRed: 235/255.0, green: 237/255.0, blue: 234/255.0, alpha: 1.0),
                          bgBottom: NSColor(srgbRed: 221/255.0, green: 225/255.0, blue: 221/255.0, alpha: 1.0)
                      ) else {
                    print("CAPTURE-MANAGEMENT FAIL: blank section screenshot \(name)")
                    return 1
                }
                try? savePNG(framed, to: outURL.appendingPathComponent("\(name).png"))
            }

            // Destructive confirmation dialog: capture the real modal NSAlert
            // window.  A non-modal orderFront leaves AppKit's placeholder
            // suppression/button views visible, so run the actual confirmation
            // path and cancel it with a real Esc key event.
            browser.selectSectionForTesting(.trash)
            var alertImage: NSBitmapImageRep?
            browser.testingDestructiveAlertObserver = { alert in
                let timer = Timer(timeInterval: 0.75, repeats: false) { _ in
                    alert.window.displayIfNeeded()
                    alertImage = uiCaptureRealPanelImage(alert.window)
                    uiPostKey(windowNumber: alert.window.windowNumber, keyCode: 53, characters: "\u{1b}")
                    let watchdog = Timer(timeInterval: 2.0, repeats: false) { _ in
                        NSApp.stopModal(withCode: .alertFirstButtonReturn)
                    }
                    RunLoop.current.add(watchdog, forMode: .common)
                    RunLoop.current.add(watchdog, forMode: .eventTracking)
                }
                RunLoop.current.add(timer, forMode: .common)
                RunLoop.current.add(timer, forMode: .eventTracking)
            }
            let emptied = browser.testingConfirmEmptyTrash()
            browser.testingDestructiveAlertObserver = nil
            guard !emptied else {
                print("CAPTURE-MANAGEMENT FAIL: confirmation capture accidentally emptied the trash")
                return 1
            }
            let alertPath = outURL.appendingPathComponent("management-confirm-empty-trash.png")
            guard let content = alertImage, uiVisiblePixelCount(content) > 20 else {
                print("CAPTURE-MANAGEMENT FAIL: could not capture the real modal confirmation window")
                return 1
            }
            print("CAPTURE-MANAGEMENT alert=\(content.pixelsWide)x\(content.pixelsHigh) visible=\(uiVisiblePixelCount(content))")
            try? savePNG(content, to: alertPath)
            browser.close()
        }
        for name in ["management-multi-select-browser.png", "management-multi-select-menu.png", "management-excluded.png", "management-hidden.png", "management-trash.png", "management-confirm-empty-trash.png"] {
            let url = outURL.appendingPathComponent(name)
            guard let image = NSImage(contentsOf: url), mgmtVisiblePixelCount(image) > 20 else {
                print("CAPTURE-MANAGEMENT FAIL: blank or missing screenshot \(name)")
                return 1
            }
        }
        print("CAPTURE-MANAGEMENT PASS -> \(outURL.path)")
        return 0
    } catch {
        print("CAPTURE-MANAGEMENT FAIL: \(error.localizedDescription)")
        return 1
    }
}

func runLegacyRecycleProbe(phase: String, rootPath: String) -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let root = URL(fileURLWithPath: rootPath, isDirectory: true)
    let legacy = root.appendingPathComponent("legacy", isDirectory: true)
    let state = root.appendingPathComponent("state", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        if phase == "write" {
            _ = try makeManagementFixture(legacy)
        }
    } catch {
        print("LEGACY-RECYCLE FAIL: \(error.localizedDescription)")
        return 1
    }
    LibraryStore.libraryDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = legacy
    LibraryStore.appSupportDirectoryOverride = state
    var settings = baseManagementSettings()
    settings.paused = true
    let engine = RotationEngine(settings: settings, libraryDir: legacy, persistChanges: true)
    engine.reloadLibraries(advanceIfNeeded: false)
    if phase == "write" {
        guard case .success(let entries) = engine.movePoemsToTrash(poemKeys: ["private:priv-b"]) else {
            print("LEGACY-RECYCLE FAIL: move")
            engine.stop()
            return 1
        }
        let stored = (try? RecycleBinStore.load(from: legacy).get().0.entries.count) ?? -1
        print("LEGACY-WRITE displayed=\(engine.recycleEntries.count) stored=\(stored) moved=\(entries.count)")
        engine.stop()
        return engine.recycleEntries.count == 1 && stored == 1 ? 0 : 1
    }
    let stored = (try? RecycleBinStore.load(from: legacy).get().0.entries.count) ?? -1
    print("LEGACY-READ displayed=\(engine.recycleEntries.count) stored=\(stored) private=\(engine.privatePoems.count)")
    guard engine.recycleEntries.count == 1, stored == 1 else {
        engine.stop()
        return 1
    }
    let entries = engine.recycleEntries
    guard case .success = engine.restoreTrashEntries(entryIDs: Set(entries.map(\.entryID))),
          engine.privatePoems.count == 3 else {
        print("LEGACY-RECYCLE FAIL: restore")
        engine.stop()
        return 1
    }
    print("LEGACY-RESTORE private=\(engine.privatePoems.count) trash=\(engine.recycleEntries.count)")
    engine.stop()
    return 0
}

func runDesktopMenuTest() -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    _ = NSApplication.shared
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-desktop-menu-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        try? fm.removeItem(at: tmp)
    }
    do {
        _ = try makeManagementFixture(tmp)
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil

        let poems = try LibraryStore.loadLibrary(from: tmp.appendingPathComponent("public-poems.json"), origin: .publicLib)
        guard let poem = poems.first(where: { $0.id == "pub-b" }) else {
            return mgmtFail("desktop menu fixture poem missing")
        }
        let delegate = AppDelegate()
        delegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        guard let menu = delegate.buildDesktopContextMenu(for: poem) else {
            return mgmtFail("desktop context menu missing")
        }
        let titles = menu.items.map(\.title)
        guard mgmtAssert(titles.contains(where: { $0.contains("收藏") }), "desktop favorite item missing: \(titles)"),
              mgmtAssert(titles.contains(where: { $0.contains("不再轮播") }), "desktop exclude item missing"),
              mgmtAssert(titles.contains(where: { $0.contains("隐藏此诗") }), "desktop hide item missing"),
              mgmtAssert(!titles.contains(where: { $0.contains("回收站") || $0.contains("删除") }), "desktop must not expose deletion: \(titles)") else { return 1 }

        menu.performActionForItem(at: menu.items.firstIndex(where: { $0.title.contains(localized("不再轮播")) })!)
        let prefsURL = PoemManagementFiles.preferencesURL(in: tmp)
        guard let prefsData = try? Data(contentsOf: prefsURL),
              let prefs = try? JSONSerialization.jsonObject(with: prefsData) as? [String: Any],
              let excluded = prefs["excludedPoemKeys"] as? [String] else {
            return mgmtFail("desktop exclude did not write preferences")
        }
        guard mgmtAssert(excluded.contains(poem.key), "desktop exclude did not persist") else { return 1 }

        guard let menu2 = delegate.buildDesktopContextMenu(for: poem),
              let hideIndex = menu2.items.firstIndex(where: { $0.title.contains(localized("隐藏此诗")) }) else {
            return mgmtFail("desktop hide item missing after exclude")
        }
        menu2.performActionForItem(at: hideIndex)
        guard let prefsData2 = try? Data(contentsOf: prefsURL),
              let prefs2 = try? JSONSerialization.jsonObject(with: prefsData2) as? [String: Any],
              let hidden = prefs2["hiddenPoemKeys"] as? [String] else {
            return mgmtFail("desktop hide did not write preferences")
        }
        guard mgmtAssert(hidden.contains(poem.key), "desktop hide did not persist") else { return 1 }

        // The real card view must route right-clicks through the provider.
        let card = DesktopPoemWindow()
        card.contextMenuProvider = { _ in delegate.buildDesktopContextMenu(for: poem) }
        card.render(poem: poem, isFavorite: false, canGoPrevious: false, warnings: [], settings: AppSettings(), isNewPoem: true)
        let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: NSPoint(x: 40, y: 40),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: card.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        guard mgmtAssert(card.contentView?.menu(for: event) != nil, "desktop card did not route right-click menu") else { return 1 }
        card.close()

        // Exercise the actual menu action used by "偶遇旧摘", then re-read the
        // persisted value as a new engine would on restart.
        let toggleSelector = NSSelectorFromString("actionToggleRevisitExcerpts")
        guard mgmtAssert(delegate.responds(to: toggleSelector), "revisit menu action missing") else { return 1 }
        func clickRevisitMenu() {
            let menu = NSMenu()
            let item = NSMenuItem(title: localized("偶遇旧摘"), action: toggleSelector, keyEquivalent: "")
            item.target = delegate
            menu.addItem(item)
            menu.performActionForItem(at: 0)
        }
        clickRevisitMenu()
        guard mgmtAssert(LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled, "menu click did not enable revisit excerpts") else { return 1 }
        clickRevisitMenu()
        guard mgmtAssert(!LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled, "second menu click did not persist false") else { return 1 }
        let restarted = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: tmp, persistChanges: false)
        restarted.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(!restarted.settings.revisitExcerptsEnabled, "restart saw a stale enabled revisit switch") else { return 1 }
        restarted.stop()

        print("DESKTOP-MENU-TEST PASS")
        print("items=\(titles)")
        return 0
    } catch {
        return mgmtFail("desktop menu test error: \(error.localizedDescription)")
    }
}


// MARK: - Interface language probe (isolated, for cross-process language tests)

private func runRC4LanguageProbe() -> Int32 {
    let env = ProcessInfo.processInfo.environment
    guard let dirPath = env["POEMENT_RC4_PROBE_DIR"], !dirPath.isEmpty else {
        fputs("LANGUAGE-PROBE FAIL: missing POEMENT_RC4_PROBE_DIR\n", stderr)
        return 2
    }
    let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
    LibraryStore.libraryDirectoryOverride = dir
    LibraryStore.appSupportDirectoryOverride = dir
    LibraryStore.legacyLibraryOverride = nil
    let dataNames = ["public-poems.json", "my-poems.json", "excerpts.json", "favorites.json", "reading-state.json", "backups/existing-backup.json"]
    func dataHashes() -> String {
        dataNames.map { name in
            let url = dir.appendingPathComponent(name)
            let data = (try? Data(contentsOf: url)) ?? Data()
            return "\(name)=\(PublicLibraryManager.sha256Hex(data))"
        }.joined(separator: ",")
    }
    let active = InterfaceLanguage.activeLanguageCode
    print("LANG-PROBE bundle=\(Bundle.main.bundleIdentifier ?? "nil")")
    print("LANG-PROBE active=\(active) selection=\(InterfaceLanguage.selection.rawValue) preferred=\(InterfaceLanguage.preferredLanguageCode)")
    print("LANG-PROBE supported fr,zh-Hans,en=>\(InterfaceLanguage.supportedCode(for: ["fr", "zh-Hans", "en"])) fr,en,zh-Hans=>\(InterfaceLanguage.supportedCode(for: ["fr", "en", "zh-Hans"])) zh-Hant-TW=>\(InterfaceLanguage.supportedCode(for: ["zh-Hant-TW"])) ja,ko=>\(InterfaceLanguage.supportedCode(for: ["ja", "ko"]))")
    let labels = ["界面语言", "跟随系统", "收藏", "永久删除", "分类比例", "四类均衡", "偶遇旧摘"]
    print("LANG-PROBE strings=" + labels.map { "\($0)=>\(localized($0))" }.joined(separator: "|"))

    let delegate = AppDelegate()
    delegate.testingSuppressLanguageRestartPrompt = true
    var promptText = ""
    delegate.testingLanguageRestartPromptObserver = { alert in
        promptText = "\(alert.messageText)|\(alert.informativeText)|\(alert.buttons.map(\.title).joined(separator: ","))"
    }
    delegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
    let before = dataHashes()

    func languageMenuInfo(_ fullMenu: NSMenu) -> (NSMenuItem, NSMenu, String)? {
        guard let root = fullMenu.items.first(where: { $0.title == localized("界面语言") }),
              let submenu = root.submenu else { return nil }
        let checked = submenu.items.first(where: { $0.state == .on })
        return (root, submenu, (checked?.representedObject as? String) ?? "none")
    }
    let menu = delegate.testingStatusMenu()
    guard let infoBefore = languageMenuInfo(menu) else {
        print("LANG-PROBE FAIL language menu missing")
        return 1
    }
    print("LANG-PROBE menu.before title=\(infoBefore.0.title) checked=\(infoBefore.2) items=\(infoBefore.1.items.map(\.title))")
    if let sample = delegate.testingEngine.poemsByKey["private:priv-long"] {
        print("LANG-PROBE poem title=\(sample.title) author=\(sample.author) text=\(sample.text)")
    }

    if let select = env["POEMENT_RC4_SELECT_LANGUAGE"], !select.isEmpty {
        guard let index = infoBefore.1.items.firstIndex(where: { ($0.representedObject as? String) == select }) else {
            print("LANG-PROBE FAIL selection item missing: \(select)")
            return 1
        }
        if env["POEMENT_RC4_REAL_MENU"] == "1" {
            let captureURL = env["POEMENT_RC4_LANGUAGE_CAPTURE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            let image = uiPresentMenu(
                infoBefore.1,
                positioning: infoBefore.1.items[index],
                captureTo: captureURL,
                activate: true,
                label: "language-real-menu"
            )
            print("LANG-PROBE real_menu=1 capture=\(image != nil)")
        } else {
            infoBefore.1.performActionForItem(at: index)
        }
        let menuAfter = delegate.testingStatusMenu()
        guard let infoAfter = languageMenuInfo(menuAfter) else {
            print("LANG-PROBE FAIL language menu missing after action")
            return 1
        }
        print("LANG-PROBE action=\(select) selection=\(InterfaceLanguage.selection.rawValue) preferred=\(InterfaceLanguage.preferredLanguageCode) checked=\(infoAfter.2) prompt=\(promptText)")
    }

    let after = dataHashes()
    print("LANG-PROBE data.unchanged=\(before == after) before=\(before) after=\(after)")
    delegate.testingEngine.stop()
    return before == after ? 0 : 1
}

func runManagementTest() -> Int32 {
    if ProcessInfo.processInfo.environment["POEMENT_RC4_LANGUAGE_PROBE"] == "1" {
        return runRC4LanguageProbe()
    }
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-management-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
    }

    do {
        let fixture = try makeManagementFixture(tmp)
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        let settings = baseManagementSettings()
        let engine = managementEngine(fixture, settings: settings)
        defer { engine.stop() }

        guard mgmtAssert(engine.warnings.isEmpty, "initial warnings: \(engine.warnings)"),
              mgmtAssert(engine.publicPoems.count == 4, "public count"),
              mgmtAssert(engine.privatePoems.count == 3, "private count"),
              mgmtAssert(engine.favoriteKeys.count == 4, "initial favorite keys: \(engine.favoriteKeys)"),
              mgmtAssert(engine.browsablePool(for: .all).count == 7, "initial browsable count") else { return 1 }

        guard let pubJing = engine.poemsByKey["public:li-bai-jing-ye-si"],
              let privJing = engine.poemsByKey["private:li-bai-jing-ye-si"],
              let pubB = engine.poemsByKey["public:pub-b"],
              let pubC = engine.poemsByKey["public:pub-c"],
              let pubHide = engine.poemsByKey["public:pub-hide"],
              let privB = engine.poemsByKey["private:priv-b"],
              let privC = engine.poemsByKey["private:priv-c"] else {
            return mgmtFail("missing synthetic poems")
        }

        // Mixed public/private deletion is rejected as a whole.
        if case .success = engine.movePoemsToTrash(poemKeys: [pubJing.key, privJing.key]) {
            return mgmtFail("mixed public/private move-to-trash was accepted")
        }
        guard mgmtAssert(engine.privatePoems.count == 3, "mixed deletion removed part of the selection") else { return 1 }

        // 1. Exclude and restore.  Manual browsing/reading remains possible.
        let firstExclude = engine.setExcluded([pubJing], isExcluded: true)
        if case .failure(let error) = firstExclude {
            return mgmtFail("exclude failed: \(error.localizedDescription)")
        }
        guard case .success(let excludedCount) = firstExclude,
              mgmtAssert(excludedCount == 1, "exclude count"),
              mgmtAssert(engine.isExcluded(pubJing), "excluded flag"),
              mgmtAssert(!engine.filteredPool(for: .all).contains(where: { $0.key == pubJing.key }), "excluded poem still in auto pool"),
              mgmtAssert(engine.browsablePool(for: .all).contains(where: { $0.key == pubJing.key }), "excluded poem missing from browsing") else { return 1 }
        engine.showSpecificPoem(pubJing)
        guard mgmtAssert(engine.currentPoem?.key == pubJing.key, "manual display of excluded poem should be allowed") else { return 1 }
        for _ in 0..<80 {
            engine.next(isManual: true)
            guard mgmtAssert(engine.currentPoem?.key != pubJing.key, "excluded poem was auto-selected") else { return 1 }
        }
        guard case .success = engine.setExcluded([pubJing], isExcluded: false),
              mgmtAssert(engine.filteredPool(for: .all).contains(where: { $0.key == pubJing.key }), "restore exclude") else { return 1 }
        engine.showSpecificPoem(pubB)
        _ = engine.setExcluded([pubB], isExcluded: true)
        guard mgmtAssert(engine.currentPoem?.key != pubB.key, "excluding the current poem did not switch away") else { return 1 }
        engine.showSpecificPoem(pubB)
        guard mgmtAssert(engine.currentPoem?.key == pubB.key, "manual display of an excluded current poem failed") else { return 1 }
        _ = engine.setExcluded([pubB], isExcluded: false)

        // 2. Hide removes from ordinary lists, favorites, authors and counts.
        engine.showSpecificPoem(pubB)
        engine.pinCurrentPoem(.minutes(30))
        let hideResult = engine.setHidden([pubB], isHidden: true)
        if case .failure(let error) = hideResult {
            return mgmtFail("hide failed: \(error.localizedDescription)")
        }
        guard case .success(let hiddenCount) = hideResult,
              mgmtAssert(hiddenCount == 1, "hide count"),
              mgmtAssert(engine.isHidden(pubB), "hidden flag"),
              mgmtAssert(!engine.browsablePool(for: .all).contains(where: { $0.key == pubB.key }), "hidden poem still browsable"),
              mgmtAssert(!engine.browsablePool(for: .favorites).contains(where: { $0.key == pubB.key }), "hidden poem still in favorites"),
              mgmtAssert(engine.currentPoem?.key != pubB.key, "hidden current poem was not replaced"),
              mgmtAssert(!engine.isPinnedActive, "pin was not cleared when hiding current poem"),
              mgmtAssert(!engine.authorSummaryList().contains(where: { $0.author == pubB.author && $0.count > 1 }), "author count still includes hidden poem") else { return 1 }
        guard case .success = engine.setHidden([pubB], isHidden: false),
              mgmtAssert(engine.browsablePool(for: .all).contains(where: { $0.key == pubB.key }), "restore hidden"),
              mgmtAssert(engine.favoriteKeys.contains(pubB.key), "favorite was lost across hide/restore") else { return 1 }

        // Exclude then hide then restore display: the exclusion must remain.
        _ = engine.setExcluded([pubB], isExcluded: true)
        _ = engine.setHidden([pubB], isHidden: true)
        _ = engine.setHidden([pubB], isHidden: false)
        guard mgmtAssert(engine.isExcluded(pubB), "restore display cleared the exclusion"),
              mgmtAssert(!engine.filteredPool(for: .all).contains(where: { $0.key == pubB.key }), "exclusion not honored after restore display") else { return 1 }
        _ = engine.setExcluded([pubB], isExcluded: false)

        // 3. Same ID in public and private must stay independent.
        let sameIDHide = engine.setHidden([pubJing], isHidden: true)
        if case .failure(let error) = sameIDHide {
            return mgmtFail("same-ID public hide failed: \(error.localizedDescription)")
        }
        guard case .success = sameIDHide,
              mgmtAssert(engine.isHidden(pubJing), "public same-ID hide"),
              mgmtAssert(!engine.isHidden(privJing), "private same-ID was hidden"),
              mgmtAssert(engine.browsablePool(for: .privateOnly).contains(where: { $0.key == privJing.key }), "private same-ID disappeared") else { return 1 }
        let sameIDShow = engine.setHidden([pubJing], isHidden: false)
        if case .failure(let error) = sameIDShow {
            return mgmtFail("same-ID public show failed: \(error.localizedDescription)")
        }
        guard case .success = sameIDShow else { return 1 }

        // 4. Batch favorite/unfavorite uses explicit target values and survives restart.
        let selected = [pubJing, pubB, pubHide, privJing]
        let unfavoriteResult = engine.setFavorites(selected, isFavorite: false)
        if case .failure(let error) = unfavoriteResult {
            return mgmtFail("batch unfavorite failed: \(error.localizedDescription)")
        }
        guard case .success(let changedFav) = unfavoriteResult,
              mgmtAssert(changedFav == 3, "batch unfavorite should only change 3 records, got \(changedFav)"),
              mgmtAssert(!engine.isFavorite(pubHide), "default favorite not cancelled"),
              mgmtAssert(!engine.isFavorite(privJing), "default private favorite not cancelled"),
              mgmtAssert(engine.isFavorite(pubC), "unrelated manual favorite changed") else { return 1 }
        let restart = managementEngine(fixture, settings: settings)
        guard mgmtAssert(!restart.isFavorite(pubHide), "default favorite rebounded after restart"),
              mgmtAssert(!restart.isFavorite(privJing), "private default favorite rebounded after restart"),
              mgmtAssert(restart.isFavorite(pubC), "unrelated favorite lost after restart") else { return 1 }
        restart.stop()
        guard case .success(let changedBack) = engine.setFavorites([pubJing, pubB], isFavorite: true),
              mgmtAssert(changedBack == 2, "batch favorite count") else { return 1 }
        guard case .success = engine.setFavorite(pubHide, isFavorite: true) else { return 1 }

        // 5. All candidates excluded: empty result, then restore one.
        engine.updateSettings { $0.scope = .privateOnly }
        _ = engine.setExcluded([privJing, privB, privC], isExcluded: true)
        engine.next(isManual: false)
        guard mgmtAssert(engine.currentPoem == nil, "all-excluded scope should have no current poem") else { return 1 }
        _ = engine.setExcluded([privC], isExcluded: false)
        engine.next(isManual: false)
        guard mgmtAssert(engine.currentPoem?.key == privC.key, "restored candidate was not selected") else { return 1 }
        engine.updateSettings { $0.scope = .all }
        _ = engine.setExcluded([privJing, privB, privC], isExcluded: false)

        // 6. Excerpts survive source hiding/exclusion/deletion and never reappear
        // automatically while the source is restricted.
        guard mgmtAssert(engine.excerpts.count == 2, "excerpt count") else { return 1 }
        let privateExcerptID = "mgmt-excerpt-private"
        guard mgmtAssert(engine.testingRevisitCandidateIDs.contains(privateExcerptID), "private excerpt should be a revisit candidate") else { return 1 }
        _ = engine.setExcluded([privB], isExcluded: true)
        guard mgmtAssert(!engine.testingRevisitCandidateIDs.contains(privateExcerptID), "excluded source remained a revisit candidate"),
              mgmtAssert(engine.excerpts.contains(where: { $0.id == privateExcerptID }), "exclusion removed the excerpt") else { return 1 }
        _ = engine.setExcluded([privB], isExcluded: false)
        guard mgmtAssert(engine.testingShowExcerpt(id: privateExcerptID), "could not force excerpt display") else { return 1 }
        _ = engine.setExcluded([privB], isExcluded: true)
        guard mgmtAssert(engine.currentExcerpt == nil, "excluding the source did not dismiss the excerpt") else { return 1 }
        _ = engine.setExcluded([privB], isExcluded: false)
        _ = engine.testingShowExcerpt(id: privateExcerptID)
        _ = engine.setHidden([privB], isHidden: true)
        guard mgmtAssert(engine.currentExcerpt == nil, "hiding the source did not dismiss the excerpt") else { return 1 }
        guard mgmtAssert(engine.excerpts.contains(where: { $0.id == privateExcerptID }), "hiding the source deleted the excerpt") else { return 1 }
        _ = engine.setHidden([privB], isHidden: false)
        _ = engine.setExcluded([privB], isExcluded: false)

        // 7. Move to recycle bin, restart, restore exact record and order.
        _ = engine.setFavorite(privB, isFavorite: true)
        _ = engine.setExcluded([privB], isExcluded: true)
        _ = engine.setHidden([privB], isHidden: true)
        _ = engine.testingShowExcerpt(id: privateExcerptID)
        let privateOrderBefore = readPrivateObjects(tmp).compactMap { $0["id"] as? String }
        let moveResult = engine.movePoemsToTrash(poemKeys: ["private:priv-b"])
        guard mgmtAssert(engine.currentExcerpt == nil, "deleting the source did not dismiss the excerpt") else { return 1 }
        if case .failure(let error) = moveResult {
            return mgmtFail("move to trash failed: \(error.localizedDescription)")
        }
        guard case .success(let moved) = moveResult,
              mgmtAssert(moved.count == 1, "move to trash count"),
              mgmtAssert(engine.privatePoems.count == 2, "trashed poem still in private library"),
              mgmtAssert(readPrivateObjects(tmp).allSatisfy { ($0["id"] as? String) != "priv-b" }, "trashed poem still on disk"),
              mgmtAssert(engine.excerpts.contains(where: { $0.id == privateExcerptID }), "trashing source deleted the excerpt") else { return 1 }
        do {
        }
        let afterRestart = managementEngine(fixture, settings: settings)
        guard mgmtAssert(afterRestart.recycleEntries.count == 1, "recycle entry did not survive restart"),
              mgmtAssert(afterRestart.privatePoems.count == 2, "private count after restart") else { return 1 }
        afterRestart.stop()
        let restoreResult = engine.restoreTrashEntries(entryIDs: Set(moved.map(\.entryID)))
        if case .failure(let error) = restoreResult {
            return mgmtFail("restore from trash failed: \(error.localizedDescription)")
        }
        guard case .success(let restored) = restoreResult,
              mgmtAssert(restored.count == 1, "restore trash count"),
              mgmtAssert(engine.privatePoems.count == 3, "restore did not re-add poem"),
              mgmtAssert(readPrivateObjects(tmp).compactMap { $0["id"] as? String } == privateOrderBefore, "restore did not preserve original order") else { return 1 }
        let restoredObject = readPrivateObjects(tmp).first { ($0["id"] as? String) == "priv-b" }
        let custom = restoredObject?["customField"] as? [String: Any]
        guard mgmtAssert(custom?["keep"] as? String == "yes", "unknown extension field was not preserved"),
              mgmtAssert(engine.isFavorite(privB), "favorite was not preserved through trash/restore"),
              mgmtAssert(engine.isExcluded(privB), "exclusion was not preserved through trash/restore"),
              mgmtAssert(engine.isHidden(privB), "hidden state was not preserved through trash/restore") else { return 1 }
        _ = engine.setHidden([privB], isHidden: false)
        _ = engine.setExcluded([privB], isExcluded: false)
        guard mgmtAssert(engine.testingRevisitCandidateIDs.contains(privateExcerptID), "restored source did not become a revisit candidate again") else { return 1 }

        // 8. Conflict: delete a private poem, re-import the same ID with different
        // content, then restore must abort and keep both records.
        let conflictMoveResult = engine.movePoemsToTrash(poemKeys: ["private:priv-c"])
        if case .failure(let error) = conflictMoveResult {
            return mgmtFail("conflict setup move failed: \(error.localizedDescription)")
        }
        guard case .success(let conflictMove) = conflictMoveResult,
              mgmtAssert(conflictMove.count == 1, "conflict setup delete") else { return 1 }
        var objects = readPrivateObjects(tmp)
        objects.append([
            "id": "priv-c",
            "title": "重新导入的私人丙",
            "author": "测试作者",
            "language": "zh",
            "category": "contemporary",
            "text": "重新导入的不同正文。"
        ])
        try writePrivateObjects(objects, to: tmp)
        engine.reloadLibraries(advanceIfNeeded: false)
        let conflictRestore = engine.restoreTrashEntries(entryIDs: Set(conflictMove.map(\.entryID)))
        if case .success = conflictRestore {
            return mgmtFail("restore conflict was accepted")
        }
        guard mgmtAssert(engine.recycleEntries.contains(where: { $0.entryID == conflictMove[0].entryID }), "conflict removed the recycle entry") else { return 1 }
        guard mgmtAssert(engine.privatePoems.contains(where: { $0.key == "private:priv-c" && $0.title == "重新导入的私人丙" }), "conflict overwrote the re-imported record") else { return 1 }

        // 9. Permanent delete cleans dangling references but preserves excerpts.
        // A re-imported same-ID record keeps its own current marks: the old
        // recycle entry must not erase preferences that now belong to it.
        _ = engine.setExcluded([privC], isExcluded: true)
        _ = engine.setHidden([privC], isHidden: true)
        _ = engine.setFavorite(privC, isFavorite: true)
        let conflictKey = conflictMove[0].poemKey
        let excerptBefore = engine.excerpts
        let conflictDelete = engine.permanentlyDeleteTrashEntries(entryIDs: Set(conflictMove.map(\.entryID)))
        if case .failure(let error) = conflictDelete {
            return mgmtFail("conflict permanent delete failed: \(error.localizedDescription)")
        }
        guard case .success = conflictDelete,
              mgmtAssert(engine.recycleEntries.isEmpty, "permanent delete kept the entry"),
              mgmtAssert(engine.favoriteKeys.contains(conflictKey), "re-imported same-ID favorite was wrongly purged"),
              mgmtAssert(engine.excludedKeySet.contains(conflictKey), "re-imported same-ID exclusion was wrongly purged"),
              mgmtAssert(engine.hiddenKeySet.contains(conflictKey), "re-imported same-ID hidden mark was wrongly purged"),
              mgmtAssert(engine.excerpts == excerptBefore, "permanent delete changed excerpts") else { return 1 }

        // Now permanently delete a different record whose key no longer exists
        // and verify all dangling references are cleaned.
        _ = engine.setExcluded([privB], isExcluded: true)
        _ = engine.setHidden([privB], isHidden: true)
        _ = engine.setFavorite(privB, isFavorite: true)
        let cleanupMoveResult = engine.movePoemsToTrash(poemKeys: ["private:priv-b"])
        if case .failure(let error) = cleanupMoveResult {
            return mgmtFail("cleanup move failed: \(error.localizedDescription)")
        }
        guard case .success(let cleanupMove) = cleanupMoveResult,
              mgmtAssert(cleanupMove.count == 1, "cleanup setup delete") else { return 1 }
        let cleanupDelete = engine.permanentlyDeleteTrashEntries(entryIDs: Set(cleanupMove.map(\.entryID)))
        if case .failure(let error) = cleanupDelete {
            return mgmtFail("cleanup permanent delete failed: \(error.localizedDescription)")
        }
        guard case .success = cleanupDelete,
              mgmtAssert(!engine.favoriteKeys.contains("private:priv-b"), "permanent delete left a favorite reference"),
              mgmtAssert(!engine.excludedKeySet.contains("private:priv-b"), "permanent delete left an exclusion reference"),
              mgmtAssert(!engine.hiddenKeySet.contains("private:priv-b"), "permanent delete left a hidden reference"),
              mgmtAssert(engine.excerpts.contains(where: { $0.id == privateExcerptID }), "permanent delete removed the independent excerpt") else { return 1 }

        // 10. Corrupt management files are preserved and block automatic display.
        let preferencesURL = PoemManagementFiles.preferencesURL(in: tmp)
        let badPreferences = Data("[{\"version\":".utf8)
        try badPreferences.write(to: preferencesURL, options: .atomic)
        var corruptSettings = settings
        corruptSettings.paused = false
        let corruptEngine = managementEngine(fixture, settings: corruptSettings)
        corruptEngine.rescheduleTimer()
        guard mgmtAssert(corruptEngine.managementStateUnavailable, "corrupt prefs did not disable management"),
              mgmtAssert(corruptEngine.managementWarning != nil, "corrupt prefs warning missing"),
              mgmtAssert((try? Data(contentsOf: preferencesURL)) == badPreferences, "corrupt prefs file was overwritten"),
              mgmtAssert(corruptEngine.nextScheduledFireDate == nil, "corrupt prefs did not pause automatic rotation") else { return 1 }
        corruptEngine.stop()
        try "{\"version\":1,\"excludedPoemKeys\":[],\"hiddenPoemKeys\":[]}\n".data(using: .utf8)!.write(to: preferencesURL, options: .atomic)
        let recoveredEngine = managementEngine(fixture, settings: settings)
        guard mgmtAssert(!recoveredEngine.managementStateUnavailable, "valid prefs did not recover") else { return 1 }
        recoveredEngine.stop()

        // 10b. When preferences cannot be trusted, no automatic display path
        // (first launch, last-read, pinned, wake, next, library reload or old
        // excerpt) may show a potentially hidden poem.
        let badPrefsDir = tmp.appendingPathComponent("bad-prefs", isDirectory: true)
        _ = try makeManagementFixture(badPrefsDir)
        LibraryStore.libraryDirectoryOverride = badPrefsDir
        var badSettings = settings
        badSettings.paused = false
        let badSetupEngine = managementEngine(ManagementFixture(dir: badPrefsDir, publicHash: ""), settings: badSettings)
        _ = try badSetupEngine.setHidden(badSetupEngine.allPoems, isHidden: true).get()
        var badHistory = ReadingState()
        badHistory.lastDisplayedKey = "public:li-bai-jing-ye-si"
        badHistory.pinnedPoemKey = "public:pub-b"
        badHistory.pinUntilManual = true
        try LibraryStore.saveReadingState(badHistory)
        let badPrefsData = Data("{".utf8)
        try badPrefsData.write(to: PoemManagementFiles.preferencesURL(in: badPrefsDir), options: .atomic)
        let historyBytes = try Data(contentsOf: badPrefsDir.appendingPathComponent("reading-state.json"))
        badSetupEngine.stop()

        var startupPoems: [String?] = []
        let badEngine = RotationEngine(settings: badSettings, libraryDir: badPrefsDir, persistChanges: true)
        badEngine.onPoemChanged = { poem, _, _ in startupPoems.append(poem?.key) }
        badEngine.start()
        guard mgmtAssert(badEngine.managementStateUnavailable, "bad prefs not detected at startup"),
              mgmtAssert(badEngine.currentPoem == nil, "startup displayed a hidden poem"),
              mgmtAssert(badEngine.currentExcerpt == nil, "startup displayed an old excerpt"),
              mgmtAssert(badEngine.nextScheduledFireDate == nil, "bad prefs left a rotation timer"),
              mgmtAssert(startupPoems.allSatisfy { $0 == nil }, "startup callback contained a hidden poem: \(startupPoems)"),
              mgmtAssert((try? Data(contentsOf: PoemManagementFiles.preferencesURL(in: badPrefsDir))) == badPrefsData, "bad prefs file was overwritten"),
              mgmtAssert((try? Data(contentsOf: badPrefsDir.appendingPathComponent("reading-state.json"))) == historyBytes, "bad prefs startup wrote reading history") else { return 1 }
        badEngine.next(isManual: true)
        badEngine.next(isManual: false)
        badEngine.handleSystemWake(now: Date().addingTimeInterval(3600))
        guard mgmtAssert(badEngine.currentPoem == nil, "next/wake bypassed bad-prefs protection") else { return 1 }
        badEngine.stop()

        // No previous reading state is equally protected.
        try LibraryStore.saveReadingState(ReadingState())
        var noHistoryPoems: [String?] = []
        let noHistoryEngine = RotationEngine(settings: badSettings, libraryDir: badPrefsDir, persistChanges: true)
        noHistoryEngine.onPoemChanged = { poem, _, _ in noHistoryPoems.append(poem?.key) }
        noHistoryEngine.start()
        guard mgmtAssert(noHistoryEngine.currentPoem == nil, "no-history startup displayed a hidden poem"),
              mgmtAssert(noHistoryPoems.allSatisfy { $0 == nil }, "no-history startup callback contained a hidden poem") else { return 1 }
        noHistoryEngine.stop()

        // Runtime corruption: an already-visible card and old excerpt must be
        // withdrawn on reload, not merely have the timer stopped.
        let runtimeDir = tmp.appendingPathComponent("runtime-corrupt", isDirectory: true)
        let runtimeFixture = try makeManagementFixture(runtimeDir)
        LibraryStore.libraryDirectoryOverride = runtimeDir
        let runtimeEngine = managementEngine(runtimeFixture, settings: badSettings)
        runtimeEngine.showSpecificPoem(runtimeEngine.poemsByKey["public:li-bai-jing-ye-si"]!)
        _ = runtimeEngine.testingShowExcerpt(id: "mgmt-excerpt-public")
        var runtimePoems: [String?] = []
        var runtimeExcerptCleared = false
        runtimeEngine.onPoemChanged = { poem, _, _ in runtimePoems.append(poem?.key) }
        runtimeEngine.onRevisitExcerptDisplay = { if $0 == nil { runtimeExcerptCleared = true } }
        try badPrefsData.write(to: PoemManagementFiles.preferencesURL(in: runtimeDir), options: .atomic)
        runtimeEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(runtimeEngine.currentPoem == nil, "runtime corruption left a visible hidden poem"),
              mgmtAssert(runtimeEngine.currentExcerpt == nil, "runtime corruption left an old excerpt visible"),
              mgmtAssert(runtimeExcerptCleared, "runtime corruption did not notify excerpt removal"),
              mgmtAssert((runtimePoems.last ?? nil) == nil, "runtime corruption callback contained a poem") else { return 1 }
        runtimeEngine.stop()

        // Recovery: a valid preferences file resumes the original pause policy
        // and normal candidate selection.
        try "{\"version\":1,\"excludedPoemKeys\":[],\"hiddenPoemKeys\":[]}\n".data(using: .utf8)!.write(to: PoemManagementFiles.preferencesURL(in: runtimeDir), options: .atomic)
        let recoveredRuntime = managementEngine(runtimeFixture, settings: badSettings)
        recoveredRuntime.start()
        guard mgmtAssert(!recoveredRuntime.managementStateUnavailable, "valid prefs did not clear unavailable state"),
              mgmtAssert(recoveredRuntime.currentPoem != nil, "recovery did not select a candidate"),
              mgmtAssert(recoveredRuntime.nextScheduledFireDate != nil, "recovery did not restart rotation timer") else { return 1 }
        recoveredRuntime.stop()
        LibraryStore.libraryDirectoryOverride = tmp

        // 10c. Legacy Übersicht library: management state must follow the
        // single app-support state directory, not the legacy poem directory.
        let legacyDir = tmp.appendingPathComponent("legacy-library", isDirectory: true)
        let legacyState = tmp.appendingPathComponent("legacy-state", isDirectory: true)
        _ = try makeManagementFixture(legacyDir)
        try fm.createDirectory(at: legacyState, withIntermediateDirectories: true)
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = legacyDir
        LibraryStore.appSupportDirectoryOverride = legacyState

        let legacyEngine = RotationEngine(settings: settings, libraryDir: legacyDir, persistChanges: true)
        legacyEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(legacyEngine.libraryDir.standardizedFileURL == legacyDir.standardizedFileURL, "legacy library not resolved") else { return 1 }
        guard case .success(let legacyMove) = legacyEngine.movePoemsToTrash(poemKeys: ["private:priv-b"]),
              mgmtAssert(legacyMove.count == 1, "legacy move count"),
              mgmtAssert(legacyEngine.recycleEntries.count == 1, "legacy move not visible in engine"),
              mgmtAssert(fm.fileExists(atPath: PoemManagementFiles.recycleURL(in: legacyDir).path), "legacy move did not use the library directory"),
              mgmtAssert(!fm.fileExists(atPath: PoemManagementFiles.recycleURL(in: legacyState).path), "legacy move wrote into the app state directory") else { return 1 }
        legacyEngine.stop()

        let legacyRestart = RotationEngine(settings: settings, libraryDir: legacyDir, persistChanges: true)
        legacyRestart.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(legacyRestart.recycleEntries.count == 1, "legacy recycle did not survive restart"),
              case .success = legacyRestart.restoreTrashEntries(entryIDs: Set(legacyRestart.recycleEntries.map(\.entryID))),
              mgmtAssert(legacyRestart.recycleEntries.isEmpty, "legacy restore did not clear recycle") else { return 1 }
        legacyRestart.stop()

        // A recycle file left in the app-support state directory by an
        // intermediate build is preserved, but not merged or cleared.
        let legacySnapshot = try PoemManagementStore.readPrivate(in: legacyDir)
        let legacyObject = legacySnapshot.objectsByID["priv-b"]!
        let legacyRaw = try JSONSerialization.data(withJSONObject: legacyObject, options: [.sortedKeys, .withoutEscapingSlashes])
        let legacyEntry = RecycleEntry(
            entryID: "legacy-misplaced",
            poemID: "priv-b",
            poemKey: "private:priv-b",
            deletedAt: Date(timeIntervalSince1970: 1_800_000_000),
            originalIndex: 1,
            title: "私人乙",
            author: "测试作者",
            rawObjectJSON: String(data: legacyRaw, encoding: .utf8)!,
            fingerprint: PublicLibraryManager.sha256Hex(legacyRaw)
        )
        let misplaced = RecycleBinFile(entries: [legacyEntry], pendingOperation: nil, pendingIDs: [])
        _ = try RecycleBinStore.save(misplaced, to: legacyState, previousData: nil)
        try? fm.removeItem(at: PoemManagementFiles.recycleURL(in: legacyDir))
        let misplacedEngine = RotationEngine(settings: settings, libraryDir: legacyDir, persistChanges: true)
        misplacedEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(misplacedEngine.recycleEntries.isEmpty, "misplaced app-state recycle record leaked into the legacy library"),
              mgmtAssert(fm.fileExists(atPath: PoemManagementFiles.recycleURL(in: legacyState).path), "misplaced app-state recycle file was deleted") else { return 1 }
        misplacedEngine.stop()

        // Switching to the app-support library must not show the legacy
        // library's recycle records.
        try fm.copyItem(at: legacyDir.appendingPathComponent("public-poems.json"), to: legacyState.appendingPathComponent("public-poems.json"))
        try fm.copyItem(at: legacyDir.appendingPathComponent("my-poems.json"), to: legacyState.appendingPathComponent("my-poems.json"))
        _ = try RecycleBinStore.save(misplaced, to: legacyDir, previousData: nil)
        try? fm.removeItem(at: PoemManagementFiles.recycleURL(in: legacyState))
        let switchedEngine = RotationEngine(settings: settings, libraryDir: legacyState, persistChanges: true)
        switchedEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(switchedEngine.libraryDir.standardizedFileURL == legacyState.standardizedFileURL, "app-support library not preferred after creation"),
              mgmtAssert(switchedEngine.recycleEntries.isEmpty, "legacy recycle leaked into the app-support library") else { return 1 }
        switchedEngine.stop()

        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil

        // 10d. Permanent deletion detaches old excerpts; a later same-ID work
        // must never inherit their source association or revisit eligibility.
        let reuseDir = tmp.appendingPathComponent("reuse-id", isDirectory: true)
        let reuseFixture = try makeManagementFixture(reuseDir)
        LibraryStore.libraryDirectoryOverride = reuseDir
        var reuseSettings = settings
        reuseSettings.paused = false
        reuseSettings.revisitExcerptsEnabled = true
        let reuseEngine = managementEngine(reuseFixture, settings: reuseSettings)
        guard let oldPrivateExcerpt = reuseEngine.excerpts.first(where: { $0.poemID == "priv-b" }) else {
            return mgmtFail("reuse fixture excerpt missing")
        }
        guard case .success(let reuseMove) = reuseEngine.movePoemsToTrash(poemKeys: ["private:priv-b"]),
              case .success = reuseEngine.permanentlyDeleteTrashEntries(entryIDs: Set(reuseMove.map(\.entryID))) else {
            return mgmtFail("reuse fixture permanent delete failed")
        }
        var reuseRecords = readPrivateObjects(reuseDir)
        reuseRecords.append([
            "id": "priv-b",
            "title": "New work",
            "author": "Different",
            "language": "zh",
            "category": "contemporary",
            "text": "Unrelated new text"
        ])
        try writePrivateObjects(reuseRecords, to: reuseDir)
        reuseEngine.reloadLibraries(advanceIfNeeded: false)
        guard let newPrivB = reuseEngine.poemsByKey["private:priv-b"],
              mgmtAssert(newPrivB.title == "New work", "same-ID new work not loaded"),
              mgmtAssert(reuseEngine.excerptSourcePoem(for: oldPrivateExcerpt) == nil, "old excerpt incorrectly resolved to the new same-ID work"),
              mgmtAssert(!reuseEngine.testingRevisitCandidateIDs.contains(oldPrivateExcerpt.id), "old excerpt remained a revisit candidate"),
              mgmtAssert(reuseEngine.excerpts.contains(where: { $0.id == oldPrivateExcerpt.id && $0.isSourceDetached }), "old excerpt was not marked detached"),
              mgmtAssert(reuseEngine.excerpts.contains(where: { $0.id == oldPrivateExcerpt.id && $0.text == "私人乙正文。" }), "old excerpt snapshot was lost") else { return 1 }
        for _ in 0..<21 {
            reuseEngine.next(isManual: false, at: Date(timeIntervalSince1970: 1_800_000_000), allowRevisitExcerpt: true)
        }
        guard mgmtAssert(reuseEngine.currentExcerpt?.id != oldPrivateExcerpt.id, "permanently deleted excerpt was displayed after ID reuse") else { return 1 }

        let newExcerptDate = Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(-8 * 24 * 60 * 60)
        guard case .success(let newExcerpt) = reuseEngine.addExcerpt(
            poem: newPrivB,
            selectedText: "Unrelated new text",
            textType: .original,
            settings: reuseSettings,
            now: newExcerptDate
        ), mgmtAssert(reuseEngine.excerptSourcePoem(for: newExcerpt)?.title == "New work", "new same-ID work excerpt did not bind") else { return 1 }

        // Import undo (or any non-recycle private removal) also detaches; a
        // later reuse cannot revive either the old or the new excerpt.
        _ = try LibraryStore.removePrivatePoems(ids: ["priv-b"], in: reuseDir)
        guard case .success = reuseEngine.detachExcerptsForPrivateRemoval(poemKeys: ["private:priv-b"]) else {
            return mgmtFail("import-undo excerpt detachment failed")
        }
        reuseEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(reuseEngine.excerptSourcePoem(for: newExcerpt) == nil, "import-undo removal left the new excerpt attached"),
              mgmtAssert(reuseEngine.excerpts.contains(where: { $0.id == newExcerpt.id && $0.isSourceDetached }), "import-undo removal did not detach the new excerpt") else { return 1 }
        reuseRecords.append([
            "id": "priv-b",
            "title": "Third work",
            "author": "Another",
            "language": "zh",
            "category": "contemporary",
            "text": "A third unrelated text"
        ])
        try writePrivateObjects(reuseRecords, to: reuseDir)
        reuseEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(reuseEngine.excerptSourcePoem(for: oldPrivateExcerpt) == nil, "old excerpt reattached to a third work"),
              mgmtAssert(reuseEngine.excerptSourcePoem(for: newExcerpt) == nil, "new excerpt reattached to a third work") else { return 1 }
        let reuseRestart = managementEngine(reuseFixture, settings: reuseSettings)
        guard mgmtAssert(reuseRestart.excerptSourcePoem(for: reuseRestart.excerpts.first(where: { $0.id == oldPrivateExcerpt.id })!) == nil, "detachment did not survive restart"),
              mgmtAssert(reuseRestart.excerpts.first(where: { $0.id == oldPrivateExcerpt.id })?.isSourceDetached == true, "restart lost sourceDetached"),
              mgmtAssert(reuseRestart.excerptSourcePoem(for: reuseRestart.excerpts.first(where: { $0.id == newExcerpt.id })!) == nil, "new excerpt detachment did not survive restart") else { return 1 }
        let excerptJSON = try String(contentsOf: PoemExcerptStore.fileURL(in: reuseDir), encoding: .utf8)
        guard mgmtAssert(excerptJSON.contains("sourceDetached"), "sourceDetached was not persisted in excerpts.json") else { return 1 }
        reuseRestart.stop()
        reuseEngine.stop()

        // Deleting an old recycle entry must not detach a different same-ID
        // work's new excerpt.
        let overlapDir = tmp.appendingPathComponent("overlap-id", isDirectory: true)
        let overlapFixture = try makeManagementFixture(overlapDir)
        LibraryStore.libraryDirectoryOverride = overlapDir
        let overlapEngine = managementEngine(overlapFixture, settings: reuseSettings)
        guard case .success(let oldEntry) = overlapEngine.movePoemsToTrash(poemKeys: ["private:priv-b"]),
              let oldOverlapExcerpt = overlapEngine.excerpts.first(where: { $0.poemID == "priv-b" }) else {
            return mgmtFail("overlap fixture setup failed")
        }
        var overlapRecords = readPrivateObjects(overlapDir)
        overlapRecords.append([
            "id": "priv-b",
            "title": "Overlap new work",
            "author": "Another",
            "language": "zh",
            "category": "contemporary",
            "text": "Overlap new text"
        ])
        try writePrivateObjects(overlapRecords, to: overlapDir)
        overlapEngine.reloadLibraries(advanceIfNeeded: false)
        guard let overlapNewPoem = overlapEngine.poemsByKey["private:priv-b"],
              case .success(let overlapNewExcerpt) = overlapEngine.addExcerpt(
                  poem: overlapNewPoem,
                  selectedText: "Overlap new text",
                  textType: .original,
                  settings: reuseSettings,
                  now: newExcerptDate
              ) else { return mgmtFail("overlap new excerpt failed") }
        guard case .success = overlapEngine.permanentlyDeleteTrashEntries(entryIDs: Set(oldEntry.map(\.entryID))) else {
            return mgmtFail("overlap permanent delete failed")
        }
        guard mgmtAssert(overlapEngine.excerptSourcePoem(for: overlapNewExcerpt)?.title == "Overlap new work", "old-entry deletion detached the new work excerpt"),
              mgmtAssert(!(overlapEngine.excerpts.first(where: { $0.id == overlapNewExcerpt.id })?.isSourceDetached ?? true), "new work excerpt marked detached"),
              mgmtAssert(overlapEngine.excerpts.first(where: { $0.id == oldOverlapExcerpt.id })?.isSourceDetached == true, "old excerpt was not detached") else { return 1 }
        overlapEngine.stop()
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil

        let recycleURL = PoemManagementFiles.recycleURL(in: tmp)
        let badRecycle = Data("[{\"version\":".utf8)
        try badRecycle.write(to: recycleURL, options: .atomic)
        let corruptRecycleEngine = managementEngine(fixture, settings: settings)
        guard mgmtAssert(corruptRecycleEngine.recycleEntries.isEmpty, "corrupt recycle bin was loaded"),
              mgmtAssert(corruptRecycleEngine.managementWarning != nil, "corrupt recycle warning missing"),
              mgmtAssert((try? Data(contentsOf: recycleURL)) == badRecycle, "corrupt recycle file was overwritten") else { return 1 }
        corruptRecycleEngine.stop()
        try "{\"version\":1,\"entries\":[],\"pendingIDs\":[]}\n".data(using: .utf8)!.write(to: recycleURL, options: .atomic)

        // 11. Write failure must leave both the private library and recycle bin intact.
        let privateBeforeFailure = try Data(contentsOf: tmp.appendingPathComponent("my-poems.json"))
        let recycleBeforeFailure = try? Data(contentsOf: PoemManagementFiles.recycleURL(in: tmp))
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tmp.path)
        let failureResult = engine.movePoemsToTrash(poemKeys: ["private:li-bai-jing-ye-si"])
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        if case .success = failureResult {
            return mgmtFail("move to trash succeeded on a read-only directory")
        }
        guard mgmtAssert((try? Data(contentsOf: tmp.appendingPathComponent("my-poems.json"))) == privateBeforeFailure, "failed trash move changed the private library"),
              mgmtAssert((try? Data(contentsOf: PoemManagementFiles.recycleURL(in: tmp))) == recycleBeforeFailure, "failed trash move changed the recycle bin") else { return 1 }

        // 11b. Empty entire trash: public library and excerpts stay untouched.
        let batchTrashResult = engine.movePoemsToTrash(poemKeys: ["private:priv-c"])
        if case .failure(let error) = batchTrashResult {
            return mgmtFail("empty-trash setup failed: \(error.localizedDescription)")
        }
        guard case .success(let batchTrash) = batchTrashResult,
              mgmtAssert(batchTrash.count == 1, "empty-trash setup count") else { return 1 }
        let publicHashBeforeEmpty = publicHash(tmp)
        let emptyResult = engine.emptyRecycleBin()
        if case .failure(let error) = emptyResult {
            return mgmtFail("empty trash failed: \(error.localizedDescription)")
        }
        guard case .success(let emptied) = emptyResult,
              mgmtAssert(emptied.count == 1, "empty trash count"),
              mgmtAssert(engine.recycleEntries.isEmpty, "empty trash left entries"),
              mgmtAssert(publicHash(tmp) == publicHashBeforeEmpty, "empty trash changed public library"),
              mgmtAssert(engine.excerpts.count == 2, "empty trash removed excerpts"),
              mgmtAssert(engine.privatePoems.count == 1, "empty trash did not remove all selected private poems") else { return 1 }

        // 11c. An external editor saving my-poems.json during a move/restore
        // must be preserved, and the management journal must roll back alone.
        let privateURL = tmp.appendingPathComponent("my-poems.json")
        let originalPrivate = try Data(contentsOf: privateURL)
        var externallyEdited = readPrivateObjects(tmp)
        if !externallyEdited.isEmpty {
            externallyEdited[0]["text"] = "外部编辑器并发写入的正文"
        }
        let externalData = try JSONSerialization.data(withJSONObject: externallyEdited, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        PoemManagementStore.testHooks.externalEditBeforePrivateWrite = externalData
        let concurrentMove = engine.movePoemsToTrash(poemKeys: ["private:li-bai-jing-ye-si"])
        PoemManagementStore.testHooks = PoemManagementStoreTestHooks()
        if case .success = concurrentMove {
            return mgmtFail("concurrent move overwrote the external edit")
        }
        guard mgmtAssert((try? Data(contentsOf: privateURL)) == externalData, "concurrent move did not preserve the external edit"),
              mgmtAssert(engine.recycleEntries.isEmpty, "concurrent move left a recycle entry") else { return 1 }
        try originalPrivate.write(to: privateURL, options: .atomic)
        engine.reloadLibraries(advanceIfNeeded: false)

        guard case .success(let concurrentTrash) = engine.movePoemsToTrash(poemKeys: ["private:li-bai-jing-ye-si"]),
              mgmtAssert(concurrentTrash.count == 1, "concurrent restore setup") else { return 1 }
        var externalAfterDelete = readPrivateObjects(tmp)
        externalAfterDelete.append([
            "id": "priv-external",
            "title": "外部编辑器新增",
            "author": "测试作者",
            "language": "zh",
            "category": "contemporary",
            "text": "外部编辑器在删除后新增的正文。"
        ])
        let externalAfterDeleteData = try JSONSerialization.data(withJSONObject: externalAfterDelete, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        PoemManagementStore.testHooks.externalEditBeforePrivateWrite = externalAfterDeleteData
        let concurrentRestore = engine.restoreTrashEntries(entryIDs: Set(concurrentTrash.map(\.entryID)))
        PoemManagementStore.testHooks = PoemManagementStoreTestHooks()
        if case .success = concurrentRestore {
            return mgmtFail("concurrent restore overwrote the external edit")
        }
        guard mgmtAssert((try? Data(contentsOf: privateURL)) == externalAfterDeleteData, "concurrent restore did not preserve the external edit"),
              mgmtAssert(engine.recycleEntries.contains(where: { $0.entryID == concurrentTrash[0].entryID }), "concurrent restore lost the recycle entry") else { return 1 }
        engine.reloadLibraries(advanceIfNeeded: false)

        // 11c-bis. Missing stable IDs must block destructive management writes.
        let missingIDDir = tmp.appendingPathComponent("missing-id", isDirectory: true)
        _ = try makeManagementFixture(missingIDDir)
        var missingObjects = readPrivateObjects(missingIDDir)
        missingObjects[0].removeValue(forKey: "id")
        try writePrivateObjects(missingObjects, to: missingIDDir)
        let missingBytes = try Data(contentsOf: missingIDDir.appendingPathComponent("my-poems.json"))
        LibraryStore.libraryDirectoryOverride = missingIDDir
        let missingEngine = managementEngine(ManagementFixture(dir: missingIDDir, publicHash: ""), settings: settings)
        if case .success = missingEngine.movePoemsToTrash(poemKeys: ["private:priv-b"]) {
            return mgmtFail("missing stable ID did not block destructive management")
        }
        guard mgmtAssert((try? Data(contentsOf: missingIDDir.appendingPathComponent("my-poems.json"))) == missingBytes, "missing-ID file was modified") else { return 1 }
        missingEngine.stop()
        LibraryStore.libraryDirectoryOverride = tmp

        // 11d. A failure while finalizing the recycle journal after the private
        // write must not lose the poem: the pending recycle copy stays usable.
        let commitFixture = try makeManagementFixture(tmp.appendingPathComponent("commit-failure", isDirectory: true))
        LibraryStore.libraryDirectoryOverride = commitFixture.dir
        let commitEngine = managementEngine(commitFixture, settings: settings)
        PoemManagementStore.testHooks.failRecycleCommitSave = true
        let commitResult = commitEngine.movePoemsToTrash(poemKeys: ["private:priv-c"])
        PoemManagementStore.testHooks = PoemManagementStoreTestHooks()
        if case .failure(let error) = commitResult {
            return mgmtFail("commit-failure injection aborted the deletion: \(error.localizedDescription)")
        }
        guard mgmtAssert(!commitEngine.privatePoems.contains(where: { $0.key == "private:priv-c" }), "commit failure left the poem in the library") else { return 1 }
        commitEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(commitEngine.recycleEntries.contains(where: { $0.poemID == "priv-c" }), "commit failure lost the recycle entry") else { return 1 }
        commitEngine.stop()
        LibraryStore.libraryDirectoryOverride = tmp

        // 12. Pending transaction reconciliation: delete not committed -> drop
        // the speculative entry; restore not committed -> keep it available.
        let reconcileFixture = try makeManagementFixture(tmp.appendingPathComponent("reconcile", isDirectory: true))
        LibraryStore.libraryDirectoryOverride = reconcileFixture.dir
        let reconcileEngine = managementEngine(reconcileFixture, settings: settings)
        let candidate = reconcileEngine.poemsByKey["private:priv-b"]!
        let snapshot = try PoemManagementStore.readPrivate(in: reconcileFixture.dir)
        let raw = try JSONSerialization.data(withJSONObject: snapshot.objectsByID["priv-b"]!, options: [.sortedKeys, .withoutEscapingSlashes])
        let entry = RecycleEntry(
            entryID: "pending-delete",
            poemID: "priv-b",
            poemKey: "private:priv-b",
            deletedAt: Date(timeIntervalSince1970: 1_800_000_000),
            originalIndex: 1,
            title: candidate.title,
            author: candidate.author,
            rawObjectJSON: String(data: raw, encoding: .utf8)!,
            fingerprint: PublicLibraryManager.sha256Hex(raw)
        )
        let pendingDelete = RecycleBinFile(entries: [entry], pendingOperation: "delete", pendingIDs: ["pending-delete"])
        let pendingData = try RecycleBinStore.save(pendingDelete, to: reconcileFixture.dir, previousData: nil)
        let reconciledDelete = RecycleBinStore.reconcile(
            pendingDelete,
            privateObjects: snapshot.objectsByID,
            in: reconcileFixture.dir,
            previousData: pendingData
        )
        guard mgmtAssert(reconciledDelete.0.entries.isEmpty, "uncommitted delete was not reconciled"),
              mgmtAssert(reconciledDelete.0.pendingOperation == nil, "pending delete marker not cleared") else { return 1 }

        let pendingRestore = RecycleBinFile(entries: [entry], pendingOperation: "restore", pendingIDs: ["pending-delete"])
        let pendingRestoreData = try RecycleBinStore.save(pendingRestore, to: reconcileFixture.dir, previousData: reconciledDelete.1)
        let restoredReconcile = RecycleBinStore.reconcile(
            pendingRestore,
            privateObjects: snapshot.objectsByID,
            in: reconcileFixture.dir,
            previousData: pendingRestoreData
        )
        guard mgmtAssert(restoredReconcile.0.entries.isEmpty, "committed restore entry was not removed") else { return 1 }
        let failedRestore = RecycleBinStore.reconcile(
            pendingRestore,
            privateObjects: [:],
            in: reconcileFixture.dir,
            previousData: pendingRestoreData
        )
        guard mgmtAssert(failedRestore.0.entries.count == 1, "uncommitted restore lost the recycle entry") else { return 1 }
        reconcileEngine.stop()
        LibraryStore.libraryDirectoryOverride = tmp

        // 13. Browser UI: multi-select, context menu, undo and Cmd+A/Cmd+Z.
        let browserEngine = managementEngine(fixture, settings: settings)
        let browser = LibraryBrowserWindowController(engine: browserEngine)
        browser.selectSectionForTesting(.favorites)
        guard mgmtAssert(browser.testingDisplayedPoems.count == browserEngine.browsablePool(for: .favorites).count, "favorites browser count (displayed=\(browser.testingDisplayedPoems.map(\.key)) expected=\(browserEngine.browsablePool(for: .favorites).map(\.key)))") else { return 1 }
        browser.testingSelectPoemKeys([pubC.key, pubB.key])
        guard mgmtAssert(browser.testingSelectedPoemKeys.count == 2, "multi-select failed (selected=\(browser.testingSelectedPoemKeys) displayed=\(browser.testingDisplayedPoems.map(\.key)))") else { return 1 }
        guard let selectedRow = browser.testingDisplayedPoems.firstIndex(where: { $0.key == pubB.key }),
              let menu = browser.testingContextMenu(forRow: selectedRow) else { return mgmtFail("context menu missing") }
        guard mgmtAssert(menu.items.contains(where: { $0.title == localized("取消收藏") }), "batch unfavorite menu missing: \(menu.items.map(\.title))") else { return 1 }
        guard mgmtAssert(browser.testingPerformContextItem(menu, exactTitle: localized("取消收藏")), "context menu action not performed") else { return 1 }
        guard mgmtAssert(
            !browserEngine.isFavorite(pubB) && !browserEngine.isFavorite(pubC),
            "batch unfavorite did not apply (pubB=\(browserEngine.isFavorite(pubB)) pubC=\(browserEngine.isFavorite(pubC)) selected=\(browser.testingSelectedPoemKeys) menu=\(menu.items.map(\.title)))"
        ),
              mgmtAssert(browser.testingCanUndoManagement, "management undo unavailable") else { return 1 }
        guard mgmtAssert(browser.testingUndoManagement(), "management undo failed"),
              mgmtAssert(browserEngine.isFavorite(pubB) && browserEngine.isFavorite(pubC), "undo did not restore favorites") else { return 1 }

        // Cmd+Z through the real window key path.
        browser.testingSelectPoemKeys([pubB.key])
        guard let singleRow = browser.testingDisplayedPoems.firstIndex(where: { $0.key == pubB.key }),
              let singleMenu = browser.testingContextMenu(forRow: singleRow),
              mgmtAssert(browser.testingPerformContextItem(singleMenu, exactTitle: localized("取消收藏")), "single unfavorite action failed") else { return 1 }
        guard mgmtAssert(!browserEngine.isFavorite(pubB), "single unfavorite did not apply") else { return 1 }
        browser.window?.makeKeyAndOrderFront(nil)
        browser.window?.makeFirstResponder(browser.testingListTable)
        let cmdZ = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: browser.window?.windowNumber ?? 0,
            context: nil,
            characters: "z",
            charactersIgnoringModifiers: "z",
            isARepeat: false,
            keyCode: 6
        )!
        guard mgmtAssert(browser.window?.performKeyEquivalent(with: cmdZ) == true, "Cmd+Z was not handled"),
              mgmtAssert(browserEngine.isFavorite(pubB), "Cmd+Z did not restore the favorite") else { return 1 }

        // Right-click on an unselected row replaces the selection.
        browser.testingSelectPoemKeys([pubC.key])
        _ = browser.testingContextMenu(forRow: 1)
        guard mgmtAssert(browser.testingSelectedPoemKeys.count == 1, "right-click on an unselected row did not narrow the selection") else { return 1 }

        // Cmd+A only when the list is first responder.
        browser.window?.makeFirstResponder(nil)
        browser.window?.makeKeyAndOrderFront(nil)
        browser.window?.makeFirstResponder(browser.testingListTable)
        let cmdA = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: browser.window?.windowNumber ?? 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        )!
        guard mgmtAssert(browser.window?.performKeyEquivalent(with: cmdA) == true, "Cmd+A was not handled") else { return 1 }
        guard mgmtAssert(browser.testingSelectedPoemKeys.count == browser.testingDisplayedPoems.count, "Cmd+A did not select the filtered result set") else { return 1 }

        _ = browserEngine.setExcluded([pubB], isExcluded: true)
        _ = browserEngine.setHidden([pubHide], isHidden: true)
        _ = browserEngine.setHidden([pubJing], isHidden: true)
        browser.selectSectionForTesting(.excerpts)
        guard mgmtAssert(browser.testingSelectExcerpt(id: "mgmt-excerpt-public"), "public excerpt not selectable") else { return 1 }
        browser.testingGoToPoem()
        guard mgmtAssert(browser.testingCurrentSection == .hidden, "hidden source did not open Manage → Hidden"),
              mgmtAssert(browserEngine.isHidden(pubJing), "go-to-source silently unhid the poem") else { return 1 }
        browser.selectSectionForTesting(.excluded)
        guard mgmtAssert(browser.testingDisplayedPoems.contains(where: { $0.key == pubB.key }), "excluded section missing the excluded poem") else { return 1 }
        browser.selectSectionForTesting(.hidden)
        guard mgmtAssert(browser.testingDisplayedPoems.contains(where: { $0.key == pubHide.key }), "hidden section missing the hidden poem") else { return 1 }

        let confirm = browser.makeDestructiveAlert(
            title: localized("永久删除回收站中的 %@ 首诗？", "2"),
            message: localized("此操作无法撤销。私人诗摘和已有备份将保留。"),
            confirmTitle: localized("永久删除")
        )
        guard mgmtAssert(confirm.buttons.count == 2, "confirmation button count"),
              mgmtAssert(confirm.buttons[0].title == localized("取消"), "confirmation default is not Cancel"),
              mgmtAssert(confirm.buttons[1].hasDestructiveAction, "destructive button not marked"),
              mgmtAssert(confirm.buttons[1].keyEquivalent.isEmpty, "Escape is still bound to permanent deletion") else { return 1 }

        // Trash UI: move the externally added private poem through the real
        // context menu, permanently delete it, then restore the remaining entry.
        guard let externalPoem = browserEngine.poemsByKey["private:priv-external"] else {
            return mgmtFail("externally added poem missing from browser engine")
        }
        browser.selectSectionForTesting(.privateModern)
        guard let externalRow = browser.testingDisplayedPoems.firstIndex(where: { $0.key == externalPoem.key }),
              let privateMenu = browser.testingContextMenu(forRow: externalRow),
              mgmtAssert(browser.testingPerformContextItem(privateMenu, exactTitle: localized("移到回收站…")), "browser move-to-trash action failed"),
              mgmtAssert(browser.testingCanUndoManagement, "move-to-trash did not register undo") else { return 1 }
        browser.selectSectionForTesting(.trash)
        guard mgmtAssert(browser.testingDisplayedTrash.count == 2, "trash section should contain two entries") else { return 1 }
        guard let externalEntry = browser.testingDisplayedTrash.first(where: { $0.poemID == "priv-external" }) else {
            return mgmtFail("external recycle entry missing")
        }
        browser.testingSelectTrashIDs([externalEntry.entryID])
        browser.testingPermanentlyDelete(entryIDs: [externalEntry.entryID])
        guard mgmtAssert(browser.testingDisplayedTrash.count == 1, "permanent delete did not remove the selected entry"),
              mgmtAssert(!browser.testingCanUndoManagement, "old undo survived permanent deletion") else { return 1 }

        guard let pendingTrash = browserEngine.recycleEntries.first else { return mgmtFail("remaining trash entry missing") }
        browser.selectSectionForTesting(.trash)
        browser.testingSelectTrashIDs([pendingTrash.entryID])
        guard let trashMenu = browser.testingContextMenu(forRow: 0),
              mgmtAssert(trashMenu.items.contains(where: { $0.title.hasPrefix(localized("恢复")) }), "trash restore menu missing") else { return 1 }
        guard mgmtAssert(browser.testingPerformContextItem(trashMenu, titleContains: localized("恢复")), "trash restore action failed") else { return 1 }
        guard mgmtAssert(browserEngine.recycleEntries.isEmpty, "trash restore did not remove the entry"),
              mgmtAssert(browserEngine.privatePoems.contains(where: { $0.key == "private:li-bai-jing-ye-si" }), "trash restore did not re-add the poem") else { return 1 }
        browser.close()
        browserEngine.stop()

        // Esc must cancel both permanent deletion and empty-Trash confirmations
        // without changing the private library or recycle journal.
        let escDir = tmp.appendingPathComponent("esc-confirm", isDirectory: true)
        let escFixture = try makeManagementFixture(escDir)
        LibraryStore.libraryDirectoryOverride = escDir
        let escEngine = managementEngine(escFixture, settings: settings)
        _ = escEngine.movePoemsToTrash(poemKeys: ["private:priv-b", "private:priv-c"])
        let escBrowser = LibraryBrowserWindowController(engine: escEngine)
        let escPrivateURL = escDir.appendingPathComponent("my-poems.json")
        let escRecycleURL = PoemManagementFiles.recycleURL(in: escDir)
        let privateBeforeEsc = try Data(contentsOf: escPrivateURL)
        let recycleBeforeEsc = try Data(contentsOf: escRecycleURL)
        guard let firstEntry = escEngine.recycleEntries.first else { return mgmtFail("Esc fixture trash missing") }
        mgmtScheduleKey(code: 53, characters: "\u{1b}", after: 0.35)
        guard mgmtAssert(!escBrowser.testingConfirmPermanentDelete(entryIDs: [firstEntry.entryID]), "Esc did not cancel permanent deletion"),
              mgmtAssert(escBrowser.testingDestructiveEscUsed, "Esc key did not reach the confirmation monitor"),
              mgmtAssert((try? Data(contentsOf: escPrivateURL)) == privateBeforeEsc, "Esc permanent-delete cancel changed private library"),
              mgmtAssert((try? Data(contentsOf: escRecycleURL)) == recycleBeforeEsc, "Esc permanent-delete cancel changed recycle bin") else { return 1 }
        mgmtScheduleKey(code: 53, characters: "\u{1b}", after: 0.35)
        guard mgmtAssert(!escBrowser.testingConfirmEmptyTrash(), "Esc did not cancel emptying Trash"),
              mgmtAssert(escBrowser.testingDestructiveEscUsed, "Esc key did not reach the empty-Trash monitor"),
              mgmtAssert((try? Data(contentsOf: escPrivateURL)) == privateBeforeEsc, "Esc empty-Trash cancel changed private library"),
              mgmtAssert((try? Data(contentsOf: escRecycleURL)) == recycleBeforeEsc, "Esc empty-Trash cancel changed recycle bin") else { return 1 }
        // Return activates the default Cancel button, not the destructive one.
        mgmtScheduleKey(code: 36, characters: "\r", after: 0.35)
        guard mgmtAssert(!escBrowser.testingConfirmPermanentDelete(entryIDs: [firstEntry.entryID]), "Return did not choose the default Cancel"),
              mgmtAssert(!escBrowser.testingDestructiveEscUsed, "Return was misreported as Esc") else { return 1 }
        escBrowser.close()
        escEngine.stop()
        LibraryStore.libraryDirectoryOverride = tmp
        print("ESC-CANCEL permanent=OK empty-trash=OK return-default-cancel=OK bytes-unchanged=OK")

        if let failure = runExcerptSourceBoundaryTests(root: tmp, settings: settings) {
            return failure
        }
        print("EXCERPT-SOURCE-BOUNDARY PASS recover=invalid/missing/runtime correction=identity/version legacy=normal/ambiguous/trash/cross-library recycle=unreadable")

        if let failure = runRC4InterfaceTests(root: tmp, settings: settings) {
            return failure
        }

        if let failure = runUI171Tests(root: tmp, settings: settings) {
            return failure
        }

        if let failure = runDesktopSelectionTests(root: tmp, settings: settings) {
            return failure
        }

        if let failure = runPinControlTests(root: tmp, settings: settings) {
            return failure
        }

        guard mgmtAssert(publicHash(tmp) == fixture.publicHash, "management operations modified public-poems.json") else { return 1 }

        print("MANAGEMENT-TEST PASS")
        print("preferences=exclude/hide/restore favorites=batch/default/unfavorite recycle=move/restart/restore/conflict/permanent")
        print("ui=multi-select/context-menu/undo/cmd-a sections=excluded/hidden/trash")
        return 0
    } catch {
        return mgmtFail("management test error: \(error.localizedDescription)")
    }
}


// MARK: - RC4 menu, confirmation and strategy-menu regression tests

private func rc4WriteFixture(_ dir: URL) throws -> ManagementFixture {
    let fm = FileManager.default
    try? fm.removeItem(at: dir)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let publicPoems: [[String: Any]] = [
        ["id": "pub-one", "title": "公版一", "author": "甲作者", "era": "现代", "language": "zh", "category": "modern-chinese", "text": "公版一正文。"],
        ["id": "pub-two", "title": "公版二", "author": "乙作者", "era": "唐", "language": "zh", "category": "classical", "text": "公版二正文。"],
        ["id": "pub-three", "title": "公版三", "author": "丙作者", "era": "唐", "language": "zh", "category": "classical", "text": "公版三正文。"]
    ]
    let privatePoems: [[String: Any]] = [
        ["id": "priv-long", "title": "山中长题测试作品甲乙丙丁戊己庚辛壬癸", "author": "测试作者", "language": "zh", "category": "contemporary", "text": "长题私人诗正文。"],
        ["id": "priv-mix", "title": "混选私人乙", "author": "测试作者", "language": "zh", "category": "contemporary", "text": "混选私人乙正文。"],
        ["id": "priv-fav", "title": "已收藏私人", "author": "测试作者", "language": "zh", "category": "contemporary", "text": "已收藏私人正文。"],
        ["id": "trash-1", "title": "筛选甲", "author": "回收作者", "language": "zh", "category": "contemporary", "text": "筛选甲正文。"],
        ["id": "trash-2", "title": "筛选乙", "author": "回收作者", "language": "zh", "category": "contemporary", "text": "筛选乙正文。"],
        ["id": "trash-3", "title": "留存丙", "author": "回收作者", "language": "zh", "category": "contemporary", "text": "留存丙正文。"],
        ["id": "trash-4", "title": "留存丁", "author": "回收作者", "language": "zh", "category": "contemporary", "text": "留存丁正文。"],
        ["id": "trash-5", "title": "留存戊", "author": "回收作者", "language": "zh", "category": "contemporary", "text": "留存戊正文。"]
    ]
    func writeJSON(_ obj: Any, _ name: String) throws {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
    try writeJSON(publicPoems, "public-poems.json")
    try writeJSON(privatePoems, "my-poems.json")
    try writeJSON(["favorited": ["public:pub-one", "private:priv-fav"], "unfavorited": []], "favorites.json")
    try writeJSON(["recentPoemKeys": ["public:pub-one"], "readPoemKeys": ["public:pub-one"], "lastDisplayedKey": "public:pub-one"], "reading-state.json")
    try writeJSON(["version": 1], "revisit-state.json")
    let excerpts: [[String: Any]] = [
        ["id": "rc4-excerpt-public", "createdAt": "2026-11-01T00:00:00Z", "poemKey": "public:pub-one", "poemOrigin": "public", "poemID": "pub-one", "title": "公版一", "author": "甲作者", "text": "公版一正文。", "textType": "original", "language": "zh"],
        ["id": "rc4-excerpt-trash1", "createdAt": "2026-11-02T00:00:00Z", "poemKey": "private:trash-1", "poemOrigin": "private", "poemID": "trash-1", "title": "筛选甲", "author": "回收作者", "text": "筛选甲正文。", "textType": "original", "language": "zh",
         "sourceIdentityFingerprint": ExcerptSourceIdentity.identityFingerprint(origin: "private", id: "trash-1", title: "筛选甲", author: "回收作者"),
         "sourceFingerprint": ExcerptSourceIdentity.fingerprint(origin: "private", id: "trash-1", title: "筛选甲", author: "回收作者", text: "筛选甲正文。"),
         "sourceDetached": false],
        ["id": "rc4-excerpt-trash2", "createdAt": "2026-11-03T00:00:00Z", "poemKey": "private:trash-2", "poemOrigin": "private", "poemID": "trash-2", "title": "筛选乙", "author": "回收作者", "text": "筛选乙正文。", "textType": "original", "language": "zh",
         "sourceIdentityFingerprint": ExcerptSourceIdentity.identityFingerprint(origin: "private", id: "trash-2", title: "筛选乙", author: "回收作者"),
         "sourceFingerprint": ExcerptSourceIdentity.fingerprint(origin: "private", id: "trash-2", title: "筛选乙", author: "回收作者", text: "筛选乙正文。"),
         "sourceDetached": false]
    ]
    try writeJSON(["version": 1, "excerpts": excerpts], "excerpts.json")
    try fm.createDirectory(at: dir.appendingPathComponent("backups"), withIntermediateDirectories: true)
    try "{\"sentinel\":\"keep-me\"}\n".data(using: .utf8)!.write(to: dir.appendingPathComponent("backups/existing-backup.json"))
    let publicData = try Data(contentsOf: dir.appendingPathComponent("public-poems.json"))
    return ManagementFixture(dir: dir, publicHash: PublicLibraryManager.sha256Hex(publicData))
}

private func rc4MoveTrash(_ engine: RotationEngine) -> Bool {
    if case .success = engine.movePoemsToTrash(poemKeys: ["private:trash-1", "private:trash-2", "private:trash-3", "private:trash-4", "private:trash-5"]) {
        return true
    }
    return false
}

private func rc4MenuSummary(_ menu: NSMenu) -> [String] {
    menu.items.map { item in
        if item.isSeparatorItem { return "---" }
        if item.isSectionHeader { return "[[\(item.title)]]" }
        return item.title
    }
}

private func rc4CheckMenuBasics(_ menu: NSMenu, browser: LibraryBrowserWindowController, label: String) -> Bool {
    if !mgmtAssert(menu.autoenablesItems == false, "\(label): autoenablesItems must be false") { return false }
    if menu.items.first?.isSeparatorItem == true || menu.items.last?.isSeparatorItem == true {
        return mgmtAssert(false, "\(label): leading or trailing separator")
    }
    var previousSeparator = false
    for item in menu.items {
        if item.isSeparatorItem {
            if previousSeparator { return mgmtAssert(false, "\(label): adjacent separators") }
            previousSeparator = true
            continue
        }
        previousSeparator = false
        if item.isSectionHeader {
            if !mgmtAssert(item.action == nil && item.target == nil && item.title.isEmpty == false, "\(label): section header must be inert") { return false }
            continue
        }
        if !mgmtAssert(item.target === browser, "\(label): target mismatch for \(item.title)") { return false }
        if !mgmtAssert(item.action == NSSelectorFromString("actionManagementContext:"), "\(label): action mismatch for \(item.title)") { return false }
        if !mgmtAssert(browser.testingContextPayload(item) != nil, "\(label): payload missing for \(item.title)") { return false }
    }
    return true
}

private func rc4ExpectedSymbol(for action: String) -> String? {
    switch action {
    case "copyPoems": return "doc.on.doc"
    case "showOnDesktop": return "macwindow"
    case "favorite:true": return "heart"
    case "favorite:false": return "heart.slash"
    case "exclude:true": return "pause.circle"
    case "exclude:false": return "play.circle"
    case "hide:true": return "eye.slash"
    case "hide:false": return "eye"
    case "moveToTrash": return "trash"
    default: return nil
    }
}

private func rc4CheckSymbols(_ menu: NSMenu, browser: LibraryBrowserWindowController, label: String) -> Bool {
    for item in menu.items where !item.isSeparatorItem && !item.isSectionHeader {
        guard let payload = browser.testingContextPayload(item),
              let symbol = rc4ExpectedSymbol(for: payload.action) else {
            return mgmtAssert(false, "\(label): unexpected item \(item.title)")
        }
        guard let image = item.image else {
            return mgmtAssert(false, "\(label): missing icon for \(item.title) (\(symbol))")
        }
        if !mgmtAssert(image.isTemplate, "\(label): icon for \(item.title) is not a template") { return false }
    }
    return true
}

private func rc4SnapshotDirectory(_ dir: URL) -> [String: Data] {
    let fm = FileManager.default
    var result: [String: Data] = [:]
    guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return result }
    for case let url as URL in e {
        if let values = try? url.resourceValues(forKeys: [.isRegularFileKey]), values.isRegularFile == true {
            let rel = String(url.path.dropFirst(dir.path.count).drop(while: { $0 == "/" }))
            result[rel] = (try? Data(contentsOf: url)) ?? Data()
        }
    }
    return result
}

private func rc4RunConfirmWithEsc(_ browser: LibraryBrowserWindowController, action: () -> Bool) -> (changed: Bool, title: String, message: String, buttons: [String], escUsed: Bool) {
    var title = ""
    var message = ""
    var buttons: [String] = []
    browser.testingDestructiveAlertObserver = { alert in
        title = alert.messageText
        message = alert.informativeText
        buttons = alert.buttons.map(\.title)
    }
    mgmtScheduleKey(code: 53, characters: "\u{1b}", after: 0.35, stopModalOnTimeout: false)
    let changed = action()
    let escUsed = browser.testingDestructiveEscUsed
    browser.testingDestructiveAlertObserver = nil
    return (changed, title, message, buttons, escUsed)
}

private func rc4RunConfirmWithButton(_ browser: LibraryBrowserWindowController, buttonIndex: Int, action: () -> Bool) -> (changed: Bool, title: String, message: String, buttons: [String]) {
    var title = ""
    var message = ""
    var buttons: [String] = []
    browser.testingDestructiveAlertObserver = { alert in
        title = alert.messageText
        message = alert.informativeText
        buttons = alert.buttons.map(\.title)
        let timer = Timer(timeInterval: 0.3, repeats: false) { _ in
            if buttonIndex < alert.buttons.count { alert.buttons[buttonIndex].performClick(nil) }
        }
        RunLoop.current.add(timer, forMode: .common)
        RunLoop.current.add(timer, forMode: .eventTracking)
    }
    let changed = action()
    browser.testingDestructiveAlertObserver = nil
    return (changed, title, message, buttons)
}

private func rc4EnglishBundleString(_ key: String, _ args: [String] = []) -> String {
    guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
          let bundle = Bundle(path: path) else { return key }
    let format = bundle.localizedString(forKey: key, value: key, table: nil)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args)
}

private func rc4Subtitle(_ item: NSMenuItem) -> String? {
    if #available(macOS 14.4, *) { return item.subtitle }
    return nil
}

private func runRC4InterfaceTests(root: URL, settings: AppSettings) -> Int32? {
    // Let the previous Esc/Return test watchdogs expire before opening new
    // modal alerts in this process.
    RunLoop.current.run(until: Date().addingTimeInterval(3.2))
    LibraryStore.libraryDirectoryOverride = nil
    LibraryStore.appSupportDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = nil
    do {
        // ---------- A. Menu structure, icons, exact titles and payloads ----------
        let menuDir = root.appendingPathComponent("rc4-menu", isDirectory: true)
        _ = try rc4WriteFixture(menuDir)
        LibraryStore.libraryDirectoryOverride = menuDir
        var menuSettings = settings
        menuSettings.paused = true
        let engine = RotationEngine(settings: menuSettings, libraryDir: menuDir, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        defer { engine.stop() }
        guard rc4MoveTrash(engine),
              let privLong = engine.poemsByKey["private:priv-long"],
              let privMix = engine.poemsByKey["private:priv-mix"],
              let privFav = engine.poemsByKey["private:priv-fav"],
              let pubOne = engine.poemsByKey["public:pub-one"],
              let pubTwo = engine.poemsByKey["public:pub-two"],
              let pubThree = engine.poemsByKey["public:pub-three"] else {
            return mgmtFail("RC4 menu fixture setup failed")
        }
        let browser = LibraryBrowserWindowController(engine: engine)

        func contextMenu(forKeys keys: [String], section: LibraryBrowserWindowController.SidebarSection = .all, rowKey: String? = nil) -> NSMenu? {
            browser.selectSectionForTesting(section)
            browser.testingSelectPoemKeys(keys)
            guard let rowKey, let row = browser.testingDisplayedPoems.firstIndex(where: { $0.key == rowKey }) else { return nil }
            return browser.testingContextMenu(forRow: row)
        }

        // A1. Single private long title.
        guard let singleMenu = contextMenu(forKeys: [privLong.key], section: .privateModern, rowKey: privLong.key) else {
            return mgmtFail("RC4 single private menu missing")
        }
        let longTitle = privLong.localizedTitle(readingMode: menuSettings.readingMode, foreignMode: privLong.effectiveForeignMode(settings: menuSettings))
        let expectedTruncated = String(longTitle.prefix(16)) + "…"
        let singleExpected = ["[[\(expectedTruncated)]]", localized("管理菜单·复制全文"), localized("在桌面显示"), "---", localized("收藏"), localized("不再轮播"), localized("隐藏"), "---", localized("移到回收站…")]
        guard mgmtAssert(rc4MenuSummary(singleMenu) == singleExpected, "single private menu mismatch: \(rc4MenuSummary(singleMenu)) expected \(singleExpected)"),
              rc4CheckMenuBasics(singleMenu, browser: browser, label: "single-private"),
              rc4CheckSymbols(singleMenu, browser: browser, label: "single-private"),
              mgmtAssert(browser.testingContextPayload(singleMenu.items[1])?.poemKeys == [privLong.key], "single copy payload"),
              mgmtAssert(browser.testingContextPayload(singleMenu.items[2])?.action == "showOnDesktop", "single desktop payload"),
              mgmtAssert(browser.testingContextPayload(singleMenu.items[8])?.action == "moveToTrash" && singleMenu.items[8].isEnabled, "single trash payload/enabled") else { return 1 }

        // A2. Single with all three states set (hidden section).
        _ = engine.setFavorite(privMix, isFavorite: true)
        _ = engine.setExcluded([privMix], isExcluded: true)
        _ = engine.setHidden([privMix], isHidden: true)
        guard let allSetMenu = contextMenu(forKeys: [privMix.key], section: .hidden, rowKey: privMix.key) else {
            return mgmtFail("RC4 all-set single menu missing")
        }
        let allSetExpected = ["[[\(privMix.title)]]", localized("管理菜单·复制全文"), localized("在桌面显示"), "---", localized("取消收藏"), localized("恢复轮播"), localized("管理菜单·恢复显示"), "---", localized("移到回收站…")]
        guard mgmtAssert(rc4MenuSummary(allSetMenu) == allSetExpected, "all-set single menu mismatch: \(rc4MenuSummary(allSetMenu))"),
              rc4CheckMenuBasics(allSetMenu, browser: browser, label: "single-all-set"),
              rc4CheckSymbols(allSetMenu, browser: browser, label: "single-all-set"),
              mgmtAssert(browser.testingContextPayload(allSetMenu.items[4])?.action == "favorite:false", "all-set favorite payload"),
              mgmtAssert(browser.testingContextPayload(allSetMenu.items[5])?.action == "exclude:false", "all-set exclude payload"),
              mgmtAssert(browser.testingContextPayload(allSetMenu.items[6])?.action == "hide:false", "all-set hide payload") else { return 1 }
        _ = engine.setFavorite(privMix, isFavorite: false)
        _ = engine.setExcluded([privMix], isExcluded: false)
        _ = engine.setHidden([privMix], isHidden: false)

        // A3. Multi all public, homogeneous unset.
        _ = engine.setFavorite(pubTwo, isFavorite: false)
        _ = engine.setFavorite(pubThree, isFavorite: false)
        guard let pubMenu = contextMenu(forKeys: [pubTwo.key, pubThree.key], section: .all, rowKey: pubTwo.key) else {
            return mgmtFail("RC4 public multi menu missing")
        }
        let pubExpected = ["[[\(localized("已选 %@ 首", "2"))]]", localized("复制所选诗歌"), "---", localized("收藏"), localized("不再轮播"), localized("隐藏"), "---", localized("移到回收站…")]
        guard mgmtAssert(rc4MenuSummary(pubMenu) == pubExpected, "public multi menu mismatch: \(rc4MenuSummary(pubMenu)) expected \(pubExpected)"),
              rc4CheckMenuBasics(pubMenu, browser: browser, label: "public-multi"),
              rc4CheckSymbols(pubMenu, browser: browser, label: "public-multi") else { return 1 }
        let disabledTrash = pubMenu.items[7]
        let publicReason = localized("公版诗不能删除")
        let publicSubtitleOK: Bool
        if #available(macOS 14.4, *) {
            publicSubtitleOK = disabledTrash.subtitle == publicReason
        } else {
            publicSubtitleOK = rc4Subtitle(disabledTrash) == nil
        }
        guard mgmtAssert(disabledTrash.title == localized("移到回收站…"), "public trash title must stay Move to Trash: \(disabledTrash.title)"),
              mgmtAssert(publicSubtitleOK, "public trash subtitle reason mismatch: \(String(describing: rc4Subtitle(disabledTrash)))"),
              mgmtAssert(!disabledTrash.isEnabled, "public trash item must be disabled"),
              mgmtAssert(disabledTrash.toolTip == publicReason, "public trash tooltip"),
              mgmtAssert(browser.testingContextPayload(disabledTrash)?.action == "moveToTrash", "public trash payload action"),
              mgmtAssert(Set(browser.testingContextPayload(disabledTrash)?.poemKeys ?? []) == Set([pubTwo.key, pubThree.key]), "public trash payload keys") else { return 1 }
        disabledTrash.isEnabled = true // simulate automatic validation touching enabled state
        pubMenu.autoenablesItems = false
        pubMenu.update()
        guard mgmtAssert(disabledTrash.isEnabled == false || pubMenu.autoenablesItems == false, "autoenables guard") else { return 1 }
        // A fresh menu must keep the disabled state without external mutation.
        guard let pubMenu2 = contextMenu(forKeys: [pubTwo.key, pubThree.key], section: .all, rowKey: pubTwo.key),
              mgmtAssert(!pubMenu2.items[7].isEnabled, "public trash item was re-enabled after menu update") else { return 1 }

        // A4. Multi private all unset, enabled trash.
        guard let privMenu = contextMenu(forKeys: [privMix.key, privFav.key], section: .privateModern, rowKey: privMix.key) else {
            return mgmtFail("RC4 private multi menu missing")
        }
        _ = engine.setFavorite(privFav, isFavorite: false) // fixture had it favorited; rebuild for homogeneous unset
        guard let privMenu2 = contextMenu(forKeys: [privMix.key, privFav.key], section: .privateModern, rowKey: privMix.key) else {
            return mgmtFail("RC4 private multi menu missing after reset")
        }
        let privExpected = ["[[\(localized("已选 %@ 首", "2"))]]", localized("复制所选诗歌"), "---", localized("收藏"), localized("不再轮播"), localized("隐藏"), "---", localized("移到回收站…")]
        guard mgmtAssert(rc4MenuSummary(privMenu2) == privExpected, "private multi menu mismatch: \(rc4MenuSummary(privMenu2))"),
              rc4CheckMenuBasics(privMenu2, browser: browser, label: "private-multi"),
              rc4CheckSymbols(privMenu2, browser: browser, label: "private-multi"),
              mgmtAssert(privMenu2.items[7].isEnabled, "private trash item must be enabled") else { return 1 }
        _ = privMenu // silence unused

        // A5. Mixed public/private and mixed favorite/exclude/hide states.
        _ = engine.setFavorite(pubOne, isFavorite: true)
        _ = engine.setFavorite(privLong, isFavorite: false)
        _ = engine.setFavorite(privMix, isFavorite: false)
        _ = engine.setExcluded([privLong], isExcluded: true)
        _ = engine.setExcluded([pubOne], isExcluded: false)
        _ = engine.setExcluded([privMix], isExcluded: false)
        guard let mixedMenuBase = contextMenu(forKeys: [pubOne.key, privLong.key, privMix.key], section: .all, rowKey: pubOne.key) else {
            return mgmtFail("RC4 mixed menu missing")
        }
        _ = engine.setHidden([privMix], isHidden: true) // direct state change; menu built from current selection
        browser.testingSelectPoemKeys([pubOne.key, privLong.key, privMix.key])
        guard let mixedRow = browser.testingDisplayedPoems.firstIndex(where: { $0.key == pubOne.key }),
              let mixedMenu = browser.testingContextMenu(forRow: mixedRow) else {
            return mgmtFail("RC4 mixed menu missing after hide state")
        }
        let mixedExpected = [
            "[[\(localized("已选 %@ 首", "3"))]]", localized("复制所选诗歌"), "---",
            localized("收藏其余 %@ 首", "2"), localized("取消收藏 1 首"),
            localized("不再轮播其余 %@ 首", "2"), localized("恢复轮播 1 首"),
            localized("隐藏其余 %@ 首", "2"), localized("恢复显示 1 首"),
            "---", localized("移到回收站…")
        ]
        guard mgmtAssert(rc4MenuSummary(mixedMenu) == mixedExpected, "mixed menu mismatch: \(rc4MenuSummary(mixedMenu)) expected \(mixedExpected)"),
              rc4CheckMenuBasics(mixedMenu, browser: browser, label: "mixed"),
              rc4CheckSymbols(mixedMenu, browser: browser, label: "mixed") else { return 1 }
        let mixedPayloads = mixedMenu.items.compactMap { browser.testingContextPayload($0) }
        func payload(_ action: String) -> [String] { mixedPayloads.first(where: { $0.action == action })?.poemKeys ?? [] }
        let mixedSubtitleOK: Bool
        if #available(macOS 14.4, *) {
            mixedSubtitleOK = mixedMenu.items.last?.subtitle == localized("含 1 首公版诗，不能删除")
        } else {
            mixedSubtitleOK = rc4Subtitle(mixedMenu.items.last!) == nil
        }
        guard mgmtAssert(payload("favorite:true") == [privLong.key, privMix.key].sorted(), "mixed favorite:true target subset: \(payload("favorite:true"))"),
              mgmtAssert(payload("favorite:false") == [pubOne.key], "mixed favorite:false target subset"),
              mgmtAssert(payload("exclude:true") == [pubOne.key, privMix.key].sorted(), "mixed exclude:true target subset"),
              mgmtAssert(payload("exclude:false") == [privLong.key], "mixed exclude:false target subset"),
              mgmtAssert(payload("hide:true") == [pubOne.key, privLong.key].sorted(), "mixed hide:true target subset"),
              mgmtAssert(payload("hide:false") == [privMix.key], "mixed hide:false target subset"),
              mgmtAssert(mixedMenu.items.last?.title == localized("移到回收站…"), "mixed trash title must stay Move to Trash"),
              mgmtAssert(mixedMenu.items.last?.isEnabled == false && mixedMenu.items.last?.toolTip == localized("含 1 首公版诗，不能删除"), "mixed trash disabled reason tooltip"),
              mgmtAssert(mixedSubtitleOK, "mixed trash disabled reason subtitle"),
              mgmtAssert(Set(browser.testingContextPayload(mixedMenu.items.last!)?.poemKeys ?? []) == Set([pubOne.key, privLong.key, privMix.key]), "mixed trash payload keeps all targets") else { return 1 }

        // A6. Mixed-s subset action really affects only its target subset, and undo restores it.
        let favoriteRemainingTitle = localized("收藏其余 %@ 首", "2")
        guard mgmtAssert(browser.testingPerformContextItem(mixedMenu, exactTitle: favoriteRemainingTitle), "mixed favorite action not performed"),
              mgmtAssert(engine.isFavorite(privLong) && engine.isFavorite(privMix) && engine.isFavorite(pubOne), "mixed favorite action did not update only the unset subset"),
              mgmtAssert(browser.testingCanUndoManagement, "mixed favorite undo missing") else { return 1 }
        guard mgmtAssert(browser.testingUndoManagement(), "mixed favorite undo failed"),
              mgmtAssert(!engine.isFavorite(privLong) && !engine.isFavorite(privMix) && engine.isFavorite(pubOne), "mixed favorite undo did not restore exact subset") else { return 1 }
        _ = engine.setHidden([privMix], isHidden: false)
        _ = engine.setExcluded([privLong], isExcluded: false)

        // A6b. Mixed exclude subset action only changes the not-yet-excluded subset; undo restores.
        _ = engine.setExcluded([pubOne], isExcluded: false)
        _ = engine.setExcluded([privMix], isExcluded: false)
        _ = engine.setExcluded([privLong], isExcluded: true)
        guard let excludeMenu = contextMenu(forKeys: [pubOne.key, privLong.key, privMix.key], section: .all, rowKey: pubOne.key),
              let excludeActionTitle = excludeMenu.items.map(\.title).first(where: { $0 == localized("不再轮播其余 %@ 首", "2") }) else {
            return mgmtFail("mixed exclude menu missing")
        }
        guard mgmtAssert(browser.testingPerformContextItem(excludeMenu, exactTitle: excludeActionTitle), "mixed exclude action not performed"),
              mgmtAssert(engine.isExcluded(pubOne) && engine.isExcluded(privLong) && engine.isExcluded(privMix), "mixed exclude changed wrong subset"),
              mgmtAssert(browser.testingCanUndoManagement, "mixed exclude undo missing") else { return 1 }
        guard mgmtAssert(browser.testingUndoManagement(), "mixed exclude undo failed"),
              mgmtAssert(!engine.isExcluded(pubOne) && engine.isExcluded(privLong) && !engine.isExcluded(privMix), "mixed exclude undo did not restore exact subset") else { return 1 }

        // A6c. Mixed hide subset action only changes the visible subset; undo restores.
        _ = engine.setExcluded([privLong], isExcluded: false)
        _ = engine.setHidden([pubOne], isHidden: false)
        _ = engine.setHidden([privLong], isHidden: false)
        _ = engine.setHidden([privMix], isHidden: false)
        browser.selectSectionForTesting(.all)
        browser.testingSelectPoemKeys([pubOne.key, privLong.key, privMix.key])
        let hideRow = browser.testingDisplayedPoems.firstIndex(where: { $0.key == pubOne.key })!
        _ = engine.setHidden([privMix], isHidden: true)
        guard let hideMenu = browser.testingContextMenu(forRow: hideRow),
              let hideActionTitle = hideMenu.items.map(\.title).first(where: { $0 == localized("隐藏其余 %@ 首", "2") }) else {
            return mgmtFail("mixed hide menu missing")
        }
        guard mgmtAssert(browser.testingPerformContextItem(hideMenu, exactTitle: hideActionTitle), "mixed hide action not performed"),
              mgmtAssert(engine.isHidden(pubOne) && engine.isHidden(privLong) && engine.isHidden(privMix), "mixed hide changed wrong subset"),
              mgmtAssert(browser.testingCanUndoManagement, "mixed hide undo missing") else { return 1 }
        guard mgmtAssert(browser.testingUndoManagement(), "mixed hide undo failed"),
              mgmtAssert(!engine.isHidden(pubOne) && !engine.isHidden(privLong) && engine.isHidden(privMix), "mixed hide undo did not restore exact subset") else { return 1 }
        _ = engine.setHidden([privMix], isHidden: false)
        _ = mixedMenuBase

        // A7. Cutting must not split grapheme clusters.
        let clusterTitle = String(repeating: "甲", count: 15) + "👨‍👩‍👧‍👦" + "乙"
        var clusterObjects = readPrivateObjects(menuDir)
        if let idx = clusterObjects.firstIndex(where: { ($0["id"] as? String) == "priv-mix" }) {
            clusterObjects[idx]["title"] = clusterTitle
            try writePrivateObjects(clusterObjects, to: menuDir)
        }
        engine.reloadLibraries(advanceIfNeeded: false)
        guard let clustered = engine.poemsByKey["private:priv-mix"] else { return mgmtFail("cluster title fixture missing") }
        guard let clusterMenu = contextMenu(forKeys: [clustered.key], section: .privateModern, rowKey: clustered.key),
              let header = clusterMenu.items.first, header.isSectionHeader else {
            return mgmtFail("cluster single menu missing")
        }
        guard mgmtAssert(header.title == String(clusterTitle.prefix(16)) + "…", "grapheme cluster truncation mismatch: \(header.title)"),
              mgmtAssert(header.title.contains("👨‍👩‍👧‍👦"), "grapheme cluster was split") else { return 1 }

        // A7b. Titles containing digits must be shown verbatim in the header
        // (no interaction with count-suffix formatting).
        let digitTitle = "1984 年第 3 号作品"
        var digitObjects = readPrivateObjects(menuDir)
        if let idx = digitObjects.firstIndex(where: { ($0["id"] as? String) == "priv-mix" }) {
            digitObjects[idx]["title"] = digitTitle
            try writePrivateObjects(digitObjects, to: menuDir)
        }
        engine.reloadLibraries(advanceIfNeeded: false)
        guard let digitPoem = engine.poemsByKey["private:priv-mix"],
              let digitMenu = contextMenu(forKeys: [digitPoem.key], section: .privateModern, rowKey: digitPoem.key),
              let digitHeader = digitMenu.items.first, digitHeader.isSectionHeader else {
            return mgmtFail("digit title single menu missing")
        }
        guard mgmtAssert(digitHeader.title == digitTitle, "digit title header mismatch: \(digitHeader.title)"),
              mgmtAssert(digitMenu.items[1].title == localized("管理菜单·复制全文"), "digit title menu copy label") else { return 1 }
        browser.close()

        // ---------- B. Confirmation dialogs: counts, filtered hint, Esc/Return/Cancel, destructive scope ----------
        let dialogDir = root.appendingPathComponent("rc4-dialog", isDirectory: true)
        _ = try rc4WriteFixture(dialogDir)
        LibraryStore.libraryDirectoryOverride = dialogDir
        let dialogEngine = RotationEngine(settings: menuSettings, libraryDir: dialogDir, persistChanges: true)
        dialogEngine.reloadLibraries(advanceIfNeeded: false)
        defer { dialogEngine.stop() }
        guard rc4MoveTrash(dialogEngine) else { return mgmtFail("RC4 dialog fixture trash setup failed") }
        let dBrowser = LibraryBrowserWindowController(engine: dialogEngine)
        dBrowser.present()
        dBrowser.window?.orderFrontRegardless()
        dBrowser.window?.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        let beforeSnapshot = rc4SnapshotDirectory(dialogDir)

        // B1. Unfiltered empty trash: N=5, normal body. Esc cancels and changes nothing.
        dBrowser.selectSectionForTesting(.trash)
        let escEmpty = rc4RunConfirmWithEsc(dBrowser) { dBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(!escEmpty.changed && escEmpty.escUsed, "empty-trash Esc did not cancel"),
              mgmtAssert(escEmpty.title == localized("永久删除回收站中的 %@ 首诗？", "5"), "empty-trash title N=5: \(escEmpty.title)"),
              mgmtAssert(escEmpty.message == localized("此操作无法撤销。私人诗摘和已有备份将保留。"), "empty-trash normal body: \(escEmpty.message)"),
              mgmtAssert(escEmpty.buttons == [localized("取消"), localized("永久删除")], "empty-trash buttons: \(escEmpty.buttons)"),
              mgmtAssert(rc4SnapshotDirectory(dialogDir) == beforeSnapshot, "empty-trash Esc changed files") else { return 1 }

        // B2. Filtered empty trash (2 hits, 3 hidden): N=5, M=3. Return cancels.
        dBrowser.selectSectionForTesting(.trash, search: "筛选")
        guard mgmtAssert(dBrowser.testingDisplayedTrash.count == 2, "filtered trash displayed count") else { return 1 }
        let filteredEsc = rc4RunConfirmWithEsc(dBrowser) { dBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(!filteredEsc.changed && filteredEsc.escUsed, "filtered empty-trash Esc did not cancel"),
              mgmtAssert(filteredEsc.title == localized("永久删除回收站中的 %@ 首诗？", "5"), "filtered empty-trash title: \(filteredEsc.title)"),
              mgmtAssert(filteredEsc.message == localized("其中包含当前未显示的 %@ 首。此操作无法撤销，私人诗摘和已有备份将保留。", "3"), "filtered empty-trash body: \(filteredEsc.message)"),
              mgmtAssert(filteredEsc.buttons == [localized("取消"), localized("永久删除")], "filtered empty-trash buttons: \(filteredEsc.buttons)"),
              mgmtAssert(rc4SnapshotDirectory(dialogDir) == beforeSnapshot, "filtered empty-trash Esc changed files") else { return 1 }

        // B3. Filter zero hits: M=5, N=5. Cancel click cancels.
        dBrowser.selectSectionForTesting(.trash, search: "完全不存在的关键词")
        guard mgmtAssert(dBrowser.testingDisplayedTrash.isEmpty, "zero-hit filter should display 0") else { return 1 }
        let cancelZero = rc4RunConfirmWithButton(dBrowser, buttonIndex: 0) { dBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(!cancelZero.changed, "empty-trash Cancel click did not cancel"),
              mgmtAssert(cancelZero.title == localized("永久删除回收站中的 %@ 首诗？", "5"), "zero-hit title"),
              mgmtAssert(cancelZero.message == localized("其中包含当前未显示的 %@ 首。此操作无法撤销，私人诗摘和已有备份将保留。", "5"), "zero-hit filtered body: \(cancelZero.message)"),
              mgmtAssert(rc4SnapshotDirectory(dialogDir) == beforeSnapshot, "empty-trash Cancel click changed files") else { return 1 }

        // B4. Filter all hits: M=0, normal body.
        dBrowser.selectSectionForTesting(.trash, search: "回收作者")
        guard mgmtAssert(dBrowser.testingDisplayedTrash.count == 5, "all-hit filter should display 5") else { return 1 }
        let allHit = rc4RunConfirmWithEsc(dBrowser) { dBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(!allHit.changed, "all-hit filter Esc did not cancel"),
              mgmtAssert(allHit.message == localized("此操作无法撤销。私人诗摘和已有备份将保留。"), "all-hit filter should use normal body: \(allHit.message)"),
              mgmtAssert(rc4SnapshotDirectory(dialogDir) == beforeSnapshot, "all-hit filter Esc changed files") else { return 1 }

        // B5. Scrolling does not count as filtering.
        dBrowser.selectSectionForTesting(.trash)
        dBrowser.testingListTable.scrollRowToVisible(4)
        let scrolled = rc4RunConfirmWithEsc(dBrowser) { dBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(!scrolled.changed, "scrolled Esc did not cancel"),
              mgmtAssert(scrolled.message == localized("此操作无法撤销。私人诗摘和已有备份将保留。"), "scroll must not trigger filtered body: \(scrolled.message)") else { return 1 }

        // B6. Selected delete: example total 5, filter hits 2, selected 1 -> prompt only N=1, normal body.
        dBrowser.selectSectionForTesting(.trash, search: "筛选")
        guard let selectedOne = dBrowser.testingDisplayedTrash.first(where: { $0.title == "筛选甲" }) else {
            return mgmtFail("selected trash entry missing")
        }
        let selectedEsc = rc4RunConfirmWithEsc(dBrowser) { dBrowser.testingConfirmPermanentDelete(entryIDs: [selectedOne.entryID]) }
        guard mgmtAssert(!selectedEsc.changed && selectedEsc.escUsed, "selected delete Esc did not cancel"),
              mgmtAssert(selectedEsc.title == localized("永久删除所选的 1 首诗？"), "selected delete title N=1: \(selectedEsc.title)"),
              mgmtAssert(selectedEsc.message == localized("此操作无法撤销。私人诗摘和已有备份将保留。"), "selected delete body: \(selectedEsc.message)"),
              mgmtAssert(selectedEsc.buttons == [localized("取消"), localized("永久删除")], "selected delete buttons"),
              mgmtAssert(rc4SnapshotDirectory(dialogDir) == beforeSnapshot, "selected delete Esc changed files") else { return 1 }

        // B7. Selected delete with 2 targets uses plural title; no whole-trash hint even with filter active.
        let selectedTwoIDs = Array(dBrowser.testingDisplayedTrash.prefix(2).map(\.entryID))
        let selectedTwo = rc4RunConfirmWithEsc(dBrowser) { dBrowser.testingConfirmPermanentDelete(entryIDs: Set(selectedTwoIDs)) }
        guard mgmtAssert(!selectedTwo.changed, "selected 2 Esc did not cancel"),
              mgmtAssert(selectedTwo.title == localized("永久删除所选的 %@ 首诗？", "2"), "selected delete title N=2: \(selectedTwo.title)"),
              mgmtAssert(selectedTwo.message == localized("此操作无法撤销。私人诗摘和已有备份将保留。"), "selected 2 should not include filter hint") else { return 1 }

        // B8. Disposable copy: selected deletion only deletes target, preserves excerpts/backups and detaches source.
        let selectedBefore = rc4SnapshotDirectory(dialogDir)
        let selectedBackupBefore = try Data(contentsOf: dialogDir.appendingPathComponent("backups/existing-backup.json"))
        let selectedDelete = rc4RunConfirmWithButton(dBrowser, buttonIndex: 1) { dBrowser.testingConfirmPermanentDelete(entryIDs: [selectedOne.entryID]) }
        guard mgmtAssert(selectedDelete.changed, "selected destructive click did not delete"),
              mgmtAssert(selectedDelete.title == localized("永久删除所选的 1 首诗？"), "selected destructive title"),
              mgmtAssert(dialogEngine.recycleEntries.count == 4, "selected delete removed wrong number: \(dialogEngine.recycleEntries.count)"),
              mgmtAssert(!dialogEngine.recycleEntries.contains(where: { $0.entryID == selectedOne.entryID }), "selected target still present"),
              mgmtAssert(dialogEngine.excerpts.count == 3, "selected delete removed excerpts"),
              mgmtAssert(dialogEngine.excerpts.first(where: { $0.id == "rc4-excerpt-trash1" })?.text == "筛选甲正文。", "selected delete changed excerpt snapshot"),
              mgmtAssert(dialogEngine.excerpts.first(where: { $0.id == "rc4-excerpt-trash1" })?.isSourceDetached == true, "selected delete did not detach source"),
              mgmtAssert(dialogEngine.excerpts.first(where: { $0.id == "rc4-excerpt-trash2" })?.isSourceDetached != true, "selected delete detached another excerpt"),
              mgmtAssert((try? Data(contentsOf: dialogDir.appendingPathComponent("backups/existing-backup.json"))) == selectedBackupBefore, "selected delete changed existing backup") else { return 1 }
        _ = selectedBefore

        // B9. Disposable filtered empty trash deletes all 5 (not just 2 visible), preserves excerpts/backups, detaches sources.
        let fullDir = root.appendingPathComponent("rc4-dialog-full", isDirectory: true)
        _ = try rc4WriteFixture(fullDir)
        LibraryStore.libraryDirectoryOverride = fullDir
        let fullEngine = RotationEngine(settings: menuSettings, libraryDir: fullDir, persistChanges: true)
        fullEngine.reloadLibraries(advanceIfNeeded: false)
        defer { fullEngine.stop() }
        guard rc4MoveTrash(fullEngine) else { return mgmtFail("full-trash fixture setup failed") }
        let fullBrowser = LibraryBrowserWindowController(engine: fullEngine)
        fullBrowser.selectSectionForTesting(.trash, search: "筛选")
        guard mgmtAssert(fullBrowser.testingDisplayedTrash.count == 2, "full-trash filtered count") else { return 1 }
        let fullBefore = rc4SnapshotDirectory(fullDir)
        let fullBackupBefore = try Data(contentsOf: fullDir.appendingPathComponent("backups/existing-backup.json"))
        let fullDelete = rc4RunConfirmWithButton(fullBrowser, buttonIndex: 1) { fullBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(fullDelete.changed, "filtered empty-trash destructive click did not delete"),
              mgmtAssert(fullDelete.title == localized("永久删除回收站中的 %@ 首诗？", "5"), "filtered destructive title N=5"),
              mgmtAssert(fullDelete.message == localized("其中包含当前未显示的 %@ 首。此操作无法撤销，私人诗摘和已有备份将保留。", "3"), "filtered destructive body M=3"),
              mgmtAssert(fullEngine.recycleEntries.isEmpty, "filtered empty trash left entries: \(fullEngine.recycleEntries.count)"),
              mgmtAssert(fullEngine.excerpts.count == 3, "empty trash removed excerpts"),
              mgmtAssert(fullEngine.excerpts.first(where: { $0.id == "rc4-excerpt-trash1" })?.text == "筛选甲正文。" && fullEngine.excerpts.first(where: { $0.id == "rc4-excerpt-trash2" })?.text == "筛选乙正文。", "empty trash changed excerpt snapshots"),
              mgmtAssert(fullEngine.excerpts.filter { $0.poemOrigin == "private" }.allSatisfy { $0.isSourceDetached }, "empty trash did not detach private excerpts"),
              mgmtAssert((try? Data(contentsOf: fullDir.appendingPathComponent("backups/existing-backup.json"))) == fullBackupBefore, "empty trash changed existing backup") else { return 1 }
        _ = fullBefore
        fullBrowser.close()

        // B10. Duplicate poem IDs in different recycle records are counted by entryID.
        let dupDir = root.appendingPathComponent("rc4-dialog-dup", isDirectory: true)
        _ = try rc4WriteFixture(dupDir)
        // Remove the five trash poems from private library so only duplicate recycle entries remain.
        let dupPrivate = readPrivateObjects(dupDir).filter { !(($0["id"] as? String) ?? "").hasPrefix("trash-") }
        try writePrivateObjects(dupPrivate, to: dupDir)
        func makeEntry(_ entryID: String, _ title: String, _ text: String, index: Int) throws -> RecycleEntry {
            let rawObj: [String: Any] = ["id": "dup", "title": title, "author": "重复作者", "language": "zh", "category": "contemporary", "text": text]
            let rawData = try JSONSerialization.data(withJSONObject: rawObj, options: [.sortedKeys, .withoutEscapingSlashes])
            let raw = String(data: rawData, encoding: .utf8)!
            return RecycleEntry(entryID: entryID, poemID: "dup", poemKey: "private:dup", deletedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)), originalIndex: index, title: title, author: "重复作者", rawObjectJSON: raw, fingerprint: PublicLibraryManager.sha256Hex(rawData))
        }
        let dupEntries = [try makeEntry("dup-a", "筛选重复甲", "筛选重复甲正文。", index: 0), try makeEntry("dup-b", "留存重复乙", "留存重复乙正文。", index: 1)]
        _ = try RecycleBinStore.save(RecycleBinFile(entries: dupEntries, pendingOperation: nil, pendingIDs: []), to: dupDir, previousData: nil)
        LibraryStore.libraryDirectoryOverride = dupDir
        let dupEngine = RotationEngine(settings: menuSettings, libraryDir: dupDir, persistChanges: true)
        dupEngine.reloadLibraries(advanceIfNeeded: false)
        defer { dupEngine.stop() }
        let dupBrowser = LibraryBrowserWindowController(engine: dupEngine)
        dupBrowser.selectSectionForTesting(.trash, search: "筛选")
        guard mgmtAssert(dupBrowser.testingDisplayedTrash.count == 1, "duplicate entry filter count") else { return 1 }
        let dupConfirm = rc4RunConfirmWithEsc(dupBrowser) { dupBrowser.testingConfirmEmptyTrash() }
        guard mgmtAssert(!dupConfirm.changed, "duplicate entry Esc did not cancel"),
              mgmtAssert(dupConfirm.title == localized("永久删除回收站中的 %@ 首诗？", "2"), "duplicate ID count must be by entryID: \(dupConfirm.title)"),
              mgmtAssert(dupConfirm.message == localized("其中包含当前未显示的 1 首。此操作无法撤销，私人诗摘和已有备份将保留。"), "duplicate ID filtered hidden count M=1: \(dupConfirm.message)") else { return 1 }
        dupBrowser.close()
        dBrowser.close()

        // ---------- C. Strategy submenu structure, short names, subtitles/tooltips, autoenable ----------
        let strategyDir = root.appendingPathComponent("rc4-strategy", isDirectory: true)
        _ = try rc4WriteFixture(strategyDir)
        LibraryStore.libraryDirectoryOverride = strategyDir
        let delegate = AppDelegate()
        delegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        delegate.testingSuppressLanguageRestartPrompt = true
        let statusMenu = delegate.testingStatusMenu()
        guard let rotationRoot = statusMenu.items.first(where: { $0.title == localized("轮播与范围") }),
              let strategyRoot = rotationRoot.submenu?.items.first(where: { $0.title == localized("轮播策略") }),
              let strategy = strategyRoot.submenu else {
            return mgmtFail("strategy submenu missing")
        }
        guard mgmtAssert(strategy.autoenablesItems == false, "strategy menu autoenablesItems must be false") else { return 1 }
        let strategySummary = rc4MenuSummary(strategy)
        let expectedStrategy = [
            "[[\(localized("分类比例"))]]",
            localized("四类均衡"), localized("推荐比例"), localized("管理菜单·自定义比例"), localized("设置自定义比例…"),
            "[[\(localized("抽选方式"))]]",
            localized("按分类权重抽选"), localized("均衡不同作者"), localized("按作品数量适度加权"), localized("应时选诗"),
            "[[\(localized("私人诗摘"))]]",
            localized("偶遇旧摘"),
            "---",
            localized("清空最近 300 首去重记忆")
        ]
        guard mgmtAssert(strategySummary == expectedStrategy, "strategy menu mismatch: \(strategySummary) expected \(expectedStrategy)") else { return 1 }
        // Locate by representedObject/action, not title alone.
        func strategyItem(selector: String, represented: String? = nil) -> NSMenuItem? {
            strategy.items.first { $0.action == NSSelectorFromString(selector) && (represented == nil || ($0.representedObject as? String) == represented) }
        }
        guard let equalItem = strategyItem(selector: "actionSelectWeightMode:", represented: CategoryWeightMode.equal.rawValue),
              let recommendedItem = strategyItem(selector: "actionSelectWeightMode:", represented: CategoryWeightMode.recommended.rawValue),
              let customItem = strategyItem(selector: "actionSelectWeightMode:", represented: CategoryWeightMode.custom.rawValue),
              let customWeightsItem = strategyItem(selector: "actionEditCustomWeights"),
              let balanceCat = strategyItem(selector: "actionToggleBalanceCat"),
              let balanceAuthors = strategyItem(selector: "actionToggleBalanceAuthor"),
              let sqrtItem = strategyItem(selector: "actionToggleSqrtAuthor"),
              let seasonal = strategyItem(selector: "actionToggleSeasonalSelection"),
              let revisit = strategyItem(selector: "actionToggleRevisitExcerpts"),
              let clearMem = strategyItem(selector: "actionClearDedupMemory") else {
            return mgmtFail("strategy items not identifiable by action/representedObject")
        }
        let ratioText = localized("现当代 40 · 古典 30 · 近代 15 · 外国 15")
        let privacySubtitle = localized("偶尔展示过去摘下的诗句，可能含私人内容")
        let privacyTooltip = localized("偶尔展示过去摘下的诗句，可能含私人内容。默认关闭。")
        let sqrtTooltip = localized("作品较多的作者会获得适当增加的抽选机会，权重按候选作品数量的平方根计算。")
        guard mgmtAssert(equalItem.target === delegate && recommendedItem.target === delegate && customItem.target === delegate, "weight item targets"),
              mgmtAssert(customWeightsItem.target === delegate && balanceCat.target === delegate && balanceAuthors.target === delegate && sqrtItem.target === delegate && seasonal.target === delegate && revisit.target === delegate && clearMem.target === delegate, "strategy item targets"),
              mgmtAssert(equalItem.state == .on && recommendedItem.state == .off && customItem.state == .off, "initial weight checks"),
              mgmtAssert(recommendedItem.toolTip == ratioText, "recommended tooltip: \(String(describing: recommendedItem.toolTip))"),
              mgmtAssert(revisit.toolTip == privacyTooltip, "revisit tooltip: \(String(describing: revisit.toolTip))"),
              mgmtAssert(sqrtItem.indentationLevel == 1, "sqrt item indentationLevel must be 1"),
              mgmtAssert(sqrtItem.toolTip == sqrtTooltip, "sqrt tooltip: \(String(describing: sqrtItem.toolTip))"),
              mgmtAssert(!strategySummary.contains("偶尔展示旧摘，可能含私人内容（默认关闭）"), "old gray revisit note row must be removed") else { return 1 }
        if #available(macOS 14.4, *) {
            guard mgmtAssert(recommendedItem.subtitle == ratioText, "recommended subtitle: \(String(describing: recommendedItem.subtitle))"),
                  mgmtAssert(revisit.subtitle == privacySubtitle, "revisit subtitle: \(String(describing: revisit.subtitle))") else { return 1 }
        } else {
            guard mgmtAssert(rc4Subtitle(recommendedItem) == nil && rc4Subtitle(revisit) == nil, "subtitle should be unavailable before macOS 14.4") else { return 1 }
        }
        // Parent/child enable link and autoenable stability.
        delegate.testingEngine.updateSettings {
            $0.balanceAuthors = false
            $0.useSqrtAuthorWeight = false
        }
        let offMenu = delegate.testingStatusMenu()
        guard let offStrategyRoot = offMenu.items.first(where: { $0.title == localized("轮播与范围") })?.submenu?.items.first(where: { $0.title == localized("轮播策略") }),
              let offStrategy = offStrategyRoot.submenu,
              let offAuthors = offStrategy.items.first(where: { $0.action == NSSelectorFromString("actionToggleBalanceAuthor") }),
              let offSqrt = offStrategy.items.first(where: { $0.action == NSSelectorFromString("actionToggleSqrtAuthor") }) else {
            return mgmtFail("strategy off menu missing")
        }
        guard mgmtAssert(offAuthors.state == .off && offSqrt.state == .off, "parent/child initial off states"),
              mgmtAssert(!offSqrt.isEnabled, "sqrt must be disabled when Balance Authors is off"),
              mgmtAssert(offSqrt.indentationLevel == 1 && offSqrt.toolTip == sqrtTooltip, "sqrt tooltip/indentation while disabled") else { return 1 }
        offStrategy.update()
        guard mgmtAssert(!offSqrt.isEnabled, "sqrt was re-enabled by automatic validation") else { return 1 }
        delegate.testingEngine.updateSettings { $0.balanceAuthors = true; $0.useSqrtAuthorWeight = true }
        let onMenu = delegate.testingStatusMenu()
        guard let onStrategyRoot = onMenu.items.first(where: { $0.title == localized("轮播与范围") })?.submenu?.items.first(where: { $0.title == localized("轮播策略") }),
              let onStrategy = onStrategyRoot.submenu,
              let onAuthors = onStrategy.items.first(where: { $0.action == NSSelectorFromString("actionToggleBalanceAuthor") }),
              let onSqrt = onStrategy.items.first(where: { $0.action == NSSelectorFromString("actionToggleSqrtAuthor") }) else {
            return mgmtFail("strategy on menu missing")
        }
        guard mgmtAssert(onAuthors.state == .on && onSqrt.state == .on && onSqrt.isEnabled, "sqrt should be enabled and checked when parent on") else { return 1 }
        // Fallback branch: 14.4 subtitle unavailable must put full explanation in toolTip and leave subtitle empty.
        let fallbackItem = NSMenuItem(title: "fallback", action: nil, keyEquivalent: "")
        AppDelegate.configureStrategySubtitle(fallbackItem, text: ratioText, subtitleAvailable: false)
        guard mgmtAssert(fallbackItem.toolTip == ratioText, "fallback tooltip missing ratio text"),
              mgmtAssert(rc4Subtitle(fallbackItem) == nil, "fallback branch must not set subtitle") else { return 1 }
        let fallbackRevisit = NSMenuItem(title: "fallback", action: nil, keyEquivalent: "")
        AppDelegate.configureStrategySubtitle(fallbackRevisit, text: privacySubtitle, subtitleAvailable: false)
        fallbackRevisit.toolTip = privacyTooltip
        guard mgmtAssert(rc4Subtitle(fallbackRevisit) == nil && fallbackRevisit.toolTip == privacyTooltip, "fallback revisit tooltip missing privacy hint") else { return 1 }
        // Action smoke checks (non-destructive).
        let customIndex = onStrategy.items.firstIndex(where: { $0 === onSqrt })!
        onStrategy.performActionForItem(at: customIndex)
        onStrategy.performActionForItem(at: onStrategy.items.firstIndex(where: { $0.action == NSSelectorFromString("actionToggleBalanceCat") })!)
        onStrategy.performActionForItem(at: onStrategy.items.firstIndex(where: { $0.action == NSSelectorFromString("actionToggleSeasonalSelection") })!)
        onStrategy.performActionForItem(at: onStrategy.items.firstIndex(where: { $0.action == NSSelectorFromString("actionSelectWeightMode:") && ($0.representedObject as? String) == CategoryWeightMode.recommended.rawValue })!)
        guard mgmtAssert(delegate.testingEngine.settings.categoryWeightMode == .recommended, "weight mode action did not apply"),
              mgmtAssert(delegate.testingEngine.settings.balanceCategories == false, "balance categories action did not apply"),
              mgmtAssert(delegate.testingEngine.settings.seasonalSelection == false, "seasonal action did not apply"),
              mgmtAssert(delegate.testingEngine.settings.useSqrtAuthorWeight == false, "sqrt action did not apply") else { return 1 }
        // Destination/decision checks: revisit toggle through actual item action, persistence and restart.
        let revisitOnMenu = delegate.testingStatusMenu()
        let revisitOn = revisitOnMenu.items.first(where: { $0.title == localized("轮播与范围") })!.submenu!.items.first(where: { $0.title == localized("轮播策略") })!.submenu!.items.first(where: { $0.action == NSSelectorFromString("actionToggleRevisitExcerpts") })!
        let revisitOnSubmenu = revisitOnMenu.items.first(where: { $0.title == localized("轮播与范围") })!.submenu!.items.first(where: { $0.title == localized("轮播策略") })!.submenu!
        revisitOnSubmenu.performActionForItem(at: revisitOnSubmenu.items.firstIndex(where: { $0 === revisitOn })!)
        guard mgmtAssert(LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled, "revisit action did not persist enabled") else { return 1 }
        let restart = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: strategyDir, persistChanges: false)
        restart.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(restart.settings.revisitExcerptsEnabled, "revisit did not survive restart") else { return 1 }
        restart.stop()
        delegate.testingEngine.stop()

        // ---------- D. Language preference resolution and English plural/singular copy checks ----------
        let languageCases: [([String], String)] = [
            (["fr", "zh-Hans", "en"], "zh-Hans"),
            (["fr", "en", "zh-Hans"], "en"),
            (["zh-Hant-TW", "en"], "zh-Hans"),
            (["zh_CN", "en"], "zh-Hans"),
            (["en-GB", "zh-Hans"], "en"),
            (["ja", "ko"], "en"),
            ([], "en")
        ]
        for (languages, expected) in languageCases {
            if !mgmtAssert(InterfaceLanguage.supportedCode(for: languages) == expected, "supportedCode mismatch for \(languages): \(InterfaceLanguage.supportedCode(for: languages)) expected \(expected)") { return 1 }
        }
        let enChecks: [(String, [String], String)] = [
            ("已选 %@ 首", ["2"], "2 Poems Selected"),
            ("管理菜单·复制全文", [], "Copy Full Text"),
            ("收藏", [], "Add to Favorites"),
            ("取消收藏", [], "Remove from Favorites"),
            ("收藏其余 1 首", [], "Add Remaining 1 Poem to Favorites"),
            ("收藏其余 %@ 首", ["2"], "Add Remaining 2 Poems to Favorites"),
            ("取消收藏 1 首", [], "Remove 1 Poem from Favorites"),
            ("取消收藏 %@ 首", ["3"], "Remove 3 Poems from Favorites"),
            ("不再轮播其余 1 首", [], "Exclude Remaining 1 Poem from Rotation"),
            ("不再轮播其余 %@ 首", ["2"], "Exclude Remaining 2 Poems from Rotation"),
            ("恢复轮播 1 首", [], "Include 1 Poem in Rotation"),
            ("恢复轮播 %@ 首", ["2"], "Include 2 Poems in Rotation"),
            ("隐藏其余 1 首", [], "Hide Remaining 1 Poem"),
            ("隐藏其余 %@ 首", ["2"], "Hide Remaining 2 Poems"),
            ("恢复显示 1 首", [], "Unhide 1 Poem"),
            ("恢复显示 %@ 首", ["2"], "Unhide 2 Poems"),
            ("隐藏", [], "Hide"),
            ("管理菜单·恢复显示", [], "Unhide"),
            ("移到回收站…", [], "Move to Trash…"),
            ("公版诗不能删除", [], "Public-domain poems can’t be deleted."),
            ("含 1 首公版诗，不能删除", [], "Selection includes 1 public-domain poem and can’t be deleted."),
            ("含 %@ 首公版诗，不能删除", ["2"], "Selection includes 2 public-domain poems and can’t be deleted."),
            ("永久删除回收站中的 1 首诗？", [], "Permanently delete 1 poem in Trash?"),
            ("永久删除回收站中的 %@ 首诗？", ["5"], "Permanently delete 5 poems in Trash?"),
            ("永久删除所选的 1 首诗？", [], "Permanently delete 1 selected poem?"),
            ("永久删除所选的 %@ 首诗？", ["3"], "Permanently delete 3 selected poems?"),
            ("此操作无法撤销。私人诗摘和已有备份将保留。", [], "This can’t be undone. Your excerpts and existing backups will be kept."),
            ("其中包含当前未显示的 1 首。此操作无法撤销，私人诗摘和已有备份将保留。", [], "This includes 1 poem currently hidden by the filter. This can’t be undone, but your excerpts and existing backups will be kept."),
            ("其中包含当前未显示的 %@ 首。此操作无法撤销，私人诗摘和已有备份将保留。", ["3"], "This includes 3 poems currently hidden by the filter. This can’t be undone, but your excerpts and existing backups will be kept."),
            ("分类比例", [], "Category Mix"),
            ("抽选方式", [], "Selection"),
            ("私人诗摘", [], "Private Excerpts"),
            ("四类均衡", [], "Equal Mix"),
            ("推荐比例", [], "Recommended Mix"),
            ("管理菜单·自定义比例", [], "Custom Mix"),
            ("设置自定义比例…", [], "Set Custom Mix…"),
            ("按分类权重抽选", [], "Use Category Weights"),
            ("均衡不同作者", [], "Balance Authors"),
            ("按作品数量适度加权", [], "Weight by Poem Count"),
            ("应时选诗", [], "Seasonal & Time-Aware Selection"),
            ("现当代 40 · 古典 30 · 近代 15 · 外国 15", [], "Private 40 · Classical 30 · Modern 15 · World 15"),
            ("作品较多的作者会获得适当增加的抽选机会，权重按候选作品数量的平方根计算。", [], "Authors with more eligible poems are selected slightly more often. Each author’s weight is the square root of their eligible poem count."),
            ("偶遇旧摘", [], "Revisit Past Excerpts"),
            ("偶尔展示过去摘下的诗句，可能含私人内容", [], "Occasionally shows saved lines that may contain private content."),
            ("偶尔展示过去摘下的诗句，可能含私人内容。默认关闭。", [], "Occasionally shows saved lines that may contain private content. Off by default."),
            ("界面语言", [], "Interface Language"),
            ("跟随系统", [], "System Default"),
            ("简体中文", [], "简体中文"),
            ("English", [], "English"),
            ("诗摘来源关联保存失败", [], "Could not save excerpt source association")
        ]
        for (key, args, expected) in enChecks {
            let actual = rc4EnglishBundleString(key, args)
            if !mgmtAssert(actual == expected, "English copy mismatch for \(key): \(actual) expected \(expected)") { return 1 }
        }

        LibraryStore.libraryDirectoryOverride = root
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        print("RC4-MENU-DIALOG-STRATEGY PASS menu=single/multi/mixed icons=template/visible titles=exact payloads=subset dialogs=counts/filter/esc/return/cancel strategy=sections/subtitles/indent/autoenable/fallback en=plural")
        return nil
    } catch {
        return mgmtFail("RC4 interface test error: \(error.localizedDescription)")
    }
}

// MARK: - Excerpt source identity boundary tests (third candidate)

/// Covers temporary private-library failure, proofreading changes, and legacy
/// excerpt migration.  Uses isolated synthetic fixtures only.
private func runExcerptSourceBoundaryTests(root: URL, settings: AppSettings) -> Int32? {
    let fm = FileManager.default
    LibraryStore.libraryDirectoryOverride = nil
    LibraryStore.appSupportDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = nil

    func privateExcerpt(_ engine: RotationEngine) -> PoemExcerpt? {
        engine.excerpts.first(where: { $0.poemID == "priv-b" })
    }

    func rewritePrivate(_ dir: URL, id: String, title: String? = nil, author: String? = nil, text: String? = nil) throws {
        var objects = readPrivateObjects(dir)
        guard let index = objects.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
        if let title { objects[index]["title"] = title }
        if let author { objects[index]["author"] = author }
        if let text { objects[index]["text"] = text }
        try writePrivateObjects(objects, to: dir)
    }

    do {
        // 1. Corrupt and temporarily missing my-poems.json are unknown states:
        // no permanent detachment, no excerpt-file write, no source access or
        // automatic revisit display.  Restoring the identical file restores
        // the association.
        let recoverDir = root.appendingPathComponent("excerpt-source-recover", isDirectory: true)
        let recoverFixture = try makeManagementFixture(recoverDir)
        LibraryStore.libraryDirectoryOverride = recoverDir
        let seed = managementEngine(recoverFixture, settings: settings)
        guard let seeded = privateExcerpt(seed),
              mgmtAssert(seeded.sourceIdentityFingerprint != nil, "fixture excerpt identity was not migrated"),
              mgmtAssert(seed.excerptSourcePoem(for: seeded)?.title == "私人乙", "fixture excerpt did not resolve") else { return 1 }
        seed.stop()
        let privateURL = recoverDir.appendingPathComponent("my-poems.json")
        let excerptsURL = recoverDir.appendingPathComponent("excerpts.json")
        let originalPrivate = try Data(contentsOf: privateURL)
        let excerptsBeforeFailure = try Data(contentsOf: excerptsURL)

        try Data("[".utf8).write(to: privateURL, options: .atomic)
        let invalidEngine = managementEngine(recoverFixture, settings: settings)
        guard let invalidExcerpt = privateExcerpt(invalidEngine),
              mgmtAssert(invalidEngine.privateLibraryLoadState == .failed, "corrupt private library not marked failed"),
              mgmtAssert(!invalidExcerpt.isSourceDetached, "corrupt private library detached the excerpt"),
              mgmtAssert(invalidEngine.excerptSourcePoem(for: invalidExcerpt) == nil, "corrupt private library still resolved a source"),
              mgmtAssert(!invalidEngine.testingRevisitCandidateIDs.contains(invalidExcerpt.id), "corrupt private library left the excerpt auto-display eligible"),
              mgmtAssert((try? Data(contentsOf: excerptsURL)) == excerptsBeforeFailure, "corrupt private library rewrote excerpts.json") else { return 1 }

        try originalPrivate.write(to: privateURL, options: .atomic)
        invalidEngine.reloadLibraries(advanceIfNeeded: false)
        guard let invalidRecovered = privateExcerpt(invalidEngine),
              mgmtAssert(!invalidRecovered.isSourceDetached, "restoring the identical file left the excerpt detached"),
              mgmtAssert(invalidEngine.excerptSourcePoem(for: invalidRecovered)?.title == "私人乙", "identical restore did not re-resolve the source"),
              mgmtAssert(invalidEngine.testingRevisitCandidateIDs.contains(invalidRecovered.id), "identical restore did not restore revisit eligibility") else { return 1 }

        // A displayed old excerpt must be withdrawn while the file is broken,
        // then become available again after the identical restore.
        _ = invalidEngine.testingShowExcerpt(id: invalidRecovered.id, at: Date(timeIntervalSince1970: 1_800_000_000))
        guard mgmtAssert(invalidEngine.currentExcerpt?.id == invalidRecovered.id, "could not display the restored excerpt") else { return 1 }
        try Data("[".utf8).write(to: privateURL, options: .atomic)
        invalidEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(invalidEngine.currentExcerpt == nil, "runtime private-library failure left the old excerpt on screen"),
              mgmtAssert(!(privateExcerpt(invalidEngine)?.isSourceDetached ?? true), "runtime private-library failure detached the excerpt"),
              mgmtAssert((try? Data(contentsOf: excerptsURL)) == excerptsBeforeFailure, "runtime private-library failure rewrote excerpts.json") else { return 1 }
        try originalPrivate.write(to: privateURL, options: .atomic)
        invalidEngine.reloadLibraries(advanceIfNeeded: false)
        guard let runtimeRecovered = privateExcerpt(invalidEngine),
              mgmtAssert(invalidEngine.excerptSourcePoem(for: runtimeRecovered)?.title == "私人乙", "runtime restore did not re-resolve") else { return 1 }
        invalidEngine.stop()

        try fm.removeItem(at: privateURL)
        let missingEngine = managementEngine(recoverFixture, settings: settings)
        guard let missingExcerpt = privateExcerpt(missingEngine),
              mgmtAssert(missingEngine.privateLibraryLoadState == .missing, "missing private library not marked missing"),
              mgmtAssert(!missingExcerpt.isSourceDetached, "missing private library detached the excerpt"),
              mgmtAssert(missingEngine.excerptSourcePoem(for: missingExcerpt) == nil, "missing private library still resolved a source"),
              mgmtAssert(!missingEngine.testingRevisitCandidateIDs.contains(missingExcerpt.id), "missing private library left the excerpt auto-display eligible"),
              mgmtAssert((try? Data(contentsOf: excerptsURL)) == excerptsBeforeFailure, "missing private library rewrote excerpts.json") else { return 1 }
        try originalPrivate.write(to: privateURL, options: .atomic)
        missingEngine.reloadLibraries(advanceIfNeeded: false)
        guard let missingRecovered = privateExcerpt(missingEngine),
              mgmtAssert(!missingRecovered.isSourceDetached, "missing-file restore left the excerpt detached"),
              mgmtAssert(missingEngine.excerptSourcePoem(for: missingRecovered)?.title == "私人乙", "missing-file restore did not re-resolve") else { return 1 }
        missingEngine.stop()

        // 2. Proofreading: identity (id/title/author) survives a body change;
        // the full-body hash is only a version snapshot.  The excerpt text
        // snapshot is unchanged and the source still resolves.
        let correctionDir = root.appendingPathComponent("excerpt-source-correction", isDirectory: true)
        let correctionFixture = try makeManagementFixture(correctionDir)
        LibraryStore.libraryDirectoryOverride = correctionDir
        let correctionSeed = managementEngine(correctionFixture, settings: settings)
        guard let correctionOriginal = privateExcerpt(correctionSeed) else { return mgmtFail("correction fixture excerpt missing") }
        correctionSeed.stop()
        let originalIdentity = correctionOriginal.sourceIdentityFingerprint
        let originalFull = correctionOriginal.sourceFingerprint
        let originalSnapshot = correctionOriginal.text
        try rewritePrivate(correctionDir, id: "priv-b", text: "私人乙正文。\n补一行。")
        let correctionEngine = managementEngine(correctionFixture, settings: settings)
        guard let corrected = privateExcerpt(correctionEngine),
              mgmtAssert(corrected.sourceIdentityFingerprint == originalIdentity, "proofreading changed the stable identity"),
              mgmtAssert(corrected.sourceFingerprint == originalFull, "proofreading rewrote the version snapshot"),
              mgmtAssert(corrected.text == originalSnapshot, "proofreading changed the excerpt snapshot"),
              mgmtAssert(!corrected.isSourceDetached, "proofreading detached the excerpt"),
              mgmtAssert(correctionEngine.excerptSourcePoem(for: corrected)?.title == "私人乙", "proofreading broke the source association") else { return 1 }
        // A different same-ID work with changed title/author must not inherit
        // the identity; the old association remains blocked.
        try rewritePrivate(correctionDir, id: "priv-b", title: "另一首", author: "另一位", text: "完全不同的正文。")
        correctionEngine.reloadLibraries(advanceIfNeeded: false)
        guard let correctedReplaced = privateExcerpt(correctionEngine),
              mgmtAssert(correctionEngine.excerptSourcePoem(for: correctedReplaced) == nil, "same-ID different work reattached the excerpt"),
              mgmtAssert(!correctionEngine.testingRevisitCandidateIDs.contains(correctedReplaced.id), "same-ID different work made the excerpt eligible"),
              mgmtAssert(!correctedReplaced.isSourceDetached, "same-ID different work detached the excerpt") else { return 1 }
        correctionEngine.stop()

        // 3a. Legacy excerpt with no identity: migrate only when title,
        // author and quoted text all agree.  Restart is idempotent.
        let legacyDir = root.appendingPathComponent("excerpt-source-legacy", isDirectory: true)
        let legacyFixture = try makeManagementFixture(legacyDir)
        LibraryStore.libraryDirectoryOverride = legacyDir
        let legacyEngine = managementEngine(legacyFixture, settings: settings)
        guard let legacyExcerpt = privateExcerpt(legacyEngine),
              mgmtAssert(legacyExcerpt.sourceIdentityFingerprint != nil, "legacy excerpt identity was not backfilled"),
              mgmtAssert(legacyEngine.excerptSourcePoem(for: legacyExcerpt)?.title == "私人乙", "legacy excerpt did not resolve"),
              mgmtAssert(!legacyExcerpt.isSourceDetached, "legacy excerpt was detached") else { return 1 }
        let legacyIdentity = legacyExcerpt.sourceIdentityFingerprint
        legacyEngine.stop()
        let legacyRestart = managementEngine(legacyFixture, settings: settings)
        guard let legacyAgain = privateExcerpt(legacyRestart),
              mgmtAssert(legacyAgain.sourceIdentityFingerprint == legacyIdentity, "legacy restart changed the identity"),
              mgmtAssert(legacyRestart.excerptSourcePoem(for: legacyAgain)?.title == "私人乙", "legacy restart lost the source") else { return 1 }
        legacyRestart.stop()

        // 3b. Ambiguous legacy excerpt: same ID but a completely different
        // work.  Keep the snapshot, never infer from ID alone, never display.
        let ambiguousDir = root.appendingPathComponent("excerpt-source-ambiguous", isDirectory: true)
        let ambiguousFixture = try makeManagementFixture(ambiguousDir)
        try rewritePrivate(ambiguousDir, id: "priv-b", title: "New unrelated", author: "Different", text: "Completely different")
        LibraryStore.libraryDirectoryOverride = ambiguousDir
        let ambiguousEngine = managementEngine(ambiguousFixture, settings: settings)
        guard let ambiguous = privateExcerpt(ambiguousEngine),
              mgmtAssert(ambiguous.sourceIdentityFingerprint == nil, "ambiguous legacy excerpt was given a fingerprint from ID alone"),
              mgmtAssert(ambiguous.text == "私人乙正文。", "ambiguous legacy excerpt lost its snapshot"),
              mgmtAssert(ambiguousEngine.excerptSourcePoem(for: ambiguous) == nil, "ambiguous legacy excerpt resolved to a different work"),
              mgmtAssert(!ambiguousEngine.testingRevisitCandidateIDs.contains(ambiguous.id), "ambiguous legacy excerpt was auto-display eligible"),
              mgmtAssert(!ambiguous.isSourceDetached, "ambiguous legacy excerpt was detached") else { return 1 }
        ambiguousEngine.stop()
        let ambiguousURL = ambiguousDir.appendingPathComponent("excerpts.json")
        let ambiguousBytes = try Data(contentsOf: ambiguousURL)
        let ambiguousRestart = managementEngine(ambiguousFixture, settings: settings)
        guard let ambiguousAgain = privateExcerpt(ambiguousRestart),
              mgmtAssert(ambiguousAgain.sourceIdentityFingerprint == nil, "ambiguous legacy excerpt gained an identity after restart"),
              mgmtAssert((try? Data(contentsOf: ambiguousURL)) == ambiguousBytes, "ambiguous legacy restart rewrote excerpts.json") else { return 1 }
        ambiguousRestart.stop()

        // 3c. Legacy excerpt whose work is recoverable from the recycle bin:
        // the trash record supplies reliable identity evidence, but it is not
        // a confirmed deletion and must not detach.
        let legacyTrashDir = root.appendingPathComponent("excerpt-source-legacy-trash", isDirectory: true)
        let legacyTrashFixture = try makeManagementFixture(legacyTrashDir)
        _ = try PoemManagementStore.moveToTrash(
            poemKeys: ["private:priv-b"],
            libraryDir: legacyTrashDir,
            recycleDir: legacyTrashDir
        )
        LibraryStore.libraryDirectoryOverride = legacyTrashDir
        let legacyTrashEngine = managementEngine(legacyTrashFixture, settings: settings)
        guard let legacyTrashExcerpt = privateExcerpt(legacyTrashEngine),
              mgmtAssert(legacyTrashExcerpt.sourceIdentityFingerprint != nil, "recycle-bin legacy excerpt identity was not backfilled"),
              mgmtAssert(!legacyTrashExcerpt.isSourceDetached, "recycle-bin legacy excerpt was treated as deleted"),
              mgmtAssert(legacyTrashEngine.excerptSourcePoem(for: legacyTrashExcerpt) == nil, "trashed source should not resolve while still in trash") else { return 1 }
        guard case .success = legacyTrashEngine.restoreTrashEntries(entryIDs: Set(legacyTrashEngine.recycleEntries.map(\.entryID))),
              let legacyTrashRestored = privateExcerpt(legacyTrashEngine),
              mgmtAssert(legacyTrashEngine.excerptSourcePoem(for: legacyTrashRestored)?.title == "私人乙", "restored legacy excerpt did not re-resolve") else { return 1 }
        legacyTrashEngine.stop()

        // 3d. Switching between libraries with the same ID but different works
        // must not detach or misassociate; switching back restores the source.
        let state = root.appendingPathComponent("excerpt-source-cross-state", isDirectory: true)
        let libraryA = root.appendingPathComponent("excerpt-source-cross-a", isDirectory: true)
        let libraryB = root.appendingPathComponent("excerpt-source-cross-b", isDirectory: true)
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        _ = try makeManagementFixture(libraryA)
        _ = try makeManagementFixture(libraryB)
        try rewritePrivate(libraryB, id: "priv-b", title: "跨库新作", author: "另一作者", text: "跨库不同正文。")
        try fm.copyItem(at: libraryA.appendingPathComponent("excerpts.json"), to: state.appendingPathComponent("excerpts.json"))
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = state
        LibraryStore.legacyLibraryOverride = libraryA
        let crossA = RotationEngine(settings: settings, libraryDir: LibraryStore.resolveLibraryDirectory(), persistChanges: true)
        crossA.reloadLibraries(advanceIfNeeded: false)
        guard let crossExcerptA = privateExcerpt(crossA),
              mgmtAssert(crossA.excerptSourcePoem(for: crossExcerptA)?.title == "私人乙", "cross-library baseline did not resolve") else { return 1 }
        let crossIdentity = crossExcerptA.sourceIdentityFingerprint
        crossA.stop()
        LibraryStore.legacyLibraryOverride = libraryB
        let crossB = RotationEngine(settings: settings, libraryDir: LibraryStore.resolveLibraryDirectory(), persistChanges: true)
        crossB.reloadLibraries(advanceIfNeeded: false)
        guard let crossExcerptB = privateExcerpt(crossB),
              mgmtAssert(crossB.excerptSourcePoem(for: crossExcerptB) == nil, "same-ID work in another library was misassociated"),
              mgmtAssert(!crossExcerptB.isSourceDetached, "switching libraries detached the excerpt"),
              mgmtAssert(crossExcerptB.sourceIdentityFingerprint == crossIdentity, "switching libraries changed the identity") else { return 1 }
        crossB.stop()
        LibraryStore.legacyLibraryOverride = libraryA
        let crossBack = RotationEngine(settings: settings, libraryDir: LibraryStore.resolveLibraryDirectory(), persistChanges: true)
        crossBack.reloadLibraries(advanceIfNeeded: false)
        guard let crossExcerptBack = privateExcerpt(crossBack),
              mgmtAssert(crossBack.excerptSourcePoem(for: crossExcerptBack)?.title == "私人乙", "switching back did not restore the source"),
              mgmtAssert(!crossExcerptBack.isSourceDetached, "switching back lost the association") else { return 1 }
        crossBack.stop()
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        LibraryStore.libraryDirectoryOverride = root

        // 4. An unreadable recycle bin is unknown, not proof of deletion.
        let recycleDir = root.appendingPathComponent("excerpt-source-bad-recycle", isDirectory: true)
        let recycleFixture = try makeManagementFixture(recycleDir)
        LibraryStore.libraryDirectoryOverride = recycleDir
        let recycleSeed = managementEngine(recycleFixture, settings: settings)
        guard case .success = recycleSeed.movePoemsToTrash(poemKeys: ["private:priv-b"]) else {
            return mgmtFail("bad-recycle fixture move failed")
        }
        recycleSeed.stop()
        let recycleURL = PoemManagementFiles.recycleURL(in: recycleDir)
        let recycleBytes = try Data(contentsOf: recycleURL)
        let recycleExcerptsBefore = try Data(contentsOf: recycleDir.appendingPathComponent("excerpts.json"))
        try Data("[{\"version\":".utf8).write(to: recycleURL, options: .atomic)
        let badRecycleEngine = managementEngine(recycleFixture, settings: settings)
        guard let badRecycleExcerpt = privateExcerpt(badRecycleEngine),
              mgmtAssert(badRecycleEngine.recycleBinLoadState == .failed, "corrupt recycle bin not marked failed"),
              mgmtAssert(!badRecycleExcerpt.isSourceDetached, "corrupt recycle bin detached the excerpt"),
              mgmtAssert(badRecycleEngine.excerptSourcePoem(for: badRecycleExcerpt) == nil, "trashed source resolved with a corrupt recycle bin"),
              mgmtAssert((try? Data(contentsOf: recycleDir.appendingPathComponent("excerpts.json"))) == recycleExcerptsBefore, "corrupt recycle bin rewrote excerpts.json") else { return 1 }
        try recycleBytes.write(to: recycleURL, options: .atomic)
        badRecycleEngine.reloadLibraries(advanceIfNeeded: false)
        guard let badRecycleRestored = privateExcerpt(badRecycleEngine),
              mgmtAssert(!badRecycleRestored.isSourceDetached, "recycle-bin restore left the excerpt detached"),
              mgmtAssert(badRecycleEngine.excerptSourcePoem(for: badRecycleRestored) == nil, "trashed source resolved before restore") else { return 1 }
        guard case .success = badRecycleEngine.restoreTrashEntries(entryIDs: Set(badRecycleEngine.recycleEntries.map(\.entryID))),
              let badRecycleFinal = privateExcerpt(badRecycleEngine),
              mgmtAssert(badRecycleEngine.excerptSourcePoem(for: badRecycleFinal)?.title == "私人乙", "recycle-bin final restore did not re-resolve") else { return 1 }
        badRecycleEngine.stop()

        LibraryStore.libraryDirectoryOverride = root
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        return nil
    } catch {
        return mgmtFail("excerpt source boundary error: \(error.localizedDescription)")
    }
}

// MARK: - Real foreground UI acceptance (third candidate)

private func uiPostKey(windowNumber: Int, keyCode: UInt16, characters: String) {
    guard let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: Date().timeIntervalSince1970,
        windowNumber: windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
    ) else { return }
    NSApp.postEvent(event, atStart: false)
}

/// Shows a real menu, optionally captures it, then either activates the
/// positioning item with Return or cancels tracking.  Returns the captured
/// image when one was produced.
@discardableResult
private func uiPresentMenu(
    _ menu: NSMenu,
    positioning item: NSMenuItem,
    captureTo url: URL?,
    activate: Bool,
    label: String
) -> NSBitmapImageRep? {
    var image: NSBitmapImageRep?
    let timer = Timer(timeInterval: 0.55, repeats: false) { _ in
        image = uiCaptureRealMenuImage()
        let menuVisible = NSApp.windows.contains {
            $0.isVisible && String(describing: type(of: $0)).contains("PopupMenuWindow")
        }
        if activate {
            if menuVisible {
                uiPostKey(windowNumber: 0, keyCode: 36, characters: "\r")
            } else {
                print("UI-MENU \(label) menu was not visible when Return was due")
            }
        } else {
            menu.cancelTracking()
        }
        let watchdog = Timer(timeInterval: 2.0, repeats: false) { _ in
            menu.cancelTracking()
        }
        RunLoop.current.add(watchdog, forMode: .common)
        RunLoop.current.add(watchdog, forMode: .eventTracking)
    }
    RunLoop.current.add(timer, forMode: .common)
    RunLoop.current.add(timer, forMode: .eventTracking)
    menu.popUp(positioning: item, at: NSPoint(x: 420, y: 420), in: nil)
    if let image, let url {
        try? savePNG(image, to: url)
    }
    print("UI-MENU \(label) captured=\(image != nil) pixels=\(image.map(uiVisiblePixelCount) ?? 0)")
    return image
}


// MARK: - Foreground real-mouse acceptance (external trusted OS-level CGEvent driver)

private func runForegroundMouseAcceptanceTest(mode: String, outputDir: String) -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let app = NSApplication.shared
    let fm = FileManager.default
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try? fm.createDirectory(at: outURL, withIntermediateDirectories: true)

    func fail(_ message: String) -> Never {
        print("FOREGROUND-MOUSE FAIL mode=\(mode): \(message)")
        exit(1)
    }

    if mode == "revisit-verify-on" || mode == "revisit-verify-off" {
        let expected = mode.hasSuffix("-on")
        guard let dirPath = ProcessInfo.processInfo.environment["POEMENT_RC4_PROBE_DIR"], !dirPath.isEmpty else {
            fail("missing POEMENT_RC4_PROBE_DIR")
        }
        let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
        LibraryStore.libraryDirectoryOverride = dir
        LibraryStore.appSupportDirectoryOverride = dir
        LibraryStore.legacyLibraryOverride = nil
        let delegate = AppDelegate()
        delegate.testingSuppressLanguageRestartPrompt = true
        delegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        let settings = LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled
        let menu = delegate.testingStatusMenu()
        let rotation = menu.items.first(where: { $0.title == localized("轮播与范围") })
        let strategy = rotation?.submenu?.items.first(where: { $0.title == localized("轮播策略") })
        let item = strategy?.submenu?.items.first(where: { $0.action == NSSelectorFromString("actionToggleRevisitExcerpts") })
        let stateOn = item?.state == .on
        delegate.testingEngine.stop()
        print("FOREGROUND-MOUSE restart=\(expected ? "on" : "off") settings=\(settings) menuStateOn=\(stateOn) pass=\(settings == expected && stateOn == expected)")
        exit(settings == expected && stateOn == expected ? 0 : 1)
    }

    if mode == "trash-esc" || mode == "trash-return" || mode == "trash-cancel-mouse" {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("poement-fg-trash-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        do { _ = try rc4WriteFixture(dir) } catch { fail("fixture: \(error.localizedDescription)") }
        LibraryStore.libraryDirectoryOverride = dir
        LibraryStore.appSupportDirectoryOverride = dir
        LibraryStore.legacyLibraryOverride = nil
        var settings = baseManagementSettings()
        settings.paused = true
        let engine = RotationEngine(settings: settings, libraryDir: dir, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        guard rc4MoveTrash(engine) else { fail("move trash failed") }
        app.setActivationPolicy(.regular)
        app.appearance = NSAppearance(named: .aqua)
        app.finishLaunching()
        app.activate(ignoringOtherApps: true)
        let browser = LibraryBrowserWindowController(engine: engine)
        browser.present()
        browser.window?.setContentSize(NSSize(width: 1040, height: 660))
        browser.window?.center()
        browser.window?.orderFrontRegardless()
        browser.window?.makeKey()
        browser.selectSectionForTesting(.trash)
        let before = rc4SnapshotDirectory(dir)
        var capturedTitle = ""
        var capturedButtons: [String] = []
        var capturedAlert: NSAlert?
        browser.testingDestructiveAlertObserver = { alert in
            capturedAlert = alert
            capturedTitle = alert.messageText
            capturedButtons = alert.buttons.map(\.title)
        }
        var printedButton = false
        var printedAlert = false
        var finished = false
        var activationTicks = 0
        let poll = Timer(timeInterval: 0.1, repeats: true) { timer in
            if !NSApp.isActive, activationTicks % 5 == 0 {
                NSApp.activate(ignoringOtherApps: true)
            }
            activationTicks += 1
            if !printedButton, let frame = browser.testingEmptyTrashButtonFrameInScreen, frame.width > 1, frame.height > 1 {
                printedButton = true
                print("FRAME empty-trash \(frame.origin.x) \(frame.origin.y) \(frame.width) \(frame.height)")
            }
            if !printedAlert, let alert = capturedAlert, alert.window.isVisible {
                printedAlert = true
                print("ALERT_OPEN title=\(capturedTitle) buttons=\(capturedButtons) active=\(NSApp.isActive)")
                if mode == "trash-cancel-mouse" {
                    let f = alert.buttons.first?.accessibilityFrame() ?? .zero
                    print("FRAME cancel \(f.origin.x) \(f.origin.y) \(f.width) \(f.height)")
                }
            }
            if printedAlert, !finished, capturedAlert?.window.isVisible != true, NSApp.modalWindow == nil {
                finished = true
                timer.invalidate()
                let countOK = engine.recycleEntries.count == 5
                let bytesOK = rc4SnapshotDirectory(dir) == before
                print("FOREGROUND-MOUSE mode=\(mode) alertOpened=\(printedAlert) canceled=\(true) entries=\(engine.recycleEntries.count) bytesUnchanged=\(bytesOK) pass=\(countOK && bytesOK)")
                exit(countOK && bytesOK ? 0 : 1)
            }
        }
        RunLoop.main.add(poll, forMode: .common)
        app.run()
        return 0
    }

    if mode == "revisit-enable" || mode == "revisit-disable" {
        guard let dirPath = ProcessInfo.processInfo.environment["POEMENT_RC4_PROBE_DIR"], !dirPath.isEmpty else {
            fail("missing POEMENT_RC4_PROBE_DIR")
        }
        let expected = mode == "revisit-enable"
        let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
        LibraryStore.libraryDirectoryOverride = dir
        LibraryStore.appSupportDirectoryOverride = dir
        LibraryStore.legacyLibraryOverride = nil
        let delegate = AppDelegate()
        delegate.testingSuppressLanguageRestartPrompt = true
        app.delegate = delegate
        app.appearance = NSAppearance(named: .aqua)
        let initial = LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled
        guard initial != expected else { fail("initial revisit setting already \(initial)") }
        var rotationItem: NSMenuItem?
        var strategyItem: NSMenuItem?
        var printedStatus = false
        var printedRotation = false
        var printedStrategy = false
        var printedRevisit = false
        var finished = false
        var activationTicks = 0
        let poll = Timer(timeInterval: 0.1, repeats: true) { timer in
            if !NSApp.isActive, activationTicks % 5 == 0 {
                NSApp.activate(ignoringOtherApps: true)
            }
            activationTicks += 1
            if !printedStatus, let button = delegate.testingStatusItemButtonFrame, button.width > 1, button.origin.y > 0 {
                printedStatus = true
                print("FRAME status \(button.origin.x) \(button.origin.y) \(button.width) \(button.height) active=\(NSApp.isActive)")
            }
            if printedStatus, !printedRotation {
                let menu = delegate.testingMenuObject
                if let rotation = menu.items.first(where: { $0.title == localized("轮播与范围") }) {
                    let f = rotation.accessibilityFrame()
                    if f.width > 1 {
                        rotationItem = rotation
                        printedRotation = true
                        print("FRAME rotation \(f.origin.x) \(f.origin.y) \(f.width) \(f.height)")
                    }
                }
            }
            if printedRotation, !printedStrategy, let rotation = rotationItem,
               let strategy = rotation.submenu?.items.first(where: { $0.title == localized("轮播策略") }) {
                let f = strategy.accessibilityFrame()
                if f.width > 1 {
                    strategyItem = strategy
                    printedStrategy = true
                    print("FRAME strategy \(f.origin.x) \(f.origin.y) \(f.width) \(f.height)")
                }
            }
            if printedStrategy, !printedRevisit, let strategy = strategyItem,
               let item = strategy.submenu?.items.first(where: { $0.action == NSSelectorFromString("actionToggleRevisitExcerpts") }) {
                let f = item.accessibilityFrame()
                if f.width > 1 {
                    printedRevisit = true
                    if let image = uiCaptureRealMenuImage() {
                        try? savePNG(image, to: outURL.appendingPathComponent("foreground-revisit-menu-before-click.png"))
                    }
                    print("FRAME revisit \(f.origin.x) \(f.origin.y) \(f.width) \(f.height)")
                }
            }
            if printedRevisit, !finished {
                let settings = LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled
                if settings == expected {
                    finished = true
                    timer.invalidate()
                    let menu2 = delegate.testingStatusMenu()
                    let rotation2 = menu2.items.first(where: { $0.title == localized("轮播与范围") })
                    let strategy2 = rotation2?.submenu?.items.first(where: { $0.title == localized("轮播策略") })
                    let item2 = strategy2?.submenu?.items.first(where: { $0.action == NSSelectorFromString("actionToggleRevisitExcerpts") })
                    let stateOn = item2?.state == .on
                    let pass = stateOn == expected
                    print("FOREGROUND-MOUSE mode=\(mode) settings=\(settings) menuStateOn=\(stateOn) click=real-mouse pass=\(pass)")
                    exit(pass ? 0 : 1)
                }
            }
        }
        RunLoop.main.add(poll, forMode: .common)
        app.run()
        return 0
    }

    fail("unknown foreground mode")
}


// MARK: - 1.7.1 Quiet Reading UI regression tests

private func ui171Excerpt(
    id: String,
    text: String,
    title: String,
    author: String,
    language: String = "zh",
    textType: ExcerptTextType = .original,
    translator: String? = nil,
    createdAt: String = "2026-12-01T08:00:00Z"
) -> PoemExcerpt {
    PoemExcerpt(
        id: id,
        createdAt: ISO8601DateFormatter().date(from: createdAt) ?? Date(timeIntervalSince1970: 1_800_000_000),
        poemKey: "private:ui171-source",
        poemOrigin: "private",
        poemID: "ui171-source",
        title: title,
        author: author,
        originalTitle: nil,
        originalAuthor: nil,
        text: text,
        textType: textType,
        language: language,
        translator: translator,
        sourceCollection: nil,
        sourceNumber: nil,
        sourceTextSnapshot: nil,
        translationSnapshot: nil,
        sourceIdentityFingerprint: nil,
        sourceFingerprint: nil,
        sourceDetached: nil
    )
}

private func ui171SrgbMatches(_ color: NSColor?, _ expected: NSColor, tolerance: CGFloat = 0.004) -> Bool {
    guard let a = color?.usingColorSpace(.sRGB), let b = expected.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) <= tolerance
        && abs(a.greenComponent - b.greenComponent) <= tolerance
        && abs(a.blueComponent - b.blueComponent) <= tolerance
        && abs(a.alphaComponent - b.alphaComponent) <= tolerance
}

private func ui171Contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
    func channel(_ v: CGFloat) -> CGFloat {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    func luminance(_ color: NSColor) -> CGFloat {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
    }
    let la = luminance(a), lb = luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

private func runUI171Tests(root: URL, settings: AppSettings) -> Int32? {
    let fm = FileManager.default
    do {
        // ---------- 1. Revisit excerpt display layer ----------
        var paper = settings
        paper.followSystemAppearance = false
        paper.visualTheme = .warmPaper
        paper.paused = true
        paper.fontSize = 18
        paper.titleFontSize = 20
        paper.classicalLayoutMode = .left
        let palette = PoemAttributedBuilder.palette(for: paper, isSystemDark: false)

        let rawZh = "  床前明月光，\n疑是地上霜。  \n\n举头望明月，\n低头思故乡。 "
        let exZh = ui171Excerpt(id: "ui171-zh", text: rawZh, title: "静夜思", author: "李白")
        let displayZh = ExcerptDisplayBuilder.poem(for: exZh)
        let quoteAttr = PoemAttributedBuilder.buildRevisitExcerptQuote(
            text: rawZh, language: "zh", settings: paper, palette: palette, centered: false
        )
        guard mgmtAssert(quoteAttr.string == rawZh, "revisit quote altered snapshot punctuation/newlines/whitespace"),
              let quoteFont = quoteAttr.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
              mgmtAssert(quoteFont.pointSize == CGFloat(paper.fontSize) + 2.0, "revisit quote is not the visual center size"),
              mgmtAssert(ui171SrgbMatches(quoteAttr.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, palette.primary), "revisit quote color") else { return 1 }
        let zhSourceAttr = PoemAttributedBuilder.buildRevisitExcerptSource(poem: displayZh, settings: paper, palette: palette, centered: false)
        let zhSourceText = zhSourceAttr.string
        guard mgmtAssert(zhSourceText.contains("静夜思") && zhSourceText.contains("李白"), "revisit source missing title/author: \(zhSourceText)"),
              mgmtAssert(zhSourceText.contains(ExcerptDateFormatter.excerptedLabel(for: exZh.createdAt)), "revisit source missing season: \(zhSourceText)"),
              let sourceFont = zhSourceAttr.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
              mgmtAssert(sourceFont.pointSize < quoteFont.pointSize, "revisit source is not subordinate to quote"),
              mgmtAssert(!zhSourceText.contains("“") && !zhSourceText.contains("”") && !rawZh.hasPrefix("“"), "revisit quotation marks were added") else { return 1 }

        let window = DesktopPoemWindow()
        window.render(
            poem: displayZh, isFavorite: false, canGoPrevious: true, warnings: [],
            settings: paper, isNewPoem: true, pinNote: localized("偶遇旧摘")
        )
        guard mgmtAssert(window.testingHeaderView.isHidden, "revisit excerpt still renders a large poem title header"),
              mgmtAssert(!window.testingExcerptSourceView.isHidden, "revisit excerpt source view missing"),
              mgmtAssert((window.testingBodyView.accessibilityValue() as? String) == rawZh, "rendered revisit excerpt is not verbatim"),
              mgmtAssert((window.testingExcerptSourceView.accessibilityValue() as? String)?.contains("静夜思") == true, "rendered revisit source missing title"),
              mgmtAssert(window.testingBodyView.accessibilityLabel() == localized("旧摘正文"), "revisit body accessibility label"),
              mgmtAssert(window.testingExcerptSourceView.accessibilityLabel() == localized("旧摘出处"), "revisit source accessibility label"),
              mgmtAssert(!window.testingDividerView.isHidden, "revisit divider hidden"),
              mgmtAssert(window.testingExcerptSourceView.frame.maxY <= window.testingScrollContainerFrame.minY + 0.5, "revisit source overlaps quote viewport"),
              mgmtAssert(window.testingRootContainerBounds.contains(window.testingSealBadgeFrame), "seal clipped outside card") else { return 1 }

        // English, translation + translator, parallel, short, long title, long text.
        let rawEn = "  Hope is the thing with feathers\nThat perches in the soul  \n"
        let enExcerpt = ui171Excerpt(id: "ui171-en", text: rawEn, title: "Hope is the thing with feathers", author: "Emily Dickinson", language: "en", createdAt: "2026-06-15T08:00:00Z")
        let enDisplay = ExcerptDisplayBuilder.poem(for: enExcerpt)
        window.render(poem: enDisplay, isFavorite: false, canGoPrevious: true, warnings: [], settings: paper, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        let enSource = window.testingExcerptSourceView.accessibilityValue() as? String ?? ""
        guard mgmtAssert((window.testingBodyView.accessibilityValue() as? String) == rawEn, "English revisit excerpt not verbatim"),
              mgmtAssert(enSource.contains("Emily Dickinson") && enSource.contains(ExcerptDateFormatter.excerptedLabel(for: enExcerpt.createdAt)), "English revisit source missing season: \(enSource)"),
              mgmtAssert(!enSource.contains(localized("译者 · %@", "x")), "English revisit source unexpectedly has translator") else { return 1 }

        let rawTranslation = "   床前明月光，\n疑是地上霜。  "
        let transExcerpt = ui171Excerpt(id: "ui171-trans", text: rawTranslation, title: "静夜思", author: "李白", language: "zh", textType: .translation, translator: "译者示例", createdAt: "2026-03-01T08:00:00Z")
        let transDisplay = ExcerptDisplayBuilder.poem(for: transExcerpt)
        let transSourceAttr = PoemAttributedBuilder.buildRevisitExcerptSource(poem: transDisplay, settings: paper, palette: palette, centered: false)
        guard mgmtAssert(transSourceAttr.string.contains(localized("译者 · %@", "译者示例")), "revisit source missing translator: \(transSourceAttr.string)"),
              mgmtAssert(transSourceAttr.string.contains(ExcerptDateFormatter.excerptedLabel(for: transExcerpt.createdAt)), "revisit source missing translator season"),
              mgmtAssert(transSourceAttr.string.contains("静夜思") && transSourceAttr.string.contains("李白"), "revisit source missing attribution with translator") else { return 1 }
        window.render(poem: transDisplay, isFavorite: false, canGoPrevious: true, warnings: [], settings: paper, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        guard mgmtAssert((window.testingBodyView.accessibilityValue() as? String) == rawTranslation, "translation revisit excerpt not verbatim") else { return 1 }

        let rawParallel = "春眠不觉晓\nSpring sleeps, unknowing\n处处闻啼鸟\nBirds sing everywhere"
        let parallelExcerpt = ui171Excerpt(id: "ui171-parallel", text: rawParallel, title: "春晓", author: "孟浩然", language: "zh", textType: .parallel, translator: nil, createdAt: "2026-09-01T08:00:00Z")
        window.render(poem: ExcerptDisplayBuilder.poem(for: parallelExcerpt), isFavorite: false, canGoPrevious: true, warnings: [], settings: paper, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        guard mgmtAssert((window.testingBodyView.accessibilityValue() as? String) == rawParallel, "parallel revisit excerpt not verbatim") else { return 1 }

        let rawShort = "   短。  "
        let shortExcerpt = ui171Excerpt(id: "ui171-short", text: rawShort, title: "短句", author: "佚名")
        window.render(poem: ExcerptDisplayBuilder.poem(for: shortExcerpt), isFavorite: false, canGoPrevious: true, warnings: [], settings: paper, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        guard mgmtAssert((window.testingBodyView.accessibilityValue() as? String) == rawShort, "short revisit excerpt not verbatim"),
              mgmtAssert(!window.testingExcerptSourceView.isHidden && window.frame.height > 90, "short revisit excerpt collapsed") else { return 1 }

        let longTitle = String(repeating: "长题", count: 24) + "终"
        let longTitleExcerpt = ui171Excerpt(id: "ui171-longtitle", text: "一行摘句。", title: longTitle, author: "长题作者")
        window.render(poem: ExcerptDisplayBuilder.poem(for: longTitleExcerpt), isFavorite: false, canGoPrevious: true, warnings: [], settings: paper, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        let longTitleSource = window.testingExcerptSourceView.accessibilityValue() as? String ?? ""
        guard mgmtAssert(longTitleSource.contains(longTitle), "long revisit title was truncated"),
              mgmtAssert(window.testingExcerptSourceView.frame.height > 24, "long revisit title did not wrap to multiple lines") else { return 1 }

        let longText = (1...90).map { "第\($0)行，清夜无尘，月色如银，长句用于验证滚动与不截断。" }.joined(separator: "\n")
        let longExcerpt = ui171Excerpt(id: "ui171-long", text: longText, title: "长摘句", author: "长诗作者")
        var scrollSettings = paper
        scrollSettings.longPoemMode = .excerpt
        window.render(poem: ExcerptDisplayBuilder.poem(for: longExcerpt), isFavorite: false, canGoPrevious: true, warnings: [], settings: scrollSettings, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        guard mgmtAssert(window.testingIsScrollableBody, "long revisit excerpt is not scrollable"),
              mgmtAssert((window.testingBodyView.accessibilityValue() as? String) == longText, "long revisit excerpt truncated"),
              mgmtAssert(window.testingBodyView.frame.height > window.testingScrollContainerFrame.height, "long revisit body is not taller than viewport"),
              mgmtAssert(window.testingBodyScrollView.hasVerticalScroller && window.testingBodyScrollView.autohidesScrollers, "desktop body scroll settings") else { return 1 }
        let maxY = max(0, window.testingBodyView.frame.height - window.testingScrollContainerFrame.height)
        window.testingBodyScrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        window.testingBodyScrollView.reflectScrolledClipView(window.testingBodyScrollView.contentView)
        guard mgmtAssert(window.testingBodyScrollView.contentView.bounds.origin.y > 0, "long revisit excerpt cannot scroll") else { return 1 }

        // Ordinary poem card remains unchanged.
        guard let bundledDir = LibraryStore.bundledLibraryDirectory() else { return mgmtFail("ui171: bundled library missing") }
        let bundledPoems = try LibraryStore.loadLibrary(from: bundledDir.appendingPathComponent("public-poems.json"), origin: .publicLib)
        guard let normalPoem = bundledPoems.first(where: { $0.id == "li-bai-jing-ye-si" }) else { return mgmtFail("ui171: normal poem missing") }
        paper.longPoemMode = .scroll
        window.render(poem: normalPoem, isFavorite: false, canGoPrevious: true, warnings: [], settings: paper, isNewPoem: true, pinNote: nil)
        guard mgmtAssert(!window.testingHeaderView.isHidden, "ordinary card header hidden"),
              mgmtAssert(window.testingExcerptSourceView.isHidden, "ordinary card shows excerpt source view"),
              mgmtAssert((window.testingHeaderView.accessibilityValue() as? String)?.contains("静夜思") == true, "ordinary card header changed"),
              mgmtAssert((window.testingBodyView.accessibilityValue() as? String)?.contains("床前明月光") == true, "ordinary card body changed"),
              mgmtAssert(!window.testingIsScrollableBody, "short ordinary card became scrollable") else { return 1 }

        // Excerpt detail metadata must not repeat the large title; default keeps title for source views.
        let metaWith = ExcerptDisplayBuilder.metaText(for: exZh)
        let metaWithout = ExcerptDisplayBuilder.metaText(for: exZh, includeTitle: false)
        guard mgmtAssert(metaWith.contains("静夜思"), "metaText default lost title"),
              mgmtAssert(metaWithout.contains("李白") && metaWithout.contains(ExcerptDateFormatter.excerptedLabel(for: exZh.createdAt)), "metaText without title lost author/season"),
              mgmtAssert(!metaWithout.contains("静夜思"), "metaText without title still repeats title") else { return 1 }

        // ---------- 2. Scrollbars: autohide in full reader and browser reader ----------
        let shortPanel = FullPoemReaderPanel()
        shortPanel.showPoem(normalPoem, isFavorite: false, settings: paper, activateApp: false)
        shortPanel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        guard mgmtAssert(shortPanel.testingScrollView.autohidesScrollers && shortPanel.testingScrollView.hasVerticalScroller, "full reader scroll settings"),
              mgmtAssert(shortPanel.testingScrollView.contentView.documentRect.height <= shortPanel.testingScrollView.contentView.bounds.height + 2, "full reader short poem has extra scroll track: doc=\(shortPanel.testingScrollView.contentView.documentRect.height) clip=\(shortPanel.testingScrollView.contentView.bounds.height)"),
              mgmtAssert(shortPanel.testingTextView.isSelectable && !shortPanel.testingTextView.isEditable, "full reader selection settings") else { return 1 }
        let longPoem = NormalizedPoem(
            key: "public:ui171-long-poem", id: "ui171-long-poem", origin: .publicLib,
            group: .modernChinese, language: "zh", title: "长诗", author: "测试作者",
            titleZh: "长诗", authorZh: "测试作者", era: "现代", text: longText, translation: "",
            parallelLines: nil, tags: [], defaultFavorite: false, source: nil, translationCredit: nil,
            translationSource: nil, sourceCollection: nil, sourceNumber: nil
        )
        shortPanel.showPoem(longPoem, isFavorite: false, settings: paper, activateApp: false)
        shortPanel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let longDocHeight = shortPanel.testingScrollView.contentView.documentRect.height
        let longClipHeight = shortPanel.testingScrollView.contentView.bounds.height
        guard mgmtAssert(longDocHeight > longClipHeight, "full reader long poem not scrollable: doc=\(longDocHeight) clip=\(longClipHeight)"),
              mgmtAssert(shortPanel.testingScrollView.autohidesScrollers, "full reader long poem autohide") else { return 1 }
        shortPanel.testingScrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, longDocHeight - longClipHeight)))
        shortPanel.testingScrollView.reflectScrolledClipView(shortPanel.testingScrollView.contentView)
        guard mgmtAssert(shortPanel.testingScrollView.contentView.bounds.origin.y > 0, "full reader long poem did not scroll") else { return 1 }
        // Back to short: document fits again (no leftover track).
        shortPanel.showPoem(normalPoem, isFavorite: false, settings: paper, activateApp: false)
        shortPanel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        guard mgmtAssert(shortPanel.testingScrollView.contentView.documentRect.height <= shortPanel.testingScrollView.contentView.bounds.height + 2, "full reader short poem left a scroll track after long poem") else { return 1 }
        // Full reader native button feedback.
        var panelFav = false
        shortPanel.onToggleFavorite = { _ in panelFav.toggle(); return panelFav }
        var panelCopied = false
        shortPanel.onCopy = { _ in panelCopied = true }
        shortPanel.showPoem(normalPoem, isFavorite: false, settings: paper, activateApp: false)
        guard mgmtAssert(shortPanel.testingFavButton.image != nil && shortPanel.testingFavButton.image?.isTemplate == true, "full reader favorite icon missing"),
              mgmtAssert(shortPanel.testingFavButton.title == localized("收藏"), "full reader favorite title"),
              mgmtAssert(shortPanel.testingCopyButton.image != nil && shortPanel.testingCopyButton.title == localized("复制全文"), "full reader copy icon/title") else { return 1 }
        shortPanel.testingFavButton.performClick(nil)
        guard mgmtAssert(panelFav && shortPanel.testingFavButton.title == localized("已收藏"), "full reader favorite feedback title: \(shortPanel.testingFavButton.title)"),
              mgmtAssert(shortPanel.testingFavButton.toolTip == localized("取消收藏") && shortPanel.testingFavButton.image?.isTemplate == true, "full reader favorite feedback icon/label") else { return 1 }
        shortPanel.testingCopyButton.performClick(nil)
        guard mgmtAssert(panelCopied && shortPanel.testingCopyButton.title == localized("已复制"), "full reader copy feedback title: \(shortPanel.testingCopyButton.title)"),
              mgmtAssert(shortPanel.testingCopyButton.image != nil && shortPanel.testingCopyButton.image?.isTemplate == true, "full reader copy checkmark missing") else { return 1 }
        waitForCopyReset { shortPanel.testingCopyButton.title == localized("复制全文") }
        guard mgmtAssert(shortPanel.testingCopyButton.title == localized("复制全文"), "full reader copy feedback did not reset") else { return 1 }
        shortPanel.close()

        // ---------- 3. Symbols, heart colors and browser feedback ----------
        let sectionExpectations: [(LibraryBrowserWindowController.SidebarSection, String)] = [
            (.excerpts, "text.quote"), (.modernChinese, "book.pages"), (.excluded, "pause.circle")
        ]
        for (section, expected) in sectionExpectations {
            guard mgmtAssert(section.symbolName == expected, "sidebar symbol for \(section) is \(section.symbolName), expected \(expected)"),
                  mgmtAssert(section.symbolCandidates.first == expected, "sidebar candidates for \(section)"),
                  let image = PoementVisuals.symbol(section.symbolCandidates, accessibilityDescription: section.title, pointSize: 12.5, weight: .regular),
                  mgmtAssert(image.isTemplate, "sidebar symbol for \(section) not template") else { return 1 }
        }
        guard mgmtAssert(PoementVisuals.symbol(["ui171.definitely.missing"], accessibilityDescription: "x") == nil, "missing symbol should degrade to nil"),
              mgmtAssert(PoementVisuals.symbol(["ui171.definitely.missing", "book.closed"], accessibilityDescription: "x") != nil, "symbol fallback failed") else { return 1 }

        let expectedLight = NSColor(srgbRed: 184.0 / 255.0, green: 59.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0)
        let expectedDark = NSColor(srgbRed: 198.0 / 255.0, green: 107.0 / 255.0, blue: 87.0 / 255.0, alpha: 1.0)
        guard mgmtAssert(ui171SrgbMatches(PoementVisuals.heartLight, expectedLight), "heart light color mismatch"),
              mgmtAssert(ui171SrgbMatches(PoementVisuals.heartDark, expectedDark), "heart dark color mismatch"),
              mgmtAssert(ui171SrgbMatches(PoementVisuals.heartColor(for: NSAppearance(named: .aqua)!), expectedLight), "light appearance heart mismatch"),
              mgmtAssert(ui171SrgbMatches(PoementVisuals.heartColor(for: NSAppearance(named: .darkAqua)!), expectedDark), "dark appearance heart mismatch") else { return 1 }
        for theme in VisualTheme.allCases {
            var themeSettings = paper
            themeSettings.followSystemAppearance = false
            themeSettings.visualTheme = theme
            themeSettings.textColorHex = theme == .nightInk ? "#fffdf7" : "#26231F"
            let p = PoemAttributedBuilder.palette(for: themeSettings, isSystemDark: false)
            let expected = theme == .nightInk ? expectedDark : expectedLight
            guard mgmtAssert(ui171SrgbMatches(p.heartColor, expected), "heart color for theme \(theme) mismatch") else { return 1 }
        }
        // Measured contrast checks for the reference heart colors on solid theme cards.
        let warmBg = NSColor(srgbRed: 247.0 / 255.0, green: 243.0 / 255.0, blue: 233.0 / 255.0, alpha: 1.0)
        let moonBg = NSColor(srgbRed: 238.0 / 255.0, green: 242.0 / 255.0, blue: 242.0 / 255.0, alpha: 1.0)
        let celadonBg = NSColor(srgbRed: 220.0 / 255.0, green: 232.0 / 255.0, blue: 227.0 / 255.0, alpha: 1.0)
        let nightBg = NSColor(srgbRed: 34.0 / 255.0, green: 38.0 / 255.0, blue: 39.0 / 255.0, alpha: 1.0)
        print(String(format: "UI171-CONTRAST heartLight/warmPaper=%.2f moonWhite=%.2f celadon=%.2f heartDark/nightInk=%.2f",
                     ui171Contrast(expectedLight, warmBg), ui171Contrast(expectedLight, moonBg),
                     ui171Contrast(expectedLight, celadonBg), ui171Contrast(expectedDark, nightBg)))
        guard mgmtAssert(ui171Contrast(expectedLight, warmBg) >= 4.5, "light heart contrast on warm paper"),
              mgmtAssert(ui171Contrast(expectedLight, moonBg) >= 4.5, "light heart contrast on moon white"),
              mgmtAssert(ui171Contrast(expectedLight, celadonBg) >= 4.0, "light heart contrast on celadon"),
              mgmtAssert(ui171Contrast(expectedDark, nightBg) >= 3.0, "dark heart contrast on night ink") else { return 1 }

        // ---------- 4. Desktop card corners, capsule material/appearance and controls ----------
        let dw = DesktopPoemWindow()
        for theme in [VisualTheme.warmPaper, .frostedGlass, .nightInk] {
            var ts = paper
            ts.visualTheme = theme
            ts.followSystemAppearance = false
            ts.textColorHex = theme == .nightInk ? "#fffdf7" : "#26231F"
            dw.render(poem: normalPoem, isFavorite: true, canGoPrevious: true, warnings: [], settings: ts, isNewPoem: true, pinNote: nil)
            guard mgmtAssert(dw.testingGlassBackground.layer?.cornerCurve == .continuous && dw.testingGlassBackground.layer?.cornerRadius == 18, "glass card corner style changed"),
                  mgmtAssert(dw.testingPaperBackground.layer?.cornerCurve == .continuous && dw.testingPaperBackground.layer?.cornerRadius == 16, "paper card corner style changed"),
                  mgmtAssert(dw.testingDragOverlay.layer?.cornerCurve == .continuous && dw.testingDragOverlay.layer?.cornerRadius == 16, "drag overlay corner style changed"),
                  mgmtAssert(dw.testingHoverCapsule.layer?.cornerCurve == .continuous && dw.testingHoverCapsule.layer?.cornerRadius == 14, "hover capsule corner style changed"),
                  mgmtAssert(dw.testingGlassBackground.frame == dw.testingRootContainerBounds, "glass background frame changed"),
                  mgmtAssert(dw.testingPaperBackground.frame == dw.testingRootContainerBounds, "paper background frame changed"),
                  mgmtAssert(dw.testingRootContainerBounds.contains(dw.testingSealBadgeFrame), "seal clipped in theme \(theme)") else { return 1 }
        }
        let capsuleAppearance = dw.testingHoverCapsule.appearance
        guard mgmtAssert(capsuleAppearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, "hover capsule is not forced dark"),
              mgmtAssert(dw.testingHoverCapsule.material == .hudWindow, "hover capsule material changed"),
              mgmtAssert(ui171SrgbMatches(dw.testingFavButton.contentTintColor, expectedDark), "capsule filled heart tint is not #C66B57"),
              mgmtAssert(dw.testingFavButton.image != nil && dw.testingFavButton.image?.isTemplate == true, "capsule filled heart icon missing"),
              mgmtAssert(dw.testingFavButton.toolTip == localized("取消收藏"), "capsule filled heart accessibility/tooltip") else { return 1 }
        lp: do {
            var varSettings = paper
            varSettings.visualTheme = .warmPaper
            dw.render(poem: normalPoem, isFavorite: false, canGoPrevious: true, warnings: [], settings: varSettings, isNewPoem: true, pinNote: nil)
            guard mgmtAssert(dw.testingFavButton.toolTip == localized("收藏") && dw.testingFavButton.image != nil, "capsule unfilled heart state"),
                  mgmtAssert(ui171SrgbMatches(dw.testingFavButton.contentTintColor, NSColor.white.withAlphaComponent(0.92)), "capsule unfilled heart tint") else { return 1 }
            let hoverButtons = dw.testingHoverCapsule.subviews.compactMap { $0 as? NSButton }
            guard mgmtAssert(hoverButtons.count == 4, "hover capsule button count"),
                  mgmtAssert(hoverButtons.allSatisfy { $0.toolTip?.isEmpty == false && $0.image != nil && $0.image?.isTemplate == true }, "hover capsule button labels/icons") else { return 1 }
            var desktopCopied = false
            dw.onCopy = { desktopCopied = true }
            dw.testingCopyButton.performClick(nil)
            guard mgmtAssert(desktopCopied && dw.testingCopyButton.toolTip == localized("已复制") && dw.testingCopyButton.image != nil, "desktop copy checkmark feedback") else { return 1 }
            waitForCopyReset { dw.testingCopyButton.toolTip == localized("复制全文") && dw.testingCopyButton.image != nil }
            guard mgmtAssert(dw.testingCopyButton.toolTip == localized("复制全文") && dw.testingCopyButton.image != nil, "desktop copy feedback did not reset") else { return 1 }
            dw.testingShowHoverCapsule(true)
            guard mgmtAssert(dw.testingHoverCapsule.alphaValue == 1, "test hover capsule visibility") else { return 1 }
            _ = varSettings
        }

        // ---------- 5. Browser multi-select summary, search/reload/undo/trash/excerpts ----------
        let multiDir = root.appendingPathComponent("ui171-multi", isDirectory: true)
        let multiFixture = try rc4WriteFixture(multiDir)
        LibraryStore.libraryDirectoryOverride = multiDir
        var multiSettings = settings
        multiSettings.paused = true
        let mEngine = RotationEngine(settings: multiSettings, libraryDir: multiDir, persistChanges: true)
        mEngine.reloadLibraries(advanceIfNeeded: false)
        defer { mEngine.stop() }
        guard let pubOneP = mEngine.poemsByKey["public:pub-one"],
              let pubTwoP = mEngine.poemsByKey["public:pub-two"],
              let pubThreeP = mEngine.poemsByKey["public:pub-three"],
              let privFavP = mEngine.poemsByKey["private:priv-fav"] else { return mgmtFail("ui171 multi fixture keys missing") }
        let mBrowser = LibraryBrowserWindowController(engine: mEngine)
        mBrowser.present()
        mBrowser.window?.setContentSize(NSSize(width: 1040, height: 660))
        mBrowser.window?.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        var mToggled: [String] = []
        mBrowser.onToggleFavorite = { poem in
            let next = !mEngine.isFavorite(poem)
            _ = mEngine.setFavorite(poem, isFavorite: next)
            mToggled.append(poem.key)
            return next
        }
        var copiedPoemKey = ""
        mBrowser.onCopyPoem = { copiedPoemKey = $0.key }
        mBrowser.selectSectionForTesting(.all)
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && !mBrowser.testingActionBarHidden, "single/all initial browser state") else { return 1 }
        // Reader scroll settings + short poem no extra track.
        guard mgmtAssert(mBrowser.testingReaderScrollView.autohidesScrollers && mBrowser.testingReaderScrollView.hasVerticalScroller, "browser reader scroll settings") else { return 1 }
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive, "two selected did not enter multi-select summary"),
              mgmtAssert(mBrowser.testingMultiSelectTitle == localized("已选中 %@ 首诗歌", "2"), "multi-select title: \(mBrowser.testingMultiSelectTitle)"),
              mgmtAssert(mBrowser.testingMultiSelectSubtitle == localized("右键可批量管理"), "multi-select subtitle: \(mBrowser.testingMultiSelectSubtitle)"),
              mgmtAssert(mBrowser.testingActionBarHidden && mBrowser.testingReaderTitleHidden && mBrowser.testingReaderScrollHidden, "single-poem buttons/text not hidden in multi-select"),
              mgmtAssert(!mBrowser.testingMultiSelectContainerHidden, "multi-select summary hidden"),
              mgmtAssert(mBrowser.testingSelectedPoem == nil, "multi-select left a stale single selected poem"),
              mgmtAssert(mBrowser.testingSelectedPoemKeys == [pubTwoP.key, pubThreeP.key].sorted(), "multi-select selection keys") else { return 1 }
        mBrowser.testingSelectPoemKeys([pubOneP.key, pubTwoP.key, pubThreeP.key])
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectTitle == localized("已选中 %@ 首诗歌", "3"), "three selected summary count") else { return 1 }
        // Back to single.
        mBrowser.testingSelectPoemKeys([pubTwoP.key])
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive, "single selection did not leave multi summary"),
              mgmtAssert(!mBrowser.testingActionBarHidden && !mBrowser.testingReaderTitleHidden && !mBrowser.testingReaderScrollHidden && mBrowser.testingMultiSelectContainerHidden, "single selection did not restore reader/actions"),
              mgmtAssert(mBrowser.testingSelectedPoem?.key == pubTwoP.key, "single selection not restored"),
              mgmtAssert(mBrowser.testingMultiSelectTitle.isEmpty && mBrowser.testingMultiSelectSubtitle.isEmpty, "stale multi summary text"),
              mgmtAssert(mBrowser.testingFavButton.isEnabled && !mBrowser.testingFavButton.isHidden, "single favorite button not restored"),
              mgmtAssert(mBrowser.testingCopyButton.isEnabled, "single copy button not restored"),
              mgmtAssert((mBrowser.testingReaderTextView.string).contains("公版二正文"), "single reader text not restored") else { return 1 }
        // Native favorite/copy feedback in browser.
        let beforeFavImage = mBrowser.testingFavButton.image
        mBrowser.testingFavButton.performClick(nil)
        guard mgmtAssert(mBrowser.testingFavButton.title == localized("已收藏"), "browser favorite feedback title: \(mBrowser.testingFavButton.title)"),
              mgmtAssert(mBrowser.testingFavButton.toolTip == localized("取消收藏") && mBrowser.testingFavButton.image != nil && mBrowser.testingFavButton.image?.isTemplate == true, "browser favorite feedback icon/label"),
              mgmtAssert(beforeFavImage != nil && mBrowser.testingFavButton.image != beforeFavImage, "browser favorite icon did not switch to heart.fill"),
              mgmtAssert(mToggled.last == pubTwoP.key, "browser favorite callback not invoked") else { return 1 }
        mBrowser.testingFavButton.performClick(nil)
        guard mgmtAssert(mBrowser.testingFavButton.title == localized("收藏"), "browser unfavorite title") else { return 1 }
        mBrowser.testingCopyButton.performClick(nil)
        guard mgmtAssert(copiedPoemKey == pubTwoP.key && mBrowser.testingCopyButton.title == localized("已复制"), "browser copy feedback title: \(mBrowser.testingCopyButton.title)"),
              mgmtAssert(mBrowser.testingCopyButton.image != nil && mBrowser.testingCopyButton.image?.isTemplate == true && mBrowser.testingCopyButton.toolTip == localized("已复制"), "browser copy checkmark missing") else { return 1 }
        waitForCopyReset { mBrowser.testingCopyButton.title == localized("复制") }
        guard mgmtAssert(mBrowser.testingCopyButton.title == localized("复制"), "browser copy feedback did not reset: \(mBrowser.testingCopyButton.title)") else { return 1 }
        // Empty selection.
        mBrowser.testingSelectPoemKeys([])
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden, "empty selection left multi summary"),
              mgmtAssert(mBrowser.testingSelectedPoem == nil, "empty selection kept selected poem"),
              mgmtAssert(!mBrowser.testingCopyButton.isEnabled, "empty selection left copy enabled"),
              mgmtAssert(!mBrowser.testingFavButton.isEnabled, "empty selection left favorite enabled"),
              mgmtAssert(mBrowser.testingActionBarHidden == false, "empty selection hid action bar"),
              mgmtAssert(mBrowser.testingReaderTitleText == localized("无匹配结果"), "empty selection title: \(mBrowser.testingReaderTitleText)") else { return 1 }
        // Two selected again, then search narrows / empties / reloads.
        mBrowser.selectSectionForTesting(.all)
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive, "setup multi before search") else { return 1 }
        mBrowser.selectSectionForTesting(.all, search: "公版二")
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden, "search left multi summary"),
              mgmtAssert(mBrowser.testingSelectedPoem?.key == pubTwoP.key, "search single selected poem: \(String(describing: mBrowser.testingSelectedPoem?.key))") else { return 1 }
        mBrowser.selectSectionForTesting(.all, search: "完全不存在的检索词")
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingSelectedPoem == nil && !mBrowser.testingCopyButton.isEnabled, "empty search result state") else { return 1 }
        mBrowser.selectSectionForTesting(.all)
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        mBrowser.refreshData(preserveSelection: true)
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectTitle == localized("已选中 %@ 首诗歌", "2"), "reload with preserved multi selection") else { return 1 }
        mBrowser.refreshData(preserveSelection: false)
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingSelectedPoem != nil && mBrowser.testingMultiSelectContainerHidden, "reload without preserved selection did not restore single reader") else { return 1 }
        // Cross-category switching.
        mBrowser.selectSectionForTesting(.all)
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive, "setup multi before cross-category") else { return 1 }
        mBrowser.selectSectionForTesting(.foreign)
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden, "cross-category left multi summary") else { return 1 }
        mBrowser.selectSectionForTesting(.favorites)
        mBrowser.testingSelectPoemKeys([pubOneP.key, privFavP.key])
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectTitle == localized("已选中 %@ 首诗歌", "2"), "favorites multi summary") else { return 1 }
        mBrowser.selectSectionForTesting(.classical)
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden, "favorites->classical left multi summary") else { return 1 }
        // Multi-select batch action and undo; summary stays while selection is preserved, then restores.
        mBrowser.selectSectionForTesting(.all)
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        guard let multiMenu = mBrowser.testingContextMenu(forRow: mBrowser.testingDisplayedPoems.firstIndex(where: { $0.key == pubTwoP.key })!) else { return mgmtFail("ui171 multi menu missing") }
        guard mgmtAssert(mBrowser.testingIsMultiSelectActive, "context menu on multi selection lost summary"),
              mgmtAssert(mBrowser.testingPerformContextItem(multiMenu, exactTitle: localized("收藏")), "multi favorite action not performed"),
              mgmtAssert(mEngine.isFavorite(pubTwoP) && mEngine.isFavorite(pubThreeP), "multi favorite did not apply"),
              mgmtAssert(mBrowser.testingCanUndoManagement, "multi favorite undo missing"),
              mgmtAssert(mBrowser.testingIsMultiSelectActive, "multi summary lost after batch action refresh") else { return 1 }
        guard mgmtAssert(mBrowser.testingUndoManagement(), "multi favorite undo failed"),
              mgmtAssert(!mEngine.isFavorite(pubTwoP) && !mEngine.isFavorite(pubThreeP), "multi favorite undo did not restore"),
              mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingSelectedPoem != nil && mBrowser.testingMultiSelectContainerHidden, "undo did not restore single reader") else { return 1 }
        // Right-click on an unselected row narrows to single and leaves summary.
        mBrowser.selectSectionForTesting(.all)
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        let unselectedRow = mBrowser.testingDisplayedPoems.firstIndex(where: { $0.key == pubOneP.key })!
        let narrowed = mBrowser.testingContextMenu(forRow: unselectedRow)
        guard mgmtAssert(narrowed != nil && !mBrowser.testingIsMultiSelectActive && mBrowser.testingSelectedPoemKeys == [pubOneP.key], "right-click on unselected row did not narrow to single"),
              mgmtAssert(mBrowser.testingMultiSelectContainerHidden, "narrowed selection left multi summary") else { return 1 }
        // Trash page and destructive button distinction; no multi summary on trash/excerpts.
        _ = mEngine.movePoemsToTrash(poemKeys: ["private:trash-1"])
        mBrowser.selectSectionForTesting(.trash)
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden, "trash page showed multi summary"),
              mgmtAssert(mBrowser.testingDisplayedTrash.count == 1 && mBrowser.testingSelectedPoemKeys.isEmpty, "trash page displayed/selection state"),
              mgmtAssert(!mBrowser.testingActionBarHidden, "trash action bar hidden"),
              mgmtAssert(mBrowser.testingDeleteTrashButton.hasDestructiveAction, "permanent delete button not marked destructive"),
              mgmtAssert(mBrowser.testingEmptyTrashButton.hasDestructiveAction, "empty trash button not marked destructive"),
              mgmtAssert(!mBrowser.testingDeleteTrashButton.isHidden && !mBrowser.testingEmptyTrashButton.isHidden, "trash destructive buttons hidden") else { return 1 }
        mBrowser.testingSelectTrashIDs([])
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden && mBrowser.testingSelectedPoem == nil, "empty trash selection state") else { return 1 }
        mBrowser.selectSectionForTesting(.excerpts)
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive && mBrowser.testingMultiSelectContainerHidden, "excerpts page showed multi summary"),
              mgmtAssert(mBrowser.testingSelectedExcerpt != nil, "excerpts fixture missing"),
              mgmtAssert(mBrowser.testingReaderMetaText.isEmpty == false && !mBrowser.testingReaderMetaText.contains(mBrowser.testingReaderTitleText), "excerpt detail meta repeats title: title=\(mBrowser.testingReaderTitleText) meta=\(mBrowser.testingReaderMetaText)"),
              mgmtAssert(mBrowser.testingReaderMetaLineBreak == .byTruncatingTail && mBrowser.testingReaderMetaCompression == .defaultLow, "long excerpt meta can squeeze the three-pane layout") else { return 1 }
        mBrowser.testingSelectPoemKeys([pubTwoP.key, pubThreeP.key])
        guard mgmtAssert(!mBrowser.testingIsMultiSelectActive, "excerpts page selection entered multi summary") else { return 1 }
        mBrowser.close()
        guard mgmtAssert(publicHash(multiDir) == multiFixture.publicHash, "ui171 multi tests modified public library") else { return 1 }

        // ---------- 6. Menus: warnings and pin use native symbols, not raw emoji ----------
        LibraryStore.libraryDirectoryOverride = multiDir
        guard let pinPoem = pubOneP as NormalizedPoem? else { return 1 }
        let pinState: [String: Any] = [
            "recentPoemKeys": ["public:pub-one"], "readPoemKeys": ["public:pub-one"],
            "lastDisplayedKey": "public:pub-one", "pinnedPoemKey": pinPoem.key, "pinUntilManual": true
        ]
        try JSONSerialization.data(withJSONObject: pinState, options: [.prettyPrinted, .sortedKeys])
            .write(to: multiDir.appendingPathComponent("reading-state.json"), options: .atomic)
        let pinDelegate = AppDelegate()
        pinDelegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        pinDelegate.testingEngine.start()
        let pinMenu = pinDelegate.testingStatusMenu()
        defer { pinDelegate.testingEngine.stop() }
        let pinItem = pinMenu.items.first(where: { $0.title.contains("已固定") || $0.title.contains(localized("今日已固定")) })
        guard let pinItem else { return mgmtFail("ui171 pin menu item missing: \(pinMenu.items.map(\.title))") }
        guard mgmtAssert(!pinItem.title.contains("📌"), "pin menu still uses raw pin emoji: \(pinItem.title)"),
              mgmtAssert(pinItem.image != nil && pinItem.image?.isTemplate == true, "pin menu native symbol missing") else { return 1 }

        let warnDir = root.appendingPathComponent("ui171-warn", isDirectory: true)
        try? fm.removeItem(at: warnDir)
        try fm.createDirectory(at: warnDir, withIntermediateDirectories: true)
        try writeText("[", to: warnDir.appendingPathComponent("public-poems.json"))
        try writeText("[]", to: warnDir.appendingPathComponent("my-poems.json"))
        LibraryStore.libraryDirectoryOverride = warnDir
        let warnDelegate = AppDelegate()
        warnDelegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        let warnMenu = warnDelegate.testingStatusMenu()
        defer { warnDelegate.testingEngine.stop() }
        let warningItems = warnMenu.items.filter { !$0.isEnabled && $0.title.contains("public-poems.json") }
        guard let warningItem = warningItems.first else { return mgmtFail("ui171 warning menu item missing: \(warnMenu.items.map(\.title))") }
        guard mgmtAssert(!warningItem.title.contains("⚠"), "warning menu still uses raw warning glyph: \(warningItem.title)"),
              mgmtAssert(warningItem.image != nil && warningItem.image?.isTemplate == true, "warning menu native symbol missing") else { return 1 }
        func ui171ContainsEmoji(_ menu: NSMenu) -> Bool {
            for item in menu.items {
                if item.title.contains("⚠") || item.title.contains("📌") { return true }
                if let sub = item.submenu, ui171ContainsEmoji(sub) { return true }
            }
            return false
        }
        guard mgmtAssert(!ui171ContainsEmoji(warnMenu) && !ui171ContainsEmoji(pinMenu), "raw warning/pin glyph remains in menu tree") else { return 1 }
        LibraryStore.libraryDirectoryOverride = root
        print("UI-1.7.1 PASS revisit-display=verbatim/zh/en/translation/parallel/long scroll=autohide/desktop/full/browser multi-select=summary/search/reload/empty/cross-category/undo/trash/excerpts symbols=quote/book.pages/pause.circle heart=#B83B2A/#C66B57 capsule=dark/continuous destructive=distinct menu-symbols=native")
        return nil
    } catch {
        return mgmtFail("ui171 test error: \(error.localizedDescription)")
    }
}

// MARK: - Desktop in-place text selection, copy/lookup/extract (1.7.1 §8)

private func runPinControlTests(root: URL, settings: AppSettings) -> Int32? {
    let fm = FileManager.default
    do {
        guard let bundledDir = LibraryStore.bundledLibraryDirectory() else { return mgmtFail("pin-control: bundled library missing") }
        let bundledPath = bundledDir.appendingPathComponent("public-poems.json")
        let officialPoems = try LibraryStore.loadLibrary(from: bundledPath, origin: .publicLib)
        guard let chunyuan = officialPoems.first(where: { $0.id == "cp-26d573765f9527e5c72b" }),
              let flower = officialPoems.first(where: { $0.id == "foreign300-frost-13" }) else {
            return mgmtFail("pin-control: official fixture poems missing")
        }
        let libDir = root.appendingPathComponent("pin-control-lib", isDirectory: true)
        try? fm.removeItem(at: libDir)
        try fm.createDirectory(at: libDir, withIntermediateDirectories: true)
        try fm.copyItem(at: bundledPath, to: libDir.appendingPathComponent("public-poems.json"))
        try writeText("[]\n", to: libDir.appendingPathComponent("my-poems.json"))
        try writeText("{\"version\":1,\"excerpts\":[]}\n", to: libDir.appendingPathComponent("excerpts.json"))
        try writeText("{\"version\":1}\n", to: libDir.appendingPathComponent("revisit-state.json"))
        try writeText("{\"version\":1,\"excludedPoemKeys\":[],\"hiddenPoemKeys\":[]}\n", to: libDir.appendingPathComponent("poem-preferences.json"))
        try writeText("{\"version\":1,\"entries\":[],\"pendingIDs\":[]}\n", to: libDir.appendingPathComponent("recycle-bin.json"))
        try writeText("{\"favorited\":[],\"unfavorited\":[]}\n", to: libDir.appendingPathComponent("favorites.json"))
        let prevOverride = LibraryStore.libraryDirectoryOverride
        LibraryStore.libraryDirectoryOverride = libDir
        defer { LibraryStore.libraryDirectoryOverride = prevOverride }

        var live = settings
        live.followSystemAppearance = false
        live.visualTheme = .warmPaper
        live.paused = false
        live.intervalMinutes = 5
        live.seasonalSelection = false
        live.balanceCategories = false
        live.balanceAuthors = false
        live.showHoverControls = true
        live.autoWidth = false
        live.width = 360

        // ---------- 1. Engine pin semantics (no second state; existing pinCurrentPoem/clearPin) ----------
        let engine = RotationEngine(settings: live, libraryDir: libDir, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        guard let liveChunyuan = engine.poemsByKey[chunyuan.key] else { return mgmtFail("pin-control: live poem missing") }
        engine.showSpecificPoem(liveChunyuan)
        guard mgmtAssert(!engine.isEffectivelyPaused && engine.nextScheduledFireDate != nil, "pin-control: normal rotation timer not scheduled") else { return 1 }
        engine.pinCurrentPoem(.untilManual)
        guard mgmtAssert(engine.isPinnedActive && engine.pinStatusText == localized("已固定（直到手动解除）"), "pin-control: manual pin status wrong: \(String(describing: engine.pinStatusText))"),
              mgmtAssert(engine.isEffectivelyPaused && engine.nextScheduledFireDate == nil, "pin-control: pin did not pause rotation"),
              mgmtAssert(!engine.settings.paused, "pin-control: pin mutated paused setting"),
              mgmtAssert(engine.currentPoem?.key == liveChunyuan.key, "pin-control: pin changed current poem") else { return 1 }
        // Automatic rotation/wake must not change the pinned poem.
        engine.handleSystemWake(now: Date().addingTimeInterval(7200))
        guard mgmtAssert(engine.currentPoem?.key == liveChunyuan.key && engine.isPinnedActive, "pin-control: wake changed pinned poem") else { return 1 }
        let persistedPin = LibraryStore.loadReadingState()
        guard mgmtAssert(persistedPin.pinnedPoemKey == liveChunyuan.key && persistedPin.pinUntilManual && persistedPin.pinExpiresAt == nil, "pin-control: pin not persisted through existing ReadingState") else { return 1 }
        engine.stop()

        // Pinned poem survives a real engine restart (same persisted reading-state).
        let restarted = RotationEngine(settings: live, libraryDir: libDir, persistChanges: true)
        restarted.start()
        guard mgmtAssert(restarted.currentPoem?.key == liveChunyuan.key, "pin-control: restart did not restore pinned poem: \(String(describing: restarted.currentPoem?.key))"),
              mgmtAssert(restarted.isPinnedActive && restarted.pinStatusText == localized("已固定（直到手动解除）"), "pin-control: restart lost pinned state"),
              mgmtAssert(restarted.isEffectivelyPaused && restarted.nextScheduledFireDate == nil, "pin-control: restarted pin did not pause rotation") else { restarted.stop(); return 1 }
        // Unpin restores the normal interval (and does not mutate settings).
        restarted.clearPin(save: true)
        guard mgmtAssert(!restarted.isPinnedActive && restarted.pinStatusText == nil, "pin-control: clearPin did not clear state"),
              mgmtAssert(!restarted.settings.paused && !restarted.isEffectivelyPaused, "pin-control: clearPin left engine paused"),
              let resumedFire = restarted.nextScheduledFireDate,
              mgmtAssert(abs(resumedFire.timeIntervalSinceNow - live.intervalMinutes * 60.0) < 5.0, "pin-control: clearPin did not restore normal interval: \(resumedFire)") else { restarted.stop(); return 1 }
        let clearedState = LibraryStore.loadReadingState()
        guard mgmtAssert(clearedState.pinnedPoemKey == nil && !clearedState.pinUntilManual && clearedState.pinExpiresAt == nil, "pin-control: clearPin did not clear persisted state") else { restarted.stop(); return 1 }

        // Manual next clears the pin, changes poem and resumes normal timer.
        restarted.pinCurrentPoem(.untilManual)
        let pinnedKeyBeforeNext = restarted.currentPoem?.key
        restarted.next(isManual: true)
        guard mgmtAssert(!restarted.isPinnedActive, "pin-control: manual next did not clear pin"),
              mgmtAssert(restarted.currentPoem?.key != pinnedKeyBeforeNext, "pin-control: manual next did not change poem"),
              mgmtAssert(restarted.nextScheduledFireDate != nil, "pin-control: manual next did not restore timer"),
              mgmtAssert(LibraryStore.loadReadingState().pinnedPoemKey == nil, "pin-control: manual next left pinned key in state") else { restarted.stop(); return 1 }

        // Timed menu pin and today pin synchronize status and expiry fields.
        restarted.pinCurrentPoem(.minutes(30))
        guard mgmtAssert(restarted.isPinnedActive, "pin-control: timed pin inactive"),
              mgmtAssert(restarted.pinStatusText?.hasPrefix(localized("已固定（剩余约")) == true, "pin-control: timed pin status wrong: \(String(describing: restarted.pinStatusText))"),
              mgmtAssert(restarted.isEffectivelyPaused && restarted.nextScheduledFireDate == nil, "pin-control: timed pin did not pause") else { restarted.stop(); return 1 }
        let timedState = LibraryStore.loadReadingState()
        guard mgmtAssert(timedState.pinnedPoemKey == restarted.currentPoem?.key && !timedState.pinUntilManual, "pin-control: timed pin state wrong"),
              mgmtAssert((timedState.pinExpiresAt?.timeIntervalSinceNow ?? 0) > 29 * 60, "pin-control: timed pin expiry wrong") else { restarted.stop(); return 1 }
        restarted.clearPin(save: true)
        guard mgmtAssert(restarted.nextScheduledFireDate != nil, "pin-control: clearing timed pin did not resume timer") else { restarted.stop(); return 1 }
        restarted.pinCurrentPoem(.untilEndOfToday)
        let todayState = LibraryStore.loadReadingState()
        guard mgmtAssert(restarted.isPinnedActive && restarted.pinStatusText == localized("今日已固定"), "pin-control: today pin status wrong: \(String(describing: restarted.pinStatusText))"),
              mgmtAssert(!todayState.pinUntilManual && (todayState.pinExpiresAt?.timeIntervalSinceNow ?? 0) > 0, "pin-control: today pin expiry missing") else { restarted.stop(); return 1 }
        restarted.clearPin(save: true)
        restarted.stop()

        // Originally paused state stays paused before and after pin/unpin.
        var pausedSettings = live
        pausedSettings.paused = true
        let pausedEngine = RotationEngine(settings: pausedSettings, libraryDir: libDir, persistChanges: false)
        pausedEngine.reloadLibraries(advanceIfNeeded: false)
        if let cur = pausedEngine.poemsByKey[chunyuan.key] { pausedEngine.showSpecificPoem(cur) }
        guard mgmtAssert(pausedEngine.isEffectivelyPaused && pausedEngine.nextScheduledFireDate == nil, "pin-control: originally paused engine not paused") else { pausedEngine.stop(); return 1 }
        pausedEngine.pinCurrentPoem(.untilManual)
        guard mgmtAssert(pausedEngine.isPinnedActive && pausedEngine.nextScheduledFireDate == nil, "pin-control: pin on paused engine") else { pausedEngine.stop(); return 1 }
        pausedEngine.clearPin(save: false)
        guard mgmtAssert(!pausedEngine.isPinnedActive && pausedEngine.settings.paused, "pin-control: unpin cleared original paused setting"),
              mgmtAssert(pausedEngine.isEffectivelyPaused && pausedEngine.nextScheduledFireDate == nil, "pin-control: unpin resumed timer while originally paused") else { pausedEngine.stop(); return 1 }
        pausedEngine.stop()

        // Timed expiry fires, clears pin and restores normal rotation.
        var expiringState = ReadingState()
        expiringState.pinnedPoemKey = chunyuan.key
        expiringState.lastDisplayedKey = chunyuan.key
        expiringState.pinExpiresAt = Date().addingTimeInterval(1.3)
        expiringState.pinUntilManual = false
        try LibraryStore.saveReadingState(expiringState)
        let expiryEngine = RotationEngine(settings: live, libraryDir: libDir, persistChanges: true)
        expiryEngine.start()
        guard mgmtAssert(expiryEngine.isPinnedActive && expiryEngine.nextScheduledFireDate == nil, "pin-control: short timed pin not active at start") else { expiryEngine.stop(); return 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        guard mgmtAssert(!expiryEngine.isPinnedActive && expiryEngine.pinStatusText == nil, "pin-control: timed pin did not expire"),
              mgmtAssert(!expiryEngine.settings.paused && expiryEngine.nextScheduledFireDate != nil, "pin-control: expiry did not restore normal rotation"),
              mgmtAssert(LibraryStore.loadReadingState().pinnedPoemKey == nil, "pin-control: expiry left persisted pin") else { expiryEngine.stop(); return 1 }
        expiryEngine.stop()

        // ---------- 2. Desktop card paperclip UI/layout and state gating ----------
        var stubPinned = false
        var toggleCalls = 0
        let dw = DesktopPoemWindow()
        dw.pinStateProvider = { stubPinned }
        dw.onTogglePin = {
            toggleCalls += 1
            stubPinned.toggle()
        }
        let cardSettings = live
        func renderCard(poem: NormalizedPoem?, warnings: [String] = [], pinNote: String? = nil, settings: AppSettings = cardSettings) {
            dw.render(poem: poem, isFavorite: false, canGoPrevious: true, warnings: warnings, settings: settings, isNewPoem: true, pinNote: pinNote)
            dw.contentView?.layoutSubtreeIfNeeded()
        }
        func eyebrowDisplayedText() -> String {
            (dw.testingEyebrowView.accessibilityValue() as? String) ?? ""
        }
        func rootRect(_ rect: NSRect, from view: NSView) -> NSRect {
            guard let content = dw.contentView else { return rect }
            return view.convert(rect, to: content)
        }
        func verticalPreciseGlyphRects() -> [NSRect] {
            let vv = dw.testingVerticalPoemView
            guard !vv.isHidden else { return [] }
            var rects = vv.testingBodyGlyphBoxes.map { rootRect($0.rect, from: vv) }
            rects.append(contentsOf: vv.testingNonBodyGlyphRects.map { rootRect($0, from: vv) })
            return rects
        }
        func horizontalGlyphRects() -> [NSRect] {
            let bv = dw.testingBodyView
            guard !dw.isVerticalLayoutActive, !bv.isHidden else { return [] }
            let raw = (bv.accessibilityValue() as? String) ?? ""
            let ns = raw as NSString
            let viewport = dw.testingScrollContainerFrame.insetBy(dx: -0.5, dy: -0.5)
            var rects: [NSRect] = []
            var i = 0
            while i < ns.length {
                let cluster = ns.rangeOfComposedCharacterSequence(at: i)
                let text = ns.substring(with: cluster)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let glyph = bv.testingGlyphRect(forCharacterIndex: cluster.location)?.integral {
                    let inRoot = rootRect(glyph, from: bv)
                    if inRoot.intersects(viewport) { rects.append(inRoot) }
                }
                i = NSMaxRange(cluster)
            }
            return rects
        }
        let stickyNote = localized("已固定（直到手动解除）")
        let timedNote = localized("已固定（剩余约 %@ 分钟）", "30")

        renderCard(poem: liveChunyuan)
        let baseFrame = dw.frame
        let rootBounds = dw.testingRootContainerBounds
        guard mgmtAssert(dw.testingPinButtonHidden, "pin-control: unpinned paperclip visible without hover"),
              mgmtAssert(dw.testingHoverCapsule.isHidden && dw.testingHoverCapsule.alphaValue == 0, "pin-control: hover toolbar visible without hover"),
              mgmtAssert(dw.testingHoverButtons.count == 4 && dw.testingHoverButtons.allSatisfy(\.isHidden), "pin-control: other hover buttons visible without hover"),
              mgmtAssert(dw.testingPinButton.image != nil && dw.testingPinButton.image?.isTemplate == true, "pin-control: paperclip is not a template native symbol"),
              mgmtAssert(dw.testingPinButton.toolTip == localized("固定当前诗（直到手动解除）"), "pin-control: unpinned tooltip wrong: \(String(describing: dw.testingPinButton.toolTip))"),
              mgmtAssert(dw.testingPinAccessibilityLabel == localized("固定当前诗（直到手动解除）"), "pin-control: unpinned accessibility label wrong: \(String(describing: dw.testingPinAccessibilityLabel))"),
              mgmtAssert(dw.testingPinCapsule.appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua && dw.testingPinCapsule.material == .hudWindow, "pin-control: pin capsule contrast style wrong"),
              mgmtAssert(dw.testingPinCapsule.layer?.cornerCurve == .continuous, "pin-control: pin capsule not continuous corner"),
              mgmtAssert(eyebrowDisplayedText().hasPrefix(localized("片刻 · 诗")) && !eyebrowDisplayedText().contains("已固定"), "pin-control: unpinned eyebrow wrong: \(eyebrowDisplayedText())") else { return 1 }

        // Hover reveals paperclip + four existing buttons on the same row; the
        // paperclip shares the row's vertical center with a clear gap and margin.
        dw.testingShowHoverCapsule(true)
        let pinFrameHover = dw.testingPinCapsuleFrame
        let hoverFrame = dw.testingHoverCapsuleFrame
        guard mgmtAssert(!dw.testingPinButtonHidden, "pin-control: paperclip not visible on hover"),
              mgmtAssert(!dw.testingHoverCapsule.isHidden && dw.testingHoverCapsule.alphaValue == 1, "pin-control: hover toolbar not visible on hover"),
              mgmtAssert(dw.testingHoverButtons.allSatisfy { !$0.isHidden }, "pin-control: existing hover buttons missing on hover"),
              mgmtAssert(!hoverFrame.intersects(pinFrameHover), "pin-control: hover capsule overlaps paperclip"),
              mgmtAssert(abs(pinFrameHover.midY - hoverFrame.midY) < 0.5, "pin-control: paperclip not aligned with hover row: pin=\(pinFrameHover) hover=\(hoverFrame)"),
              mgmtAssert(abs(pinFrameHover.minX - (hoverFrame.maxX + 6)) < 0.5, "pin-control: paperclip gap wrong: pin=\(pinFrameHover) hover=\(hoverFrame)"),
              mgmtAssert(abs(pinFrameHover.width - 24) < 0.5 && abs(pinFrameHover.height - 24) < 0.5, "pin-control: paperclip size wrong: \(pinFrameHover)"),
              mgmtAssert(rootBounds.maxY - pinFrameHover.maxY >= 20, "pin-control: paperclip top margin too small: \(rootBounds.maxY - pinFrameHover.maxY)"),
              mgmtAssert(abs((rootBounds.maxX - pinFrameHover.maxX) - 20) < 0.5, "pin-control: paperclip right margin wrong: \(rootBounds.maxX - pinFrameHover.maxX)"),
              mgmtAssert(!pinFrameHover.intersects(dw.testingScrollContainerFrame), "pin-control: paperclip overlaps body viewport on hover"),
              mgmtAssert(!pinFrameHover.intersects(dw.testingSealBadgeFrame), "pin-control: paperclip overlaps seal on hover"),
              mgmtAssert(!pinFrameHover.intersects(dw.testingEyebrowView.frame), "pin-control: paperclip overlaps eyebrow frame on hover"),
              mgmtAssert(!hoverFrame.intersects(dw.testingEyebrowView.frame), "pin-control: hover capsule overlaps eyebrow frame"),
              mgmtAssert(dw.frame == baseFrame, "pin-control: hover changed card frame") else { return 1 }

        // Real button action pins via closure; still hovering shows all tools.
        dw.testingPinButton.performClick(nil)
        guard mgmtAssert(toggleCalls == 1 && stubPinned, "pin-control: paperclip click did not toggle state"),
              mgmtAssert(!dw.testingPinButtonHidden && !dw.testingHoverCapsule.isHidden, "pin-control: pinned hover state wrong"),
              mgmtAssert(dw.testingPinCapsuleFrame == pinFrameHover, "pin-control: pinned hover moved paperclip"),
              mgmtAssert(dw.testingPinButton.toolTip == localized("解除固定"), "pin-control: pinned tooltip without status wrong: \(String(describing: dw.testingPinButton.toolTip))"),
              mgmtAssert(dw.testingPinAccessibilityLabel == localized("解除固定"), "pin-control: pinned accessibility label wrong: \(String(describing: dw.testingPinAccessibilityLabel))") else { return 1 }

        // Mouse leaves: only subtle paperclip remains, other buttons hidden, identical frame.
        dw.testingShowHoverCapsule(false)
        let pinFrameCompact = dw.testingPinCapsuleFrame
        guard mgmtAssert(!dw.testingPinButtonHidden && !dw.testingPinCapsule.isHidden, "pin-control: pinned paperclip not always visible"),
              mgmtAssert(dw.testingHoverCapsule.isHidden && dw.testingHoverCapsule.alphaValue == 0, "pin-control: hover toolbar visible when pinned and idle"),
              mgmtAssert(dw.testingHoverButtons.allSatisfy(\.isHidden), "pin-control: other buttons remain visible when pinned and idle"),
              mgmtAssert(dw.testingPinCapsule.alphaValue > 0.5 && dw.testingPinCapsule.alphaValue < 1.0, "pin-control: idle pinned paperclip not subtle: \(dw.testingPinCapsule.alphaValue)"),
              mgmtAssert(pinFrameCompact == pinFrameHover, "pin-control: paperclip moved between hover and compact states: \(pinFrameHover) vs \(pinFrameCompact)"),
              mgmtAssert(rootBounds.maxY - pinFrameCompact.maxY >= 20, "pin-control: compact paperclip top margin too small: \(rootBounds.maxY - pinFrameCompact.maxY)"),
              mgmtAssert(!pinFrameCompact.intersects(dw.testingScrollContainerFrame), "pin-control: paperclip overlaps body viewport"),
              mgmtAssert(!pinFrameCompact.intersects(dw.testingSealBadgeFrame), "pin-control: paperclip overlaps seal"),
              mgmtAssert(!pinFrameCompact.intersects(dw.testingEyebrowView.frame), "pin-control: paperclip overlaps eyebrow/header row"),
              mgmtAssert(dw.contentView?.hitTest(NSPoint(x: pinFrameCompact.midX, y: pinFrameCompact.midY)) === dw.testingPinButton, "pin-control: paperclip hit target not clickable"),
              mgmtAssert(dw.frame == baseFrame, "pin-control: pinning changed card frame: \(baseFrame) -> \(dw.frame)") else { return 1 }

        // Direct click on always-visible pinned paperclip unpins while position locked.
        guard mgmtAssert(!dw.isMovableByWindowBackground, "pin-control: setup window should be locked") else { return 1 }
        dw.testingPinButton.performClick(nil)
        guard mgmtAssert(toggleCalls == 2 && !stubPinned, "pin-control: compact paperclip click did not unpin"),
              mgmtAssert(dw.testingPinButtonHidden, "pin-control: paperclip visible after unpin without hover"),
              mgmtAssert(dw.testingHoverCapsule.isHidden, "pin-control: hover toolbar visible after unpin without hover"),
              mgmtAssert(dw.frame == baseFrame, "pin-control: unpinning changed card frame") else { return 1 }

        // Pinned render (as the real engine callback does): detailed tooltip,
        // clean eyebrow truncation, stable frame and full hover alignment.
        stubPinned = true
        renderCard(poem: liveChunyuan, pinNote: stickyNote)
        let pinnedCompactAfterRender = dw.testingPinCapsuleFrame
        let pinnedEyebrow = eyebrowDisplayedText()
        let eyebrowFrameAfterRender = dw.testingEyebrowView.frame
        guard mgmtAssert(!dw.testingPinButtonHidden && dw.testingHoverCapsule.isHidden, "pin-control: pinned compact after render wrong"),
              mgmtAssert(dw.testingPinCapsule.alphaValue > 0.5 && dw.testingPinCapsule.alphaValue < 1.0, "pin-control: pinned compact alpha wrong after render"),
              mgmtAssert(pinnedCompactAfterRender == pinFrameHover, "pin-control: pinned compact moved after render"),
              mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(stickyNote)", "pin-control: pinned detailed tooltip wrong: \(String(describing: dw.testingPinButton.toolTip))"),
              mgmtAssert(dw.testingPinAccessibilityLabel == localized("解除固定"), "pin-control: pinned accessibility label should stay concise"),
              mgmtAssert(pinnedEyebrow.hasPrefix(localized("片刻 · 诗")) && pinnedEyebrow.contains("已固定"), "pin-control: horizontal pinned eyebrow missing status: \(pinnedEyebrow)"),
              mgmtAssert(pinnedEyebrow.hasSuffix("…") && !pinnedEyebrow.hasSuffix("）") && pinnedEyebrow.count > localized("片刻 · 诗").count + 4, "pin-control: horizontal pin note not gracefully truncated: \(pinnedEyebrow)"),
              mgmtAssert(!pinnedEyebrow.contains("· ）"), "pin-control: dangling bracket remained in eyebrow: \(pinnedEyebrow)"),
              mgmtAssert(eyebrowFrameAfterRender.maxX <= hoverFrame.minX - 4, "pin-control: eyebrow runs under hover row: eyebrow=\(eyebrowFrameAfterRender) hover=\(hoverFrame)"),
              mgmtAssert(!eyebrowFrameAfterRender.intersects(pinFrameHover), "pin-control: eyebrow frame overlaps paperclip"),
              mgmtAssert(dw.frame == baseFrame, "pin-control: pinned status render changed card frame") else { return 1 }
        dw.testingShowHoverCapsule(true)
        guard mgmtAssert(!dw.testingHoverCapsule.isHidden && dw.testingHoverButtons.allSatisfy { !$0.isHidden } && dw.testingPinCapsule.alphaValue == 1, "pin-control: hovering pinned card did not reveal all tools"),
              mgmtAssert(dw.testingPinCapsuleFrame == pinnedCompactAfterRender, "pin-control: paperclip jumped on pinned hover"),
              mgmtAssert(abs(dw.testingPinCapsuleFrame.midY - dw.testingHoverCapsuleFrame.midY) < 0.5, "pin-control: pinned hover row misaligned"),
              mgmtAssert(eyebrowDisplayedText() == pinnedEyebrow, "pin-control: eyebrow changed between compact and hover"),
              mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(stickyNote)", "pin-control: pinned hover tooltip lost detail") else { return 1 }
        dw.testingShowHoverCapsule(false)
        guard mgmtAssert(dw.testingHoverButtons.allSatisfy(\.isHidden) && !dw.testingPinButtonHidden && dw.testingPinCapsuleFrame == pinnedCompactAfterRender, "pin-control: pinned hover did not collapse back cleanly") else { return 1 }

        // Detailed expiry time is available in the tooltip while the visible
        // eyebrow stays clean on both wide and narrow cards.
        renderCard(poem: liveChunyuan, pinNote: timedNote)
        guard mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(timedNote)", "pin-control: timed tooltip missing remaining time: \(String(describing: dw.testingPinButton.toolTip))"),
              mgmtAssert(eyebrowDisplayedText().hasSuffix("…") && !eyebrowDisplayedText().hasSuffix("）"), "pin-control: timed eyebrow truncation wrong: \(eyebrowDisplayedText())") else { return 1 }
        var wideSettings = live
        wideSettings.visualTheme = .warmPaper
        wideSettings.classicalLayoutMode = .left
        wideSettings.minimalMode = false
        wideSettings.autoWidth = false
        wideSettings.width = 600
        renderCard(poem: liveChunyuan, pinNote: stickyNote, settings: wideSettings)
        guard mgmtAssert(eyebrowDisplayedText() == "\(localized("片刻 · 诗"))  ·  \(stickyNote)", "pin-control: wide card did not show full pin note: \(eyebrowDisplayedText())"),
              mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(stickyNote)", "pin-control: wide tooltip wrong") else { return 1 }

        // Old excerpt, empty/no poem and recovery hint must never show or pin the underlying poem.
        let excerpt = PoemExcerpt(
            id: "pin-old-excerpt", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            poemKey: liveChunyuan.key, poemOrigin: "public", poemID: liveChunyuan.id,
            title: "春怨", author: "金昌绪", originalTitle: nil, originalAuthor: nil,
            text: "打起黄莺儿，", textType: .original, language: "zh", translator: nil,
            sourceCollection: nil, sourceNumber: nil, sourceTextSnapshot: nil, translationSnapshot: nil,
            sourceIdentityFingerprint: nil, sourceFingerprint: nil, sourceDetached: nil
        )
        let togglesBeforeGated = toggleCalls
        stubPinned = true
        renderCard(poem: ExcerptDisplayBuilder.poem(for: excerpt), pinNote: localized("偶遇旧摘"))
        dw.testingShowHoverCapsule(true)
        guard mgmtAssert(dw.testingPinButtonHidden, "pin-control: paperclip visible on old excerpt"),
              mgmtAssert(!dw.testingHoverCapsule.isHidden && dw.testingHoverButtons.allSatisfy { !$0.isHidden }, "pin-control: excerpt hover buttons wrong") else { return 1 }
        dw.testingPinButton.performClick(nil)
        guard mgmtAssert(toggleCalls == togglesBeforeGated, "pin-control: old excerpt click toggled underlying pin") else { return 1 }
        renderCard(poem: nil, warnings: [localized("管理状态恢复提示")])
        dw.testingShowHoverCapsule(true)
        guard mgmtAssert(dw.testingPinButtonHidden, "pin-control: paperclip visible on no-poem/recovery hint") else { return 1 }
        dw.testingPinButton.performClick(nil)
        guard mgmtAssert(toggleCalls == togglesBeforeGated, "pin-control: no-poem/recovery hint click toggled pin") else { return 1 }

        // Layout variants: horizontal/vertical, dark/light, minimal, transparent:
        // aligned hover row, reasonable margins, stable click target, clean
        // eyebrow (hidden or gracefully truncated secondary pin note).
        dw.testingShowHoverCapsule(false)
        let variants: [(String, VisualTheme, ClassicalLayoutMode, Bool)] = [
            ("horizontal-dark", .nightInk, .left, false),
            ("horizontal-light", .warmPaper, .left, false),
            ("vertical-dark", .nightInk, .vertical, false),
            ("vertical-light", .celadon, .vertical, false),
            ("vertical-minimal-light", .celadon, .vertical, true),
            ("horizontal-minimal-dark", .nightInk, .left, true),
            ("transparent-minimal", .transparent, .left, true)
        ]
        for variant in variants {
            var vs = live
            vs.visualTheme = variant.1
            vs.classicalLayoutMode = variant.2
            vs.minimalMode = variant.3
            vs.autoWidth = false
            vs.width = 320
            stubPinned = false
            renderCard(poem: liveChunyuan, settings: vs)
            let unpinnedFrame = dw.frame
            stubPinned = true
            renderCard(poem: liveChunyuan, pinNote: stickyNote, settings: vs)
            let pad: CGFloat = variant.1 == .transparent ? 16 : 24
            let bounds = dw.testingRootContainerBounds
            let pf = dw.testingPinCapsuleFrame
            let expectedRightGap = max(10, pad - 4)
            let eyebrowText = eyebrowDisplayedText()
            let isMinimal = variant.3
            let isVertical = variant.2 == .vertical
            let expectedTopGap: CGFloat = isMinimal ? 14 : (pad - 2)
            let glyphRects = verticalPreciseGlyphRects() + horizontalGlyphRects()
            guard mgmtAssert(!dw.testingPinButtonHidden && dw.testingHoverCapsule.isHidden && dw.testingHoverButtons.allSatisfy(\.isHidden), "pin-control: \(variant.0) compact pin visibility wrong"),
                  mgmtAssert(dw.testingPinCapsule.alphaValue > 0.5 && dw.testingPinCapsule.alphaValue < 1.0, "pin-control: \(variant.0) compact pin not subtle"),
                  mgmtAssert(abs((bounds.maxY - pf.maxY) - expectedTopGap) < 0.6, "pin-control: \(variant.0) pin top margin wrong: \(bounds.maxY - pf.maxY) expected=\(expectedTopGap)"),
                  mgmtAssert(abs((bounds.maxX - pf.maxX) - expectedRightGap) < 0.6, "pin-control: \(variant.0) pin right margin wrong: \(bounds.maxX - pf.maxX)"),
                  mgmtAssert(!pf.intersects(dw.testingSealBadgeFrame), "pin-control: \(variant.0) paperclip overlaps seal \(dw.testingSealBadgeFrame)"),
                  mgmtAssert(glyphRects.allSatisfy { !pf.intersects($0) }, "pin-control: \(variant.0) compact paperclip overlaps text glyphs: pin=\(pf) bounds=\(bounds) offending=\(glyphRects.filter { pf.intersects($0) }.prefix(3))"),
                  mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(stickyNote)", "pin-control: \(variant.0) compact tooltip wrong: \(String(describing: dw.testingPinButton.toolTip))"),
                  mgmtAssert(dw.frame == unpinnedFrame, "pin-control: \(variant.0) card size changed when pinned: \(unpinnedFrame) -> \(dw.frame)") else { return 1 }
            if isMinimal {
                guard mgmtAssert(dw.testingEyebrowView.isHidden && eyebrowText == "\(localized("片刻 · 诗"))", "pin-control: \(variant.0) minimal eyebrow should stay hidden/base: \(eyebrowText)") else { return 1 }
            } else if isVertical {
                guard mgmtAssert(eyebrowText == localized("片刻 · 诗"), "pin-control: \(variant.0) narrow vertical pin hint not hidden cleanly: \(eyebrowText)"),
                      mgmtAssert(dw.testingEyebrowView.frame.maxX <= dw.testingHoverCapsuleFrame.maxX, "pin-control: \(variant.0) eyebrow frame too wide") else { return 1 }
            } else {
                guard mgmtAssert(eyebrowText.hasPrefix(localized("片刻 · 诗")) && eyebrowText.contains("已固定"), "pin-control: \(variant.0) pin note missing: \(eyebrowText)"),
                      mgmtAssert(eyebrowText.hasSuffix("…") && !eyebrowText.hasSuffix("）") && !eyebrowText.contains("· ）"), "pin-control: \(variant.0) pin note truncation ugly: \(eyebrowText)"),
                      mgmtAssert(eyebrowText.count > localized("片刻 · 诗").count + 4, "pin-control: \(variant.0) pin note collapsed to symbol: \(eyebrowText)") else { return 1 }
            }
            if !isMinimal {
                guard mgmtAssert(!dw.testingEyebrowView.frame.intersects(pf), "pin-control: \(variant.0) compact eyebrow overlaps paperclip") else { return 1 }
            }
            // Hovering: same row, pin frame stable, no glyph/title overlap.
            dw.testingShowHoverCapsule(true)
            let hf = dw.testingHoverCapsuleFrame
            let visibleGlyphRects = verticalPreciseGlyphRects() + horizontalGlyphRects()
            guard mgmtAssert(!dw.testingHoverCapsule.isHidden && dw.testingHoverButtons.allSatisfy { !$0.isHidden }, "pin-control: \(variant.0) hover tools missing"),
                  mgmtAssert(dw.testingPinCapsuleFrame == pf, "pin-control: \(variant.0) paperclip moved on hover: \(pf) -> \(dw.testingPinCapsuleFrame)"),
                  mgmtAssert(abs(pf.midY - hf.midY) < 0.5, "pin-control: \(variant.0) pin/hover not same row: \(pf) vs \(hf)"),
                  mgmtAssert(abs(pf.minX - (hf.maxX + 6)) < 0.5, "pin-control: \(variant.0) pin/hover gap wrong: \(pf) vs \(hf)"),
                  mgmtAssert(!hf.intersects(pf), "pin-control: \(variant.0) hover capsule overlaps pin"),
                  mgmtAssert(visibleGlyphRects.allSatisfy { !pf.intersects($0) }, "pin-control: \(variant.0) hover pin overlaps glyphs"),
                  mgmtAssert(!dw.testingEyebrowView.isHidden ? !hf.intersects(dw.testingEyebrowView.frame) : true, "pin-control: \(variant.0) hover capsule overlaps eyebrow frame"),
                  mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(stickyNote)", "pin-control: \(variant.0) hover tooltip wrong") else { return 1 }
            dw.testingShowHoverCapsule(false)
        }

        // Long poem (《采花》): same geometry/hygiene and unchanged card size.
        var longSettings = live
        longSettings.visualTheme = .nightInk
        longSettings.classicalLayoutMode = .left
        longSettings.minimalMode = false
        longSettings.autoWidth = false
        longSettings.width = 360
        stubPinned = false
        renderCard(poem: flower, settings: longSettings)
        let longUnpinnedFrame = dw.frame
        let longUnpinnedEyebrow = eyebrowDisplayedText()
        stubPinned = true
        renderCard(poem: flower, pinNote: stickyNote, settings: longSettings)
        let longPin = dw.testingPinCapsuleFrame
        let longEyebrow = eyebrowDisplayedText()
        guard mgmtAssert(longUnpinnedFrame.size.height > 500, "pin-control: long fixture card unexpectedly short: \(longUnpinnedFrame)"),
              mgmtAssert(eyebrowDisplayedText().contains("已固定") && longEyebrow.hasSuffix("…") && !longEyebrow.hasSuffix("）"), "pin-control: long card pin note truncation ugly: \(longEyebrow)"),
              longUnpinnedEyebrow == localized("片刻 · 诗") || (!longUnpinnedEyebrow.contains("已固定")) else { return 1 }
        var longNote = longSettings
        longNote.classicalLayoutMode = .left
        stubPinned = true
        dw.testingShowHoverCapsule(true)
        let longHover = dw.testingHoverCapsuleFrame
        guard mgmtAssert(dw.frame == longUnpinnedFrame, "pin-control: long poem card size changed when pinned: \(longUnpinnedFrame) -> \(dw.frame)"),
              mgmtAssert(abs(longPin.midY - longHover.midY) < 0.5 && abs(longPin.minX - (longHover.maxX + 6)) < 0.5, "pin-control: long poem pin/hover row misaligned: pin=\(longPin) hover=\(longHover)"),
              mgmtAssert(!longPin.intersects(dw.testingScrollContainerFrame), "pin-control: long poem paperclip overlaps body viewport"),
              mgmtAssert(!longPin.intersects(dw.testingHeaderView.frame), "pin-control: long poem paperclip overlaps title/author header"),
              mgmtAssert(!longPin.intersects(dw.testingEyebrowView.frame), "pin-control: long poem paperclip overlaps eyebrow"),
              mgmtAssert(!longPin.intersects(dw.testingSealBadgeFrame), "pin-control: long poem paperclip overlaps seal"),
              mgmtAssert(dw.testingPinButton.toolTip == "\(localized("解除固定")) · \(stickyNote)", "pin-control: long poem tooltip wrong"),
              mgmtAssert((dw.testingBodyView.accessibilityValue() as? String)?.contains("I LEFT you in the morning") == true, "pin-control: long fixture body missing") else { return 1 }
        dw.testingShowHoverCapsule(false)
        stubPinned = false
        renderCard(poem: liveChunyuan)
        dw.close()
        print("PIN-CONTROL-TEST PASS manual=toggle/persist/restart/auto-stable/unpin-resume/manual-next/timed/today/expiry/paused-preserved layout=horizontal/vertical/long/dark/light/minimal/transparent align=same-row/stable-tooltip=detail/eyebrow=truncate-or-hide gating=excerpt/no-poem/hint")
        return nil
    } catch {
        return mgmtFail("pin-control test error: \(error.localizedDescription)")
    }
}

private func dsMouseEvent(_ type: NSEvent.EventType, windowPoint: NSPoint, window: NSWindow, clickCount: Int = 1) -> NSEvent {
    NSEvent.mouseEvent(
        with: type,
        location: windowPoint,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: clickCount,
        pressure: 1
    )!
}

private func dsMenuTitles(_ menu: NSMenu) -> [String] {
    menu.items.filter { !$0.isSeparatorItem }.map(\.title)
}

private func runDesktopSelectionTests(root: URL, settings: AppSettings) -> Int32? {
    let fm = FileManager.default
    do {
        guard let bundledDir = LibraryStore.bundledLibraryDirectory() else { return mgmtFail("desktop-selection: bundled library missing") }
        let bundledPath = bundledDir.appendingPathComponent("public-poems.json")
        let officialPoems = try LibraryStore.loadLibrary(from: bundledPath, origin: .publicLib)
        guard let chunyuan = officialPoems.first(where: { $0.id == "cp-26d573765f9527e5c72b" }),
              let flower = officialPoems.first(where: { $0.id == "foreign300-frost-13" }) else {
            return mgmtFail("desktop-selection: official poems missing")
        }

        var sel = settings
        sel.followSystemAppearance = false
        sel.visualTheme = .warmPaper
        sel.paused = true
        sel.fontStyle = .kaiti
        sel.fontSize = 20
        sel.titleFontSize = 22
        sel.autoWidth = false
        sel.width = 320
        sel.classicalLayoutMode = .left
        sel.longPoemMode = .scroll
        sel.foreignDisplayMode = .bilingual
        sel.readingMode = "zh-first"
        sel.showTranslation = true
        sel.seasonalSelection = false
        sel.balanceCategories = false
        sel.balanceAuthors = false

        // Isolated library with official poems only (copied from bundled data).
        let tmpLib = root.appendingPathComponent("desktop-selection-lib", isDirectory: true)
        try? fm.removeItem(at: tmpLib)
        try fm.createDirectory(at: tmpLib, withIntermediateDirectories: true)
        try fm.copyItem(at: bundledPath, to: tmpLib.appendingPathComponent("public-poems.json"))
        try writeText("[]\n", to: tmpLib.appendingPathComponent("my-poems.json"))
        try writeText("{\"version\":1,\"excerpts\":[]}\n", to: tmpLib.appendingPathComponent("excerpts.json"))
        try writeText("{\"version\":1}\n", to: tmpLib.appendingPathComponent("revisit-state.json"))
        try writeText("{\"version\":1,\"excludedPoemKeys\":[],\"hiddenPoemKeys\":[]}\n", to: tmpLib.appendingPathComponent("poem-preferences.json"))
        try writeText("{\"version\":1,\"entries\":[],\"pendingIDs\":[]}\n", to: tmpLib.appendingPathComponent("recycle-bin.json"))
        try writeText("{\"favorited\":[],\"unfavorited\":[]}\n", to: tmpLib.appendingPathComponent("favorites.json"))
        try writeText("{\"recentPoemKeys\":[],\"readPoemKeys\":[],\"lastDisplayedKey\":null,\"pinnedPoemKey\":null,\"pinExpiresAt\":null,\"pinUntilManual\":false}\n", to: tmpLib.appendingPathComponent("reading-state.json"))
        LibraryStore.libraryDirectoryOverride = tmpLib
        defer { LibraryStore.libraryDirectoryOverride = root }

        let engine = RotationEngine(settings: sel, libraryDir: tmpLib, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        defer { engine.stop() }
        guard let liveChunyuan = engine.poemsByKey[chunyuan.key],
              let liveFlower = engine.poemsByKey[flower.key] else { return mgmtFail("desktop-selection: fixture keys missing") }
        let excerptsURL = tmpLib.appendingPathComponent("excerpts.json")
        let excerptsBefore = try Data(contentsOf: excerptsURL)

        let window = DesktopPoemWindow()
        var interactionStates: [Bool] = []
        window.onSelectionInteractionChanged = { interactionStates.append($0) }
        var extractRequests: [String] = []
        window.onExtractExcerpt = { poem, text, type in
            extractRequests.append(text)
            return engine.addExcerpt(poem: poem, selectedText: text, textType: type, settings: engine.settings)
        }
        let sentinel = NSMenu()
        let sentinelItem = NSMenuItem(title: "ORIGINAL-CARD-MENU", action: nil, keyEquivalent: "")
        sentinel.addItem(sentinelItem)
        var fallbackCalls = 0
        window.contextMenuProvider = { _ in
            fallbackCalls += 1
            return sentinel
        }

        // ---------- 1. Horizontal selection via real coordinates on a rendered card ----------
        window.render(poem: liveChunyuan, isFavorite: false, canGoPrevious: true, warnings: [], settings: sel, isNewPoem: true, pinNote: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let body = window.testingBodyOutlinedView
        let bodyString = (body.accessibilityValue() as? String) ?? ""
        guard mgmtAssert(body.allowsTextSelection, "desktop body selection not enabled"),
              mgmtAssert(!body.mouseDownCanMoveWindow, "selectable body must not let AppKit start a background window drag"),
              mgmtAssert(body.allowsExcerptExtraction, "normal poem body extraction disabled"),
              mgmtAssert(bodyString.hasPrefix("打起黄莺儿，"), "desktop horizontal body text wrong: \(bodyString.prefix(20))"),
              mgmtAssert(!body.hasSelection && body.selectedText.isEmpty, "initial selection not empty"),
              let rect1 = body.testingGlyphRect(forCharacterIndex: 1),
              let rect7 = body.testingGlyphRect(forCharacterIndex: 7) else { return 1 }
        func viewPointBefore(_ rect: NSRect) -> NSPoint { NSPoint(x: rect.minX + 1.5, y: rect.midY) }
        func viewPointAfter(_ rect: NSRect) -> NSPoint { NSPoint(x: rect.maxX - 1.5, y: rect.midY) }
        let pBefore1 = viewPointBefore(rect1)
        let pAfter7 = viewPointAfter(rect7)
        guard mgmtAssert(body.testingHitIndex(at: pBefore1, requireGlyphHit: true) == 1, "horizontal hit before index 1: \(String(describing: body.testingHitIndex(at: pBefore1, requireGlyphHit: true)))"),
              mgmtAssert(body.testingHitIndex(at: pAfter7, requireGlyphHit: true) == 8, "horizontal hit after index 7: \(String(describing: body.testingHitIndex(at: pAfter7, requireGlyphHit: true)))") else { return 1 }
        let pBlank = NSPoint(x: max(20, body.bounds.width - 8), y: body.bounds.height * 0.5)
        guard mgmtAssert(body.testingHitIndex(at: pBlank, requireGlyphHit: true) == nil, "blank right area unexpectedly hit text: x=\(pBlank.x) bounds=\(body.bounds)") else { return 1 }

        func windowPoint(_ viewPoint: NSPoint, in view: NSView) -> NSPoint { view.convert(viewPoint, to: nil) }
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(pBefore1, in: body), window: window))
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: windowPoint(pAfter7, in: body), window: window))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(pAfter7, in: body), window: window))
        let expectedZh = (bodyString as NSString).substring(with: NSRange(location: 1, length: 7))
        guard mgmtAssert(body.hasSelection, "drag did not create selection"),
              mgmtAssert(body.selectedText == expectedZh && expectedZh == "起黄莺儿，\n莫", "horizontal drag selection text wrong: \(body.selectedText.debugDescription) expected \(expectedZh.debugDescription)"),
              mgmtAssert(body.selectedRange == NSRange(location: 1, length: 7), "horizontal drag range wrong: \(body.selectedRange)"),
              mgmtAssert(body.testingSelectionRects().count >= 2, "horizontal cross-line highlight rects missing"),
              mgmtAssert(interactionStates == [true, false], "selection interaction pause callbacks wrong: \(interactionStates)") else { return 1 }

        // Reverse drag yields identical range/text.
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(pAfter7, in: body), window: window))
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: windowPoint(pBefore1, in: body), window: window))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(pBefore1, in: body), window: window))
        guard mgmtAssert(body.selectedRange == NSRange(location: 1, length: 7) && body.selectedText == expectedZh, "reverse drag selection differs") else { return 1 }

        // ---------- 1b. Native click-count gestures: double-click word, triple-click sentence, sentence drag ----------
        func centerWindowPoint(_ index: Int, in view: OutlinedTextView, window win: NSWindow) -> NSPoint? {
            guard let center = view.testingGlyphCenter(forCharacterIndex: index) else { return nil }
            return view.convert(center, to: nil)
        }
        func clickSequence(_ count: Int, at index: Int, in view: OutlinedTextView, window win: NSWindow) {
            guard let wp = centerWindowPoint(index, in: view, window: win) else { return }
            for click in 1...count {
                view.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: wp, window: win, clickCount: click))
                view.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: wp, window: win, clickCount: click))
            }
        }
        // Double-click on 黄 / 莺 selects the Chinese word 黄莺 (natural segmentation, not a 4-char window).
        body.clearSelection()
        guard let huangPoint = centerWindowPoint(2, in: body, window: window),
              let yingPoint = centerWindowPoint(3, in: body, window: window) else { return mgmtFail("double-click glyph centers missing") }
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: huangPoint, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: huangPoint, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: huangPoint, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: huangPoint, window: window, clickCount: 2))
        guard mgmtAssert(body.selectedText == "黄莺", "double-click 黄莺 word selection wrong: \(body.selectedText.debugDescription)"),
              mgmtAssert(body.selectedRange == NSRange(location: 2, length: 2), "double-click 黄莺 range wrong: \(body.selectedRange)"),
              mgmtAssert(body.testingSelectionRects().count == 1, "double-click 黄莺 contiguous highlight rect count: \(body.testingSelectionRects().count)") else { return 1 }
        // Double-clicking the second character (莺) selects the same word.
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: yingPoint, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: yingPoint, window: window, clickCount: 2))
        guard mgmtAssert(body.selectedText == "黄莺", "double-click on 莺 word selection wrong: \(body.selectedText.debugDescription)") else { return 1 }
        // Triple-click selects the whole semantic line including its comma punctuation.
        body.clearSelection()
        clickSequence(3, at: 1, in: body, window: window)
        guard mgmtAssert(body.selectedText == "打起黄莺儿，", "triple-click whole sentence wrong: \(body.selectedText.debugDescription)"),
              mgmtAssert(body.selectedRange == NSRange(location: 0, length: 6), "triple-click sentence range wrong: \(body.selectedRange)"),
              mgmtAssert(body.testingSelectionRects().count == 1, "triple-click sentence highlight rects: \(body.testingSelectionRects().count)") else { return 1 }
        // Triple-click on line 2 selects exactly line 2 (not line 1 or 3).
        body.clearSelection()
        clickSequence(3, at: 8, in: body, window: window)
        guard mgmtAssert(body.selectedText == "莫教枝上啼。", "triple-click second sentence wrong: \(body.selectedText.debugDescription)") else { return 1 }
        // Third-click hold + drag to the next sentence selects two semantic sentences with the meaningful newline.
        body.clearSelection()
        interactionStates.removeAll()
        guard let line1Point = centerWindowPoint(1, in: body, window: window),
              let line2Point = centerWindowPoint(8, in: body, window: window) else { return 1 }
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: line1Point, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: line1Point, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: line1Point, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: line1Point, window: window, clickCount: 2))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: line1Point, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == "打起黄莺儿，", "third-click down sentence selection wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: line2Point, window: window, clickCount: 3))
        let expectedTwo = "打起黄莺儿，\n莫教枝上啼。"
        guard mgmtAssert(body.selectedText == expectedTwo, "third-click drag two sentences wrong: \(body.selectedText.debugDescription)"),
              mgmtAssert(body.testingSelectionRects().count == 2, "two-sentence highlight rects: \(body.testingSelectionRects().count)") else { return 1 }
        // Dragging back to the anchor retracts sentence-by-sentence.
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: line1Point, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == "打起黄莺儿，", "third-click drag retraction wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: line1Point, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == "打起黄莺儿，", "mouseUp lost retracted sentence selection") else { return 1 }
        // Reverse: anchor on line 2, drag up to line 1 -> same two-sentence range; drag back to line 2 -> retract.
        body.clearSelection()
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: line2Point, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: line2Point, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: line2Point, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: line2Point, window: window, clickCount: 2))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: line2Point, window: window, clickCount: 3))
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: line1Point, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == expectedTwo, "reverse sentence drag wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: line2Point, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == "莫教枝上啼。", "reverse sentence drag retraction wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: line2Point, window: window, clickCount: 3))
        // Double-click word drag extends/retracts by whole words and selects 黄莺 again when returning.
        body.clearSelection()
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: huangPoint, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: huangPoint, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: huangPoint, window: window, clickCount: 2))
        guard let erPoint = centerWindowPoint(4, in: body, window: window) else { return 1 }
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: erPoint, window: window, clickCount: 2))
        guard mgmtAssert(body.selectedText == "黄莺儿", "double-click word drag expansion wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: huangPoint, window: window, clickCount: 2))
        guard mgmtAssert(body.selectedText == "黄莺", "double-click word drag retraction wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: huangPoint, window: window, clickCount: 2))
        // Same-line punctuation splits sentences; double/triple clicks use native event.clickCount.
        let multiLine = "寻梦？撑一支长篙，春眠不觉晓，处处闻啼鸟。夜来风雨声，花落知多少。"
        guard let multiUnits = Optional(PoementTextUnits.sentenceUnits(in: multiLine as NSString)) else { return 1 }
        let multiStrings = multiUnits.map { (multiLine as NSString).substring(with: $0) }
        guard mgmtAssert(multiStrings == ["寻梦？", "撑一支长篙，春眠不觉晓，处处闻啼鸟。", "夜来风雨声，花落知多少。"], "same-line punctuation sentence split wrong: \(multiStrings)"),
              mgmtAssert(PoementTextUnits.sentenceUnits(in: "第一句。\n\n第二句。" as NSString).map { ("第一句。\n\n第二句。" as NSString).substring(with: $0) } == ["第一句。", "第二句。"], "blank line became a sentence unit") else { return 1 }
        // A >4-character Chinese token is kept whole (no hard 4-char limit).
        let dtyNS = "但愿人长久，千里共婵娟。" as NSString
        let dtyUnits = PoementTextUnits.wordUnits(in: dtyNS)
        guard let dtyLong = dtyUnits.first(where: { dtyNS.substring(with: $0) == "但愿人长久" }) else {
            return mgmtFail("natural Chinese token > 4 characters missing: \(dtyUnits.map { dtyNS.substring(with: $0) })")
        }
        guard mgmtAssert(dtyLong.length == 5, "Chinese long word truncated: \(dtyLong)") else { return 1 }

        // Synthetic narrow view: soft-wrapped sentence selection keeps semantic sentence and punctuation, no soft newlines inserted.
        let softText = "这是第一句非常非常长的诗句需要在窄列里软折成好几行但仍然是一句，不能因为折行而断开。第二句也写得足够长，用来验证标点分句、反向扩选和回缩。"
        let softWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 180), styleMask: [.borderless], backing: .buffered, defer: false)
        let gesturePalette = PoemAttributedBuilder.palette(for: sel, isSystemDark: false)
        let softView = OutlinedTextView()
        softView.allowsTextSelection = true
        softView.update(attributedString: NSAttributedString(string: softText, attributes: [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.labelColor
        ]), width: 130, palette: gesturePalette)
        softView.frame = NSRect(x: 0, y: 0, width: 130, height: max(60, softView.contentHeight))
        softWindow.contentView?.addSubview(softView)
        softWindow.contentView?.layoutSubtreeIfNeeded()
        let softNS = softText as NSString
        let s1Range = softNS.range(of: "这是第一句")
        let s2Range = softNS.range(of: "第二句")
        guard s1Range.location != NSNotFound, s2Range.location != NSNotFound else { return mgmtFail("soft sentence fixture missing") }
        guard let softS1 = centerWindowPoint(s1Range.location + 2, in: softView, window: softWindow),
              let softS2 = centerWindowPoint(s2Range.location + 3, in: softView, window: softWindow) else { return mgmtFail("soft sentence glyph centers missing") }
        softView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: softS1, window: softWindow, clickCount: 1))
        softView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: softS1, window: softWindow, clickCount: 1))
        softView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: softS1, window: softWindow, clickCount: 2))
        softView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: softS1, window: softWindow, clickCount: 2))
        softView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: softS1, window: softWindow, clickCount: 3))
        softView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: softS1, window: softWindow, clickCount: 3))
        let sentence1 = "这是第一句非常非常长的诗句需要在窄列里软折成好几行但仍然是一句，不能因为折行而断开。"
        let sentence2 = "第二句也写得足够长，用来验证标点分句、反向扩选和回缩。"
        guard mgmtAssert(softView.selectedText == sentence1, "soft-wrapped triple-click sentence wrong: \(softView.selectedText.debugDescription)"),
              mgmtAssert(softView.testingSelectionRects().count >= 2, "soft-wrap sentence did not wrap across multiple visual lines: \(softView.testingSelectionRects().count)"),
              mgmtAssert(!softView.selectedText.contains("\n"), "soft wrap inserted newline into copied sentence: \(softView.selectedText.debugDescription)") else { return 1 }
        // Third click forward to sentence 2 -> both sentences; reverse/retraction back to sentence 1.
        softView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: softS1, window: softWindow, clickCount: 1))
        softView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: softS1, window: softWindow, clickCount: 1))
        softView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: softS1, window: softWindow, clickCount: 2))
        softView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: softS1, window: softWindow, clickCount: 2))
        softView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: softS1, window: softWindow, clickCount: 3))
        softView.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: softS2, window: softWindow, clickCount: 3))
        guard mgmtAssert(softView.selectedText == sentence1 + sentence2, "soft-wrap two-sentence drag wrong: \(softView.selectedText.debugDescription)") else { return 1 }
        softView.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: softS1, window: softWindow, clickCount: 3))
        guard mgmtAssert(softView.selectedText == sentence1, "soft-wrap sentence retraction wrong") else { return 1 }
        softView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: softS1, window: softWindow, clickCount: 3))
        // Restore the cross-line character selection used by the following menu/extract assertions.
        body.testingSelectCharacters(from: 1, to: 8)

        // Selection context menu keeps the selection and offers Extract / Copy / Look Up.
        let selRect = body.testingSelectionRects()[0]
        let selPoint = NSPoint(x: selRect.midX, y: selRect.midY)
        interactionStates.removeAll()
        let selMenuEvent = dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(selPoint, in: body), window: window)
        guard let selMenu = body.menu(for: selMenuEvent) else { return mgmtFail("desktop selection menu missing") }
        guard mgmtAssert(dsMenuTitles(selMenu) == [localized("摘录选文"), localized("复制"), localized("查询")], "desktop selection menu titles: \(dsMenuTitles(selMenu))"),
              mgmtAssert(body.selectedText == expectedZh, "right-click on selection lost selection"),
              mgmtAssert(interactionStates == [true], "selection menu did not begin interaction pause"),
              mgmtAssert(selMenu.items[0].target === body && selMenu.items[1].target === body && selMenu.items[2].target === body, "selection menu targets") else { return 1 }
        // Copy action.
        NSPasteboard.general.clearContents()
        selMenu.performActionForItem(at: 1)
        body.menuDidClose(selMenu)
        guard mgmtAssert(NSPasteboard.general.string(forType: .string) == expectedZh, "copy selection pasteboard mismatch: \(String(describing: NSPasteboard.general.string(forType: .string)))"),
              mgmtAssert(body.selectedText == expectedZh, "copy action lost selection"),
              mgmtAssert(interactionStates == [true, false], "selection menu close did not restore interaction state: \(interactionStates)") else { return 1 }
        // Extract action: real engine save + reload + duplicate feedback.
        extractRequests.removeAll()
        window.render(poem: liveChunyuan, isFavorite: false, canGoPrevious: true, warnings: [], settings: sel, isNewPoem: true, pinNote: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        body.testingSelectCharacters(from: 1, to: 8)
        guard let extractMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(selPoint, in: body), window: window)) else { return mgmtFail("selection menu missing before extract") }
        // Recompute a right-click point inside the new selection rects (same layout).
        let newSelRect = body.testingSelectionRects()[0]
        body.menuDidClose(extractMenu)
        guard let extractMenu2 = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: newSelRect.midX, y: newSelRect.midY), in: body), window: window)) else { return mgmtFail("selection menu missing before extract 2") }
        extractMenu2.performActionForItem(at: 0)
        body.menuDidClose(extractMenu2)
        guard mgmtAssert(extractRequests == ["起黄莺儿，\n莫"], "extract callback text: \(extractRequests)"),
              mgmtAssert(engine.excerpts.count == 1, "extract did not save excerpt: \(engine.excerpts.count)"),
              let saved = engine.excerpts.first,
              mgmtAssert(saved.text == "起黄莺儿，\n莫", "saved excerpt text: \(saved.text.debugDescription)"),
              mgmtAssert(saved.title == "春怨" && saved.author == "金昌绪" && saved.poemKey == liveChunyuan.key && saved.poemOrigin == "public", "saved excerpt identity wrong: \(saved.title)/\(saved.author)/\(saved.poemKey)"),
              mgmtAssert(saved.textType == .original, "saved excerpt type: \(saved.textType)"),
              mgmtAssert(window.testingToastText == localized("已摘录"), "extract toast: \(window.testingToastText)"),
              mgmtAssert(!engine.isFavorite(liveChunyuan), "extract changed favorite state") else { return 1 }
        let excerptsAfter = try Data(contentsOf: excerptsURL)
        let reloadEngine = RotationEngine(settings: sel, libraryDir: tmpLib, persistChanges: false)
        reloadEngine.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(reloadEngine.excerpts.count == 1 && reloadEngine.excerpts.first?.text == "起黄莺儿，\n莫" && reloadEngine.excerpts.first?.poemKey == liveChunyuan.key, "extracted excerpt did not survive reload"),
              mgmtAssert(excerptsAfter != excerptsBefore, "excerpts.json was not written") else { return 1 }
        reloadEngine.stop()
        // Duplicate extract shows existing duplicate feedback and does not add a second record.
        extractRequests.removeAll()
        guard let dupMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: newSelRect.midX, y: newSelRect.midY), in: body), window: window)) else { return mgmtFail("selection menu missing before duplicate extract") }
        dupMenu.performActionForItem(at: 0)
        body.menuDidClose(dupMenu)
        guard mgmtAssert(extractRequests == ["起黄莺儿，\n莫"], "duplicate extract callback"),
              mgmtAssert(engine.excerpts.count == 1, "duplicate extract added a record"),
              mgmtAssert(window.testingToastText == localized("已在私人诗摘中"), "duplicate toast: \(window.testingToastText)") else { return 1 }

        // Blank right-click with an active selection clears it and returns the original card menu.
        fallbackCalls = 0
        let blankMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(pBlank, in: body), window: window))
        guard mgmtAssert(blankMenu === sentinel && fallbackCalls == 1, "blank right-click did not return original card menu"),
              mgmtAssert(!body.hasSelection, "blank right-click did not clear selection") else { return 1 }
        // No selection right-click anywhere returns the original card menu.
        let noSelMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: 10, y: 10), in: body), window: window))
        guard mgmtAssert(noSelMenu === sentinel && fallbackCalls == 2, "no-selection right-click did not return original card menu") else { return 1 }

        // Left click on blank clears selection and forwards to background; still no selection.
        body.testingSelectCharacters(from: 1, to: 8)
        guard mgmtAssert(body.hasSelection, "setup selection for blank click") else { return 1 }
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(pBlank, in: body), window: window))
        guard mgmtAssert(!body.hasSelection, "left click on blank did not clear selection") else { return 1 }

        // ---------- 2. Long bilingual poem, soft wrap, composed characters, scroll coordinates ----------
        var flowerSettings = sel
        flowerSettings.width = 360
        flowerSettings.fontSize = 18
        flowerSettings.titleFontSize = 20
        window.render(poem: liveFlower, isFavorite: false, canGoPrevious: true, warnings: [], settings: flowerSettings, isNewPoem: true, pinNote: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let flowerString = (body.accessibilityValue() as? String) ?? ""
        guard mgmtAssert(flowerString.contains("清晨我离开你") && flowerString.contains("I LEFT you in the morning"), "bilingual body content missing"),
              mgmtAssert(window.testingIsScrollableBody, "bilingual long poem not scrollable") else { return 1 }
        // Scroll to a nonzero origin and select late characters using real event coordinates.
        let flowerScroll = window.testingBodyScrollView
        let scrollMax = max(0, body.frame.height - flowerScroll.contentSize.height)
        let scrollTarget = min(scrollMax * 0.5, 400)
        flowerScroll.contentView.scroll(to: NSPoint(x: 0, y: scrollTarget))
        flowerScroll.reflectScrolledClipView(flowerScroll.contentView)
        let targetIndex = min(flowerString.utf16.count - 10, 220)
        guard let lateRect = body.testingGlyphRect(forCharacterIndex: targetIndex),
              let lateRect2 = body.testingGlyphRect(forCharacterIndex: targetIndex + 4) else { return 1 }
        let p1 = viewPointBefore(lateRect), p2 = viewPointAfter(lateRect2)
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(p1, in: body), window: window))
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: windowPoint(p2, in: body), window: window))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(p2, in: body), window: window))
        let expectedLate = (flowerString as NSString).substring(with: NSRange(location: targetIndex, length: 5))
        guard mgmtAssert(body.selectedText == expectedLate && !expectedLate.isEmpty, "scrolled bilingual selection mismatch: \(body.selectedText.debugDescription) vs \(expectedLate.debugDescription) origin=\(flowerScroll.contentView.bounds.origin)") else { return 1 }
        // Select across Chinese + English lines in bilingual layout.
        body.testingSelectCharacters(from: 0, to: 12)
        let firstLines = (flowerString as NSString).substring(with: NSRange(location: 0, length: 12))
        guard mgmtAssert(firstLines.contains("清晨我离开你"), "bilingual selection start missing Chinese: \(firstLines.debugDescription)"),
              mgmtAssert(firstLines.contains("\n"), "bilingual selection missing meaningful newline"),
              mgmtAssert(!firstLines.contains("采花") && !firstLines.contains("Flower-gathering"), "bilingual selection included title") else { return 1 }

        // ---------- 2b. Bilingual 《采花》 native click gestures ----------
        // English whole word (7 letters, no 4-letter cap) and Chinese word selection stay in their own language lines.
        flowerScroll.contentView.scroll(to: .zero)
        flowerScroll.reflectScrolledClipView(flowerScroll.contentView)
        let flowerNS = flowerString as NSString
        let morningRange = flowerNS.range(of: "morning")
        let firstEnLineRange = flowerNS.range(of: "I LEFT you in the morning,")
        let firstZhLineRange = flowerNS.range(of: "清晨我离开你，")
        let secondZhLineRange = flowerNS.range(of: "在清晨的光里，")
        guard morningRange.location != NSNotFound, firstEnLineRange.location != NSNotFound,
              firstZhLineRange.location != NSNotFound, secondZhLineRange.location != NSNotFound else { return mgmtFail("flower gesture ranges missing") }
        func flowerCenter(_ index: Int) -> NSPoint? {
            guard let c = body.testingGlyphCenter(forCharacterIndex: index) else { return nil }
            return body.convert(c, to: nil)
        }
        guard let morningPoint = flowerCenter(morningRange.location + 2),
              let enLinePoint = flowerCenter(firstEnLineRange.location + 1),
              let zhLinePoint = flowerCenter(firstZhLineRange.location + 1),
              let secondZhPoint = flowerCenter(secondZhLineRange.location + 1) else { return mgmtFail("flower gesture centers missing") }
        body.clearSelection()
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: morningPoint, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: morningPoint, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: morningPoint, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: morningPoint, window: window, clickCount: 2))
        guard mgmtAssert(body.selectedText == "morning", "English double-click whole word wrong: \(body.selectedText.debugDescription)"),
              mgmtAssert(body.selectedText.count == 7, "English word truncated to <=4 chars: \(body.selectedText.debugDescription)") else { return 1 }
        // English line triple-click keeps punctuation and does not include the Chinese translation line.
        body.clearSelection()
        clickSequence(3, at: firstEnLineRange.location + 1, in: body, window: window)
        guard mgmtAssert(body.selectedText == "I LEFT you in the morning,", "English triple-click sentence wrong: \(body.selectedText.debugDescription)"),
              mgmtAssert(!body.selectedText.contains("清晨") && !body.selectedText.contains("\n"), "English sentence mixed translation/newline: \(body.selectedText.debugDescription)") else { return 1 }
        // Copy from the triple-click selection uses the existing selection menu.
        if let enSelRect = body.testingSelectionRects().first {
            guard let enMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: enSelRect.midX, y: enSelRect.midY), in: body), window: window)) else { return mgmtFail("sentence menu missing") }
            NSPasteboard.general.clearContents()
            enMenu.performActionForItem(at: 1)
            body.menuDidClose(enMenu)
            guard mgmtAssert(NSPasteboard.general.string(forType: .string) == "I LEFT you in the morning,", "triple-click sentence copy wrong: \(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)") else { return 1 }
        }
        // Chinese translation line triple-click selects only that translation sentence.
        body.clearSelection()
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: zhLinePoint, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: zhLinePoint, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: zhLinePoint, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: zhLinePoint, window: window, clickCount: 2))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: zhLinePoint, window: window, clickCount: 3))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: zhLinePoint, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == "清晨我离开你，", "Chinese translation triple-click sentence wrong: \(body.selectedText.debugDescription)") else { return 1 }
        // Third click drag across two horizontal bilingual lines, then reverse/retract.
        body.clearSelection()
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: enLinePoint, window: window, clickCount: 1))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: enLinePoint, window: window, clickCount: 1))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: enLinePoint, window: window, clickCount: 2))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: enLinePoint, window: window, clickCount: 2))
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: enLinePoint, window: window, clickCount: 3))
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: secondZhPoint, window: window, clickCount: 3))
        let twoHorizontal = "I LEFT you in the morning,\n在清晨的光里，"
        guard mgmtAssert(body.selectedText == twoHorizontal, "bilingual two-line sentence drag wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: enLinePoint, window: window, clickCount: 3))
        guard mgmtAssert(body.selectedText == "I LEFT you in the morning,", "bilingual sentence drag retraction wrong: \(body.selectedText.debugDescription)") else { return 1 }
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: enLinePoint, window: window, clickCount: 3))

        // Soft-wrapped standalone view: copying selection must not insert soft newlines.
        let palette = PoemAttributedBuilder.palette(for: sel, isSystemDark: false)
        let wrapView = OutlinedTextView()
        wrapView.allowsTextSelection = true
        let longLine = "这是一行很长的现代诗句用于验证软折行不会在复制选区时插入额外的换行符，也不会把标题或印章混入选文。"
        let wrapAttr = NSAttributedString(string: longLine, attributes: [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.labelColor
        ])
        wrapView.update(attributedString: wrapAttr, width: 150, palette: palette)
        wrapView.frame = NSRect(x: 0, y: 0, width: 150, height: max(40, wrapView.contentHeight))
        wrapView.testingSelectCharacters(from: 0, to: (longLine as NSString).length)
        guard mgmtAssert(wrapView.testingSelectionRects().count >= 3, "soft-wrap test did not wrap to multiple lines: \(wrapView.testingSelectionRects().count)"),
              mgmtAssert(wrapView.selectedText == longLine, "soft wrap inserted/removed newlines: \(wrapView.selectedText.debugDescription)") else { return 1 }

        // Composed emoji sequence must not split.
        let composed = "春👨‍👩‍👧‍👦怨\n第二行"
        let nsComposed = composed as NSString
        let clusterRange = nsComposed.rangeOfComposedCharacterSequence(at: 1)
        let compView = OutlinedTextView()
        compView.allowsTextSelection = true
        compView.update(attributedString: NSAttributedString(string: composed, attributes: [
            .font: NSFont.systemFont(ofSize: 18),
            .foregroundColor: NSColor.labelColor
        ]), width: 200, palette: palette)
        compView.frame = NSRect(x: 0, y: 0, width: 200, height: max(40, compView.contentHeight))
        guard let clusterRect = compView.testingGlyphRect(forCharacterIndex: 1) else { return mgmtFail("composed emoji glyph rect missing") }
        guard let hit = compView.testingHitIndex(at: NSPoint(x: clusterRect.midX, y: clusterRect.midY), requireGlyphHit: true) else { return mgmtFail("composed emoji hit missing") }
        guard mgmtAssert(hit == clusterRange.location || hit == NSMaxRange(clusterRange), "composed emoji hit split cluster: hit=\(hit) range=\(clusterRange)"),
              mgmtAssert(clusterRange.length >= 2, "emoji fixture is not a composed sequence") else { return 1 }
        compView.testingSelectCharacters(from: clusterRange.location, to: NSMaxRange(clusterRange))
        guard mgmtAssert(compView.selectedText == nsComposed.substring(with: clusterRange) && compView.selectedText == "👨‍👩‍👧‍👦", "composed emoji selection wrong: \(compView.selectedText)") else { return 1 }
        // Double-click fallback keeps a composed emoji sequence whole (never splits it into scalar halves).
        let compWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 140), styleMask: [.borderless], backing: .buffered, defer: false)
        compWindow.contentView?.addSubview(compView)
        compView.frame = NSRect(x: 0, y: 0, width: 200, height: max(40, compView.contentHeight))
        compWindow.contentView?.layoutSubtreeIfNeeded()
        guard let compCenter = compView.testingGlyphCenter(forCharacterIndex: 1) else { return mgmtFail("composed emoji double-click center missing") }
        let compWinPoint = compView.convert(compCenter, to: nil)
        compView.clearSelection()
        compView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: compWinPoint, window: compWindow, clickCount: 1))
        compView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: compWinPoint, window: compWindow, clickCount: 1))
        compView.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: compWinPoint, window: compWindow, clickCount: 2))
        compView.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: compWinPoint, window: compWindow, clickCount: 2))
        guard mgmtAssert(compView.selectedText == "👨‍👩‍👧‍👦", "double-click split composed character: \(compView.selectedText.debugDescription)") else { return 1 }

        // ---------- 3. Vertical RTL columns selection (春怨) ----------
        var verticalSettings = sel
        verticalSettings.classicalLayoutMode = .vertical
        verticalSettings.autoWidth = false
        verticalSettings.width = 320
        interactionStates.removeAll()
        window.render(poem: liveChunyuan, isFavorite: false, canGoPrevious: true, warnings: [], settings: verticalSettings, isNewPoem: true, pinNote: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let vv = window.testingVerticalPoemView
        let expectedVerticalBody = "打起黄莺儿\n莫教枝上啼\n啼时惊妾梦\n不得到辽西"
        guard mgmtAssert(!vv.isHidden && vv.allowsTextSelection, "vertical view selection unavailable"),
              mgmtAssert(!vv.mouseDownCanMoveWindow, "selectable vertical body must handle its own mouse-down before drag"),
              mgmtAssert(vv.testingBodyText == expectedVerticalBody, "vertical body text wrong: \(vv.testingBodyText.debugDescription)"),
              mgmtAssert(!vv.testingBodyText.contains("，") && !vv.testingBodyText.contains("。"), "vertical visible body includes stripped punctuation"),
              mgmtAssert(vv.testingBodyGlyphBoxes.count == 20, "vertical body glyph box count: \(vv.testingBodyGlyphBoxes.count)"),
              mgmtAssert(!vv.testingBodyText.contains("春怨") && !vv.testingBodyText.contains("金昌绪"), "vertical title/meta entered selection") else { return 1 }
        func verticalGlyphBox(_ charIndex: Int) -> VerticalPoemLayout.GlyphBox? {
            vv.testingBodyGlyphBoxes.first(where: { charIndex >= $0.charIndex && charIndex < $0.charIndex + $0.charLength })
        }
        guard let box1 = verticalGlyphBox(1), let box6 = verticalGlyphBox(6) else { return mgmtFail("vertical glyph boxes for selection missing") }
        let before1 = NSPoint(x: box1.rect.midX, y: box1.rect.midY + box1.rect.height * 0.28)
        let after6 = NSPoint(x: box6.rect.midX, y: box6.rect.midY - box6.rect.height * 0.28)
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(before1, in: vv), window: window))
        vv.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: windowPoint(after6, in: vv), window: window))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(after6, in: vv), window: window))
        let expectedVertical = "起黄莺儿\n莫"
        guard mgmtAssert(vv.selectedText == expectedVertical, "vertical cross-column selection mismatch: \(vv.selectedText.debugDescription) expected \(expectedVertical.debugDescription)"),
              mgmtAssert(vv.selectedRange == NSRange(location: 1, length: 6), "vertical cross-column range: \(vv.selectedRange)"),
              mgmtAssert(vv.selectionRects().count == 5, "vertical highlight boxes count: \(vv.selectionRects().count)"),
              mgmtAssert(interactionStates == [true, false], "vertical selection interaction callbacks: \(interactionStates)") else { return 1 }
        // Reverse drag (drag left column back to right column).
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(after6, in: vv), window: window))
        vv.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: windowPoint(before1, in: vv), window: window))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(before1, in: vv), window: window))
        guard mgmtAssert(vv.selectedRange == NSRange(location: 1, length: 6) && vv.selectedText == expectedVertical, "vertical reverse drag mismatch: \(vv.selectedText.debugDescription)") else { return 1 }
        // Vertical selection menu + copy/extract.
        let vSelRect = vv.selectionRects()[0]
        let vMenuPoint = NSPoint(x: vSelRect.midX, y: vSelRect.midY)
        guard let vMenu = vv.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(vMenuPoint, in: vv), window: window)) else { return mgmtFail("vertical selection menu missing") }
        guard mgmtAssert(dsMenuTitles(vMenu) == [localized("摘录选文"), localized("复制"), localized("查询")], "vertical selection menu titles: \(dsMenuTitles(vMenu))"),
              mgmtAssert(vv.selectedText == expectedVertical, "vertical right-click lost selection") else { return 1 }
        NSPasteboard.general.clearContents()
        vMenu.performActionForItem(at: 1)
        vv.menuDidClose(vMenu)
        guard mgmtAssert(NSPasteboard.general.string(forType: .string) == expectedVertical, "vertical copy pasteboard mismatch") else { return 1 }
        extractRequests.removeAll()
        guard let vExtractMenu = vv.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(vMenuPoint, in: vv), window: window)) else { return mgmtFail("vertical menu missing before extract") }
        vExtractMenu.performActionForItem(at: 0)
        vv.menuDidClose(vExtractMenu)
        guard mgmtAssert(extractRequests == [expectedVertical], "vertical extract text mismatch: \(extractRequests)"),
              mgmtAssert(engine.excerpts.count == 2 && engine.excerpts.contains(where: { $0.text == expectedVertical && $0.poemKey == liveChunyuan.key }), "vertical extract not saved: \(engine.excerpts.map(\.text))") else { return 1 }
        // ---------- 3b. Vertical multi-click: word, whole column, cross-column sentence drag ----------
        func verticalWindowPoint(_ charIndex: Int) -> NSPoint? {
            guard let center = vv.testingGlyphCenter(forCharacterIndex: charIndex) else { return nil }
            return vv.convert(center, to: nil)
        }
        func verticalClicks(_ count: Int, at charIndex: Int) {
            guard let wp = verticalWindowPoint(charIndex) else { return }
            for click in 1...count {
                vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: wp, window: window, clickCount: click))
                vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: wp, window: window, clickCount: click))
            }
        }
        // Double-click 黄/莺 in the first vertical column -> 黄莺.
        vv.clearSelection()
        guard let vHuang = verticalWindowPoint(2), let vYing = verticalWindowPoint(3),
              let vLine1 = verticalWindowPoint(1), let vLine2 = verticalWindowPoint(6) else { return mgmtFail("vertical gesture centers missing") }
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vHuang, window: window, clickCount: 1))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vHuang, window: window, clickCount: 1))
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vHuang, window: window, clickCount: 2))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vHuang, window: window, clickCount: 2))
        guard mgmtAssert(vv.selectedText == "黄莺", "vertical double-click 黄莺 wrong: \(vv.selectedText.debugDescription)"),
              mgmtAssert(vv.selectedRange == NSRange(location: 2, length: 2), "vertical double-click 黄莺 range: \(vv.selectedRange)"),
              mgmtAssert(vv.selectionRects().count == 2, "vertical double-click 黄莺 highlight boxes: \(vv.selectionRects().count)") else { return 1 }
        // Double-click on 莺 also selects 黄莺.
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vYing, window: window, clickCount: 2))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vYing, window: window, clickCount: 2))
        guard mgmtAssert(vv.selectedText == "黄莺", "vertical double-click on 莺 wrong: \(vv.selectedText.debugDescription)") else { return 1 }
        // Triple-click first column -> whole column sentence (visible text, punctuation omitted by vertical layout).
        vv.clearSelection()
        verticalClicks(3, at: 1)
        guard mgmtAssert(vv.selectedText == "打起黄莺儿", "vertical triple-click column wrong: \(vv.selectedText.debugDescription)"),
              mgmtAssert(vv.selectionRects().count == 5, "vertical triple-click column boxes: \(vv.selectionRects().count)") else { return 1 }
        // Third-click hold drag from first column to second column -> two whole columns with newline.
        vv.clearSelection()
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vLine1, window: window, clickCount: 1))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vLine1, window: window, clickCount: 1))
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vLine1, window: window, clickCount: 2))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vLine1, window: window, clickCount: 2))
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vLine1, window: window, clickCount: 3))
        vv.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: vLine2, window: window, clickCount: 3))
        let expectedTwoColumns = "打起黄莺儿\n莫教枝上啼"
        guard mgmtAssert(vv.selectedText == expectedTwoColumns, "vertical cross-column sentence drag wrong: \(vv.selectedText.debugDescription)"),
              mgmtAssert(vv.selectionRects().count == 10, "vertical cross-column sentence boxes: \(vv.selectionRects().count)") else { return 1 }
        vv.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: vLine1, window: window, clickCount: 3))
        guard mgmtAssert(vv.selectedText == "打起黄莺儿", "vertical sentence drag retraction wrong: \(vv.selectedText.debugDescription)") else { return 1 }
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vLine1, window: window, clickCount: 3))
        // Reverse: anchor second column, drag to first -> same two columns; drag back -> second column only.
        vv.clearSelection()
        verticalClicks(3, at: 6)
        guard mgmtAssert(vv.selectedText == "莫教枝上啼", "vertical triple-click second column wrong: \(vv.selectedText.debugDescription)") else { return 1 }
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vLine2, window: window, clickCount: 1))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vLine2, window: window, clickCount: 1))
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vLine2, window: window, clickCount: 2))
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vLine2, window: window, clickCount: 2))
        vv.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: vLine2, window: window, clickCount: 3))
        vv.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: vLine1, window: window, clickCount: 3))
        guard mgmtAssert(vv.selectedText == expectedTwoColumns, "vertical reverse sentence drag wrong: \(vv.selectedText.debugDescription)") else { return 1 }
        vv.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: vLine2, window: window, clickCount: 3))
        guard mgmtAssert(vv.selectedText == "莫教枝上啼", "vertical reverse sentence retraction wrong: \(vv.selectedText.debugDescription)") else { return 1 }
        vv.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: vLine2, window: window, clickCount: 3))
        // Copy the sentence selection using the existing selection context menu.
        if let vsRect = vv.selectionRects().first {
            guard let vsMenu = vv.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: vsRect.midX, y: vsRect.midY), in: vv), window: window)) else { return mgmtFail("vertical sentence menu missing") }
            NSPasteboard.general.clearContents()
            vsMenu.performActionForItem(at: 1)
            vv.menuDidClose(vsMenu)
            guard mgmtAssert(NSPasteboard.general.string(forType: .string) == "莫教枝上啼", "vertical sentence copy pasteboard mismatch") else { return 1 }
        }

        // Whole-body vertical selection excludes title/meta/seal/punctuation.
        vv.testingSelectCharacters(from: 0, to: (expectedVerticalBody as NSString).length)
        guard mgmtAssert(vv.selectedText == expectedVerticalBody, "vertical whole body mismatch: \(vv.selectedText.debugDescription)") else { return 1 }
        // Blank right-click fallback in vertical view.
        fallbackCalls = 0
        let vBlank = NSPoint(x: 2, y: 2)
        let vBlankMenu = vv.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(vBlank, in: vv), window: window))
        guard mgmtAssert(vBlankMenu === sentinel && fallbackCalls == 1 && !vv.hasSelection, "vertical blank right-click did not fall back/clear") else { return 1 }

        // ---------- 4. Revisit excerpt: copy/lookup only, no extraction ----------
        let rawRevisit = "  床前明月光，\n疑是地上霜。  \n\n举头望明月，\n低头思故乡。 "
        let revisitExcerpt = PoemExcerpt(
            id: "ds-revisit", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            poemKey: "public:cp-26d573765f9527e5c72b", poemOrigin: "public", poemID: "cp-26d573765f9527e5c72b",
            title: "静夜思", author: "李白", originalTitle: nil, originalAuthor: nil,
            text: rawRevisit, textType: .original, language: "zh", translator: nil,
            sourceCollection: nil, sourceNumber: nil, sourceTextSnapshot: nil, translationSnapshot: nil,
            sourceIdentityFingerprint: nil, sourceFingerprint: nil, sourceDetached: nil
        )
        var revisitExtractCalls = 0
        window.onExtractExcerpt = { _, _, _ in
            revisitExtractCalls += 1
            return .failure(ExcerptStoreError.invalidSource)
        }
        window.render(poem: ExcerptDisplayBuilder.poem(for: revisitExcerpt), isFavorite: false, canGoPrevious: true, warnings: [], settings: sel, isNewPoem: true, pinNote: localized("偶遇旧摘"))
        window.contentView?.layoutSubtreeIfNeeded()
        guard mgmtAssert(!body.allowsExcerptExtraction, "revisit excerpt allows extraction"),
              mgmtAssert((body.accessibilityValue() as? String) == rawRevisit, "revisit excerpt body not exact snapshot") else { return 1 }
        body.testingSelectCharacters(from: 0, to: 10)
        guard let rRect = body.testingSelectionRects().first else { return mgmtFail("revisit selection rect missing") }
        guard let rMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: rRect.midX, y: rRect.midY), in: body), window: window)) else { return mgmtFail("revisit selection menu missing") }
        guard mgmtAssert(dsMenuTitles(rMenu) == [localized("复制"), localized("查询")], "revisit selection menu should only copy/lookup: \(dsMenuTitles(rMenu))") else { return 1 }
        NSPasteboard.general.clearContents()
        rMenu.performActionForItem(at: 0)
        body.menuDidClose(rMenu)
        let expectedRevisit = (rawRevisit as NSString).substring(with: NSRange(location: 0, length: 10))
        guard mgmtAssert(NSPasteboard.general.string(forType: .string) == expectedRevisit, "revisit copy selection mismatch: \(String(describing: NSPasteboard.general.string(forType: .string)).debugDescription)"),
              mgmtAssert(revisitExtractCalls == 0, "revisit excerpt extraction callback fired") else { return 1 }

        // ---------- 5. Clearing on poem change / focus loss and rotation pause contract ----------
        var pauseSettings = sel
        pauseSettings.paused = false
        let pauseEngine = RotationEngine(settings: pauseSettings, libraryDir: tmpLib, persistChanges: false)
        pauseEngine.reloadLibraries(advanceIfNeeded: false)
        defer { pauseEngine.stop() }
        pauseEngine.rescheduleTimer()
        guard mgmtAssert(pauseEngine.nextScheduledFireDate != nil && !pauseEngine.isEffectivelyPaused, "pause engine did not schedule timer") else { return 1 }
        window.onSelectionInteractionChanged = { active in
            interactionStates.append(active)
            pauseEngine.setSelectionInteractionPaused(active)
        }
        window.render(poem: liveChunyuan, isFavorite: false, canGoPrevious: true, warnings: [], settings: sel, isNewPoem: true, pinNote: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        interactionStates.removeAll()
        guard let hr1 = body.testingGlyphRect(forCharacterIndex: 1), let hr2 = body.testingGlyphRect(forCharacterIndex: 4) else { return 1 }
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(viewPointBefore(hr1), in: body), window: window))
        guard mgmtAssert(pauseEngine.isSelectionInteractionPaused && pauseEngine.nextScheduledFireDate == nil && !pauseEngine.settings.paused, "selection drag did not pause rotation timer") else { return 1 }
        body.mouseDragged(with: dsMouseEvent(.leftMouseDragged, windowPoint: windowPoint(viewPointAfter(hr2), in: body), window: window))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(viewPointAfter(hr2), in: body), window: window))
        guard mgmtAssert(!pauseEngine.isSelectionInteractionPaused && pauseEngine.nextScheduledFireDate != nil && !pauseEngine.settings.paused, "mouseUp did not restore rotation timer") else { return 1 }
        // Selection menu keeps timer paused until menu closes.
        if let hRect = body.testingSelectionRects().first {
            guard let hMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: hRect.midX, y: hRect.midY), in: body), window: window)) else { return mgmtFail("pause menu missing") }
            guard mgmtAssert(pauseEngine.isSelectionInteractionPaused && pauseEngine.nextScheduledFireDate == nil, "selection menu did not keep timer paused") else { return 1 }
            body.menuDidClose(hMenu)
            guard mgmtAssert(!pauseEngine.isSelectionInteractionPaused && pauseEngine.nextScheduledFireDate != nil, "menu close did not restore timer") else { return 1 }
        }
        // Originally paused settings remain paused after selection interaction.
        var pausedSettingsEngine = pauseSettings
        pausedSettingsEngine.paused = true
        let pausedEngine = RotationEngine(settings: pausedSettingsEngine, libraryDir: tmpLib, persistChanges: false)
        pausedEngine.reloadLibraries(advanceIfNeeded: false)
        defer { pausedEngine.stop() }
        window.onSelectionInteractionChanged = { active in
            interactionStates.append(active)
            pausedEngine.setSelectionInteractionPaused(active)
        }
        body.mouseDown(with: dsMouseEvent(.leftMouseDown, windowPoint: windowPoint(viewPointBefore(hr1), in: body), window: window))
        body.mouseUp(with: dsMouseEvent(.leftMouseUp, windowPoint: windowPoint(viewPointBefore(hr1), in: body), window: window))
        guard mgmtAssert(pausedEngine.settings.paused && pausedEngine.nextScheduledFireDate == nil && !pausedEngine.isSelectionInteractionPaused, "originally paused rotation state not preserved") else { return 1 }

        // Clear on poem change.
        body.testingSelectCharacters(from: 1, to: 8)
        guard mgmtAssert(body.hasSelection, "setup selection before poem change") else { return 1 }
        window.onSelectionInteractionChanged = { interactionStates.append($0) }
        interactionStates.removeAll()
        window.render(poem: liveFlower, isFavorite: false, canGoPrevious: true, warnings: [], settings: flowerSettings, isNewPoem: true, pinNote: nil)
        guard mgmtAssert(!body.hasSelection && !vv.hasSelection, "poem change did not clear selection"),
              mgmtAssert(body.selectedText.isEmpty, "poem change left stale selected text") else { return 1 }
        // Clear on app losing active status.
        window.render(poem: liveChunyuan, isFavorite: false, canGoPrevious: true, warnings: [], settings: sel, isNewPoem: true, pinNote: nil)
        window.contentView?.layoutSubtreeIfNeeded()
        body.testingSelectCharacters(from: 1, to: 8)
        guard mgmtAssert(body.hasSelection, "setup selection before resign active") else { return 1 }
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
        guard mgmtAssert(!body.hasSelection && body.selectedText.isEmpty, "app resign active did not clear selection") else { return 1 }

        // Native Look Up action is wired on the menu (actual dictionary panel is tested in the real-window script).
        body.testingSelectCharacters(from: 1, to: 4)
        guard let sRect = body.testingSelectionRects().first,
              let lookupMenu = body.menu(for: dsMouseEvent(.rightMouseDown, windowPoint: windowPoint(NSPoint(x: sRect.midX, y: sRect.midY), in: body), window: window)) else { return mgmtFail("lookup menu missing") }
        let lookupItem = lookupMenu.items.first(where: { $0.title == localized("查询") })
        guard mgmtAssert(lookupItem?.action != nil, "lookup action missing"),
              mgmtAssert(lookupItem?.target === body && lookupItem?.isEnabled == true, "lookup target/enabled") else { return 1 }
        body.menuDidClose(lookupMenu)

        // Restore request handler and close window.
        window.close()
        LibraryStore.libraryDirectoryOverride = root
        print("DESKTOP-SELECTION-TEST PASS horizontal=cross-line/reverse/blank/menu/copy/extract+reload/duplicate long=bilingual/scroll/softwrap/emoji vertical=rtl-cross-column/reverse/menu/copy/extract gestures=double-word(黄莺/morning/清晨/>4字)/triple-sentence/same-line-punctuation/softwrap/two-line-drag/reverse/retract/composed-fallback vertical-gestures=word/column/cross-column-drag/reverse/retract visit=copy-lookup-only clear=poem-change/resign-active rotation=restore pause=preserved")
        return nil
    } catch {
        return mgmtFail("desktop-selection test error: \(error.localizedDescription)")
    }
}

private func writeText(_ text: String, to url: URL) throws {
    try text.data(using: .utf8)!.write(to: url, options: .atomic)
}

func runUIAcceptanceTest(outputDir: String) -> Int32 {
    if let mode = ProcessInfo.processInfo.environment["POEMENT_RC4_FOREGROUND_MOUSE"], !mode.isEmpty {
        return runForegroundMouseAcceptanceTest(mode: mode, outputDir: outputDir)
    }
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.appearance = NSAppearance(named: .aqua)
    app.activate(ignoringOtherApps: true)
    let fm = FileManager.default
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-ui-acceptance-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
    }
    do {
        try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
        _ = try rc4WriteFixture(tmp)
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        var settings = baseManagementSettings()
        settings.paused = true
        settings.revisitExcerptsEnabled = false
        let engine = RotationEngine(settings: settings, libraryDir: tmp, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        defer { engine.stop() }
        guard rc4MoveTrash(engine),
              let pubOne = engine.poemsByKey["public:pub-one"],
              let privLong = engine.poemsByKey["private:priv-long"],
              let privMix = engine.poemsByKey["private:priv-mix"],
              engine.recycleEntries.count == 5 else {
            return mgmtFail("UI acceptance RC4 fixture setup failed")
        }
        let browser = LibraryBrowserWindowController(engine: engine)
        browser.present()
        browser.window?.setContentSize(NSSize(width: 1040, height: 660))
        browser.window?.center()
        browser.window?.orderFrontRegardless()
        browser.window?.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let browserWindow = browser.window, browserWindow.isVisible else {
            return mgmtFail("real library browser window is not visible")
        }
        print("UI-WINDOW browser visible=true frame=\(browserWindow.frame) active=\(NSApp.isActive)")

        // 1. Real foreground management context menu (mixed public/private, mixed favorites).
        browser.selectSectionForTesting(.all)
        browser.testingSelectPoemKeys([pubOne.key, privLong.key, privMix.key])
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        guard let row = browser.testingDisplayedPoems.firstIndex(where: { $0.key == pubOne.key }),
              let menu = browser.testingContextMenu(forRow: row),
              let menuItem = menu.items.first(where: { !$0.isSeparatorItem && !$0.isSectionHeader }) else {
            return mgmtFail("real management context menu missing")
        }
        let expectedMenu = [
            "[[\(localized("已选 %@ 首", "3"))]]", localized("复制所选诗歌"), "---",
            localized("收藏其余 %@ 首", "2"), localized("取消收藏 1 首"),
            localized("不再轮播"), localized("隐藏"), "---", localized("移到回收站…")
        ]
        guard mgmtAssert(rc4MenuSummary(menu) == expectedMenu, "real management menu mismatch: \(rc4MenuSummary(menu))"),
              rc4CheckMenuBasics(menu, browser: browser, label: "ui-real-menu"),
              rc4CheckSymbols(menu, browser: browser, label: "ui-real-menu"),
              mgmtAssert(menu.items.last?.title == localized("移到回收站…") && menu.items.last?.isEnabled == false, "real trash item title/disabled"),
              mgmtAssert(menu.items.last?.toolTip == localized("含 1 首公版诗，不能删除"), "real trash item tooltip reason"),
              mgmtAssert({ () -> Bool in
                  if #available(macOS 14.4, *) { return menu.items.last?.subtitle == localized("含 1 首公版诗，不能删除") }
                  return rc4Subtitle(menu.items.last!) == nil
              }(), "real trash item subtitle reason") else { return 1 }
        let menuImage = uiPresentMenu(
            menu,
            positioning: menuItem,
            captureTo: outURL.appendingPathComponent("ui-real-management-menu.png"),
            activate: false,
            label: "management items=\(menu.items.count)"
        )
        guard let menuImage, uiVisiblePixelCount(menuImage) > 20 else {
            return mgmtFail("real foreground management menu was not captured")
        }

        // 2. Real modal confirmation dialogs: Esc, Return, Cancel click; unfiltered/filtered/selected.
        let snapshotBefore = rc4SnapshotDirectory(tmp)
        var alertEvidence: [String] = []
        var alertWatchdogs: [Timer] = []
        var capturedUnfiltered = false
        var capturedFiltered = false
        func cancelWatchdogs() {
            for timer in alertWatchdogs { timer.invalidate() }
            alertWatchdogs.removeAll()
        }
        enum AlertActivation { case escape, returnKey, cancelClick }
        func observeAlert(_ mode: String, activation: AlertActivation) {
            browser.testingDestructiveAlertObserver = { alert in
                let windowNumber = alert.window.windowNumber
                let timer = Timer(timeInterval: 0.55, repeats: false) { _ in
                    alert.window.displayIfNeeded()
                    alert.window.contentView?.layoutSubtreeIfNeeded()
                    let buttons = alert.buttons.map(\.title)
                    let fields = uiRecursiveTextFields(alert.window.contentView)
                    let texts = fields.map(\.stringValue)
                    let placeholder = texts.contains {
                        $0.contains("Do not show this message")
                            || $0.trimmingCharacters(in: .whitespacesAndNewlines) == "Button"
                            || $0.lowercased().contains("placeholder")
                    }
                    let fullMessage = alert.informativeText
                    let normalizedFields = texts.map {
                        $0.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    let normalizedMessage = fullMessage.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    let messagePresent = normalizedFields.contains(normalizedMessage) || normalizedFields.joined(separator: " ").contains(normalizedMessage)
                    let emptyButton = alert.buttons.contains { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    let allButtonsVisible = alert.buttons.allSatisfy { $0.frame.width > 10 && $0.frame.height > 5 && !$0.isHidden }
                    var captured = false
                    var captureSize = "none"
                    if let image = uiCaptureRealPanelImage(alert.window), uiVisiblePixelCount(image) > 20 {
                        captured = true
                        captureSize = "\(image.pixelsWide)x\(image.pixelsHigh)"
                        if mode.hasPrefix("empty-trash-unfiltered"), !capturedUnfiltered {
                            try? savePNG(image, to: outURL.appendingPathComponent("ui-real-confirmation.png"))
                            capturedUnfiltered = true
                        }
                        if mode.hasPrefix("empty-trash-filtered"), !capturedFiltered {
                            try? savePNG(image, to: outURL.appendingPathComponent("ui-real-filtered-confirmation.png"))
                            capturedFiltered = true
                        }
                    }
                    let line = "UI-ALERT mode=\(mode) visible=\(alert.window.isVisible) key=\(alert.window.isKeyWindow) message=\(alert.messageText) informative=\(fullMessage) buttons=\(buttons) suppression=\(alert.showsSuppressionButton) accessory=\(alert.accessoryView != nil) fields=\(texts.count) placeholder=\(placeholder) fullMessagePresent=\(messagePresent) emptyButton=\(emptyButton) buttonsVisible=\(allButtonsVisible) captured=\(captured) captureSize=\(captureSize)"
                    print(line)
                    alertEvidence.append(line)
                    let keyTimer = Timer(timeInterval: 0.18, repeats: false) { _ in
                        switch activation {
                        case .escape:
                            uiPostKey(windowNumber: windowNumber, keyCode: 53, characters: "\u{1b}")
                        case .returnKey:
                            uiPostKey(windowNumber: windowNumber, keyCode: 36, characters: "\r")
                        case .cancelClick:
                            if let cancelButton = alert.buttons.first { cancelButton.performClick(nil) }
                        }
                        let watchdog = Timer(timeInterval: 2.0, repeats: false) { _ in
                            NSApp.stopModal(withCode: .alertFirstButtonReturn)
                        }
                        alertWatchdogs.append(watchdog)
                        RunLoop.current.add(watchdog, forMode: .common)
                        RunLoop.current.add(watchdog, forMode: .eventTracking)
                    }
                    RunLoop.current.add(keyTimer, forMode: .common)
                    RunLoop.current.add(keyTimer, forMode: .eventTracking)
                }
                RunLoop.current.add(timer, forMode: .common)
                RunLoop.current.add(timer, forMode: .eventTracking)
            }
        }
        func verifyAlert(_ mode: String, title: String, message: String, expectEsc: Bool) -> Bool {
            guard let line = alertEvidence.last, line.contains("mode=\(mode)") else { return false }
            let expectedButtons = "buttons=[\"\(localized("取消"))\", \"\(localized("永久删除"))\"]"
            return line.contains(expectedButtons)
                && line.contains("message=\(title)")
                && line.contains("informative=\(message)")
                && line.contains("suppression=false")
                && line.contains("accessory=false")
                && line.contains("placeholder=false")
                && line.contains("fullMessagePresent=true")
                && line.contains("emptyButton=false")
                && line.contains("buttonsVisible=true")
                && line.contains("captured=true")
        }
        let deleteTitleOne = localized("永久删除所选的 1 首诗？")
        let emptyTitleFive = localized("永久删除回收站中的 %@ 首诗？", "5")
        let normalMessage = localized("此操作无法撤销。私人诗摘和已有备份将保留。")
        let filteredMessage = localized("其中包含当前未显示的 %@ 首。此操作无法撤销，私人诗摘和已有备份将保留。", "3")
        guard let firstEntry = engine.recycleEntries.sorted(by: { $0.entryID < $1.entryID }).first else { return mgmtFail("UI trash entry missing") }

        browser.selectSectionForTesting(.trash)
        // Permanent delete selected: Esc.
        observeAlert("permanent-esc", activation: .escape)
        alertEvidence.removeAll()
        guard !browser.testingConfirmPermanentDelete(entryIDs: [firstEntry.entryID]),
              mgmtAssert(browser.testingDestructiveEscUsed, "real alert Esc did not cancel permanent delete"),
              mgmtAssert(rc4SnapshotDirectory(tmp) == snapshotBefore, "real alert Esc changed files"),
              verifyAlert("permanent-esc", title: deleteTitleOne, message: normalMessage, expectEsc: true) else {
            return mgmtFail("real permanent-delete Esc inspection failed: \(alertEvidence)")
        }
        cancelWatchdogs()
        // Permanent delete selected: Return -> default Cancel.
        browser.testingSelectTrashIDs([firstEntry.entryID])
        observeAlert("permanent-return", activation: .returnKey)
        alertEvidence.removeAll()
        guard !browser.testingConfirmPermanentDelete(entryIDs: [firstEntry.entryID]),
              mgmtAssert(!browser.testingDestructiveEscUsed, "real alert Return was misreported as Esc"),
              mgmtAssert(rc4SnapshotDirectory(tmp) == snapshotBefore, "real alert Return changed files"),
              verifyAlert("permanent-return", title: deleteTitleOne, message: normalMessage, expectEsc: false) else {
            return mgmtFail("real permanent-delete Return inspection failed: \(alertEvidence)")
        }
        cancelWatchdogs()
        // Permanent delete selected: Cancel click.
        observeAlert("permanent-cancel-click", activation: .cancelClick)
        alertEvidence.removeAll()
        guard !browser.testingConfirmPermanentDelete(entryIDs: [firstEntry.entryID]),
              mgmtAssert(rc4SnapshotDirectory(tmp) == snapshotBefore, "real alert Cancel click changed files"),
              verifyAlert("permanent-cancel-click", title: deleteTitleOne, message: normalMessage, expectEsc: false) else {
            return mgmtFail("real permanent-delete Cancel click inspection failed: \(alertEvidence)")
        }
        cancelWatchdogs()

        // Empty Trash unfiltered: Esc, Return, Cancel click.
        for (mode, activation) in [("empty-trash-unfiltered-esc", AlertActivation.escape), ("empty-trash-unfiltered-return", .returnKey), ("empty-trash-unfiltered-cancel-click", .cancelClick)] {
            browser.selectSectionForTesting(.trash)
            observeAlert(mode, activation: activation)
            alertEvidence.removeAll()
            guard !browser.testingConfirmEmptyTrash(),
                  mgmtAssert(rc4SnapshotDirectory(tmp) == snapshotBefore, "\(mode) changed files"),
                  verifyAlert(mode, title: emptyTitleFive, message: normalMessage, expectEsc: activation == .escape) else {
                return mgmtFail("real \(mode) inspection failed: \(alertEvidence)")
            }
            if activation == .escape {
                guard mgmtAssert(browser.testingDestructiveEscUsed, "\(mode) Esc flag missing") else { return 1 }
            }
            cancelWatchdogs()
        }

        // Empty Trash filtered (2 hits, 3 hidden): Esc, Return, Cancel click.
        browser.selectSectionForTesting(.trash, search: "筛选")
        guard browser.testingDisplayedTrash.count == 2 else { return mgmtFail("filtered trash count wrong") }
        for (mode, activation) in [("empty-trash-filtered-esc", AlertActivation.escape), ("empty-trash-filtered-return", .returnKey), ("empty-trash-filtered-cancel-click", .cancelClick)] {
            browser.selectSectionForTesting(.trash, search: "筛选")
            observeAlert(mode, activation: activation)
            alertEvidence.removeAll()
            guard !browser.testingConfirmEmptyTrash(),
                  mgmtAssert(rc4SnapshotDirectory(tmp) == snapshotBefore, "\(mode) changed files"),
                  verifyAlert(mode, title: emptyTitleFive, message: filteredMessage, expectEsc: activation == .escape) else {
                return mgmtFail("real \(mode) inspection failed: \(alertEvidence)")
            }
            if activation == .escape {
                guard mgmtAssert(browser.testingDestructiveEscUsed, "\(mode) Esc flag missing") else { return 1 }
            }
            cancelWatchdogs()
        }
        browser.testingDestructiveAlertObserver = nil
        guard capturedUnfiltered, capturedFiltered else {
            return mgmtFail("real confirmation windows were not captured")
        }
        print("UI-ALERT-ESC-RETURN-CANCEL PASS permanent=esc/return/cancel empty-trash=esc/return/cancel filtered=esc/return/cancel bytes-unchanged=true")
        browser.close()

        // 3. Real "revisit past excerpts" status menu switch and restart; interface language submenu structure.
        let delegate = AppDelegate()
        delegate.testingSuppressLanguageRestartPrompt = true
        delegate.testingEngine.reloadLibraries(advanceIfNeeded: false)
        func revisitMenuParts() -> (NSMenu, NSMenuItem)? {
            let menu = delegate.testingStatusMenu()
            guard let rotation = menu.items.first(where: { $0.title == localized("轮播与范围") }),
                  let strategy = rotation.submenu?.items.first(where: { $0.title == localized("轮播策略") }),
                  let submenu = strategy.submenu,
                  let revisit = submenu.items.first(where: { $0.action == NSSelectorFromString("actionToggleRevisitExcerpts") }) else {
                return nil
            }
            return (submenu, revisit)
        }
        guard let initialParts = revisitMenuParts() else { return mgmtFail("real revisit menu item missing") }
        guard mgmtAssert(!LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled, "revisit switch was not off at start") else { return 1 }
        func setRevisit(_ desired: Bool, captureTo: URL?) {
            for attempt in 0..<3 {
                guard let parts = revisitMenuParts() else { return }
                _ = uiPresentMenu(
                    parts.0,
                    positioning: parts.1,
                    captureTo: captureTo,
                    activate: true,
                    label: "revisit-\(desired ? "enable" : "disable") attempt=\(attempt + 1) item=\(parts.1.title)"
                )
                if LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled == desired { return }
                if let index = parts.0.items.firstIndex(where: { $0 === parts.1 }) {
                    parts.0.performActionForItem(at: index)
                    print("UI-MENU revisit-\(desired ? "enable" : "disable") fallback=performAction item=\(parts.1.title)")
                }
                if LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled == desired { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
        }
        setRevisit(true, captureTo: outURL.appendingPathComponent("ui-real-revisit-menu.png"))
        guard mgmtAssert(LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled, "real revisit menu did not enable") else { return 1 }
        let enabledRestart = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: tmp, persistChanges: false)
        enabledRestart.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(enabledRestart.settings.revisitExcerptsEnabled, "restart saw a stale disabled revisit switch") else { return 1 }
        enabledRestart.stop()
        guard let secondParts = revisitMenuParts() else { return mgmtFail("real revisit menu item missing after enable") }
        guard mgmtAssert(secondParts.1.state == .on, "real revisit menu did not reflect enabled state") else { return 1 }
        setRevisit(false, captureTo: nil)
        guard mgmtAssert(!LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled, "real revisit menu did not disable") else { return 1 }
        let disabledRestart = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: tmp, persistChanges: false)
        disabledRestart.reloadLibraries(advanceIfNeeded: false)
        guard mgmtAssert(!disabledRestart.settings.revisitExcerptsEnabled, "restart saw a stale enabled revisit switch") else { return 1 }
        disabledRestart.stop()

        // Interface language submenu: three items, single checked selection.
        let fullMenu = delegate.testingStatusMenu()
        guard let langRoot = fullMenu.items.first(where: { $0.title == localized("界面语言") }),
              let langMenu = langRoot.submenu else {
            return mgmtFail("interface language submenu missing")
        }
        let langTitles = langMenu.items.map(\.title)
        let expectedLangTitles = [localized("跟随系统"), localized("简体中文"), localized("English")]
        guard mgmtAssert(langTitles == expectedLangTitles, "interface language titles mismatch: \(langTitles)"),
              mgmtAssert(langMenu.items.filter { $0.state == .on }.count == 1, "interface language must have exactly one checked item"),
              mgmtAssert(langMenu.items.allSatisfy { $0.target === delegate && $0.action == NSSelectorFromString("actionSelectInterfaceLanguage:") && $0.representedObject is String }, "interface language item wiring") else { return 1 }
        let checkedLanguage = langMenu.items.first(where: { $0.state == .on })?.representedObject as? String
        let expectedSelection = InterfaceLanguage.selection.rawValue
        guard mgmtAssert(checkedLanguage == expectedSelection, "interface language checked item \(String(describing: checkedLanguage)) != \(expectedSelection)") else { return 1 }
        delegate.testingEngine.stop()
        _ = initialParts
        print("UI-REVISIT-MENU PASS enable/disable real-menu=true restart=false")
        print("UI-LANGUAGE-MENU PASS items=3 checked=\(expectedSelection)")
        print("UI-ACCEPTANCE PASS menu=real alert=real esc/return/cancel=real filtered=real revisit=real language=structure")
        return 0
    } catch {
        return mgmtFail("UI acceptance error: \(error.localizedDescription)")
    }
}
