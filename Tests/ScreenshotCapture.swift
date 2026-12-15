import AppKit
import QuartzCore
import Foundation

func captureViewRetina(_ view: NSView, scale: CGFloat = 2.0) -> NSImage? {
    view.layoutSubtreeIfNeeded()
    let bounds = view.bounds
    guard bounds.width > 10, bounds.height > 10 else { return nil }
    let pxW = max(1, Int(ceil(bounds.width * scale)))
    let pxH = max(1, Int(ceil(bounds.height * scale)))
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = bounds.size
    view.cacheDisplay(in: bounds, to: rep)
    let img = NSImage(size: bounds.size)
    img.addRepresentation(rep)
    return img
}

func makeRetinaCanvas(size: NSSize, scale: CGFloat = 2.0, draw: () -> Void) -> NSBitmapImageRep? {
    let pxW = max(1, Int(ceil(size.width * scale)))
    let pxH = max(1, Int(ceil(size.height * scale)))
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = size
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "PoementScreenshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

func renderFramedWindow(
    content: NSImage,
    title: String,
    padding: CGFloat = 36,
    bgTop: NSColor,
    bgBottom: NSColor
) -> NSBitmapImageRep? {
    let titleBarH: CGFloat = 28
    let winSize = NSSize(width: content.size.width, height: content.size.height + titleBarH)
    let canvasSize = NSSize(width: winSize.width + padding * 2, height: winSize.height + padding * 2)
    return makeRetinaCanvas(size: canvasSize) {
        let canvasRect = NSRect(origin: .zero, size: canvasSize)
        NSGradient(starting: bgBottom, ending: bgTop)?.draw(in: canvasRect, angle: 90)

        let winRect = NSRect(x: padding, y: padding, width: winSize.width, height: winSize.height)
        let winPath = NSBezierPath(roundedRect: winRect, xRadius: 10, yRadius: 10)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow.shadowBlurRadius = 22
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        winPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        winPath.addClip()

        let bodyRect = NSRect(x: winRect.minX, y: winRect.minY, width: winRect.width, height: content.size.height)
        content.draw(in: bodyRect, from: .zero, operation: .sourceOver, fraction: 1.0)

        let barRect = NSRect(x: winRect.minX, y: winRect.maxY - titleBarH, width: winRect.width, height: titleBarH)
        NSColor(srgbRed: 244/255.0, green: 243/255.0, blue: 239/255.0, alpha: 1.0).setFill()
        barRect.fill()

        NSColor.black.withAlphaComponent(0.08).setFill()
        NSRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: 1).fill()

        let dotColors: [NSColor] = [
            NSColor(srgbRed: 1.0, green: 95/255.0, blue: 86/255.0, alpha: 1.0),
            NSColor(srgbRed: 1.0, green: 189/255.0, blue: 46/255.0, alpha: 1.0),
            NSColor(srgbRed: 39/255.0, green: 201/255.0, blue: 63/255.0, alpha: 1.0)
        ]
        for (idx, c) in dotColors.enumerated() {
            let dotRect = NSRect(x: barRect.minX + 14 + CGFloat(idx) * 20, y: barRect.minY + 8, width: 12, height: 12)
            c.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            NSColor.black.withAlphaComponent(0.10).setStroke()
            let ring = NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.25, dy: 0.25))
            ring.lineWidth = 0.5
            ring.stroke()
        }

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 60/255.0, green: 58/255.0, blue: 54/255.0, alpha: 1.0)
        ]
        let tStr = NSAttributedString(string: title, attributes: titleAttrs)
        let tSize = tStr.size()
        tStr.draw(at: NSPoint(x: barRect.midX - tSize.width * 0.5, y: barRect.minY + (titleBarH - tSize.height) * 0.5))

        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.withAlphaComponent(0.10).setStroke()
        winPath.lineWidth = 0.75
        winPath.stroke()
    }
}

