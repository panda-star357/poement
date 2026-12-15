import AppKit
import CoreGraphics
import Darwin
import Foundation
import Vision

// MARK: - Full reader real-window rendering diagnostics & regression

private func readerLog(_ message: String) {
    print("READER-UI \(message)")
    fflush(stdout)
}

func readerSessionIsLocked() -> Bool {
    let screen = NSScreen.screens.first?.frame ?? .zero
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in info {
        let owner = w[kCGWindowOwnerName as String] as? String ?? ""
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let width = bounds["Width"] as? Double ?? 0
        let height = bounds["Height"] as? Double ?? 0
        if owner == "loginwindow" && layer >= 2000 && width >= screen.width && height >= screen.height {
            return true
        }
    }
    return false
}

private func readerPixelStats(_ rep: NSBitmapImageRep) -> (width: Int, height: Int, nonBackground: Int, distinct: Int, opaque: Int) {
    let w = rep.pixelsWide, h = rep.pixelsHigh
    guard w > 0, h > 0 else { return (w, h, 0, 0, 0) }
    let bg = rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)
    func same(_ a: NSColor?, _ b: NSColor?) -> Bool {
        guard let a = a?.usingColorSpace(.sRGB), let b = b?.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.04
            && abs(a.greenComponent - b.greenComponent) < 0.04
            && abs(a.blueComponent - b.blueComponent) < 0.04
    }
    var nonBg = 0, distinct = 0, opaque = 0
    var samples: [String: Int] = [:]
    for y in stride(from: 0, to: h, by: 2) {
        for x in stride(from: 0, to: w, by: 2) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if c.alphaComponent > 0.5 { opaque += 1 }
            if !same(c, bg) {
                nonBg += 1
                let key = "\(Int(c.redComponent * 12))-\(Int(c.greenComponent * 12))-\(Int(c.blueComponent * 12))"
                samples[key, default: 0] += 1
            }
        }
    }
    distinct = samples.count
    return (w, h, nonBg, distinct, opaque)
}

private func readerBodyCrop(window: NSWindow, documentView: NSView, scrollView: NSScrollView) -> NSBitmapImageRep? {
    guard let full = uiCaptureWindowImage(window), let cg = full.cgImage else { return nil }
    let scale = CGFloat(full.pixelsWide) / max(1, window.frame.width)
    let scrollInWindow = scrollView.convert(scrollView.bounds, to: nil)
    // Convert to screen coordinates (bottom-left origin) then to window-capture image coordinates (top-left origin).
    let screenRect = window.convertToScreen(scrollInWindow)
    let cropRect = CGRect(
        x: floor((screenRect.minX - window.frame.minX) * scale),
        y: floor((window.frame.maxY - screenRect.maxY) * scale),
        width: ceil(screenRect.width * scale),
        height: ceil(screenRect.height * scale)
    ).integral
    guard cropRect.width > 4, cropRect.height > 4, let cropped = cg.cropping(to: cropRect) else { return nil }
    return NSBitmapImageRep(cgImage: cropped)
}

func readerOCR(_ rep: NSBitmapImageRep) -> String {
    guard let cg = rep.cgImage else { return "" }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    do {
        try handler.perform([request])
    } catch {
        return ""
    }
    let observations = request.results ?? []
    return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
}

private func readerAllSubviews(_ view: NSView) -> [NSView] {
    var out: [NSView] = [view]
    for sub in view.subviews { out.append(contentsOf: readerAllSubviews(sub)) }
    return out
}

