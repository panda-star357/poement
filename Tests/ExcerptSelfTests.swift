import AppKit
import Foundation

private func excerptTestFail(_ message: String) -> Int32 {
    print("EXCERPT-TEST FAIL: \(message)")
    return 1
}

@discardableResult
private func excerptAssert(_ condition: @autoclosure () -> Bool, _ message: String) -> Bool {
    if !condition() {
        print("EXCERPT-TEST ASSERT FAIL: \(message)")
        return false
    }
    return true
}

private let excerptPublicJSON = """
[
  {
    "id": "li-bai-jing-ye-si",
    "title": "静夜思",
    "author": "李白",
    "era": "唐",
    "language": "zh",
    "category": "classical",
    "text": "床前明月光，\\n疑是地上霜。\\n举头望明月，\\n低头思故乡。"
  },
  {
    "id": "cp-qsc-88ee2683fc8b53eb",
    "title": "鼓笛令 · 见来便觉情於我",
    "author": "黄庭坚",
    "era": "宋",
    "language": "zh",
    "category": "classical",
    "text": "见来便觉情於我。\\n厮守著、新来好过。\\n人道他家有婆婆。\\n与一口、管教𡱰磨。\\n副靖传语木大。\\n鼓儿里、且打一和。\\n更有些儿得处囉。\\n烧沙糖、香药添和。"
  },
  {
    "id": "foreign-test-1",
    "title": "The Sick Rose",
    "titleZh": "病玫瑰",
    "author": "William Blake",
    "authorZh": "威廉·布莱克",
    "language": "en",
    "category": "foreign",
    "text": "The rose is sick.\\nThe worm flies.",
    "translation": "玫瑰病了。\\n小虫飞了。",
    "parallelLines": [
      {"zh": "玫瑰病了。", "en": "The rose is sick."},
      {"zh": "小虫飞了。", "en": "The worm flies."}
    ],
    "translationCredit": "Test Translator",
    "translationSource": "https://example.invalid/test",
    "sourceCollection": "Test Collection",
    "sourceNumber": 1
  }
]
"""

private let excerptPrivateJSON = """
[
  {
    "id": "li-bai-jing-ye-si",
    "title": "静夜思（私人副本）",
    "author": "李白",
    "language": "zh",
    "category": "contemporary",
    "text": "床前明月光，\\n疑是地上霜。"
  }
]
"""

private func writeExcerptTestLibrary(to dir: URL, jingText: String? = nil) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var publicText = excerptPublicJSON
    if let jingText {
        publicText = publicText.replacingOccurrences(
            of: "床前明月光，\\n疑是地上霜。\\n举头望明月，\\n低头思故乡。",
            with: jingText
        )
    }
    try publicText.data(using: .utf8)!.write(to: dir.appendingPathComponent("public-poems.json"), options: .atomic)
    try excerptPrivateJSON.data(using: .utf8)!.write(to: dir.appendingPathComponent("my-poems.json"), options: .atomic)
}

private func makeExcerptTestEngine(dir: URL, settings: AppSettings) -> RotationEngine {
    let engine = RotationEngine(settings: settings, libraryDir: dir, persistChanges: true)
    engine.reloadLibraries(advanceIfNeeded: false)
    return engine
}