func runCaptureScreenshots(outputDir: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: .aqua)

    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
    } catch {
        print("CAPTURE FAIL: cannot create output directory: \(error)")
        return 1
    }

    var base = LibraryStore.loadSettings(seedOnly: true)
    base.followSystemAppearance = false
    base.enableFadeTransition = false
    base.pauseOnHoverOrScroll = false
    base.longPoemMode = .excerpt
    let engine = RotationEngine(settings: base, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)
    guard engine.warnings.isEmpty else {
        print("CAPTURE FAIL: library warnings=\(engine.warnings)")
        return 1
    }

    // 1. Desktop showcase: 3 real DesktopPoemWindow cards
    guard let vertPoem = engine.publicPoems.first(where: { $0.id == "cp-b7d9efc72c228f13c598" }),
          let ciPoem = engine.publicPoems.first(where: { $0.id == "cp-1993b35827ed1319430e" }),
          let enPoem = engine.publicPoems.first(where: { $0.id == "foreign300-teasdale-59" }) else {
        print("CAPTURE FAIL: missing showcase poems")
        return 1
    }

    var sLeft = base
    sLeft.visualTheme = .celadon
    sLeft.classicalLayoutMode = .vertical
    sLeft.minimalMode = true
    sLeft.fontStyle = .kaiti
    sLeft.fontSize = 19
    sLeft.titleFontSize = 21
    sLeft.autoWidth = true

    var sCenter = base
    sCenter.visualTheme = .nightInk
    sCenter.classicalLayoutMode = .left
    sCenter.minimalMode = false
    sCenter.fontStyle = .songti
    sCenter.fontSize = 18
    sCenter.titleFontSize = 20
    sCenter.width = 330
    sCenter.autoWidth = false

    var sRight = base
    sRight.visualTheme = .warmPaper
    sRight.foreignDisplayMode = .bilingual
    sRight.readingMode = "zh-first"
    sRight.showTranslation = true
    sRight.fontStyle = .kaiti
    sRight.fontSize = 15.5
    sRight.titleFontSize = 17.5
    sRight.width = 340
    sRight.autoWidth = false

    let specs: [(poem: NormalizedPoem, settings: AppSettings, fav: Bool, caption: String)] = [
        (vertPoem, sLeft, false, "传统竖排 · 青瓷 · 极简落款"),
        (ciPoem, sCenter, true, "宋词分片 · 夜墨深色"),
        (enPoem, sRight, false, "双语对照 · 素笺宣纸")
    ]

    var cards: [(image: NSImage, size: NSSize, caption: String)] = []
    var windowsToClose: [NSWindow] = []
    let maxCardH: CGFloat = 480
    for item in specs {
        let w = DesktopPoemWindow()
        w.render(poem: item.poem, isFavorite: item.fav, canGoPrevious: true, warnings: [], settings: item.settings, isNewPoem: true)
        w.orderFrontRegardless()
        w.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        guard let img = captureViewRetina(w.contentView!) else {
            print("CAPTURE FAIL: desktop card capture failed for \(item.poem.id)")
            return 1
        }
        let scale = img.size.height > maxCardH ? (maxCardH / img.size.height) : 1.0
        cards.append((img, NSSize(width: floor(img.size.width * scale), height: floor(img.size.height * scale)), item.caption))
        windowsToClose.append(w)
    }

    let gap: CGFloat = 28
    let padX: CGFloat = 44
    let padTop: CGFloat = 42
    let padBottom: CGFloat = 54
    let totalCardsW = cards.reduce(0) { $0 + $1.size.width } + gap * CGFloat(max(0, cards.count - 1))
    let maxDrawnH = cards.map(\.size.height).max() ?? 420
    let showcaseSize = NSSize(width: max(1120, totalCardsW + padX * 2), height: maxDrawnH + padTop + padBottom)

    let showcaseRep = makeRetinaCanvas(size: showcaseSize) {
        let rect = NSRect(origin: .zero, size: showcaseSize)
        NSGradient(
            starting: NSColor(srgbRed: 223/255.0, green: 220/255.0, blue: 210/255.0, alpha: 1.0),
            ending: NSColor(srgbRed: 238/255.0, green: 236/255.0, blue: 228/255.0, alpha: 1.0)
        )?.draw(in: rect, angle: 90)

        let wash1 = NSGradient(colors: [
            NSColor(srgbRed: 205/255.0, green: 219/255.0, blue: 214/255.0, alpha: 0.45),
            NSColor(srgbRed: 205/255.0, green: 219/255.0, blue: 214/255.0, alpha: 0.0)
        ])
        wash1?.draw(fromCenter: NSPoint(x: showcaseSize.width * 0.2, y: showcaseSize.height * 0.72), radius: 0, toCenter: NSPoint(x: showcaseSize.width * 0.2, y: showcaseSize.height * 0.72), radius: 340, options: [])

        let wash2 = NSGradient(colors: [
            NSColor(srgbRed: 229/255.0, green: 219/255.0, blue: 199/255.0, alpha: 0.42),
            NSColor(srgbRed: 229/255.0, green: 219/255.0, blue: 199/255.0, alpha: 0.0)
        ])
        wash2?.draw(fromCenter: NSPoint(x: showcaseSize.width * 0.82, y: showcaseSize.height * 0.35), radius: 0, toCenter: NSPoint(x: showcaseSize.width * 0.82, y: showcaseSize.height * 0.35), radius: 320, options: [])

        var cursorX = (showcaseSize.width - totalCardsW) * 0.5
        let cardsMidY = padBottom + maxDrawnH * 0.5
        let captionAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 86/255.0, green: 84/255.0, blue: 78/255.0, alpha: 1.0)
        ]

        for c in cards {
            let drawRect = NSRect(x: cursorX, y: floor(cardsMidY - c.size.height * 0.5), width: c.size.width, height: c.size.height)
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.20)
            sh.shadowBlurRadius = 20
            sh.shadowOffset = NSSize(width: 0, height: -8)
            sh.set()
            c.image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()

            let cap = NSAttributedString(string: c.caption, attributes: captionAttrs)
            let capSize = cap.size()
            cap.draw(at: NSPoint(x: drawRect.midX - capSize.width * 0.5, y: 20))
            cursorX += c.size.width + gap
        }
    }
    if let showcaseRep {
        try? savePNG(showcaseRep, to: outURL.appendingPathComponent("desktop-showcase.png"))
    }
    for w in windowsToClose { w.close() }

    // 2. Library browser window
    let browser = LibraryBrowserWindowController(engine: engine)
    if let bw = browser.window {
        bw.setContentSize(NSSize(width: 960, height: 620))
        func flattenSourceLists(in view: NSView) {
            if let tv = view as? NSTableView, tv.style == .sourceList {
                tv.style = .inset
                tv.backgroundColor = NSColor(srgbRed: 245/255.0, green: 245/255.0, blue: 243/255.0, alpha: 1.0)
                tv.enclosingScrollView?.drawsBackground = true
                tv.enclosingScrollView?.backgroundColor = NSColor(srgbRed: 245/255.0, green: 245/255.0, blue: 243/255.0, alpha: 1.0)
            }
            for sub in view.subviews { flattenSourceLists(in: sub) }
        }
        if let rootView = bw.contentView {
            flattenSourceLists(in: rootView)
        }
        browser.openAuthor("苏轼", selectPoemKey: "public:cp-1b6796c031f5631892f6", activateApp: false)
        bw.orderFrontRegardless()
        bw.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        if let bImg = captureViewRetina(bw.contentView!),
           let framed = renderFramedWindow(
               content: bImg,
               title: "诗库浏览 · Poement",
               bgTop: NSColor(srgbRed: 235/255.0, green: 237/255.0, blue: 234/255.0, alpha: 1.0),
               bgBottom: NSColor(srgbRed: 221/255.0, green: 225/255.0, blue: 221/255.0, alpha: 1.0)
           ) {
            try? savePNG(framed, to: outURL.appendingPathComponent("library-browser.png"))
        }
        bw.close()
    }

    // 3. Batch import preview window (100% public-domain sample)
    let sampleText = """
    《鸟鸣涧》[唐] 王维
    人闲桂花落，夜静春山空。
    月出惊山鸟，时鸣春涧中。

    ---

    《暮江吟》[唐] 白居易
    一道残阳铺水中，半江瑟瑟半江红。
    可怜九月初三夜，露似真珠月似弓。

    ---

    《静夜思》[唐] 李白
    床前明月光，疑是地上霜。
    举头望明月，低头思故乡。

    ---

    《静夜思》[唐] 李白
    床前明月光，疑是地上霜。
    举头望山月，低头思故乡。

    ---

    《鸟鸣涧》[唐] 王维
    人闲桂花落，夜静春山空。
    月出惊山鸟，时鸣春涧中。
    """
    let drafts = PoemImporter.parse(text: sampleText, sourceName: "精选诗词.txt")
    let importPanel = ImportPreviewWindow()
    importPanel.present(drafts: drafts, sourceName: "精选诗词.txt", warnings: [], activateApp: false) {
        engine.publicPoems
    }
    importPanel.selectRowForTesting(3)
    importPanel.orderFrontRegardless()
    importPanel.displayIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    if let iImg = captureViewRetina(importPanel.contentView!),
       let framed = renderFramedWindow(
           content: iImg,
           title: "导入诗歌 · Poement",
           bgTop: NSColor(srgbRed: 239/255.0, green: 236/255.0, blue: 228/255.0, alpha: 1.0),
           bgBottom: NSColor(srgbRed: 226/255.0, green: 221/255.0, blue: 211/255.0, alpha: 1.0)
       ) {
        try? savePNG(framed, to: outURL.appendingPathComponent("import-preview.png"))
    }
    importPanel.close()

    print("SCREENSHOTS CAPTURED in \(outURL.path)")
    return 0
}

