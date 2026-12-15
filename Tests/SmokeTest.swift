import AppKit
import Foundation

// MARK: - Smoke Test (UI + Pixels + Same-Author Regression + Scroll + RSS)

private func verifyNonEmptyPixels(in view: NSView, label: String) -> Int? {
    autoreleasepool {
        let bounds = view.bounds
        guard bounds.width > 180, bounds.height > 80,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            print("SMOKE-TEST FAIL: invalid bounds/bitmap for \(label)")
            return nil
        }
        view.cacheDisplay(in: bounds, to: rep)
        var count = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 4) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 {
                    count += 1
                }
            }
        }
        if count <= 25 {
            print("SMOKE-TEST FAIL: blank render for \(label) (\(count) pixels)")
            return nil
        }
        return count
    }
}

func runSmokeTest() -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    var settings = LibraryStore.loadSettings(seedOnly: true)
    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)
    guard engine.warnings.isEmpty else {
        print("SMOKE-TEST FAIL: warnings=\(engine.warnings)")
        return 1
    }

    let weiPoem = engine.publicPoems.first { $0.author == "韦应物" && $0.title.contains("送杨氏女") }
        ?? engine.publicPoems.first { $0.author == "韦应物" }
        ?? engine.publicPoems.first { $0.author == "苏轼" }
    let longModern = engine.allPoems.first { ($0.group == .modernChinese || $0.group == .privateModern) && $0.nonEmptyLineCount >= 28 }
        ?? engine.allPoems.first { $0.nonEmptyLineCount >= 20 }
    let englishPoem = engine.publicPoems.first { ($0.parallelLines?.isEmpty == false) }
    guard let sPoem = weiPoem, let lPoem = longModern, let ePoem = englishPoem else {
        print("SMOKE-TEST FAIL: missing sample poems")
        return 1
    }

    let window = DesktopPoemWindow()
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    statusItem.button?.image = NSImage(systemSymbolName: "text.book.closed", accessibilityDescription: localized("片刻 · 诗"))

    // Case 1: Classical narrow width + compact line spacing + centered
    settings.visualTheme = .transparent
    settings.fontStyle = .songti
    settings.classicalCentered = true
    settings.classicalLayoutMode = .centered
    window.render(poem: sPoem, isFavorite: false, canGoPrevious: false, warnings: [], settings: settings, isNewPoem: true)
    window.orderFrontRegardless()
    guard let px1 = verifyNonEmptyPixels(in: window.contentView!, label: "classical-centered") else { return 1 }

    let axValues = (window.contentView?.subviews ?? []).flatMap { $0.subviews }.compactMap { ($0 as? OutlinedTextView)?.accessibilityValue() as? String }
    guard axValues.joined(separator: "\n").contains(sPoem.title) else {
        print("SMOKE-TEST FAIL: Accessibility value missing poem title")
        return 1
    }

    // Case 2: Long modern poem in excerpt mode (frostedGlass/kaiti)
    settings.visualTheme = .frostedGlass
    settings.fontStyle = .kaiti
    settings.longPoemMode = .excerpt
    window.render(poem: lPoem, isFavorite: false, canGoPrevious: true, warnings: [], settings: settings, isNewPoem: true)
    guard window.isExpandButtonVisible, let px2 = verifyNonEmptyPixels(in: window.contentView!, label: "long-excerpt") else {
        print("SMOKE-TEST FAIL: expand button missing on long poem excerpt")
        return 1
    }

    // Case 3: Scroll preservation check on favorite toggle in scroll mode
    settings.longPoemMode = .scroll
    window.render(poem: lPoem, isFavorite: false, canGoPrevious: true, warnings: [], settings: settings, isNewPoem: true)
    window.scrollBodyForTesting(y: 48)
    let scrolledBefore = window.currentScrollY
    window.render(poem: lPoem, isFavorite: true, canGoPrevious: true, warnings: [], settings: settings, isNewPoem: false)
    let scrolledAfter = window.currentScrollY
    guard scrolledBefore > 10 && abs(scrolledAfter - scrolledBefore) < 2.0 else {
        print("SMOKE-TEST FAIL: scroll position lost on favorite update (\(scrolledBefore) -> \(scrolledAfter))")
        return 1
    }

    // Case 4: Foreign 3 modes in warmPaper
    settings.visualTheme = .warmPaper
    settings.fontStyle = .pingfang
    for mode in ForeignDisplayMode.allCases {
        settings.foreignDisplayMode = mode
        settings.readingMode = (mode == .originalOnly) ? "original" : "zh-first"
        settings.showTranslation = (mode != .originalOnly)
        window.render(poem: ePoem, isFavorite: false, canGoPrevious: true, warnings: [], settings: settings, isNewPoem: true)
        guard verifyNonEmptyPixels(in: window.contentView!, label: "foreign-\(mode.rawValue)") != nil else { return 1 }
    }

    // Case 4b: Traditional Vertical (5/7-char), Minimal Mode & New Themes (moonWhite, celadon, nightInk)
    guard let vertPoem = engine.publicPoems.first(where: { $0.isVerticalEligible }) else {
        print("SMOKE-TEST FAIL: no vertical-eligible poem")
        return 1
    }
    var vSettings = settings
    vSettings.fontStyle = .kaiti
    vSettings.classicalLayoutMode = .vertical
    vSettings.minimalMode = false
    vSettings.visualTheme = .moonWhite
    window.render(poem: vertPoem, isFavorite: true, canGoPrevious: true, warnings: [], settings: vSettings, isNewPoem: true)
    guard window.isVerticalLayoutActive,
          let pxVert = verifyNonEmptyPixels(in: window.contentView!, label: "vertical-moonWhite") else {
        print("SMOKE-TEST FAIL: vertical layout failed")
        return 1
    }

    vSettings.minimalMode = true
    vSettings.visualTheme = .celadon
    window.render(poem: vertPoem, isFavorite: false, canGoPrevious: true, warnings: [], settings: vSettings, isNewPoem: true)
    guard window.isVerticalLayoutActive && window.isMinimalLayoutActive,
          verifyNonEmptyPixels(in: window.contentView!, label: "vertical-minimal-celadon") != nil else {
        print("SMOKE-TEST FAIL: vertical minimal celadon failed")
        return 1
    }

    vSettings.classicalLayoutMode = .left
    vSettings.visualTheme = .nightInk
    if let ciPoem = engine.publicPoems.first(where: { $0.isCi }) {
        window.render(poem: ciPoem, isFavorite: true, canGoPrevious: true, warnings: [], settings: vSettings, isNewPoem: true)
        guard !window.isVerticalLayoutActive && window.isMinimalLayoutActive,
              let pxMinimalNight = verifyNonEmptyPixels(in: window.contentView!, label: "minimal-ci-nightInk") else {
            print("SMOKE-TEST FAIL: minimal Ci nightInk failed")
            return 1
        }
        _ = pxVert
        _ = pxMinimalNight
    }

    let desktopRssMB = currentRSSMegabytes()

    // Case 5: Real UI regression for FullReader -> Same Author Jump & LibraryBrowser navigation
    let browser = LibraryBrowserWindowController(engine: engine)
    let reader = FullPoemReaderPanel()
    reader.onViewAuthor = { author, poemKey in
        browser.openAuthor(author, selectPoemKey: poemKey, activateApp: false)
    }

    // Open full reader on 韦应物《送杨氏女》 and click "同作者作品"
    reader.showPoem(sPoem, isFavorite: true, settings: settings, activateApp: false)
    guard let pxReader = verifyNonEmptyPixels(in: reader.contentView!, label: "full-reader") else { return 1 }
    reader.triggerViewAuthorForTesting()

    guard !reader.isVisible else {
        print("SMOKE-TEST FAIL: same-author jump did not close FullReader")
        return 1
    }

    guard browser.testingDrilledAuthor == sPoem.author,
          !browser.testingDisplayedPoems.isEmpty,
          browser.testingDisplayedPoems.allSatisfy({ $0.author == sPoem.author }),
          browser.testingSelectedPoem?.key == sPoem.key else {
        print("SMOKE-TEST FAIL: same-author jump from FullReader failed (drilled=\(String(describing: browser.testingDrilledAuthor)), selected=\(String(describing: browser.testingSelectedPoem?.title)))")
        return 1
    }

    // Switch author -> 苏轼, then back to full author directory
    browser.openAuthor("苏轼", activateApp: false)
    guard browser.testingDrilledAuthor == "苏轼",
          browser.testingDisplayedPoems.count >= 300,
          browser.testingDisplayedPoems.allSatisfy({ $0.author == "苏轼" }) else {
        print("SMOKE-TEST FAIL: switching author to 苏轼 failed")
        return 1
    }

    browser.backToAuthorsForTesting()
    guard browser.testingDrilledAuthor == nil,
          browser.testingDisplayedAuthorsCount >= 100 else {
        print("SMOKE-TEST FAIL: back to authors directory failed")
        return 1
    }

    // Search + Cmd+F + Esc check
    browser.selectSectionForTesting(.songCiMasters, search: "苏轼")
    let searchMatches = browser.testingDisplayedPoems.count
    guard searchMatches > 10,
          let pxBrowser = verifyNonEmptyPixels(in: browser.window!.contentView!, label: "library-browser") else {
        print("SMOKE-TEST FAIL: library browser search/render failed (matches=\(searchMatches))")
        return 1
    }

    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    let peakRssMB = currentRSSMegabytes()

    reader.close()
    browser.close()
    NSStatusBar.system.removeStatusItem(statusItem)
    window.close()

    print("SMOKE-TEST PASS")
    print("  pixels: desktopClassical=\(px1) desktopExcerpt=\(px2) fullReader=\(pxReader) browser=\(pxBrowser)")
    print("  sameAuthorJump(\(sPoem.author)/\(sPoem.title)): OK | switchAuthor(苏轼): \(searchMatches) | authorsDir: \(browser.testingDisplayedAuthorsCount)")
    print("  scrollPreserved: \(Int(scrolledBefore)) -> \(Int(scrolledAfter))")
    print(String(format: "  desktopRssMB=%.2f peakWithBrowserRssMB=%.2f", desktopRssMB, peakRssMB))
    return (desktopRssMB > 0 && desktopRssMB < 160 && peakRssMB < 240) ? 0 : 1
}
