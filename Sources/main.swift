import AppKit
import Darwin
import Foundation

private func currentRSSMegabytes() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let result = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
        }
    }
    guard result == KERN_SUCCESS else { return -1.0 }
    return Double(info.resident_size) / (1024.0 * 1024.0)
}

private func runSelfTest() -> Int32 {
    let settings = LibraryStore.loadSettings(seedOnly: true)
    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: true)

    guard engine.warnings.isEmpty else {
        print("SELF-TEST FAIL: warnings=\(engine.warnings)")
        return 1
    }

    let pubCount = engine.publicPoems.count
    let privCount = engine.privatePoems.count
    let pool = engine.filteredPool(for: .all)
    let songMastersCount = engine.count(for: .songCiMasters)
    let modernCount = engine.count(for: .modernAndContemporary)

    var parallelCount = 0
    var invalidWidths = 0
    for p in pool {
        if let pairs = p.effectiveParallelPairs(readingMode: settings.readingMode, showTranslation: settings.showTranslation), !pairs.isEmpty {
            parallelCount += 1
        }
        let w = p.displayWidth(baseWidth: settings.width, fontSize: settings.fontSize, autoWidth: settings.autoWidth)
        if !w.isFinite || w < CGFloat(settings.width) || w > 560 {
            invalidWidths += 1
        }
    }

    guard invalidWidths == 0 else {
        print("SELF-TEST FAIL: invalidWidths=\(invalidWidths)")
        return 1
    }

    var groupCounts: [PoemGroup: Int] = [:]
    var lastKey: String? = nil
    for _ in 0..<5000 {
        guard let picked = engine.pickNextPoem(excludingKey: lastKey) else {
            print("SELF-TEST FAIL: pickNextPoem returned nil")
            return 1
        }
        if picked.key == lastKey {
            print("SELF-TEST FAIL: repeated same poem consecutively")
            return 1
        }
        lastKey = picked.key
        groupCounts[picked.group, default: 0] += 1
    }

    // Verify history next() / previous()
    engine.next()
    let firstKey = engine.currentPoem?.key
    engine.next()
    let secondKey = engine.currentPoem?.key
    guard firstKey != nil, secondKey != nil, firstKey != secondKey, engine.canGoPrevious else {
        print("SELF-TEST FAIL: history forward failed")
        return 1
    }
    engine.previous()
    guard engine.currentPoem?.key == firstKey else {
        print("SELF-TEST FAIL: history previous failed")
        return 1
    }

    print("SELF-TEST PASS")
    print("libraryDir=\(engine.libraryDir.path)")
    print("public=\(pubCount) private=\(privCount) pool=\(pool.count)")
    print("songCiMasters=\(songMastersCount) modernAndContemporary=\(modernCount) parallelEnglish=\(parallelCount)")
    print("5000 draws: classical=\(groupCounts[.classical] ?? 0) modern-chinese=\(groupCounts[.modernChinese] ?? 0) foreign=\(groupCounts[.foreign] ?? 0) private=\(groupCounts[.privateModern] ?? 0)")
    return 0
}

private func runSmokeTest() -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    var settings = LibraryStore.loadSettings(seedOnly: true)
    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: false)

    guard engine.warnings.isEmpty else {
        print("SMOKE-TEST FAIL: warnings=\(engine.warnings)")
        return 1
    }

    let songPoem = engine.publicPoems.first { $0.author == "苏轼" || $0.author == "秦观" }
    let modernPoem = engine.publicPoems.first { $0.group == .modernChinese } ?? engine.privatePoems.first
    let englishPoem = engine.publicPoems.first { ($0.parallelLines?.isEmpty == false) }

    guard let sPoem = songPoem, let mPoem = modernPoem, let ePoem = englishPoem else {
        print("SMOKE-TEST FAIL: missing sample poems")
        return 1
    }

    let window = DesktopPoemWindow()
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    statusItem.button?.image = NSImage(systemSymbolName: "text.book.closed", accessibilityDescription: localized("片刻 · 诗"))

    let cases: [(NormalizedPoem, VisualTheme, FontStyle)] = [
        (sPoem, .transparent, .songti),
        (mPoem, .frostedGlass, .kaiti),
        (ePoem, .warmPaper, .pingfang)
    ]

    for (index, item) in cases.enumerated() {
        settings.visualTheme = item.1
        settings.fontStyle = item.2
        window.render(
            poem: item.0,
            isFavorite: index == 1,
            canGoPrevious: index > 0,
            warnings: [],
            settings: settings
        )
        window.orderFrontRegardless()
        guard let contentView = window.contentView else {
            print("SMOKE-TEST FAIL: nil contentView at case \(index)")
            return 1
        }
        let bounds = contentView.bounds
        guard bounds.width > 180, bounds.height > 80 else {
            print("SMOKE-TEST FAIL: invalid frame \(bounds) at case \(index)")
            return 1
        }
        guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else {
            print("SMOKE-TEST FAIL: could not create bitmapImageRep at case \(index)")
            return 1
        }
        contentView.cacheDisplay(in: bounds, to: rep)

        // Verify non-empty drawn pixels
        var nonTransparentPixels = 0
        let w = rep.pixelsWide
        let h = rep.pixelsHigh
        for y in stride(from: 0, to: h, by: 4) {
            for x in stride(from: 0, to: w, by: 4) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 {
                    nonTransparentPixels += 1
                }
            }
        }
        guard nonTransparentPixels > 25 else {
            print("SMOKE-TEST FAIL: blank render at case \(index) (\(nonTransparentPixels) pixels)")
            return 1
        }
        print("Rendered case \(index + 1): [\(item.1.rawValue)/\(item.2.rawValue)] 《\(item.0.localizedTitle(readingMode: settings.readingMode))》 frame=\(Int(bounds.width))x\(Int(bounds.height)) sampledPixels=\(nonTransparentPixels)")
    }

    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    let rssMB = currentRSSMegabytes()
    NSStatusBar.system.removeStatusItem(statusItem)
    window.close()

    print(String(format: "SMOKE-TEST PASS rssMB=%.2f", rssMB))
    return (rssMB > 0 && rssMB < 150) ? 0 : 1
}

if let flagIdx = CommandLine.arguments.firstIndex(of: "--library-dir"),
   flagIdx + 1 < CommandLine.arguments.count {
    LibraryStore.libraryDirectoryOverride = URL(fileURLWithPath: CommandLine.arguments[flagIdx + 1], isDirectory: true)
}

if CommandLine.arguments.contains("--self-test") {
    exit(runSelfTest())
} else if CommandLine.arguments.contains("--smoke-test") {
    exit(runSmokeTest())
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