private func renderExcerptCard(card: NSImage, caption: String, outputSize: NSSize) -> NSBitmapImageRep? {
    makeRetinaCanvas(size: outputSize) {
        let rect = NSRect(origin: .zero, size: outputSize)
        NSGradient(
            starting: NSColor(srgbRed: 222/255.0, green: 221/255.0, blue: 213/255.0, alpha: 1.0),
            ending: NSColor(srgbRed: 238/255.0, green: 236/255.0, blue: 228/255.0, alpha: 1.0)
        )?.draw(in: rect, angle: 90)
        let wash = NSGradient(colors: [
            NSColor(srgbRed: 205/255.0, green: 219/255.0, blue: 214/255.0, alpha: 0.42),
            NSColor(srgbRed: 205/255.0, green: 219/255.0, blue: 214/255.0, alpha: 0.0)
        ])
        wash?.draw(fromCenter: NSPoint(x: outputSize.width * 0.25, y: outputSize.height * 0.7), radius: 0, toCenter: NSPoint(x: outputSize.width * 0.25, y: outputSize.height * 0.7), radius: 360, options: [])
        let maxH = outputSize.height - 110
        let scale = card.size.height > maxH ? maxH / card.size.height : 1.0
        let drawSize = NSSize(width: floor(card.size.width * scale), height: floor(card.size.height * scale))
        let drawRect = NSRect(
            x: (outputSize.width - drawSize.width) * 0.5,
            y: 60 + (maxH - drawSize.height) * 0.5,
            width: drawSize.width,
            height: drawSize.height
        )
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.20)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        card.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 86/255.0, green: 84/255.0, blue: 78/255.0, alpha: 1.0)
        ]
        let text = NSAttributedString(string: caption, attributes: attrs)
        let size = text.size()
        text.draw(at: NSPoint(x: (outputSize.width - size.width) * 0.5, y: 22))
    }
}

