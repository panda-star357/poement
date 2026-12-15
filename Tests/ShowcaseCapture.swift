import AppKit
import CoreGraphics
import Foundation

// Generates the eight public README showcase images (01–07 here; 08 is the
// real mounted-DMG Finder window captured by scripts/capture-showcase.sh).
// Only the isolated, official-poems fixture library is used.  Cards and
// browser windows are the real product views; the backdrop/caption canvas is
// drawn by this harness and composited on screen, then captured as a real
// screen region fully covered by the opaque backdrop and the isolated app's
// own windows.

private final class ShowcaseBackdropView: NSView {
    var renderBlock: ((NSRect) -> Void)?
    override var isFlipped: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        renderBlock?(bounds)
    }
}

private func showcaseSpin(_ seconds: Double) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

private func showcaseGradient(_ rect: NSRect, top: NSColor, bottom: NSColor) {
    NSGradient(starting: bottom, ending: top)?.draw(in: rect, angle: 90)
}

private func showcaseCaption(main: String, sub: String?, centerX: CGFloat, topFromTop: CGFloat, canvasHeight: CGFloat) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let mainAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13.5, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 74/255.0, green: 70/255.0, blue: 64/255.0, alpha: 0.92),
        .paragraphStyle: style,
        .kern: 0.6
    ]
    let mainStr = NSAttributedString(string: main, attributes: mainAttrs)
    let mainH: CGFloat = 20
    mainStr.draw(in: NSRect(x: centerX - 240, y: canvasHeight - topFromTop - mainH, width: 480, height: mainH))
    if let sub, !sub.isEmpty {
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.2, weight: .regular),
            .foregroundColor: NSColor(srgbRed: 120/255.0, green: 114/255.0, blue: 104/255.0, alpha: 0.88),
            .paragraphStyle: style,
            .kern: 1.1
        ]
        let subStr = NSAttributedString(string: sub, attributes: subAttrs)
        subStr.draw(in: NSRect(x: centerX - 260, y: canvasHeight - topFromTop - mainH - 16, width: 520, height: 16))
    }
}

private func showcaseColor(_ hex: String) -> NSColor {
    let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    var v: UInt64 = 0
    Scanner(string: s).scanHexInt64(&v)
    return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255.0, green: CGFloat((v >> 8) & 0xFF) / 255.0, blue: CGFloat(v & 0xFF) / 255.0, alpha: 1.0)
}

private func showcasePlace(_ window: NSWindow, x: CGFloat, topFromTop: CGFloat, backdrop: NSWindow) {
    let bf = backdrop.frame
    let origin = NSPoint(x: bf.minX + x, y: bf.maxY - topFromTop - window.frame.height)
    window.setFrameOrigin(origin)
    window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.orderFrontRegardless()
}

private func showcaseMakeBackdrop(size: NSSize, origin: NSPoint, draw: @escaping (NSRect) -> Void) -> (NSWindow, ShowcaseBackdropView) {
    let w = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    w.level = .floating
    w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    w.isOpaque = true
    w.hasShadow = false
    w.ignoresMouseEvents = true
    w.backgroundColor = .black
    let v = ShowcaseBackdropView(frame: NSRect(origin: .zero, size: size))
    v.wantsLayer = true
    v.renderBlock = draw
    w.contentView = v
    v.needsDisplay = true
    w.orderFrontRegardless()
    w.displayIfNeeded()
    return (w, v)
}