func runReaderRenderTest(outputDir: String, interactive: Bool = false) -> Int32 {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let env = ProcessInfo.processInfo.environment
    let app = NSApplication.shared
    app.setActivationPolicy(env["POEMENT_READER_POLICY"] == "accessory" ? .accessory : .regular)
    let outURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

    let libDir = LibraryStore.resolveLibraryDirectory()
    guard let publicData = try? Data(contentsOf: libDir.appendingPathComponent("public-poems.json")),
          let poems = try? LibraryStore.loadLibrary(from: libDir.appendingPathComponent("public-poems.json"), origin: .publicLib) else {
        print("READER-UI FAIL: cannot load isolated fixture library at \(libDir.path)")
        return 1
    }
    _ = publicData
    guard let chunyuan = poems.first(where: { $0.id == "cp-26d573765f9527e5c72b" }),
          let flower = poems.first(where: { $0.id == "foreign300-frost-13" }) else {
        print("READER-UI FAIL: official poems 春怨 / 采花 missing in fixture")
        return 1
    }

    let appearanceName = env["POEMENT_READER_APPEARANCE"] ?? "dark"
    let appearance = NSAppearance(named: appearanceName == "light" ? .aqua : .darkAqua)!
    app.appearance = appearance
    let sessionLocked = readerSessionIsLocked()
    if sessionLocked {
        readerLog("SESSION-LOCKED real window capture/OCR unavailable; running structural frame/layout checks only")
    }
    let scrollerMode = env["POEMENT_READER_SCROLLER_STYLE"] ?? "system"
    func applyScrollerStyle(_ scroll: NSScrollView) {
        switch scrollerMode {
        case "legacy": scroll.scrollerStyle = .legacy
        case "overlay": scroll.scrollerStyle = .overlay
        default: break
        }
    }

    var failures = 0
    var casesRun = 0
    let combinations: [(name: String, poem: NormalizedPoem, settings: AppSettings, expected: [String])] = {
        var out: [(String, NormalizedPoem, AppSettings, [String])] = []
        func makeSettings(_ theme: VisualTheme, _ font: FontStyle, _ size: Double) -> AppSettings {
            var s = AppSettings()
            s.visualTheme = theme
            s.followSystemAppearance = false
            s.fontStyle = font
            s.fontSize = size
            s.titleFontSize = size + 2
            s.importedFontName = nil
            s.paused = true
            s.longPoemMode = .scroll
            s.foreignDisplayMode = .bilingual
            s.readingMode = "zh-first"
            s.showTranslation = true
            return s
        }
        let themes: [VisualTheme] = appearanceName == "light" ? [.warmPaper, .moonWhite, .celadon, .frostedGlass] : [.frostedGlass, .nightInk, .transparent]
        for theme in themes {
            for font in [FontStyle.kaiti, .songti] {
                for size in [20.0, 22.0] {
                    let suffix = "\(theme.rawValue)-\(font.rawValue)-\(Int(size))"
                    out.append(("short-\(suffix)", chunyuan, makeSettings(theme, font, size), ["打起黄莺儿"]))
                    out.append(("long-\(suffix)", flower, makeSettings(theme, font, size), ["清晨我离开你", "you in the morning"]))
                }
            }
        }
        return out
    }()

    var panel: FullPoemReaderPanel? = nil
    for item in combinations {
        autoreleasepool {
            let p: FullPoemReaderPanel
            if let existing = panel {
                p = existing
            } else {
                p = FullPoemReaderPanel()
                panel = p
            }
            applyScrollerStyle(p.testingScrollView)
            p.showPoem(item.poem, isFavorite: false, settings: item.settings, activateApp: true)
            p.orderFrontRegardless()
            p.makeKey()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            p.contentView?.layoutSubtreeIfNeeded()
            p.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))

            let scroll = p.testingScrollView
            let tv = p.testingTextView
            let clip = scroll.contentView
            let layout = tv.layoutManager
            let container = tv.textContainer
            let glyphRange = layout?.glyphRange(for: container!)
            let used = layout?.usedRect(for: container!)
            let visible = tv.visibleRect
            let panelFrame = p.frame
            let scrollFrame = scroll.frame
            let tvFrame = tv.frame
            let clipBounds = clip.bounds
            let docRect = clip.documentRect
            let path = outURL.appendingPathComponent("\(item.name)-\(appearanceName).png")
            var cropRep: NSBitmapImageRep? = nil
            if !sessionLocked {
                if let full = uiCaptureWindowImage(p) {
                    try? savePNG(full, to: path)
                    cropRep = readerBodyCrop(window: p, documentView: tv, scrollView: scroll)
                    if let crop = cropRep {
                        try? savePNG(crop, to: outURL.appendingPathComponent("\(item.name)-\(appearanceName)-body.png"))
                    }
                }
            }
            let cropStats = cropRep.map(readerPixelStats) ?? (width: 0, height: 0, nonBackground: 0, distinct: 0, opaque: 0)
            let ocr = cropRep.map(readerOCR) ?? ""
            func normalized(_ s: String) -> String {
                s.lowercased().components(separatedBy: .whitespacesAndNewlines).joined()
            }
            let ocrNorm = normalized(ocr)
            let ocrOK = sessionLocked || item.expected.allSatisfy { ocrNorm.contains(normalized($0)) }
            let layoutOK = !(glyphRange?.length ?? 0 == 0)
            let containerWidth = container?.containerSize.width ?? -1
            let frameOK = tvFrame.width > 120 && tvFrame.height > 30 && clipBounds.width > 120 && clipBounds.height > 30 && scrollFrame.width > 120 && scrollFrame.height > 30 && containerWidth > 100 && abs(tvFrame.width - scroll.contentSize.width) < 2 && tvFrame.width <= clipBounds.width + 1
            let textOK = (tv.string as NSString).contains(item.expected.first ?? "")
            let cropOK = sessionLocked || (cropStats.nonBackground > 20 && cropStats.distinct > 4)
            let originOK = clip.bounds.minY == 0
            let ok = frameOK && layoutOK && textOK && cropOK && ocrOK && originOK
            if !ok { failures += 1 }
            casesRun += 1
            readerLog("case=\(item.name) appearance=\(appearanceName) ok=\(ok) capture=\(sessionLocked ? "blocked-locked" : "real-window") panel=\(Int(panelFrame.width))x\(Int(panelFrame.height)) scroll=\(String(format: "%.1f", scrollFrame.width))x\(String(format: "%.1f", scrollFrame.height)) clip=\(String(format: "%.1f", clipBounds.width))x\(String(format: "%.1f", clipBounds.height)) docRect=\(String(format: "%.1f", docRect.width))x\(String(format: "%.1f", docRect.height)) tvFrame=\(String(format: "%.1f", tvFrame.width))x\(String(format: "%.1f", tvFrame.height)) tvBounds=\(String(format: "%.1f", tv.bounds.width))x\(String(format: "%.1f", tv.bounds.height)) visible=\(String(format: "%.1f", visible.width))x\(String(format: "%.1f", visible.height)) container=\(String(format: "%.1f", containerWidth))x\(String(format: "%.1f", container?.containerSize.height ?? -1)) glyphs=\(glyphRange?.length ?? -1) used=\(String(format: "%.1f", used?.width ?? -1))x\(String(format: "%.1f", used?.height ?? -1)) textLen=\(tv.string.count) textOK=\(textOK) cropNonBg=\(cropStats.nonBackground) cropDistinct=\(cropStats.distinct) cropSize=\(cropStats.width)x\(cropStats.height) originY=\(String(format: "%.1f", clip.bounds.minY)) ocrOK=\(ocrOK) ocr=[\(ocr.prefix(160))]")
        }
    }

    // Reopen / repeated open and long-poem scroll reset checks using one panel instance.
    if let p = panel {
        let longSettings = combinations.first(where: { $0.name.hasPrefix("long-") })?.settings ?? AppSettings()
        applyScrollerStyle(p.testingScrollView)
        p.showPoem(flower, isFavorite: false, settings: longSettings, activateApp: true)
        p.orderFrontRegardless()
        p.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        p.contentView?.layoutSubtreeIfNeeded()
        let scroll = p.testingScrollView
        let docH = p.testingTextView.frame.height
        let clipH = scroll.contentView.bounds.height
        let maxY = max(0, docH - clipH)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        scroll.reflectScrolledClipView(scroll.contentView)
        let scrolledY = scroll.contentView.bounds.minY
        p.showPoem(flower, isFavorite: false, settings: longSettings, activateApp: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let afterReopen = scroll.contentView.bounds.minY
        // Resize panel wider/narrower; body must reflow with a positive width.
        let oldFrame = p.frame
        p.setFrame(NSRect(x: oldFrame.origin.x, y: oldFrame.origin.y, width: 700, height: 560), display: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        p.contentView?.layoutSubtreeIfNeeded()
        let resizedTV = p.testingTextView.frame
        let resizedClip = scroll.contentView.bounds
        let resizedOK = resizedTV.width > 120 && abs(resizedTV.width - scroll.contentSize.width) < 2 && resizedTV.width <= resizedClip.width + 1 && resizedTV.height > resizedClip.height
        let reopenOK = scrolledY > 0 && afterReopen == 0
        readerLog("REOPEN-SCROLL scrolledY=\(Int(scrolledY)) afterReopen=\(Int(afterReopen)) reopenOK=\(reopenOK) resizedTV=\(String(format: "%.1f", resizedTV.width))x\(String(format: "%.1f", resizedTV.height)) resizedClip=\(String(format: "%.1f", resizedClip.width))x\(String(format: "%.1f", resizedClip.height)) resizedOK=\(resizedOK)")
        if !reopenOK || !resizedOK { failures += 1 }
    }

    // Close the floating reader panel before exercising the browser so its
    // window never overlaps or occludes the browser's reader body capture.
    panel?.close()
    panel = nil
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))

    // ---------- Library browser reader body: separate crop + OCR checks ----------
    var browserSettings = AppSettings()
    browserSettings.visualTheme = .warmPaper
    browserSettings.followSystemAppearance = false
    browserSettings.fontStyle = .kaiti
    browserSettings.fontSize = 20
    browserSettings.titleFontSize = 22
    browserSettings.paused = true
    browserSettings.longPoemMode = .scroll
    browserSettings.foreignDisplayMode = .bilingual
    browserSettings.readingMode = "zh-first"
    browserSettings.showTranslation = true
    browserSettings.autoWidth = false
    browserSettings.width = 360
    let browserEngine = RotationEngine(settings: browserSettings, libraryDir: libDir, persistChanges: false)
    browserEngine.reloadLibraries(advanceIfNeeded: false)
    let browser = LibraryBrowserWindowController(engine: browserEngine)
    browser.present()
    browser.window?.setContentSize(NSSize(width: 1040, height: 660))
    browser.window?.orderFrontRegardless()
    browser.window?.makeKey()
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    browser.window?.contentView?.layoutSubtreeIfNeeded()

    func checkBrowserReader(_ label: String, poem: NormalizedPoem, search: String, expected: [String], expectLong: Bool) {
        browser.selectSectionForTesting(.all, search: search)
        browser.testingSelectPoemKeys([poem.key])
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        browser.window?.contentView?.layoutSubtreeIfNeeded()
        browser.window?.displayIfNeeded()
        let scroll = browser.testingReaderScrollView
        let tv = browser.testingReaderTextView
        applyScrollerStyle(scroll)
        (tv as? ExcerptTextView)?.layoutReaderDocument(in: scroll, scroll: .top)
        NSApp.activate(ignoringOtherApps: true)
        browser.window?.orderFrontRegardless()
        browser.window?.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let clip = scroll.contentView
        let framesOK = scroll.autohidesScrollers && scroll.hasVerticalScroller && tv.frame.width > 120 && abs(tv.frame.width - scroll.contentSize.width) < 2 && tv.frame.width <= clip.bounds.width + 1 && (tv.textContainer?.containerSize.width ?? -1) > 100 && clip.bounds.minY == 0
        let textOK = expected.allSatisfy { tv.string.contains($0) }
        var cropOK = true
        var ocrOK = true
        var ocr = ""
        var stats = (width: 0, height: 0, nonBackground: 0, distinct: 0, opaque: 0)
        var savedCrop: NSBitmapImageRep?
        var savedFull: NSBitmapImageRep?
        if !sessionLocked, let win = browser.window {
            for attempt in 0..<4 {
                if attempt > 0 { RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
                guard let full = uiCaptureWindowImage(win),
                      let crop = readerBodyCrop(window: win, documentView: tv, scrollView: scroll) else { continue }
                let s = readerPixelStats(crop)
                if s.nonBackground > stats.nonBackground {
                    stats = s
                    savedCrop = crop
                    savedFull = full
                }
                if stats.nonBackground > 3000 { break }
            }
            if let full = savedFull, let crop = savedCrop {
                try? savePNG(full, to: outURL.appendingPathComponent("browser-\(label)-\(appearanceName).png"))
                try? savePNG(crop, to: outURL.appendingPathComponent("browser-\(label)-\(appearanceName)-body.png"))
                ocr = readerOCR(crop)
                cropOK = stats.nonBackground > 20 && stats.distinct > 4
                func normalized(_ s: String) -> String {
                    s.lowercased().components(separatedBy: .whitespacesAndNewlines).joined()
                }
                ocrOK = expected.allSatisfy { normalized(ocr).contains(normalized($0)) }
            } else { cropOK = false; ocrOK = false }
        }
        let scrollOK = framesOK && (!expectLong || tv.frame.height > clip.bounds.height)
        let ok = scrollOK && textOK && cropOK && ocrOK
        if !ok { failures += 1 }
        casesRun += 1
        readerLog("browser-\(label) appearance=\(appearanceName) ok=\(ok) capture=\(sessionLocked ? "blocked-locked" : "real-window") scroll=\(String(format: "%.1f", scroll.frame.width))x\(String(format: "%.1f", scroll.frame.height)) clip=\(String(format: "%.1f", clip.bounds.width))x\(String(format: "%.1f", clip.bounds.height)) tvFrame=\(String(format: "%.1f", tv.frame.width))x\(String(format: "%.1f", tv.frame.height)) containerW=\(String(format: "%.1f", tv.textContainer?.containerSize.width ?? -1)) autohide=\(scroll.autohidesScrollers) scrollerStyle=\(scroll.scrollerStyle == .legacy ? "legacy" : "overlay") textOK=\(textOK) cropNonBg=\(stats.nonBackground) cropDistinct=\(stats.distinct) ocrOK=\(ocrOK) ocr=[\(ocr.prefix(140))]")
    }
    checkBrowserReader("short", poem: chunyuan, search: "春怨", expected: ["打起黄莺儿"], expectLong: false)
    checkBrowserReader("long", poem: flower, search: "采花", expected: ["清晨我离开你", "you in the morning"], expectLong: true)
    browser.close()
    browserEngine.stop()
    LibraryStore.libraryDirectoryOverride = nil

    let preferred = NSScroller.preferredScrollerStyle == .legacy ? "legacy-always" : "overlay-auto"
    readerLog("SUMMARY appearance=\(appearanceName) scrollerPreference=\(preferred) requestedScrollerStyle=\(scrollerMode) cases=\(casesRun) failures=\(failures) sessionLocked=\(sessionLocked) output=\(outURL.path)")
    if failures > 0 { return 1 }
    if sessionLocked {
        readerLog("READER-UI BLOCKED session-locked: structural layout checks passed but real-window body capture/OCR requires an unlocked session")
        return 2
    }
    return 0
}