private func renderVerticalComposedCard(
    verticalImage: NSImage,
    cardSize: NSSize,
    caption: String
) -> NSBitmapImageRep? {
    let outputSize = NSSize(width: max(620, cardSize.width + 180), height: max(460, cardSize.height + 160))
    return makeRetinaCanvas(size: outputSize) {
        let rect = NSRect(origin: .zero, size: outputSize)
        NSGradient(
            starting: NSColor(srgbRed: 224/255.0, green: 222/255.0, blue: 214/255.0, alpha: 1.0),
            ending: NSColor(srgbRed: 239/255.0, green: 237/255.0, blue: 230/255.0, alpha: 1.0)
        )?.draw(in: rect, angle: 90)

        let cardRect = NSRect(
            x: (outputSize.width - cardSize.width) * 0.5,
            y: 54 + (outputSize.height - 110 - cardSize.height) * 0.5,
            width: cardSize.width,
            height: cardSize.height
        )
        let path = NSBezierPath(roundedRect: cardRect, xRadius: 16, yRadius: 16)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 22
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        NSColor(srgbRed: 220/255.0, green: 232/255.0, blue: 227/255.0, alpha: 1.0).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(srgbRed: 191/255.0, green: 211/255.0, blue: 203/255.0, alpha: 0.85).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        let eyebrowAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 52/255.0, green: 75/255.0, blue: 69/255.0, alpha: 0.86),
            .kern: 3.2
        ]
        NSAttributedString(string: localized("片刻 · 诗"), attributes: eyebrowAttrs)
            .draw(at: NSPoint(x: cardRect.minX + 24, y: cardRect.maxY - 24 - 14))

        let verticalRect = NSRect(
            x: cardRect.minX + 24,
            y: cardRect.minY + 24,
            width: verticalImage.size.width,
            height: verticalImage.size.height
        )
        verticalImage.draw(in: verticalRect, from: .zero, operation: .sourceOver, fraction: 1.0)

        let captionAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 86/255.0, green: 84/255.0, blue: 78/255.0, alpha: 1.0)
        ]
        let cap = NSAttributedString(string: caption, attributes: captionAttrs)
        let capSize = cap.size()
        cap.draw(at: NSPoint(x: (outputSize.width - capSize.width) * 0.5, y: 22))
    }
}