private func showcaseCaptureRegion(backdrop: NSWindow, to url: URL) -> Bool {
    let f = backdrop.frame
    let screenH = NSScreen.screens.first?.frame.maxY ?? 1152
    let x = Int(floor(f.minX))
    let y = Int(floor(screenH - f.maxY))
    let w = Int(ceil(f.width))
    let h = Int(ceil(f.height))
    try? FileManager.default.removeItem(at: url)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-R", "\(x),\(y),\(w),\(h)", url.path]
    do { try p.run() } catch { return false }
    p.waitUntilExit()
    guard let img = NSImage(contentsOf: url), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return false }
    // Reject a locked/black or wrong-size capture.
    let expectedPxW = Int(ceil(f.width * 2.0))
    guard rep.pixelsWide >= Int(f.width), rep.pixelsHigh >= Int(f.height) else { return false }
    if let corner = rep.colorAt(x: min(rep.pixelsWide - 1, 12), y: min(rep.pixelsHigh - 1, 12))?.usingColorSpace(.sRGB) {
        let b = (corner.redComponent + corner.greenComponent + corner.blueComponent) / 3.0
        if b < 0.25 { return false }
    }
    _ = expectedPxW
    return true
}

private func showcaseMakeCard(
    poem: NormalizedPoem,
    settings: AppSettings,
    isFavorite: Bool = false,
    pinNote: String? = nil
) -> DesktopPoemWindow {
    var s = settings
    s.paused = true
    s.followSystemAppearance = false
    s.enableFadeTransition = false
    s.pauseOnHoverOrScroll = false
    let w = DesktopPoemWindow()
    w.render(poem: poem, isFavorite: isFavorite, canGoPrevious: true, warnings: [], settings: s, isNewPoem: true, pinNote: pinNote)
    w.contentView?.layoutSubtreeIfNeeded()
    w.displayIfNeeded()
    return w
}