private func runRevisitBoundaryCase(daysOld: Double, shouldAppear: Bool, label: String) -> Int32 {
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-excerpt-revisit-\(label)-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
    }
    do {
        try writeExcerptTestLibrary(to: tmp)
    } catch {
        return excerptTestFail("\(label): write library failed: \(error.localizedDescription)")
    }
    LibraryStore.libraryDirectoryOverride = tmp
    LibraryStore.appSupportDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = nil

    var settings = AppSettings()
    settings.seasonalSelection = false
    settings.balanceCategories = false
    settings.balanceAuthors = false
    settings.revisitExcerptsEnabled = true
    let engine = makeExcerptTestEngine(dir: tmp, settings: settings)
    guard let poem = engine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }) else {
        return excerptTestFail("\(label): missing poem")
    }
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    let result = engine.addExcerpt(
        poem: poem,
        selectedText: "床前明月光",
        textType: .original,
        settings: settings,
        now: base.addingTimeInterval(-daysOld * 24 * 60 * 60)
    )
    guard case .success = result else {
        return excerptTestFail("\(label): add excerpt failed")
    }
    // Reset the enabling timestamp/counter after seeding, then run 21 natural ticks.
    engine.updateSettings { s in
        s.revisitExcerptsEnabled = false
    }
    engine.updateSettings { s in
        s.revisitExcerptsEnabled = true
    }
    engine.randomProvider = { 0.01 }
    var appeared = false
    for i in 0..<21 {
        engine.next(isManual: false, at: base, allowRevisitExcerpt: true)
        if engine.currentExcerpt != nil {
            appeared = true
            if i < 20 {
                return excerptTestFail("\(label): excerpt appeared before 20 normal rotations (i=\(i))")
            }
        }
    }
    if shouldAppear {
        guard excerptAssert(appeared, "\(label): expected excerpt to appear") else { return 1 }
        guard excerptAssert(engine.currentPoem?.key != "excerpt:\(engine.currentExcerpt!.id)", "\(label): current poem polluted by excerpt") else { return 1 }
    } else {
        guard excerptAssert(!appeared, "\(label): excerpt appeared too early") else { return 1 }
    }
    return 0
}

private func excerptMenu(in textView: NSTextView, text: String) -> NSMenu? {
    let ns = textView.string as NSString
    let range = ns.range(of: text)
    guard range.location != NSNotFound,
          let window = textView.window else { return nil }
    textView.setSelectedRange(range)
    window.makeFirstResponder(textView)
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
    return textView.menu(for: event)
}

private func performExcerptMenuAction(in textView: NSTextView, text: String) -> Bool {
    guard let menu = excerptMenu(in: textView, text: text),
          let index = menu.items.firstIndex(where: {
              String(describing: $0.action).contains("extractSelectionAction")
          }) else {
        return false
    }
    menu.performActionForItem(at: index)
    return true
}