func runCaptureVerticalMetrics(outputDir: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: .aqua)

    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
    } catch {
        print("CAPTURE-VERTICAL FAIL: \(error)")
        return 1
    }

    if let raw = ProcessInfo.processInfo.environment["POEMENT_VERTICAL_SHIFT"],
       let value = Double(raw) {
        VerticalPoemLayout.contentDownshiftOverride = CGFloat(value)
    }

    var settings = LibraryStore.loadSettings(seedOnly: true)
    settings.visualTheme = .celadon
    settings.classicalLayoutMode = .vertical
    settings.fontStyle = .kaiti
    settings.fontSize = 20
    settings.titleFontSize = 22
    settings.minimalMode = false
    settings.showHoverControls = false
    settings.followSystemAppearance = false
    settings.enableFadeTransition = false
    settings.pauseOnHoverOrScroll = false
    settings.autoWidth = true
    settings.longPoemMode = .scroll

    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)
    guard engine.warnings.isEmpty else {
        print("CAPTURE-VERTICAL FAIL: warnings=\(engine.warnings)")
        return 1
    }

    let specs: [(id: String, label: String)] = [
        ("cp-06e0e9a525c87a138457", "相思-五言绝句"),
        ("cp-abc75653eb7388b2dbdc", "枫桥夜泊-七言绝句"),
        ("cp-05f908fd1de3a2d7c9f0", "春望-五言律诗")
    ]

    var window: DesktopPoemWindow?
    for spec in specs {
        guard let poem = engine.publicPoems.first(where: { $0.id == spec.id }) else {
            print("CAPTURE-VERTICAL FAIL: missing poem \(spec.id)")
            return 1
        }
        let card = DesktopPoemWindow()
        card.render(
            poem: poem,
            isFavorite: false,
            canGoPrevious: true,
            warnings: [],
            settings: settings,
            isNewPoem: true
        )
        card.orderFrontRegardless()
        card.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        guard card.isVerticalLayoutActive,
              let verticalView = card.testingVerticalView,
              let frame = card.testingVerticalViewFrame,
              let cardImage = captureViewRetina(card.contentView!),
              let cardRep = cardImage.representations.first as? NSBitmapImageRep,
              let textImage = captureViewRetina(verticalView),
              let textRep = textImage.representations.first as? NSBitmapImageRep,
              let data = textRep.bitmapData else {
            print("CAPTURE-VERTICAL FAIL: render/capture failed for \(spec.label)")
            return 1
        }
        // The layer-backed card container can be captured rotated by
        // cacheDisplay when many flipped/non-flipped subviews are composited.
        // Use the actual VerticalPoemView render (upright) on the same celadon
        // card geometry for a faithful, deterministic comparison image.
        if let composed = renderVerticalComposedCard(
            verticalImage: textImage,
            cardSize: cardImage.size,
            caption: "\(spec.label) · 青瓷 · 楷体 · 正文 20 · 标题 22"
        ) {
            try? savePNG(composed, to: outURL.appendingPathComponent("\(spec.label).png"))
        }
        try? savePNG(cardRep, to: outURL.appendingPathComponent("window-\(spec.label).png"))

        let scale = CGFloat(textRep.pixelsWide) / max(1, verticalView.bounds.width)
        let xStart = min(textRep.pixelsWide - 1, max(0, Int(40 * scale)))
        var firstRow = -1
        var lastRow = -1
        for y in 0..<textRep.pixelsHigh {
            var found = false
            for x in xStart..<textRep.pixelsWide {
                let idx = y * textRep.bytesPerRow + x * 4
                if data[idx + 3] > 20 {
                    found = true
                    break
                }
            }
            if found { firstRow = y; break }
        }
        for y in stride(from: textRep.pixelsHigh - 1, through: 0, by: -1) {
            var found = false
            for x in xStart..<textRep.pixelsWide {
                let idx = y * textRep.bytesPerRow + x * 4
                if data[idx + 3] > 20 {
                    found = true
                    break
                }
            }
            if found { lastRow = y; break }
        }
        guard firstRow >= 0, lastRow >= 0 else {
            print("CAPTURE-VERTICAL FAIL: no ink for \(spec.label)")
            return 1
        }
        let inkTop = CGFloat(firstRow) / scale
        let inkBottom = CGFloat(lastRow) / scale
        let cardHeight = card.contentView?.bounds.height ?? cardImage.size.height
        let topMargin = (cardHeight - frame.maxY) + inkTop
        let bottomMargin = frame.minY + (verticalView.bounds.height - inkBottom)
        let ratio = bottomMargin > 0 ? topMargin / bottomMargin : 0
        print(String(
            format: "VERTICAL %@ card=%.1fx%.1f view=%.1fx%.1f top=%.1f bottom=%.1f ratio=%.2f",
            spec.label,
            cardImage.size.width,
            cardImage.size.height,
            verticalView.bounds.width,
            verticalView.bounds.height,
            topMargin,
            bottomMargin,
            ratio
        ))
        card.close()
        window = card
    }
    _ = window

    print("CAPTURE-VERTICAL PASS -> \(outURL.path)")
    return 0
}