func runCaptureShowcase(outputDir: String) -> Int32 {
    setbuf(stdout, nil)
    if readerSessionIsLocked() {
        print("SHOWCASE BLOCKED session-locked")
        return 2
    }
    let fm = FileManager.default
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-showcase-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
    }
    do {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "data/public-poems.json"), to: tmp.appendingPathComponent("public-poems.json"))
        try "[]\n".data(using: .utf8)!.write(to: tmp.appendingPathComponent("my-poems.json"), options: .atomic)
        try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
    } catch {
        print("SHOWCASE FAIL: setup \(error)")
        return 1
    }
    LibraryStore.libraryDirectoryOverride = tmp
    LibraryStore.appSupportDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = nil

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: .aqua)

    var base = LibraryStore.loadSettings(seedOnly: true)
    base.followSystemAppearance = false
    base.enableFadeTransition = false
    base.pauseOnHoverOrScroll = false
    base.longPoemMode = .scroll
    let engine = RotationEngine(settings: base, libraryDir: tmp, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)
    guard engine.warnings.isEmpty else {
        print("SHOWCASE FAIL: library warnings=\(engine.warnings)")
        return 1
    }
    func poem(_ id: String) -> NormalizedPoem? { engine.publicPoems.first(where: { $0.id == id }) }

    // Create synthetic private excerpts from official poems (temp fixture only).
    let baseDate = Date(timeIntervalSince1970: 1_797_000_000)
    let excerptPicks: [(id: String, text: String, type: ExcerptTextType, daysAgo: Double)] = [
        ("cp-1b6796c031f5631892f6", "但愿人长久，千里共婵娟。", .unknown, 0),
        ("foreign300-teasdale-59", "贞洁的白色晚星，\n沉下去，红月升起来。", .translation, 1),
        ("cp-b7d9efc72c228f13c598", "明月松间照，清泉石上流。", .unknown, 2),
        ("dickinson-hope", "“Hope” is the thing with feathers —", .unknown, 4),
        ("cp-28723a89393e43d51b58", "海上生明月，天涯共此时。", .unknown, 7)
    ]
    var made: [PoemExcerpt] = []
    for pick in excerptPicks {
        guard let p = poem(pick.id) else { continue }
        if case .success(let ex) = engine.addExcerpt(
            poem: p,
            selectedText: pick.text,
            textType: pick.type,
            settings: base,
            now: baseDate.addingTimeInterval(-pick.daysAgo * 86400)
        ) { made.append(ex) }
    }
    guard made.count >= 4 else {
        print("SHOWCASE FAIL: excerpt fixtures \(made.count)")
        return 1
    }

    let bgTop = NSColor(srgbRed: 246/255.0, green: 243/255.0, blue: 237/255.0, alpha: 1.0)
    let bgBottom = NSColor(srgbRed: 226/255.0, green: 222/255.0, blue: 214/255.0, alpha: 1.0)
    let backdropOrigin = NSPoint(x: 60, y: 220)

    var failures = 0
    func runComposition(
        fileName: String,
        size: NSSize,
        draw: @escaping (NSRect) -> Void,
        setup: (NSWindow) -> [NSWindow]
    ) {
        let (backdrop, view) = showcaseMakeBackdrop(size: size, origin: backdropOrigin, draw: draw)
        showcaseSpin(0.12)
        // setup returns windows; assign positions inside before ordering by using backdrop frame already set.
        let windows = setup(backdrop)
        view.needsDisplay = true
        backdrop.displayIfNeeded()
        backdrop.orderFrontRegardless()
        for w in windows { w.orderFrontRegardless() }
        if let keyWin = windows.first(where: { $0.styleMask.contains(.titled) }) {
            NSApp.activate(ignoringOtherApps: true)
            keyWin.makeKeyAndOrderFront(nil)
        }
        showcaseSpin(0.45)
        let url = outURL.appendingPathComponent(fileName)
        let ok = showcaseCaptureRegion(backdrop: backdrop, to: url)
        print("SHOWCASE \(ok ? "OK" : "FAIL") \(fileName) size=\(Int(size.width))x\(Int(size.height))")
        if !ok { failures += 1 }
        for w in windows { w.orderFrontRegardless(); w.close() }
        backdrop.orderOut(nil)
        backdrop.close()
        showcaseSpin(0.15)
    }

    // Escape helper for closures: remember placed windows in the setup closure.
    // 01 — Desktop hero
    if let vert = poem("cp-b7d9efc72c228f13c598"),
       let ci = poem("cp-1993b35827ed1319430e"),
       let twilight = poem("foreign300-teasdale-59") {
        var sVert = base
        sVert.visualTheme = .celadon; sVert.classicalLayoutMode = .vertical; sVert.minimalMode = true
        sVert.fontStyle = .kaiti; sVert.fontSize = 19; sVert.titleFontSize = 21; sVert.autoWidth = true
        var sCi = base
        sCi.visualTheme = .nightInk; sCi.classicalLayoutMode = .left; sCi.minimalMode = false
        sCi.fontStyle = .songti; sCi.fontSize = 18; sCi.titleFontSize = 20; sCi.width = 330; sCi.autoWidth = false
        var sTw = base
        sTw.visualTheme = .warmPaper; sTw.foreignDisplayMode = .bilingual; sTw.readingMode = "zh-first"
        sTw.showTranslation = true; sTw.fontStyle = .kaiti; sTw.fontSize = 15.5; sTw.titleFontSize = 17.5
        sTw.width = 340; sTw.autoWidth = false

        let c1 = showcaseMakeCard(poem: vert, settings: sVert)
        let c2 = showcaseMakeCard(poem: ci, settings: sCi, isFavorite: true)
        let c3 = showcaseMakeCard(poem: twilight, settings: sTw)
        let cards = [c1, c2, c3]
        let heroSize = NSSize(width: 1320, height: 556)
        let gap: CGFloat = 44
        let totalW = cards.map { $0.frame.width }.reduce(0, +) + gap * 2
        let margin = max(18, (heroSize.width - totalW) / 2)
        var xs: [CGFloat] = []
        var cursor = margin
        for c in cards { xs.append(cursor); cursor += c.frame.width + gap }
        let centerY: CGFloat = 232
        let tops = cards.map { max(20, centerY - $0.frame.height / 2) }
        let centers = (0..<3).map { xs[$0] + cards[$0].frame.width / 2 }
        let mains = ["传统竖排 · 青瓷 · 极简落款", "宋词分片 · 夜墨深色", "双语对照 · 素笺宣纸"]
        let subs = ["Vertical layout · Celadon · Minimal", "Song lyric stanzas · Night Ink", "Bilingual parallel text · Warm Paper"]
        runComposition(fileName: "01-desktop-hero.png", size: heroSize, draw: { rect in
            showcaseGradient(rect, top: bgTop, bottom: bgBottom)
            for i in 0..<3 { showcaseCaption(main: mains[i], sub: subs[i], centerX: centers[i], topFromTop: heroSize.height - 68, canvasHeight: rect.height) }
        }, setup: { backdrop in
            for i in 0..<3 { showcasePlace(cards[i], x: xs[i], topFromTop: tops[i], backdrop: backdrop) }
            return cards
        })
    } else { print("SHOWCASE FAIL missing hero poems"); failures += 1 }

    // 02 — Six themes (same poem, real cards over an opaque isolated backdrop)
    if let chunxiao = poem("meng-hao-ran-chun-xiao") {
        let themes: [(VisualTheme, String, String, String)] = [
            (.transparent, "无框浮墨", "Plain Ink", "#26231F"),
            (.frostedGlass, "轻雾磨砂", "Frosted Glass", "#1F2328"),
            (.warmPaper, "素笺宣纸", "Warm Paper", "#26231F"),
            (.moonWhite, "月白", "Moon White", "#35454A"),
            (.celadon, "青瓷", "Celadon", "#2F423D"),
            (.nightInk, "夜墨", "Night Ink", "#F2EEE4")
        ]
        var cardSettings: [AppSettings] = []
        for (theme, _, _, textHex) in themes {
            var s = base
            s.visualTheme = theme; s.followSystemAppearance = false
            s.classicalLayoutMode = .left; s.classicalCentered = true; s.minimalMode = false
            s.fontStyle = .kaiti; s.fontSize = 20; s.titleFontSize = 22
            s.width = 248; s.autoWidth = false; s.textColorHex = textHex
            cardSettings.append(s)
        }
        let cards = zip(themes, cardSettings).map { pair -> (DesktopPoemWindow, String, String) in
            (showcaseMakeCard(poem: chunxiao, settings: pair.1), pair.0.1, pair.0.2)
        }
        let colGap: CGFloat = 42
        let cardW = cards.map { $0.0.frame.width }.max() ?? 296
        let cardH = cards.map { $0.0.frame.height }.max() ?? 280
        let totalW = cardW * 3 + colGap * 2
        let rowTop: [CGFloat] = [34, 34 + cardH + 84]
        let canvas = NSSize(width: 1240, height: rowTop[1] + cardH + 86)
        let startX = (canvas.width - totalW) / 2
        var positions: [(CGFloat, CGFloat)] = []
        for idx in 0..<cards.count {
            let row = idx / 3, col = idx % 3
            let w = cards[idx].0.frame.width
            positions.append((startX + CGFloat(col) * (cardW + colGap) + (cardW - w) / 2, rowTop[row]))
        }
        runComposition(fileName: "02-six-themes.png", size: canvas, draw: { rect in
            showcaseGradient(rect, top: bgTop, bottom: bgBottom)
            for idx in 0..<cards.count {
                let x = positions[idx].0 + cards[idx].0.frame.width / 2
                let cardBottom = positions[idx].1 + cards[idx].0.frame.height
                showcaseCaption(main: cards[idx].1, sub: cards[idx].2, centerX: x, topFromTop: cardBottom + 14, canvasHeight: rect.height)
            }
        }, setup: { backdrop in
            for idx in 0..<cards.count {
                showcasePlace(cards[idx].0, x: positions[idx].0, topFromTop: positions[idx].1, backdrop: backdrop)
            }
            return cards.map { $0.0 }
        })
    } else { print("SHOWCASE FAIL missing 春晓"); failures += 1 }

    // 03 — Vertical layout (五言 / 七言)
    if let xiangsi = poem("cp-06e0e9a525c87a138457"),
       let fengqiao = poem("cp-abc75653eb7388b2dbdc"),
       let chunwang = poem("cp-05f908fd1de3a2d7c9f0") {
        var s1 = base; s1.visualTheme = .celadon; s1.classicalLayoutMode = .vertical; s1.fontStyle = .kaiti; s1.fontSize = 20; s1.titleFontSize = 22; s1.autoWidth = true; s1.minimalMode = false
        var s2 = base; s2.visualTheme = .nightInk; s2.classicalLayoutMode = .vertical; s2.fontStyle = .kaiti; s2.fontSize = 20; s2.titleFontSize = 22; s2.autoWidth = true; s2.minimalMode = false
        var s3 = base; s3.visualTheme = .warmPaper; s3.classicalLayoutMode = .vertical; s3.fontStyle = .kaiti; s3.fontSize = 19; s3.titleFontSize = 21; s3.autoWidth = true; s3.minimalMode = false
        let canvas = NSSize(width: 1200, height: 556)
        let centers: [CGFloat] = [210, 600, 990]
        let mains = ["五言绝句 · 王维《相思》", "七言绝句 · 张继《枫桥夜泊》", "五言律诗 · 杜甫《春望》"]
        let subs = ["Five-character quatrain · Wang Wei", "Seven-character quatrain · Zhang Ji", "Five-character regulated verse · Du Fu"]
        runComposition(fileName: "03-vertical-layout.png", size: canvas, draw: { rect in
            showcaseGradient(rect, top: bgTop, bottom: bgBottom)
            for i in 0..<3 { showcaseCaption(main: mains[i], sub: subs[i], centerX: centers[i], topFromTop: canvas.height - 64, canvasHeight: rect.height) }
        }, setup: { backdrop in
            let specs: [(NormalizedPoem, AppSettings, CGFloat)] = [(xiangsi, s1, centers[0]), (fengqiao, s2, centers[1]), (chunwang, s3, centers[2])]
            let areaCenterY: CGFloat = 220
            var visible: [NSWindow] = []
            for (p, s, cx) in specs {
                let card = showcaseMakeCard(poem: p, settings: s)
                let sz = card.frame.size
                let top = max(18, areaCenterY - sz.height / 2)
                showcasePlace(card, x: cx - sz.width / 2, topFromTop: top, backdrop: backdrop)
                visible.append(card)
            }
            return visible
        })
    } else { print("SHOWCASE FAIL missing vertical poems"); failures += 1 }

    // 04 — Library browser (new three-pane)
    func captureBrowser(fileName: String, main: String, sub: String, setupBrowser: (LibraryBrowserWindowController) -> Void) {
        let canvas = NSSize(width: 1160, height: 800)
        NSApp.setActivationPolicy(.regular)
        runComposition(fileName: fileName, size: canvas, draw: { rect in
            showcaseGradient(rect, top: bgTop, bottom: bgBottom)
            showcaseCaption(main: main, sub: sub, centerX: canvas.width / 2, topFromTop: canvas.height - 60, canvasHeight: rect.height)
        }, setup: { backdrop in
            let browser = LibraryBrowserWindowController(engine: engine)
            browser.present()
            browser.window?.setContentSize(NSSize(width: 960, height: 620))
            setupBrowser(browser)
            guard let bw = browser.window else { return [] }
            bw.setFrameOrigin(NSPoint(x: 0, y: 0))
            bw.contentView?.layoutSubtreeIfNeeded()
            let size = bw.frame.size
            showcasePlace(bw, x: (canvas.width - size.width) / 2, topFromTop: 38, backdrop: backdrop)
            NSApp.activate(ignoringOtherApps: true)
            bw.makeKeyAndOrderFront(nil)
            showcaseSpin(0.25)
            return [bw]
        })
        NSApp.setActivationPolicy(.accessory)
    }
    if let shuidiao = poem("cp-1b6796c031f5631892f6") {
        captureBrowser(
            fileName: "04-library-browser.png",
            main: "新版三栏诗库 · 分类 / 作者 / 全文搜索",
            sub: "Three-pane library browser · categories, authors, full-text search"
        ) { browser in
            browser.openAuthor("苏轼", selectPoemKey: shuidiao.key, activateApp: false)
        }
    } else { print("SHOWCASE FAIL missing 水调歌头"); failures += 1 }

    // 05 — Private excerpts
    captureBrowser(
        fileName: "05-private-excerpts.png",
        main: "私人诗摘 · 原样快照与出处",
        sub: "Private excerpts · verbatim snapshots with attribution"
    ) { browser in
        browser.selectSectionForTesting(.excerpts)
    }

    // 06 — Revisit excerpt
    if let featured = made.first(where: { $0.poemID == "foreign300-teasdale-59" }) ?? made.first {
        var s = base
        s.visualTheme = .celadon; s.classicalLayoutMode = .left; s.classicalCentered = false
        s.fontStyle = .kaiti; s.fontSize = 20; s.titleFontSize = 22; s.width = 400; s.autoWidth = false
        let canvas = NSSize(width: 900, height: 520)
        let display = ExcerptDisplayBuilder.poem(for: featured)
        runComposition(fileName: "06-revisit-excerpt.png", size: canvas, draw: { rect in
            showcaseGradient(rect, top: bgTop, bottom: bgBottom)
            showcaseCaption(main: "偶遇旧摘 · 摘句为视觉中心，出处克制退后", sub: "Revisit past excerpt · quote first, attribution quiet", centerX: canvas.width / 2, topFromTop: canvas.height - 62, canvasHeight: rect.height)
        }, setup: { backdrop in
            let card = showcaseMakeCard(poem: display, settings: s, pinNote: localized("偶遇旧摘"))
            let sz = card.frame.size
            let areaCenterY = (canvas.height - 76) / 2
            showcasePlace(card, x: (canvas.width - sz.width) / 2, topFromTop: max(22, areaCenterY - sz.height / 2), backdrop: backdrop)
            return [card]
        })
    }

    // 07 — Foreign parallel text
    if let twilight = poem("foreign300-teasdale-59") {
        var s = base
        s.visualTheme = .warmPaper; s.foreignDisplayMode = .bilingual; s.readingMode = "zh-first"; s.showTranslation = true
        s.fontStyle = .songti; s.fontSize = 16.5; s.titleFontSize = 19; s.width = 430; s.autoWidth = false; s.classicalLayoutMode = .left
        let canvas = NSSize(width: 980, height: 700)
        runComposition(fileName: "07-foreign-parallel.png", size: canvas, draw: { rect in
            showcaseGradient(rect, top: bgTop, bottom: bgBottom)
            showcaseCaption(main: "外文对照 · 中英逐行 / 仅译文 / 仅原文", sub: "Foreign poetry · line-by-line bilingual, translation-only or original-only", centerX: canvas.width / 2, topFromTop: canvas.height - 58, canvasHeight: rect.height)
        }, setup: { backdrop in
            let card = showcaseMakeCard(poem: twilight, settings: s)
            let sz = card.frame.size
            showcasePlace(card, x: (canvas.width - sz.width) / 2, topFromTop: max(26, (canvas.height - 80 - sz.height) / 2), backdrop: backdrop)
            return [card]
        })
    } else { print("SHOWCASE FAIL missing 暮色"); failures += 1 }

    engine.stop()
    if failures > 0 {
        print("SHOWCASE FAIL failures=\(failures)")
        return 1
    }
    print("SHOWCASE PASS dir=\(outputDir)")
    return 0
}