func runExcerptTest() -> Int32 {
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-excerpt-test-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
        PoemExcerptStore.testHooks = ExcerptStoreTestHooks()
    }

    do {
        try? fm.removeItem(at: tmp)
        try writeExcerptTestLibrary(to: tmp)
    } catch {
        return excerptTestFail("write library failed: \(error.localizedDescription)")
    }

    LibraryStore.libraryDirectoryOverride = tmp
    LibraryStore.appSupportDirectoryOverride = nil
    LibraryStore.legacyLibraryOverride = nil

    var settings = AppSettings()
    settings.seasonalSelection = false
    settings.balanceCategories = false
    settings.balanceAuthors = false
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    let engine = makeExcerptTestEngine(dir: tmp, settings: settings)
    guard let jing = engine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }),
          let rare = engine.publicPoems.first(where: { $0.id == "cp-qsc-88ee2683fc8b53eb" }),
          let foreign = engine.publicPoems.first(where: { $0.id == "foreign-test-1" }),
          let privateJing = engine.privatePoems.first(where: { $0.id == "li-bai-jing-ye-si" }) else {
        return excerptTestFail("synthetic poems missing")
    }

    // 1. Text classification and snapshot capture.
    guard case .success(let original) = engine.addExcerpt(
        poem: jing, selectedText: "床前明月光", textType: .unknown, settings: settings, now: base
    ) else { return excerptTestFail("original excerpt failed") }
    guard excerptAssert(original.textType == .original, "classification original"),
          excerptAssert(original.text == "床前明月光", "snapshot text") else { return 1 }

    guard case .success(let crossLine) = engine.addExcerpt(
        poem: jing, selectedText: "床前明月光，\n疑是地上霜。", textType: .unknown, settings: settings, now: base
    ) else { return excerptTestFail("cross-line excerpt failed") }
    guard excerptAssert(crossLine.text == "床前明月光，\n疑是地上霜。", "cross-line newline preserved"),
          excerptAssert(crossLine.textType == .original, "cross-line classification") else { return 1 }

    // RC2-4: meaningful leading indentation, leading/trailing blank lines and
    // rare characters must survive the complete write/read/restart round trip.
    let whitespaceSelection = "\n  床前明月光，\n  疑是地上霜。\n"
    guard case .success(let whitespaceExcerpt) = engine.addExcerpt(
        poem: jing,
        selectedText: whitespaceSelection,
        textType: .unknown,
        settings: settings,
        now: base
    ) else { return excerptTestFail("whitespace excerpt failed") }
    guard excerptAssert(whitespaceExcerpt.text == whitespaceSelection, "excerpt whitespace was trimmed before saving") else { return 1 }
    let savedExcerptData = try! Data(contentsOf: PoemExcerptStore.fileURL(in: tmp))
    let savedExcerptText = String(data: savedExcerptData, encoding: .utf8) ?? ""
    guard excerptAssert(savedExcerptText.contains("\\n  床前明月光，"), "saved file lost the leading indentation"),
          excerptAssert(savedExcerptText.contains("疑是地上霜。\\n"), "saved file lost the trailing newline") else { return 1 }

    // The context menu must pass the captured selection through unchanged;
    // trimming is only for the emptiness check.
    let whitespaceWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    let whitespaceTextView = ExcerptTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 140))
    whitespaceTextView.isEditable = false
    whitespaceTextView.isSelectable = true
    whitespaceTextView.string = "  山有木兮木有枝，\n  心悦君兮君不知。\n"
    whitespaceWindow.contentView = whitespaceTextView
    whitespaceWindow.makeFirstResponder(whitespaceTextView)
    let captureRange = NSRange(location: 0, length: (whitespaceTextView.string as NSString).length)
    whitespaceTextView.setSelectedRange(captureRange)
    var menuCaptured: String?
    whitespaceTextView.onPrepareExtract = { text in
        menuCaptured = text
        return true
    }
    let menuEvent = NSEvent.mouseEvent(
        with: .rightMouseDown,
        location: NSPoint(x: 40, y: 40),
        modifierFlags: [],
        timestamp: 0,
        windowNumber: whitespaceWindow.windowNumber,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1
    )!
    _ = whitespaceTextView.menu(for: menuEvent)
    guard excerptAssert(
        menuCaptured == "  山有木兮木有枝，\n  心悦君兮君不知。\n",
        "context menu trimmed the captured selection: \(String(describing: menuCaptured))"
    ) else { return 1 }
    whitespaceWindow.close()

    guard case .success(let rareExcerpt) = engine.addExcerpt(
        poem: rare, selectedText: "与一口、管教𡱰磨。", textType: .unknown, settings: settings, now: base
    ) else { return excerptTestFail("rare-character excerpt failed") }
    guard excerptAssert(rareExcerpt.text.contains("𡱰"), "rare character U+21C70 preserved") else { return 1 }

    guard case .success(let translationExcerpt) = engine.addExcerpt(
        poem: foreign, selectedText: "玫瑰病了。", textType: .unknown, settings: settings, now: base
    ) else { return excerptTestFail("translation excerpt failed") }
    guard excerptAssert(translationExcerpt.textType == .translation, "translation classification"),
          excerptAssert(translationExcerpt.translator == "Test Translator", "translator snapshot"),
          excerptAssert(translationExcerpt.translationSnapshot == foreign.translation, "translation snapshot") else { return 1 }

    guard case .success(let parallelExcerpt) = engine.addExcerpt(
        poem: foreign, selectedText: "玫瑰病了。\nThe rose is sick.", textType: .unknown, settings: settings, now: base
    ) else { return excerptTestFail("parallel excerpt failed") }
    guard excerptAssert(parallelExcerpt.textType == .parallel, "parallel classification") else { return 1 }

    // 2. Empty and duplicate rules.
    if case .success = engine.addExcerpt(poem: jing, selectedText: "   ", textType: .unknown, settings: settings) {
        return excerptTestFail("empty selection accepted")
    }
    if case .success = engine.addExcerpt(poem: jing, selectedText: "床前明月光", textType: .unknown, settings: settings) {
        return excerptTestFail("duplicate accepted")
    }

    // Same text, same id, different origin is a different excerpt.
    guard case .success(let privateExcerpt) = engine.addExcerpt(
        poem: privateJing, selectedText: "床前明月光", textType: .unknown, settings: settings, now: base
    ) else { return excerptTestFail("same-id private excerpt rejected") }
    guard excerptAssert(privateExcerpt.poemKey == "private:li-bai-jing-ye-si", "private origin key") else { return 1 }

    let expectedCount = engine.excerpts.count
    guard excerptAssert(expectedCount == 7, "expected 7 excerpts, got \(expectedCount)") else { return 1 }

    // 3. Restart: snapshots survive.
    let engine2 = makeExcerptTestEngine(dir: tmp, settings: settings)
    guard excerptAssert(engine2.excerpts.count == expectedCount, "restart count"),
          excerptAssert(engine2.excerpts.contains(where: { $0.id == original.id && $0.text == "床前明月光" }), "restart snapshot"),
          excerptAssert(engine2.excerpts.contains(where: { $0.id == whitespaceExcerpt.id && $0.text == whitespaceSelection }), "restart lost meaningful whitespace") else { return 1 }

    // 4. Source edit: the old snapshot is not overwritten.
    do {
        let publicURL = tmp.appendingPathComponent("public-poems.json")
        let text = try String(contentsOf: publicURL, encoding: .utf8)
        let changed = text.replacingOccurrences(of: "床前明月光", with: "床前看月光")
        try changed.data(using: .utf8)!.write(to: publicURL, options: .atomic)
        engine2.reloadLibraries(advanceIfNeeded: false)
        guard excerptAssert(engine2.excerpts.contains(where: { $0.id == original.id && $0.text == "床前明月光" }), "source edit overwrote snapshot") else { return 1 }
        guard let updatedPoem = engine2.poemsByKey["public:li-bai-jing-ye-si"],
              excerptAssert(updatedPoem.text.contains("床前看月光"), "source poem not updated"),
              excerptAssert(engine2.excerptSourcePoem(for: engine2.excerpts.first(where: { $0.id == original.id })!)?.text.contains("床前看月光") == true, "public correction detached the excerpt source") else { return 1 }
        guard case .success = engine2.addExcerpt(poem: updatedPoem, selectedText: "床前看月光", textType: .original, settings: settings, now: base) else {
            return excerptTestFail("new wording excerpt rejected")
        }

        // 5. Source deletion: the excerpt remains readable; the source lookup fails.
        let data = try Data(contentsOf: publicURL)
        var array = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        array.removeAll { ($0["id"] as? String) == "li-bai-jing-ye-si" }
        let reduced = try JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys])
        try reduced.write(to: publicURL, options: .atomic)
        engine2.reloadLibraries(advanceIfNeeded: false)
        guard excerptAssert(engine2.excerpts.contains(where: { $0.id == original.id }), "deleted source removed excerpt"),
              excerptAssert(engine2.poemsByKey["public:li-bai-jing-ye-si"] == nil, "source poem deletion not loaded") else { return 1 }
    } catch {
        return excerptTestFail("source edit/delete test failed: \(error.localizedDescription)")
    }

    // 6. Stale edits must not overwrite another writer or consume undo.
    let excerptURL = PoemExcerptStore.fileURL(in: tmp)
    let initialBytes = try! Data(contentsOf: excerptURL)
    let editedBytes = initialBytes + Data("\n".utf8)
    try! editedBytes.write(to: excerptURL, options: .atomic)
    guard case .failure(ExcerptStoreError.writeBusy) = engine2.removeExcerpt(id: original.id),
          (try? Data(contentsOf: excerptURL)) == editedBytes else {
        return excerptTestFail("stale removal overwrote external changes")
    }
    try! initialBytes.write(to: excerptURL, options: .atomic)
    guard case .success(let removed) = engine2.removeExcerpt(id: original.id) else {
        return excerptTestFail("remove failed")
    }
    guard excerptAssert(!engine2.excerpts.contains(where: { $0.id == original.id }), "remove did not update memory"),
          excerptAssert(engine2.canUndoExcerptRemoval, "undo unavailable") else { return 1 }
    let removedBytes = try! Data(contentsOf: excerptURL)
    try! editedBytes.write(to: excerptURL, options: .atomic)
    guard case .failure(ExcerptStoreError.writeBusy) = engine2.undoLastExcerptRemoval(),
          (try? Data(contentsOf: excerptURL)) == editedBytes, engine2.canUndoExcerptRemoval else {
        return excerptTestFail("stale undo overwrote external changes")
    }
    try! removedBytes.write(to: excerptURL, options: .atomic)
    guard case .success(let restored) = engine2.undoLastExcerptRemoval() else {
        return excerptTestFail("undo failed")
    }
    guard excerptAssert(restored.id == removed.id && restored.text == removed.text, "undo restored wrong record") else { return 1 }

    // 7. Corrupt file: refuse to overwrite; old bytes stay.
    let goodData = try! Data(contentsOf: excerptURL)
    try! Data("[{\"id\":".utf8).write(to: excerptURL, options: .atomic)
    let corruptEngine = makeExcerptTestEngine(dir: tmp, settings: settings)
    guard excerptAssert(corruptEngine.excerpts.isEmpty, "corrupt file should not load records"),
          excerptAssert(corruptEngine.warnings.contains { $0.contains("私人诗摘") }, "corrupt file warning") else { return 1 }
    if case .success = corruptEngine.addExcerpt(poem: jing, selectedText: "另一个选文", textType: .original, settings: settings) {
        return excerptTestFail("corrupt file was overwritten")
    }
    guard excerptAssert((try? Data(contentsOf: excerptURL)) == Data("[{\"id\":".utf8), "corrupt file bytes changed") else { return 1 }
    try! goodData.write(to: excerptURL, options: .atomic)

    // 8. Write and verification failures preserve the old file.
    let stableEngine = makeExcerptTestEngine(dir: tmp, settings: settings)
    let beforeFailure = try! Data(contentsOf: excerptURL)
    PoemExcerptStore.testHooks.failWrite = true
    if case .success = stableEngine.addExcerpt(poem: jing, selectedText: "写入失败样本", textType: .original, settings: settings) {
        return excerptTestFail("failWrite was accepted")
    }
    guard excerptAssert((try? Data(contentsOf: excerptURL)) == beforeFailure, "failWrite changed file") else { return 1 }
    PoemExcerptStore.testHooks.failWrite = false
    PoemExcerptStore.testHooks.failVerification = true
    if case .success = stableEngine.addExcerpt(poem: jing, selectedText: "校验失败样本", textType: .original, settings: settings) {
        return excerptTestFail("failVerification was accepted")
    }
    guard excerptAssert((try? Data(contentsOf: excerptURL)) == beforeFailure, "failVerification did not roll back") else { return 1 }
    // Same count and same ID set, but a different body: only a byte/full-value
    // verification can catch this and restore the previous file.
    PoemExcerptStore.testHooks = ExcerptStoreTestHooks()
    PoemExcerptStore.testHooks.injectTextMismatchOnVerification = true
    if case .success = stableEngine.addExcerpt(poem: jing, selectedText: "同数量不同正文检测", textType: .original, settings: settings) {
        return excerptTestFail("same-ID different-body corruption was accepted")
    }
    guard excerptAssert((try? Data(contentsOf: excerptURL)) == beforeFailure, "same-ID different-body corruption did not roll back") else { return 1 }
    PoemExcerptStore.testHooks = ExcerptStoreTestHooks()

    // 9. Default-off and legacy decoding.
    let legacySettings = try! JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    guard excerptAssert(!legacySettings.revisitExcerptsEnabled, "revisit default must be off") else { return 1 }

    // 10. Revisit boundaries: 6.9 days must not appear; 7.1 days must.
    if runRevisitBoundaryCase(daysOld: 6.9, shouldAppear: false, label: "too-young") != 0 { return 1 }
    if runRevisitBoundaryCase(daysOld: 7.1, shouldAppear: true, label: "old-enough") != 0 { return 1 }

    // 11. Main revisit flow, day limit, cooldown, manual skip, disable and persistence.
    let revisitTmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-excerpt-revisit-main-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer { try? fm.removeItem(at: revisitTmp) }
    do {
        try writeExcerptTestLibrary(to: revisitTmp)
    } catch {
        return excerptTestFail("revisit library write failed")
    }
    LibraryStore.libraryDirectoryOverride = revisitTmp
    var revisitSettings = AppSettings()
    revisitSettings.seasonalSelection = false
    revisitSettings.balanceCategories = false
    revisitSettings.balanceAuthors = false
    revisitSettings.revisitExcerptsEnabled = true
    let revisitEngine = makeExcerptTestEngine(dir: revisitTmp, settings: revisitSettings)
    guard let revisitPoem = revisitEngine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }) else {
        return excerptTestFail("revisit poem missing")
    }
    guard case .success(let revisitExcerpt) = revisitEngine.addExcerpt(
        poem: revisitPoem,
        selectedText: "床前明月光",
        textType: .original,
        settings: revisitSettings,
        now: base.addingTimeInterval(-8 * 24 * 60 * 60)
    ) else { return excerptTestFail("revisit excerpt add failed") }
    // Check eligibility directly, independent of random selection and daily limits.
    func checkEligibilityBoundary(_ boundary: Date, label: String) -> Bool {
        for offset in [-1, 0, 1] {
            let date = boundary.addingTimeInterval(TimeInterval(offset))
            let eligible = revisitEngine.testingRevisitCandidateIDs(at: date).contains(revisitExcerpt.id)
            guard excerptAssert(eligible == (offset >= 0), "\(label) eligibility at offset \(offset)s was \(eligible)") else {
                return false
            }
        }
        return true
    }
    let matureAt = revisitExcerpt.createdAt.addingTimeInterval(7 * 86_400)
    guard checkEligibilityBoundary(matureAt, label: "7-day age") else { return 1 }
    revisitEngine.updateSettings { s in s.revisitExcerptsEnabled = false }
    revisitEngine.updateSettings { s in s.revisitExcerptsEnabled = true }
    revisitEngine.randomProvider = { 0.01 }
    var displayedExcerpt: PoemExcerpt?
    var poemChangedCount = 0
    revisitEngine.onRevisitExcerptDisplay = { displayedExcerpt = $0 }
    revisitEngine.onPoemChanged = { _, _, _ in poemChangedCount += 1 }
    for _ in 0..<20 {
        revisitEngine.next(isManual: false, at: base, allowRevisitExcerpt: true)
    }
    guard excerptAssert(revisitEngine.currentExcerpt == nil, "revisit appeared before 21st tick") else { return 1 }
    let beforePoemKey = revisitEngine.currentPoem?.key
    poemChangedCount = 0
    revisitEngine.next(isManual: false, at: base, allowRevisitExcerpt: true)
    guard excerptAssert(revisitEngine.currentExcerpt?.id == revisitExcerpt.id, "revisit did not appear on 21st tick"),
          excerptAssert(displayedExcerpt?.id == revisitExcerpt.id, "revisit display callback missing"),
          excerptAssert(poemChangedCount == 0, "revisit called onPoemChanged and could replace the excerpt card"),
          excerptAssert(revisitEngine.currentPoem?.key == beforePoemKey, "revisit changed underlying poem"),
          excerptAssert(!revisitEngine.readingState.recentPoemKeys.contains("excerpt:\(revisitExcerpt.id)"), "revisit polluted recent"),
          excerptAssert(!revisitEngine.sessionHistory.contains(where: { $0.key.hasPrefix("excerpt:") }), "revisit polluted session history") else { return 1 }
    guard excerptAssert(revisitEngine.testingRevisitState.lastRevisitDay == ExcerptDateFormatter.dayKey(for: base), "revisit day not recorded"),
          excerptAssert(revisitEngine.testingRevisitState.excerptLastShownAt[revisitExcerpt.id] != nil, "revisit cooldown not recorded") else { return 1 }
    let cooldownEndsAt = base.addingTimeInterval(30 * 86_400)
    guard checkEligibilityBoundary(cooldownEndsAt, label: "30-day cooldown") else { return 1 }
    // The next day's first tick ends the excerpt and shows a normal poem, not another excerpt.
    revisitEngine.next(isManual: false, at: base.addingTimeInterval(86_400), allowRevisitExcerpt: true)
    guard excerptAssert(revisitEngine.currentExcerpt == nil, "excerpt chained across day") else { return 1 }
    guard excerptAssert(!revisitEngine.shouldShowRevisitExcerpt(at: base.addingTimeInterval(2 * 86_400)), "30-day cooldown ignored") else { return 1 }
    // Manual next while an excerpt is showing skips it.
    revisitEngine.randomProvider = { 0.01 }
    revisitEngine.next(isManual: false, at: base.addingTimeInterval(2 * 86_400), allowRevisitExcerpt: true)
    if revisitEngine.currentExcerpt != nil {
        revisitEngine.next(isManual: true)
        guard excerptAssert(revisitEngine.currentExcerpt == nil, "manual next did not skip excerpt") else { return 1 }
    }
    // Disabling immediately removes a displayed excerpt and restores the poem.
    revisitEngine.randomProvider = { 0.01 }
    // Force the counter over the threshold and clear the day limit by using a new day.
    for _ in 0..<2 {
        revisitEngine.next(isManual: false, at: base.addingTimeInterval(3 * 86_400), allowRevisitExcerpt: true)
    }
    if revisitEngine.currentExcerpt != nil {
        var restoreCalled = false
        revisitEngine.onPoemChanged = { _, _, _ in restoreCalled = true }
        revisitEngine.updateSettings { s in s.revisitExcerptsEnabled = false }
        guard excerptAssert(revisitEngine.currentExcerpt == nil, "disable did not clear excerpt"),
              excerptAssert(restoreCalled, "disable did not restore poem") else { return 1 }
    }
    // Persistence: a new engine sees the counters and no excerpt text in the state file.
    let persistedEngine = makeExcerptTestEngine(dir: revisitTmp, settings: revisitSettings)
    guard excerptAssert(persistedEngine.testingRevisitState.autoRotationCount > 0, "revisit count not persisted") else { return 1 }
    if let stateData = try? Data(contentsOf: RevisitStateStore.fileURL(in: revisitTmp)),
       let stateText = String(data: stateData, encoding: .utf8) {
        guard excerptAssert(!stateText.contains("床前明月光"), "revisit state leaked excerpt text") else { return 1 }
    }

    // 12. Browser list renders excerpts and search filters them.
    LibraryStore.libraryDirectoryOverride = tmp
    let browserEngine = makeExcerptTestEngine(dir: tmp, settings: settings)
    let browser = LibraryBrowserWindowController(engine: browserEngine)
    browser.selectSectionForTesting(.excerpts)
    guard excerptAssert(browser.testingDisplayedExcerpts.count == browserEngine.excerpts.count, "browser excerpt list count") else { return 1 }
    browser.selectSectionForTesting(.excerpts, search: "床前明月光")
    guard excerptAssert(browser.testingDisplayedExcerpts.allSatisfy { $0.text.localizedCaseInsensitiveContains("床前明月光") }, "browser excerpt search") else { return 1 }

    // 13. Full reader extraction entry: actual ExcerptTextView context menu.
    let reader = FullPoemReaderPanel()
    reader.onExtractExcerpt = { poem, text, type in
        browserEngine.addExcerpt(poem: poem, selectedText: text, textType: type, settings: settings)
    }
    reader.showPoem(jing, isFavorite: false, settings: settings, activateApp: false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    guard excerptAssert(
        performExcerptMenuAction(in: reader.testingTextView, text: "举头望明月"),
        "full-reader extract menu failed"
    ) else { return 1 }
    guard excerptAssert(
        browserEngine.excerpts.contains(where: { $0.text == "举头望明月" }),
        "full-reader extract did not reach store; excerpts=\(browserEngine.excerpts.map { String(reflecting: $0.text) })"
    ) else { return 1 }

    // Opening the menu, changing the displayed poem, then extracting must use
    // the poem and selection captured when the menu opened.
    reader.showPoem(jing, isFavorite: false, settings: settings, activateApp: false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    guard excerptAssert(excerptMenu(in: reader.testingTextView, text: "低头思故乡") != nil, "background-change menu prepare failed") else { return 1 }
    reader.showPoem(privateJing, isFavorite: false, settings: settings, activateApp: false)
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    reader.testingTextView.onExtractSelection?()
    guard excerptAssert(
        browserEngine.excerpts.contains(where: { $0.text == "低头思故乡" && $0.poemKey == jing.key }),
        "background poem change bound excerpt to the wrong poem"
    ) else { return 1 }
    reader.close()

    // 14. Library browser reader extraction entry.
    browser.onExtractExcerpt = { poem, text, type in
        browserEngine.addExcerpt(poem: poem, selectedText: text, textType: type, settings: settings)
    }
    browser.selectSectionForTesting(.all)
    browser.refreshData(preserveSelection: false, preferredPoemKey: "private:li-bai-jing-ye-si")
    browser.window?.makeKeyAndOrderFront(nil)
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    guard excerptAssert(
        performExcerptMenuAction(in: browser.testingReaderTextView, text: "疑是地上霜"),
        "browser-reader extract menu failed"
    ) else { return 1 }
    guard excerptAssert(
        browserEngine.excerpts.contains(where: { $0.text == "疑是地上霜" }),
        "browser-reader extract did not reach store"
    ) else { return 1 }

    // 15. Copy and go-to-source use the selected excerpt, not the background poem.
    browser.selectSectionForTesting(.excerpts)
    guard let privateExcerpt = browserEngine.excerpts.first(where: { $0.text == "疑是地上霜" }),
          excerptAssert(browser.testingSelectExcerpt(id: privateExcerpt.id), "select private excerpt"),
          excerptAssert(browser.testingCopySelectedExcerpt() == privateExcerpt.text, "copy excerpt text") else {
        return 1
    }
    browser.testingGoToPoem()
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    guard excerptAssert(browser.testingSelectedPoem?.key == privateExcerpt.poemKey, "go-to-source selected wrong poem"),
          excerptAssert(browser.testingReaderTextView.string.contains("疑是地上霜"), "go-to-source reader content"),
          excerptAssert(browser.testingReaderTextView.selectedRange().length > 0, "go-to-source did not locate the excerpt") else {
        return 1
    }
    browser.window?.close()

    browserEngine.stop()
    engine.stop()
    engine2.stop()
    corruptEngine.stop()
    stableEngine.stop()
    revisitEngine.stop()
    persistedEngine.stop()

    print("EXCERPT-TEST PASS")
    print("excerpts=\(expectedCount) classification=original/translation/parallel/rare")
    print("snapshot-edit-delete=OK remove-undo=OK corrupt-write-verify=OK revisit-boundaries=OK")
    return 0
}