func runCaptureExcerptScreenshots(outputDir: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: .aqua)

    let fm = FileManager.default
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-excerpt-shots-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
    }
    do {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let src = URL(fileURLWithPath: "data/public-poems.json")
        try fm.copyItem(at: src, to: tmp.appendingPathComponent("public-poems.json"))
        try "[]\n".data(using: .utf8)!.write(to: tmp.appendingPathComponent("my-poems.json"), options: .atomic)
        try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
    } catch {
        print("CAPTURE-EXCERPT FAIL: \(error)")
        return 1
    }
    LibraryStore.libraryDirectoryOverride = tmp
    LibraryStore.appSupportDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = nil

    var settings = LibraryStore.loadSettings(seedOnly: true)
    settings.seasonalSelection = false
    settings.followSystemAppearance = false
    settings.enableFadeTransition = false
    settings.pauseOnHoverOrScroll = false
    settings.longPoemMode = .scroll
    let engine = RotationEngine(settings: settings, libraryDir: tmp, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)
    guard engine.warnings.isEmpty else {
        print("CAPTURE-EXCERPT FAIL: warnings=\(engine.warnings)")
        return 1
    }
    let base = Date(timeIntervalSince1970: 1_797_000_000)
    let picks: [(id: String, text: String)] = [
        ("cp-qsc-88ee2683fc8b53eb", "与一口、管教𡱰磨。"),
        ("dickinson-hope", "“Hope” is the thing with feathers —"),
        ("foreign300-teasdale-59", "贞洁的白色晚星，"),
        ("cp-a1001b0479cf86dc7342", "妆罢低声问夫壻，"),
        ("li-bai-jing-ye-si", "床前明月光")
    ]
    var made: [PoemExcerpt] = []
    for item in picks {
        guard let poem = engine.publicPoems.first(where: { $0.id == item.id }) else { continue }
        if case .success(let excerpt) = engine.addExcerpt(
            poem: poem,
            selectedText: item.text,
            textType: .unknown,
            settings: settings,
            now: base
        ) {
            made.append(excerpt)
        }
    }
    guard let featured = made.first else {
        print("CAPTURE-EXCERPT FAIL: no excerpts created")
        return 1
    }

    // 1. Library browser with the private excerpts section selected.
    let browser = LibraryBrowserWindowController(engine: engine)
    browser.present()
    browser.selectSectionForTesting(.excerpts)
    if let bw = browser.window {
        bw.setContentSize(NSSize(width: 960, height: 620))
        if let rootView = bw.contentView {
            func flattenSourceLists(in view: NSView) {
                if let tv = view as? NSTableView, tv.style == .sourceList {
                    tv.style = .inset
                    tv.backgroundColor = NSColor(srgbRed: 245/255.0, green: 245/255.0, blue: 243/255.0, alpha: 1.0)
                    tv.enclosingScrollView?.drawsBackground = true
                    tv.enclosingScrollView?.backgroundColor = NSColor(srgbRed: 245/255.0, green: 245/255.0, blue: 243/255.0, alpha: 1.0)
                }
                for sub in view.subviews { flattenSourceLists(in: sub) }
            }
            flattenSourceLists(in: rootView)
        }
        bw.orderFrontRegardless()
        bw.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        if let img = captureViewRetina(bw.contentView!),
           let framed = renderFramedWindow(
               content: img,
               title: "私人诗摘 · Poement",
               bgTop: NSColor(srgbRed: 235/255.0, green: 237/255.0, blue: 234/255.0, alpha: 1.0),
               bgBottom: NSColor(srgbRed: 221/255.0, green: 225/255.0, blue: 221/255.0, alpha: 1.0)
           ) {
            try? savePNG(framed, to: outURL.appendingPathComponent("private-excerpts.png"))
        }
        bw.close()
    }

    // 2. Desktop card showing an old excerpt as "偶遇旧摘".
    var cardSettings = settings
    cardSettings.visualTheme = .celadon
    cardSettings.fontStyle = .kaiti
    cardSettings.fontSize = 20
    cardSettings.titleFontSize = 22
    cardSettings.width = 360
    cardSettings.autoWidth = false
    cardSettings.minimalMode = false
    let card = DesktopPoemWindow()
    let displayPoem = ExcerptDisplayBuilder.poem(for: featured)
    card.render(
        poem: displayPoem,
        isFavorite: false,
        canGoPrevious: true,
        warnings: [],
        settings: cardSettings,
        isNewPoem: true,
        pinNote: localized("偶遇旧摘")
    )
    card.orderFrontRegardless()
    card.displayIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    if let cardImage = captureViewRetina(card.contentView!) {
        let canvasSize = NSSize(width: max(620, cardImage.size.width + 140), height: max(420, cardImage.size.height + 140))
        if let composed = renderExcerptCard(card: cardImage, caption: "偶遇旧摘 · 青瓷 · 楷体 · 正文 20 · 标题 22", outputSize: canvasSize) {
            try? savePNG(composed, to: outURL.appendingPathComponent("desktop-excerpt.png"))
        }
    }
    card.close()

    // Keep the excerpt store in the temp directory; never write into data/.
    print("CAPTURE-EXCERPT PASS")
    print("private-excerpts.png / desktop-excerpt.png -> \(outURL.path)")
    return 0
}

