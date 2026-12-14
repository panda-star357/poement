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

private func assertCheck(_ cond: @autoclosure () -> Bool, _ message: String) -> Bool {
    if !cond() {
        print("ASSERT FAIL: \(message)")
        return false
    }
    return true
}

private func commandLineValue(for flag: String) -> String? {
    guard let index = CommandLine.arguments.firstIndex(of: flag),
          index + 1 < CommandLine.arguments.count else { return nil }
    let value = CommandLine.arguments[index + 1]
    return value.hasPrefix("--") ? nil : value
}

// MARK: - Self Test (Phases 1 - 4 + v1.2.1 Regression)

private func runSelfTest() -> Int32 {
    setbuf(stdout, nil)
    final class SelfTestStageBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stage = "init"
        private var detail = ""
        private var finished = false

        func set(_ value: String, detail detailText: String) {
            lock.lock()
            stage = value
            detail = detailText
            lock.unlock()
        }

        func finish() {
            lock.lock()
            finished = true
            lock.unlock()
        }

        func activeStageIfTimedOut() -> (stage: String, detail: String)? {
            lock.lock()
            defer { lock.unlock() }
            return finished ? nil : (stage, detail)
        }
    }

    let stageBox = SelfTestStageBox()
    func setStage(_ stage: String, detail: String = "") {
        stageBox.set(stage, detail: detail)
    }
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 45.0) {
        if let info = stageBox.activeStageIfTimedOut() {
            print("::error::SELF-TEST TIMEOUT at stage=\(info.stage) detail=\(info.detail)")
            _exit(2)
        }
    }
    defer {
        stageBox.finish()
    }

    setStage("load-and-width")
    let settings = LibraryStore.loadSettings(seedOnly: true)
    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: true)

    guard assertCheck(engine.warnings.isEmpty, "warnings=\(engine.warnings)") else { return 1 }

    let pubCount = engine.publicPoems.count
    let privCount = engine.privatePoems.count
    let pool = engine.filteredPool(for: .all)
    guard assertCheck(pubCount >= 2000 && pool.count == pubCount + privCount, "unexpected counts pub=\(pubCount) priv=\(privCount) pool=\(pool.count)") else { return 1 }

    for p in pool {
        let w = p.displayWidth(baseWidth: settings.width, fontSize: settings.fontSize, titleFontSize: settings.titleFontSize, autoWidth: settings.autoWidth)
        let minExpected: CGFloat = (settings.autoWidth && p.language == "zh" && p.group == .classical) ? 220.0 : CGFloat(settings.width)
        guard assertCheck(w.isFinite && w >= minExpected && w <= 560, "invalid displayWidth \(w) for \(p.key)") else { return 1 }
    }

    // Legacy v1.0 & v1.4 settings migration check
    let legacyJSON = """
    {"autoWidth":true,"balanceAuthors":true,"balanceCategories":true,"fontSize":20,"fontStyle":"kaiti","intervalMinutes":3,"paused":false,"readingMode":"zh-first","right":48,"scope":"all","showHoverControls":true,"showTranslation":true,"textColorHex":"#fffdf7","titleFontSize":22,"top":120,"visualTheme":"frostedGlass","width":320}
    """.data(using: .utf8)!
    guard let migrated = try? JSONDecoder().decode(AppSettings.self, from: legacyJSON),
          assertCheck(migrated.visualTheme == .frostedGlass && migrated.fontStyle == .kaiti && migrated.fontSize == 20 && migrated.titleFontSize == 22 && migrated.intervalMinutes == 3 && migrated.categoryWeightMode == .equal && migrated.classicalLayoutMode == .left && !migrated.minimalMode && !migrated.followSystemAppearance && migrated.seasonalSelection, "legacy settings migration mismatch") else {
        return 1
    }

    let centeredLegacyJSON = """
    {"classicalCentered":true,"visualTheme":"frostedGlass"}
    """.data(using: .utf8)!
    guard let centeredMigrated = try? JSONDecoder().decode(AppSettings.self, from: centeredLegacyJSON),
          assertCheck(centeredMigrated.classicalLayoutMode == .centered && centeredMigrated.classicalCentered, "legacy classicalCentered migration mismatch") else {
        return 1
    }

    // Update-checker version ordering (offline)
    let versionCases: [(candidate: String, current: String, expected: Bool)] = [
        ("1.4.0", "1.3.1", true),
        ("v1.4.0", "1.3.9", true),
        ("1.4.0", "1.4.0", false),
        ("v1.3.1", "1.4.0", false),
        ("1.10.0", "1.9.9", true),
        ("1.4.0", "1.4.0-beta.1", true),
        ("1.4.0-beta.1", "1.4.0", false),
        ("2", "1.99.99", true)
    ]
    for item in versionCases {
        guard assertCheck(
            UpdateChecker.isNewer(item.candidate, than: item.current) == item.expected,
            "version comparison \(item.candidate) vs \(item.current)"
        ) else { return 1 }
    }

    // 1. Custom zero-weight & recommended ratio boundary tests on current loaded pool
    setStage("weights")
    let presentGroups = Set(pool.map(\.group))
    if presentGroups.contains(.classical) {
        var wSettings = settings
        wSettings.balanceCategories = true
        wSettings.categoryWeightMode = .custom
        wSettings.categoryWeights = CategoryWeights(classical: 100, modernChinese: 0, privateModern: 0, foreign: 0)
        let wEngine = RotationEngine(settings: wSettings, persistChanges: false)
        wEngine.reloadLibraries(advanceIfNeeded: false)
        var counts: [PoemGroup: Int] = [:]
        for _ in 0..<120 {
            wEngine.next(isManual: false)
            counts[wEngine.currentPoem!.group, default: 0] += 1
        }
        guard assertCheck(counts[.classical] == 120 && counts.count == 1, "100/0/0/0 boundary failed: \(counts)") else { return 1 }
    }

    if presentGroups.contains(.privateModern) {
        var wSettings = settings
        wSettings.balanceCategories = true
        wSettings.categoryWeightMode = .custom
        wSettings.categoryWeights = CategoryWeights(classical: 0, modernChinese: 0, privateModern: 100, foreign: 0)
        let wEngine = RotationEngine(settings: wSettings, persistChanges: false)
        wEngine.reloadLibraries(advanceIfNeeded: false)
        var counts: [PoemGroup: Int] = [:]
        for _ in 0..<120 {
            wEngine.next(isManual: false)
            counts[wEngine.currentPoem!.group, default: 0] += 1
        }
        guard assertCheck(counts[.privateModern] == 120 && counts.count == 1, "0/0/100/0 boundary failed: \(counts)") else { return 1 }
    }

    if presentGroups.contains(.classical) && presentGroups.contains(.modernChinese) {
        var wSettings = settings
        wSettings.balanceCategories = true
        wSettings.categoryWeightMode = .custom
        wSettings.categoryWeights = CategoryWeights(classical: 90, modernChinese: 10, privateModern: 0, foreign: 0)
        let wEngine = RotationEngine(settings: wSettings, persistChanges: false)
        wEngine.reloadLibraries(advanceIfNeeded: false)
        var counts: [PoemGroup: Int] = [:]
        for _ in 0..<1000 {
            wEngine.next(isManual: false)
            counts[wEngine.currentPoem!.group, default: 0] += 1
        }
        let cShare = Double(counts[.classical] ?? 0) / 1000.0
        guard assertCheck((counts[.privateModern] ?? 0) == 0 && (counts[.foreign] ?? 0) == 0, "90/10/0/0 leaked zero-weight groups: \(counts)"),
              assertCheck(cShare >= 0.84 && cShare <= 0.96, "90/10/0/0 share out of bounds: \(cShare)") else { return 1 }
    }

    if presentGroups.count == 4 {
        var rSettings = settings
        rSettings.balanceCategories = true
        rSettings.categoryWeightMode = .recommended
        let rEngine = RotationEngine(settings: rSettings, persistChanges: false)
        rEngine.reloadLibraries(advanceIfNeeded: false)
        var counts: [PoemGroup: Int] = [:]
        for _ in 0..<2000 {
            rEngine.next(isManual: false)
            counts[rEngine.currentPoem!.group, default: 0] += 1
        }
        let pShare = Double(counts[.privateModern] ?? 0) / 2000.0
        let cShare = Double(counts[.classical] ?? 0) / 2000.0
        guard assertCheck(pShare >= 0.375 && pShare <= 0.425, "recommended privateModern share drifted: \(pShare)"),
              assertCheck(cShare >= 0.275 && cShare <= 0.325, "recommended classical share drifted: \(cShare)") else { return 1 }
    }

    // 2. Phase 1 isolated temp directory tests
    setStage("isolated-io")
    let fm = FileManager.default
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("piankeshi-selftest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    let prevOverride = LibraryStore.libraryDirectoryOverride
    defer {
        LibraryStore.libraryDirectoryOverride = prevOverride
        try? fm.removeItem(at: tmpDir)
    }

    do {
        try? fm.removeItem(at: tmpDir)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        LibraryStore.libraryDirectoryOverride = tmpDir

        let invalid = tmpDir.appendingPathComponent("broken.ttf")
        try Data("invalid font".utf8).write(to: invalid)
        let fonts = ImportedFonts.shared
        guard (try? fonts.add(invalid)) == nil, fonts.names.isEmpty else { return 1 }
        let source = ProcessInfo.processInfo.environment["POEMENT_TEST_FONT"] ?? "/System/Library/Fonts/Helvetica.ttc"
        let original = URL(fileURLWithPath: source)
        let sample = tmpDir.appendingPathComponent("sample").appendingPathExtension(original.pathExtension)
        try fm.copyItem(at: original, to: sample)
        let face = try fonts.add(sample)
        let repeated = try fonts.add(sample)
        try fm.removeItem(at: sample)
        var custom = AppSettings()
        custom.importedFontName = face
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(custom))
        let files = try fm.contentsOfDirectory(atPath: fonts.directory.path)
        guard face == repeated, files.count == 1,
              saved.importedFont(size: 20)?.fontName == face,
              ImportedFonts(directory: fonts.directory).names.contains(face) else { return 1 }
        custom.importedFontName = "missing-font"
        guard custom.importedFont(size: 20) == nil else { return 1 }
        print("Font import, deduplication, reload and fallback PASS: \(face)")

        let pubSeed = """
        [
          {"id":"pub-1","title":"静夜思","author":"李白","era":"唐","language":"zh","category":"classical","text":"床前明月光，\\n疑是地上霜。\\n举头望明月，\\n低头思故乡。"},
          {"id":"pub-2","title":"测试甲","author":"测试作者","language":"zh","category":"modern-chinese","text":"第一行示例\\n第二行示例"}
        ]
        """
        let validPrivSeed = """
        [
          {"id":"priv-1","title":"测试乙","author":"测试作者","language":"zh","category":"contemporary","text":"第一行示例\\n第二行示例"}
        ]
        """
        let pubURL = tmpDir.appendingPathComponent("public-poems.json")
        let privURL = tmpDir.appendingPathComponent("my-poems.json")
        try pubSeed.data(using: .utf8)!.write(to: pubURL)

        // Test A: Corrupt JSON object {} must be rejected without modifying file
        let wrongRootData = "{\"not\":\"an array\"}".data(using: .utf8)!
        try wrongRootData.write(to: privURL)
        var rejectedWrongRoot = false
        do {
            _ = try LibraryStore.appendPrivatePoem(title: "测试", author: "测试", era: "当代", text: "第一行\n第二行", in: tmpDir)
        } catch {
            rejectedWrongRoot = true
        }
        guard assertCheck(rejectedWrongRoot, "appendPrivatePoem failed to reject {} root"),
              assertCheck((try? Data(contentsOf: privURL)) == wrongRootData, "corrupt file was overwritten") else { return 1 }

        // Test B: Invalid JSON must be rejected without modifying file
        let invalidJSON = "[{broken json".data(using: .utf8)!
        try invalidJSON.write(to: privURL)
        var rejectedInvalid = false
        do {
            _ = try LibraryStore.appendPrivatePoem(title: "测试", author: "测试", era: "当代", text: "第一行\n第二行", in: tmpDir)
        } catch {
            rejectedInvalid = true
        }
        guard assertCheck(rejectedInvalid, "appendPrivatePoem failed to reject invalid JSON"),
              assertCheck((try? Data(contentsOf: privURL)) == invalidJSON, "invalid JSON file was overwritten") else { return 1 }

        // Test C1: Valid multi-append within same second creates ordered backups & pre-restore snapshot undo
        try validPrivSeed.data(using: .utf8)!.write(to: privURL)
        let added1 = try LibraryStore.appendPrivatePoem(title: "测试丙", author: "测试作者", era: "1980", text: "丙一\n丙二\n丙三", in: tmpDir)
        Thread.sleep(forTimeInterval: 0.02)
        let added2 = try LibraryStore.appendPrivatePoem(title: "测试丁", author: "测试作者", era: "1981", text: "丁一\n丁二", in: tmpDir)
        let latestBkp = LibraryStore.latestPrivateBackup(in: tmpDir)
        guard assertCheck(latestBkp != nil, "backup not created"),
              assertCheck((try? LibraryStore.loadLibrary(from: latestBkp!, origin: .privateLib).count) == 2, "latest same-second backup did not return the newest 2-poem snapshot") else { return 1 }

        // Restore the 2-poem backup over the 3-poem file -> must create pre-restore 3-poem snapshot!
        let restoreRes = try LibraryStore.restorePrivateBackup(from: latestBkp!, in: tmpDir)
        guard assertCheck(restoreRes.restoredCount == 2 && restoreRes.preRestoreSnapshot != nil, "restorePrivateBackup did not create pre-restore snapshot"),
              assertCheck((try? LibraryStore.loadLibrary(from: privURL, origin: .privateLib).count) == 2, "restored count mismatch") else { return 1 }

        // Undo restore -> recovers all 3 poems
        let undoRes = try LibraryStore.restorePrivateBackup(from: restoreRes.preRestoreSnapshot!, in: tmpDir)
        let finalIDs = Set((try? LibraryStore.loadLibrary(from: privURL, origin: .privateLib).map(\.id)) ?? [])
        guard assertCheck(undoRes.restoredCount == 3 && finalIDs.contains("priv-1") && finalIDs.contains(added1.id) && finalIDs.contains(added2.id), "undo restore failed") else { return 1 }

        // Test C2: 15 existing backups + historical source mtime (2020-01-01) must NOT prune the newly created backup
        let oldSourceDate = Date(timeIntervalSince1970: 1577836800) // 2020-01-01
        for i in 1...15 {
            let payload = "[{\"id\":\"hist-\(i)\",\"title\":\"旧诗\(i)\",\"author\":\"测试\",\"era\":\"当代\",\"text\":\"第一行\\n第二行\"}]".data(using: .utf8)!
            try payload.write(to: privURL)
            _ = try LibraryStore.createPrivateBackup(of: privURL, in: tmpDir, kind: .regular)
        }
        let targetPayload = "[{\"id\":\"old-mtime-win\",\"title\":\"历史修改时间测试\",\"author\":\"测试\",\"era\":\"当代\",\"text\":\"春眠不觉晓\\n处处闻啼鸟\"}]".data(using: .utf8)!
        try targetPayload.write(to: privURL)
        try fm.setAttributes([.modificationDate: oldSourceDate], ofItemAtPath: privURL.path)
        let newBackupFromOldSource = try LibraryStore.createPrivateBackup(of: privURL, in: tmpDir, kind: .regular)
        let regAfterOldMtime = LibraryStore.listPrivateBackups(in: tmpDir, kind: .regular)
        guard assertCheck(regAfterOldMtime.count == 10, "expected 10 retained regular backups, got \(regAfterOldMtime.count)"),
              assertCheck(fm.fileExists(atPath: newBackupFromOldSource.path), "new backup from old-mtime source was erroneously pruned"),
              assertCheck((try? Data(contentsOf: newBackupFromOldSource)) == targetPayload, "new backup bytes mismatch"),
              assertCheck(LibraryStore.latestPrivateBackup(in: tmpDir)?.standardizedFileURL == newBackupFromOldSource.standardizedFileURL, "latestPrivateBackup did not return the new backup") else { return 1 }

        // Test C3: Rapid back-to-back same-millisecond backups + mixed regular & pre-restore segregation
        var lastRapidURL: URL? = nil
        var lastRapidData = Data()
        for r in 1...6 {
            let d = "[{\"id\":\"rapid-\(r)\",\"title\":\"连发\(r)\",\"author\":\"测试\",\"era\":\"当代\",\"text\":\"行一\\n行二\"}]".data(using: .utf8)!
            try d.write(to: privURL)
            lastRapidURL = try LibraryStore.createPrivateBackup(of: privURL, in: tmpDir, kind: .regular)
            lastRapidData = d
        }
        for s in 1...6 {
            let d = "[{\"id\":\"snap-\(s)\",\"title\":\"快照\(s)\",\"author\":\"测试\",\"era\":\"当代\",\"text\":\"甲行\\n乙行\"}]".data(using: .utf8)!
            try d.write(to: privURL)
            _ = try LibraryStore.createPrivateBackup(of: privURL, in: tmpDir, kind: .preRestore)
        }
        let regMixed = LibraryStore.listPrivateBackups(in: tmpDir, kind: .regular)
        let snapMixed = LibraryStore.listPrivateBackups(in: tmpDir, kind: .preRestore)
        guard assertCheck(regMixed.count == 10, "mixed regular backup retention expected 10, got \(regMixed.count)"),
              assertCheck(snapMixed.count >= 3 && snapMixed.count == 5, "mixed pre-restore retention expected 5 (>=3), got \(snapMixed.count)"),
              assertCheck(LibraryStore.latestPrivateBackup(in: tmpDir)?.standardizedFileURL == lastRapidURL?.standardizedFileURL, "latest regular backup polluted by pre-restore or misordered"),
              assertCheck((try? Data(contentsOf: LibraryStore.latestPrivateBackup(in: tmpDir)!)) == lastRapidData, "rapid same-ms backup content mismatch"),
              assertCheck(!(LibraryStore.latestPrivateBackup(in: tmpDir)?.lastPathComponent.hasPrefix("my-poems-pre-restore-") ?? true), "latestPrivateBackup matched pre-restore prefix"),
              assertCheck((LibraryStore.latestPreRestoreSnapshot(in: tmpDir)?.lastPathComponent.hasPrefix("my-poems-pre-restore-") ?? false), "latestPreRestoreSnapshot missing prefix") else { return 1 }

        // Test C4: Restore post-write verification failure must atomically roll back to pre-restore payload
        let preFailurePayload = "[{\"id\":\"before-fail-1\",\"title\":\"回滚保护诗\",\"author\":\"测试\",\"era\":\"当代\",\"text\":\"第一句\\n第二句\"},{\"id\":\"before-fail-2\",\"title\":\"回滚保护诗二\",\"author\":\"测试\",\"era\":\"当代\",\"text\":\"第三句\\n第四句\"}]".data(using: .utf8)!
        try preFailurePayload.write(to: privURL)
        var restoreFailedAsExpected = false
        do {
            _ = try LibraryStore.restorePrivateBackup(from: regMixed.last!, in: tmpDir) { _ in
                throw LibraryError.postWriteValidationFailed("模拟恢复校验失败")
            }
        } catch {
            restoreFailedAsExpected = true
        }
        guard assertCheck(restoreFailedAsExpected, "restorePrivateBackup should throw on post-write verification failure"),
              assertCheck((try? Data(contentsOf: privURL)) == preFailurePayload, "restore rollback did not restore exact original bytes"),
              assertCheck((try? LibraryStore.loadLibrary(from: privURL, origin: .privateLib).count) == 2, "restore rollback poem count mismatch") else { return 1 }

        // Test I: Batch import parsing, dedup (Traditional / excerpt / batch), atomic append and undo
        setStage("import")
        let plainSample = """
        《静夜思》[唐] 李白
        床前明月光，疑是地上霜。
        举头望明月，低头思故乡。

        ---

        ## 断章
        卞之琳
        你站在桥上看风景，
        看风景人在楼上看你。

        明月装饰了你的窗子，
        你装饰了别人的梦。


        远方来信 — 测试诗人（当代）
        第一行远方
        第二行远方


        无名之诗
        只有正文第一行没有作者
        还有正文第二行
        """
        let plainDrafts = PoemImporter.parse(text: plainSample, sourceName: "sample.txt")
        guard assertCheck(plainDrafts.count == 4, "plain import expected 4 drafts, got \(plainDrafts.count): \(plainDrafts.map(\.title))"),
              assertCheck(plainDrafts[0].title == "静夜思" && plainDrafts[0].author == "李白" && plainDrafts[0].era == "唐", "title/[era] author parse failed: \(plainDrafts[0])"),
              assertCheck(plainDrafts[1].title == "断章" && plainDrafts[1].author == "卞之琳" && plainDrafts[1].text.contains("\n\n"), "markdown heading / stanza parse failed: \(plainDrafts[1])"),
              assertCheck(plainDrafts[2].title == "远方来信" && plainDrafts[2].author == "测试诗人" && plainDrafts[2].era == "当代", "dash author parse failed: \(plainDrafts[2])"),
              assertCheck(plainDrafts[3].author.isEmpty, "authorless block should keep empty author: \(plainDrafts[3])") else { return 1 }

        let jsonSample = """
        {"古典": [
          {"title": "靜夜思", "author": "李白", "paragraphs": ["床前明月光，疑是地上霜。", "舉頭望明月，低頭思故鄉。"]},
          {"quote": "举头望明月，低头思故乡。", "author": "李白", "source": "《静夜思》"}
        ],
         "现代": {"author": "测试诗人乙", "poems": [
          {"title": "新作一", "content": "新作一第一行\\n新作一第二行"},
          {"title": "新作一副本", "content": "新作一第一行\\n新作一第二行"}
        ]}}
        """
        let jsonDrafts = PoemImporter.parse(text: jsonSample, sourceName: "sample.json")
        guard assertCheck(jsonDrafts.count == 4, "json import expected 4 drafts, got \(jsonDrafts.count)"),
              assertCheck(jsonDrafts.contains { $0.title == "静夜思" && $0.text.hasPrefix("举头") }, "quote/source title not parsed"),
              assertCheck(jsonDrafts.filter { $0.author == "测试诗人乙" }.count == 2, "inherited parent author not applied") else { return 1 }

        let existingForImport = (try LibraryStore.loadLibrary(from: pubURL, origin: .publicLib)) + (try LibraryStore.loadLibrary(from: privURL, origin: .privateLib))
        let analyzed = PoemImporter.analyze(plainDrafts + jsonDrafts, existing: existingForImport)
        let statuses = analyzed.map(\.status)
        guard assertCheck(statuses[0] != .new, "静夜思 should be detected as existing"),
              assertCheck(statuses[1] == .new && statuses[2] == .new, "new poems misclassified: \(statuses)"),
              assertCheck(statuses[3] == .invalid(localized("未识别到作者")), "authorless poem should be invalid: \(statuses[3])"),
              assertCheck(statuses[4] != .new, "Traditional 靜夜思 should fold to existing: \(statuses[4])"),
              assertCheck(statuses[5] != .new, "excerpt of 静夜思 should be existing: \(statuses[5])"),
              assertCheck(statuses[6] == .new && statuses[7] == .batchDuplicate, "batch dedup failed: \(statuses[6]) \(statuses[7])"),
              assertCheck(analyzed.filter(\.selected).count == 3, "only new items should be preselected") else { return 1 }
        let withDefault = PoemImporter.analyze(plainDrafts, existing: existingForImport, defaultAuthor: "佚名")
        guard assertCheck(withDefault[3].status == .new && withDefault[3].draft.author == "佚名", "default author not applied") else { return 1 }

        let variantDraft = ImportDraft(
            title: "静夜思",
            author: "李白",
            era: "唐",
            text: "床前明月光，疑是地上霜。\n举头望山月，低头思故乡。",
            sourceLabel: "variant"
        )
        let variantAnalyzed = PoemImporter.analyze([variantDraft], existing: existingForImport)
        guard case .suspected = variantAnalyzed.first?.status,
              assertCheck(variantAnalyzed.first?.selected == false, "suspected variant should not be preselected") else {
            print("ASSERT FAIL: variant poem was not detected as suspected: \(variantAnalyzed.map(\.status))")
            return 1
        }

        let leadingPunctDrafts = PoemImporter.parse(text: "，春风又绿江南岸。", sourceName: "punct.txt")
        guard assertCheck(leadingPunctDrafts.count == 1 && !leadingPunctDrafts[0].title.isEmpty, "leading punctuation produced empty inferred title: \(leadingPunctDrafts)") else { return 1 }

        let beforeImportIDs = Set(try LibraryStore.loadLibrary(from: privURL, origin: .privateLib).map(\.id))
        let chosen = analyzed.filter { $0.selected }.map { PoemImporter.privateDraft(from: $0.draft) }
        let importResult = try LibraryStore.appendPrivatePoems(chosen, idPrefix: PoemImporter.batchIDPrefix(), in: tmpDir)
        let afterImport = try LibraryStore.loadLibrary(from: privURL, origin: .privateLib)
        guard assertCheck(importResult.added.count == 3 && importResult.backup != nil, "batch append count/backup mismatch"),
              assertCheck(afterImport.count == beforeImportIDs.count + 3, "batch append total mismatch"),
              assertCheck(importResult.added.allSatisfy { $0.id.hasPrefix("my-import-") && $0.group == .privateModern }, "imported ids/group unexpected"),
              assertCheck(importResult.added.contains { $0.title == "断章" && $0.text.contains("\n\n") }, "stanza break lost on write") else { return 1 }

        try ImportRecord(date: Date(), source: "sample", ids: importResult.added.map(\.id)).save(in: tmpDir)
        guard let loadedRecord = ImportRecord.load(in: tmpDir), loadedRecord.ids.count == 3 else {
            print("ASSERT FAIL: import record round-trip failed")
            return 1
        }
        let reAnalyzed = PoemImporter.analyze(plainDrafts, existing: existingForImport + afterImport)
        guard assertCheck(reAnalyzed[1].status != .new && reAnalyzed[2].status != .new, "re-import should be detected as existing") else { return 1 }

        let manualAfterImport = try LibraryStore.appendPrivatePoem(title: "导入后手添", author: "测试作者", era: "当代", text: "手添一\n手添二", in: tmpDir)
        let removedCount = try LibraryStore.removePrivatePoems(ids: Set(loadedRecord.ids), in: tmpDir)
        let afterUndoIDs = Set(try LibraryStore.loadLibrary(from: privURL, origin: .privateLib).map(\.id))
        let expectedAfterUndoIDs = beforeImportIDs.union([manualAfterImport.id])
        let secondRemoved = try LibraryStore.removePrivatePoems(ids: Set(loadedRecord.ids), in: tmpDir)
        guard assertCheck(removedCount == 3 && afterUndoIDs == expectedAfterUndoIDs, "undo import did not preserve pre-existing and post-import manual poems"),
              assertCheck(secondRemoved == 0, "second undo should remove nothing") else { return 1 }
        ImportRecord.clear(in: tmpDir)
        guard assertCheck(ImportRecord.load(in: tmpDir) == nil, "import record not cleared") else { return 1 }
        print("Batch import parse, dedup, append and undo PASS")

        // Restore 3-poem baseline for Test D (hot-reload)
        try validPrivSeed.data(using: .utf8)!.write(to: privURL)
        _ = try LibraryStore.appendPrivatePoem(title: "测试丙", author: "测试作者", era: "1980", text: "丙一\n丙二\n丙三", in: tmpDir)
        _ = try LibraryStore.appendPrivatePoem(title: "测试丁", author: "测试作者", era: "1981", text: "丁一\n丁二", in: tmpDir)

        // Test D: Corrupt hot-reload retains previous valid privatePoems in memory
        let isoEngine = RotationEngine(settings: AppSettings(), libraryDir: tmpDir, persistChanges: true)
        isoEngine.reloadLibraries(advanceIfNeeded: true)
        guard assertCheck(isoEngine.privatePoems.count == 3 && isoEngine.warnings.isEmpty, "initial isolated reload failed") else { return 1 }
        try invalidJSON.write(to: privURL)
        isoEngine.reloadLibraries(advanceIfNeeded: false)
        guard assertCheck(isoEngine.privatePoems.count == 3, "corrupt hot-reload wiped previous valid library"),
              assertCheck(isoEngine.warnings.contains(where: { $0.contains("my-poems.json") }), "missing my-poems.json warning") else { return 1 }

        // Restore valid 1-poem seed for downstream small-pool & wake tests
        try validPrivSeed.data(using: .utf8)!.write(to: privURL)
        isoEngine.reloadLibraries(advanceIfNeeded: false)
        guard assertCheck(isoEngine.warnings.isEmpty && isoEngine.privatePoems.count == 1, "reload after restore failed") else { return 1 }

        // Test E: Favorite save failure rolls back state
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tmpDir.path)
        let preFav = isoEngine.isFavorite(isoEngine.currentPoem)
        let favRes = isoEngine.toggleFavoriteCurrent()
        let postFav = isoEngine.isFavorite(isoEngine.currentPoem)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmpDir.path)
        switch favRes {
        case .success:
            print("ASSERT FAIL: expected favorite save to fail when directory is read-only")
            return 1
        case .failure:
            guard assertCheck(preFav == postFav, "favorite state did not rollback on save failure") else { return 1 }
        }

        // Test F: Manual navigation AND wake advance reset rotation timer
        isoEngine.updateSettings { $0.intervalMinutes = 3.0 }
        isoEngine.rescheduleTimer()
        let t1 = isoEngine.nextScheduledFireDate
        Thread.sleep(forTimeInterval: 0.04)
        isoEngine.next(isManual: true)
        let t2 = isoEngine.nextScheduledFireDate
        guard assertCheck(t1 != nil && t2 != nil && t2! > t1!, "manual next did not reset rotation timer") else { return 1 }

        let beforeWakeKey = isoEngine.currentPoem?.key
        let beforeWakeFire = isoEngine.nextScheduledFireDate
        Thread.sleep(forTimeInterval: 0.04)
        isoEngine.handleSystemWake(now: Date().addingTimeInterval(600))
        let afterWakeKey = isoEngine.currentPoem?.key
        let afterWakeFire = isoEngine.nextScheduledFireDate
        guard assertCheck(afterWakeKey != beforeWakeKey, "wake past interval did not advance poem"),
              assertCheck(afterWakeFire != nil && beforeWakeFire != nil && afterWakeFire! > beforeWakeFire!, "wake advance did not reschedule timer") else { return 1 }

        // Cross-restart ReadingState restoration
        let expectedLastKey = isoEngine.currentPoem?.key
        let restartedEngine = RotationEngine(settings: AppSettings(), libraryDir: tmpDir, persistChanges: true)
        restartedEngine.start()
        guard assertCheck(restartedEngine.currentPoem?.key == expectedLastKey, "cross-restart did not restore lastDisplayedKey") else { return 1 }

        // Small pool (1 poem and 3 poems) graceful degradation
        restartedEngine.updateSettings { $0.scope = .privateOnly }
        for _ in 0..<20 {
            guard assertCheck(restartedEngine.pickNextPoem(excludingKey: restartedEngine.currentPoem?.key) != nil, "1-poem pool returned nil") else { return 1 }
        }
        restartedEngine.updateSettings { $0.scope = .all }
        var lastSmallKey = restartedEngine.currentPoem?.key
        for _ in 0..<50 {
            guard let picked = restartedEngine.pickNextPoem(excludingKey: lastSmallKey) else {
                print("ASSERT FAIL: 3-poem pool returned nil")
                return 1
            }
            guard assertCheck(picked.key != lastSmallKey, "3-poem pool repeated consecutively") else { return 1 }
            lastSmallKey = picked.key
        }

        // Manual previous() bypasses random dedup
        let firstH = restartedEngine.currentPoem?.key
        restartedEngine.next(isManual: true)
        let secondH = restartedEngine.currentPoem?.key
        guard assertCheck(firstH != secondH && restartedEngine.canGoPrevious, "history forward failed") else { return 1 }
        restartedEngine.previous()
        guard assertCheck(restartedEngine.currentPoem?.key == firstH, "history previous failed") else { return 1 }
        restartedEngine.stop()
        isoEngine.stop()
    } catch {
        print("SELF-TEST ISOLATED ERROR: \(error)")
        return 1
    }

    LibraryStore.libraryDirectoryOverride = prevOverride

    // 3. Phase 3: Foreign 3 display modes & Long poem excerpt & copyableText
    setStage("phase3-excerpt")
    if let engPoem = engine.publicPoems.first(where: { $0.parallelLines?.isEmpty == false }) {
        var s = settings
        let pal = PoemAttributedBuilder.palette(for: s)
        s.foreignDisplayMode = .bilingual
        let biBody = PoemAttributedBuilder.buildBody(poem: engPoem, settings: s, palette: pal, centered: false).string
        s.foreignDisplayMode = .zhOnly
        let zhBody = PoemAttributedBuilder.buildBody(poem: engPoem, settings: s, palette: pal, centered: false).string
        s.foreignDisplayMode = .originalOnly
        let origBody = PoemAttributedBuilder.buildBody(poem: engPoem, settings: s, palette: pal, centered: false).string
        guard assertCheck(biBody != zhBody && zhBody != origBody && biBody != origBody, "foreign 3 display modes did not produce distinct text") else { return 1 }
    }

    if let longPoem = pool.first(where: { $0.nonEmptyLineCount >= 24 }) {
        var s = settings
        s.longPoemMode = .excerpt
        let pal = PoemAttributedBuilder.palette(for: s)
        let w = longPoem.displayWidth(baseWidth: s.width, fontSize: s.fontSize, titleFontSize: s.titleFontSize, autoWidth: s.autoWidth)
        let excerpt = PoemAttributedBuilder.buildExcerptBody(poem: longPoem, settings: s, palette: pal, centered: false, width: w, maxHeight: 280)
        let fullCopy = longPoem.copyableText(readingMode: s.readingMode, showTranslation: s.showTranslation, foreignMode: s.foreignDisplayMode)
        guard assertCheck(excerpt.isTruncated, "long poem >=24 lines was not excerpted at 280pt"),
              assertCheck(fullCopy.count > excerpt.attributed.string.count, "copyableText was truncated instead of full text") else { return 1 }
    }

    engine.setHoverPaused(true)
    guard assertCheck(engine.isEffectivelyPaused, "hover pause did not pause engine") else { return 1 }
    engine.setHoverPaused(false)
    engine.notifyScrollActivity()
    guard assertCheck(engine.isEffectivelyPaused, "scroll pause did not pause engine") else { return 1 }
    engine.setReaderOpen(true)
    guard assertCheck(engine.isEffectivelyPaused, "reader open did not pause engine") else { return 1 }
    engine.setReaderOpen(false)
    engine.pinCurrentPoem(.minutes(15))
    guard assertCheck(engine.isPinnedActive && engine.isEffectivelyPaused, "pin did not activate pause") else { return 1 }
    engine.clearPin(save: false)

    // 4. Phase 4: Search index & single-author filter
    setStage("phase4-search")
    let searchHit = engine.searchIndex.filter {
        $0.matches("床前明月光", lowercased: "床前明月光") || $0.matches("明月松间照", lowercased: "明月松间照")
    }
    guard assertCheck(!searchHit.isEmpty, "search index failed to match known classical verse") else { return 1 }
    let liBaiPool = engine.filteredPool(for: .author, authorOverride: "李白")
    guard assertCheck(liBaiPool.allSatisfy { $0.author == "李白" } && !liBaiPool.isEmpty, "author filter failed") else { return 1 }

    // 5. Phase 5: Differentiated Shi vs Ci classification, title parsing & optical alignment
    setStage("phase5-shi-ci")
    var centeredSettings = settings
    centeredSettings.classicalCentered = true
    centeredSettings.classicalLayoutMode = .centered
    if let jys = engine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }) {
        guard assertCheck(!jys.isCi && jys.isRegularClassicalVerse && jys.shouldCenterBody(settings: centeredSettings) && jys.sealCharacter == "诗", "JingYeSi Shi classification mismatch") else { return 1 }
    }
    if let xlb = engine.publicPoems.first(where: { $0.id == "su-shi-ti-xi-lin-bi" }) {
        guard assertCheck(!xlb.isCi && xlb.isRegularClassicalVerse && xlb.shouldCenterBody(settings: centeredSettings) && xlb.sealCharacter == "诗", "SuShi TiXiLinBi misclassified as Ci") else { return 1 }
    }
    if let ciPoem = engine.publicPoems.first(where: { $0.isCi }) {
        let widthCi = ciPoem.displayWidth(baseWidth: settings.width, fontSize: settings.fontSize, titleFontSize: settings.titleFontSize, autoWidth: settings.autoWidth)
        let parts = ciPoem.displayTitleParts(readingMode: settings.readingMode)
        guard assertCheck(!ciPoem.isRegularClassicalVerse && !ciPoem.shouldCenterBody(settings: centeredSettings) && ciPoem.sealCharacter == "词", "Ci classification mismatch"),
              assertCheck(widthCi >= CGFloat(settings.width) && widthCi <= 460.0, "Ci width out of bounds: \(widthCi)"),
              assertCheck(parts.subtitle == nil && !parts.mainTitle.isEmpty, "Redundant first-line Ci subtitle was not trimmed: \(parts)") else { return 1 }
    }
    let titledCi = NormalizedPoem(
        key: "synthetic-ci",
        id: "synthetic-ci",
        origin: .publicLib,
        group: .classical,
        language: "zh",
        title: "水调歌头 · 丙辰中秋",
        author: "苏轼",
        titleZh: nil,
        authorZh: nil,
        era: "宋",
        text: "明月几时有？把酒问青天。\n不知天上宫阙，今夕是何年。",
        translation: "",
        parallelLines: nil,
        tags: ["宋词"],
        defaultFavorite: false,
        source: nil,
        translationCredit: nil,
        translationSource: nil,
        sourceCollection: nil,
        sourceNumber: nil
    )
    let titledParts = titledCi.displayTitleParts(readingMode: "zh-first")
    guard assertCheck(titledParts.mainTitle == "水调歌头" && titledParts.subtitle == "丙辰中秋", "Distinct Ci subtitle was lost: \(titledParts)") else { return 1 }

    if let irregularShi = engine.publicPoems.first(where: { $0.title.contains("蜀道难") || $0.title.contains("将进酒") }) {
        guard assertCheck(!irregularShi.isCi && !irregularShi.isRegularClassicalVerse && !irregularShi.shouldCenterBody(settings: centeredSettings), "Irregular Shi should stay left-aligned") else { return 1 }
    }

    if let shiLian = engine.publicPoems.first(where: { $0.id == "modern-398455eee5603cd70cf1" }) {
        let w = shiLian.displayWidth(baseWidth: settings.width, fontSize: settings.fontSize, titleFontSize: settings.titleFontSize, autoWidth: settings.autoWidth)
        guard assertCheck(w < 420.0, "Footnote ballooned displayWidth of 《我的失恋》: \(w)") else { return 1 }
        let pal = PoemAttributedBuilder.palette(for: settings)
        let body = PoemAttributedBuilder.buildBody(poem: shiLian, settings: settings, palette: pal, centered: false)
        let str = body.string as NSString
        let noteRange = str.range(of: "【注释】")
        guard assertCheck(noteRange.location != NSNotFound, "Missing 【注释】 in 《我的失恋》"),
              let noteFont = body.attribute(.font, at: noteRange.location, effectiveRange: nil) as? NSFont,
              let verseFont = body.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
              let notePara = body.attribute(.paragraphStyle, at: noteRange.location, effectiveRange: nil) as? NSParagraphStyle else {
            return 1
        }
        guard assertCheck(noteFont.pointSize < verseFont.pointSize, "Footnote font size not smaller than verse"),
              assertCheck(notePara.headIndent == 0, "Hanging indent still applied on modern/note text") else { return 1 }
    }

    // 6. Phase 6 (v1.5 + v1.6): Song Ci stanza splitting, vertical 5/7-char eligibility, seasonal imagery
    setStage("phase6-ci-split")
    let ciPoems = engine.publicPoems.filter { $0.isCi }
    var splitCiCount = 0
    for cp in ciPoems {
        if CiStanzaSplitter.splitIndex(for: cp) != nil {
            splitCiCount += 1
        }
    }
    guard assertCheck(splitCiCount >= 600, "too few Song Ci split: \(splitCiCount)") else { return 1 }

    let huanXiSha = ciPoems.filter { $0.displayTitleParts(readingMode: "zh-first").mainTitle == "浣溪沙" }
    guard assertCheck(huanXiSha.count >= 70 && huanXiSha.allSatisfy { CiStanzaSplitter.splitIndex(for: $0) == 3 }, "浣溪沙 split mismatch") else { return 1 }

    for tune in ["水调歌头", "菩萨蛮", "蝶恋花", "满江红", "念奴娇", "清平乐"] {
        let matching = ciPoems.filter { $0.displayTitleParts(readingMode: "zh-first").mainTitle == tune }
        if !matching.isEmpty {
            let splitHits = matching.filter { CiStanzaSplitter.formattedText(for: $0).contains("\n\n") }.count
            guard assertCheck(splitHits > 0, "Expected at least one \(tune) split into two stanzas") else { return 1 }
        }
    }
    for singleTune in ["如梦令", "调笑令"] {
        let singles = ciPoems.filter { $0.displayTitleParts(readingMode: "zh-first").mainTitle == singleTune }
        guard assertCheck(singles.allSatisfy { CiStanzaSplitter.splitIndex(for: $0) == nil }, "Single-stanza \(singleTune) must not split") else { return 1 }
    }

    let verticalEligibleCount = engine.publicPoems.filter { $0.isVerticalEligible }.count
    guard assertCheck(verticalEligibleCount >= 240 && verticalEligibleCount <= 280, "unexpected vertical-eligible count: \(verticalEligibleCount)") else { return 1 }
    if let jys = engine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }) {
        guard assertCheck(jys.isVerticalEligible, "静夜思 should be vertical eligible") else { return 1 }
    }
    if let wei24 = engine.publicPoems.first(where: { $0.author == "韦应物" && $0.title.contains("送杨氏女") }) {
        guard assertCheck(!wei24.isVerticalEligible, "24-line 送杨氏女 should NOT be vertical eligible") else { return 1 }
    }
    if let zhangJi = engine.publicPoems.first(where: { $0.id == "cp-a1001b0479cf86dc7342" }) {
        var vertSettings = settings
        vertSettings.classicalLayoutMode = .vertical
        let cleaned = zhangJi.displayBodyText()
        guard assertCheck(zhangJi.isVerticalEligible && zhangJi.shouldUseVerticalLayout(settings: vertSettings), "近试上张籍水部 with [妆] should be vertical eligible"),
              assertCheck(!cleaned.contains("[") && cleaned.contains("妆罢低声问夫壻"), "Bracketed char [妆] not cleaned for display") else { return 1 }
    }
    guard assertCheck(ciPoems.allSatisfy { !$0.isVerticalEligible }, "Song Ci must never be vertical eligible") else { return 1 }

    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    let winterDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 21))!
    let springDate = cal.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 7))!
    let summerDate = cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 13))!
    let autumnDate = cal.date(from: DateComponents(year: 2026, month: 9, day: 23, hour: 18))!
    guard assertCheck(SeasonalClock.season(for: winterDate) == .winter && SeasonalClock.activeSolarTerm(for: winterDate)?.name == "冬至" && SeasonalClock.dayPeriod(for: winterDate, calendar: cal) == .evening, "winter solstice check failed"),
          assertCheck(SeasonalClock.season(for: springDate) == .spring && SeasonalClock.activeSolarTerm(for: springDate)?.name == "清明" && SeasonalClock.dayPeriod(for: springDate, calendar: cal) == .dawn, "qingming check failed"),
          assertCheck(SeasonalClock.season(for: summerDate) == .summer && SeasonalClock.activeSolarTerm(for: summerDate)?.name == "夏至" && SeasonalClock.dayPeriod(for: summerDate, calendar: cal) == .midday, "summer solstice check failed"),
          assertCheck(SeasonalClock.season(for: autumnDate) == .autumn && SeasonalClock.activeSolarTerm(for: autumnDate)?.name == "秋分" && SeasonalClock.dayPeriod(for: autumnDate, calendar: cal) == .dusk, "autumn equinox check failed") else {
        return 1
    }
    for p in pool.prefix(200) {
        let m = engine.seasonalMultiplier(for: p, at: winterDate)
        guard assertCheck(m >= 1.0 && m <= 1.45, "seasonal multiplier out of bounds: \(m)") else { return 1 }
    }

    // Regression 1: Vertical-eligible poems across 3 fonts × 2 minimal modes × 2 favorite states
    // Full 258-poem matrix locally (~3,096 layouts); deterministic 16-poem stratified sample in CI (192 layouts).
    setStage("phase6-vertical-matrix")
    let allVerticalPoems = engine.publicPoems.filter { $0.isVerticalEligible }
    let verticalPoems: [NormalizedPoem]
    if ProcessInfo.processInfo.environment["CI"] != nil {
        let stripPunct = CharacterSet(charactersIn: "，。！？、；：（）《》“”‘’[]【】〔〕「」『』,.!?;:-·・")
        func verticalShape(_ p: NormalizedPoem) -> (lines: Int, chars: Int) {
            let lines = p.displayBodyText().components(separatedBy: CharacterSet.newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let first = lines.first ?? ""
            let charCount = first.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && !stripPunct.contains($0) }.count
            return (lines.count, charCount)
        }
        var picked: [NormalizedPoem] = []
        var pickedKeys = Set<String>()
        func addIfMissing(_ p: NormalizedPoem) {
            if pickedKeys.insert(p.key).inserted {
                picked.append(p)
            }
        }
        for pinnedID in ["li-bai-jing-ye-si", "cp-a1001b0479cf86dc7342"] {
            if let p = allVerticalPoems.first(where: { $0.id == pinnedID }) {
                addIfMissing(p)
            }
        }
        for shape in [(4, 5), (4, 7), (8, 5), (8, 7)] {
            var bucketCount = picked.filter { verticalShape($0) == shape }.count
            for p in allVerticalPoems where bucketCount < 4 {
                if verticalShape(p) == shape && !pickedKeys.contains(p.key) {
                    addIfMissing(p)
                    bucketCount += 1
                }
            }
        }
        verticalPoems = Array(picked.prefix(16))
    } else {
        verticalPoems = allVerticalPoems
    }
    var verticalChecks = 0
    for fs in FontStyle.allCases {
        var testSet = settings
        testSet.fontStyle = fs
        testSet.importedFontName = nil
        let palette = PoemAttributedBuilder.palette(for: testSet)
        for minMode in [false, true] {
            for fav in [false, true] {
                for vp in verticalPoems {
                    setStage("phase6-vertical-matrix", detail: "font=\(fs.rawValue) min=\(minMode) fav=\(fav) idx=\(verticalChecks) id=\(vp.id)")
                    var ok = false
                    autoreleasepool {
                        let layout = VerticalPoemLayout.build(
                            poem: vp,
                            isFavorite: fav,
                            settings: testSet,
                            palette: palette,
                            minimalMode: minMode
                        )
                        ok = layout.verifyAllColumnsVisible()
                    }
                    guard assertCheck(ok, "vertical column clipped/hidden: poem=\(vp.id) font=\(fs.rawValue) minimal=\(minMode) fav=\(fav)") else {
                        return 1
                    }
                    verticalChecks += 1
                }
            }
        }
    }

    // Regression 2: Seasonal English whole-word boundaries & Chinese compound anti-false-positives
    setStage("phase6-seasonal")
    let enFalsePos = SeasonalImageryIndex.computeFlags(title: "Test", tags: [], text: "tears train start may", translation: "")
    guard assertCheck(!enFalsePos.contains(.midday) && !enFalsePos.contains(.rain) && !enFalsePos.contains(.lateNight) && !enFalsePos.contains(.spring), "English substring false positive: \(enFalsePos.rawValue)") else {
        return 1
    }
    let zhFalsePos = SeasonalImageryIndex.computeFlags(title: "杂感", tags: [], text: "朝代更迭，岁月如梭，梅雨纷纷", translation: "")
    guard assertCheck(!zhFalsePos.contains(.dawn) && !zhFalsePos.contains(.evening) && !zhFalsePos.contains(.moon) && !zhFalsePos.contains(.winter) && !zhFalsePos.contains(.plum), "Chinese false positive: \(zhFalsePos.rawValue)"),
          assertCheck(zhFalsePos.contains(.summer) && zhFalsePos.contains(.rain), "梅雨 should match summer + rain") else {
        return 1
    }
    let multiSeason = SeasonalImageryIndex.computeFlags(title: "四季", tags: [], text: "春风拂柳，荷花映日，秋霜染枫，飞雪漫天", translation: "")
    guard assertCheck(multiSeason.intersection(ImageryFlags.allSeasons).isEmpty, "Multi-season (>=3) poem must clear season specificity") else {
        return 1
    }
    let winterMoon = SeasonalImageryIndex.computeFlags(title: "冬夜", tags: [], text: "明月照飞雪", translation: "")
    guard assertCheck(winterMoon.contains(.moon) && winterMoon.contains(.snow) && winterMoon.contains(.winter) && !winterMoon.contains(.spring), "明月照飞雪 seasonal match failed") else {
        return 1
    }

    // Regression 3: Fast seasonal sync rebuild (< 1.0s) & zero index work when seasonalSelection is disabled
    let t0 = DispatchTime.now()
    let perfIndex = SeasonalImageryIndex()
    perfIndex.rebuildSync(poems: pool)
    let rebuildSec = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1_000_000_000.0
    guard assertCheck(perfIndex.indexedCount > 0 && rebuildSec < 1.0, String(format: "seasonal rebuild too slow: %.3fs", rebuildSec)) else {
        return 1
    }
    var disabledSeasonalSettings = settings
    disabledSeasonalSettings.seasonalSelection = false
    let disabledEngine = RotationEngine(settings: disabledSeasonalSettings, persistChanges: false)
    disabledEngine.reloadLibraries(advanceIfNeeded: false)
    guard assertCheck(disabledEngine.seasonalIndexedPoemCount == 0, "seasonalIndex should remain empty when seasonalSelection is false") else {
        return 1
    }

    print("SELF-TEST PASS")
    print("libraryDir=\(engine.libraryDir.path)")
    print("public=\(pubCount) private=\(privCount) pool=\(pool.count)")
    print("songCiMasters=\(engine.count(for: .songCiMasters)) modernAndContemporary=\(engine.count(for: .modernAndContemporary))")
    print(String(format: "ciStanzaSplits=%d/%d verticalEligible=%d verticalMatrix=%d seasonalRebuild=%.3fs", splitCiCount, ciPoems.count, verticalEligibleCount, verticalChecks, rebuildSec))
    print("Phases 1-6 (v1.5 + v1.6) regression assertions passed")
    return 0
}

// MARK: - 10,000-Draw Rotation Benchmark (Old v1.0 vs New v1.2.1)

private struct BenchmarkMetrics {
    let name: String
    let totalDraws: Int
    let groupCounts: [PoemGroup: Int]
    let uniquePoems: Int
    let totalPool: Int
    let recent300Repeats: Int
    let recent5AuthorRepeats: Int
    let avgDaily160Repeats: Double
    let singlePoemForeignSharePct: Double
}

private func simulateBenchmark(name: String, draws: Int, pool: [NormalizedPoem], picker: (_ history: [NormalizedPoem]) -> NormalizedPoem) -> BenchmarkMetrics {
    var history: [NormalizedPoem] = []
    history.reserveCapacity(draws)
    var groupCounts: [PoemGroup: Int] = [:]
    var recent300Repeats = 0
    var recent5AuthorRepeats = 0
    var uniqueSet = Set<String>()

    let foreignAuthorsCount = Dictionary(grouping: pool.filter { $0.group == .foreign }, by: \.author)
    let singleForeignKeys = Set(foreignAuthorsCount.values.filter { $0.count == 1 }.flatMap { $0.map(\.key) })
    var singleForeignHits = 0

    for _ in 0..<draws {
        let picked = picker(history)
        if history.suffix(300).contains(where: { $0.key == picked.key }) {
            recent300Repeats += 1
        }
        if history.suffix(5).contains(where: { $0.author == picked.author }) {
            recent5AuthorRepeats += 1
        }
        history.append(picked)
        uniqueSet.insert(picked.key)
        groupCounts[picked.group, default: 0] += 1
        if singleForeignKeys.contains(picked.key) {
            singleForeignHits += 1
        }
    }

    var chunkRepeatsTotal = 0
    let chunks = draws / 160
    for c in 0..<chunks {
        let slice = history[(c * 160)..<((c + 1) * 160)]
        let uniq = Set(slice.map(\.key)).count
        chunkRepeatsTotal += (160 - uniq)
    }

    return BenchmarkMetrics(
        name: name,
        totalDraws: draws,
        groupCounts: groupCounts,
        uniquePoems: uniqueSet.count,
        totalPool: pool.count,
        recent300Repeats: recent300Repeats,
        recent5AuthorRepeats: recent5AuthorRepeats,
        avgDaily160Repeats: chunks > 0 ? Double(chunkRepeatsTotal) / Double(chunks) : 0.0,
        singlePoemForeignSharePct: Double(singleForeignHits) * 100.0 / Double(draws)
    )
}

private func runBenchmark() -> Int32 {
    let settings = LibraryStore.loadSettings(seedOnly: true)
    let baseEngine = RotationEngine(settings: settings, persistChanges: false)
    baseEngine.reloadLibraries(advanceIfNeeded: false)
    let pool = baseEngine.filteredPool(for: .all)
    guard pool.count > 10 else {
        print("BENCHMARK FAIL: pool too small (\(pool.count))")
        return 1
    }

    let draws = 10_000

    let oldMetrics = simulateBenchmark(name: "旧版 v1.0（均等分类+均等作者+仅避上一首）", draws: draws, pool: pool) { hist in
        let ex = hist.last?.key
        let choices = pool.filter { $0.key != ex }
        let byGroup = Dictionary(grouping: choices, by: \.group)
        let g = byGroup.keys.randomElement()!
        let byAuthor = Dictionary(grouping: byGroup[g]!, by: \.author)
        let a = byAuthor.keys.randomElement()!
        return byAuthor[a]!.randomElement()!
    }

    var eqSettings = settings
    eqSettings.categoryWeightMode = .equal
    eqSettings.balanceCategories = true
    eqSettings.balanceAuthors = true
    eqSettings.useSqrtAuthorWeight = true
    let eqEngine = RotationEngine(settings: eqSettings, persistChanges: false)
    eqEngine.reloadLibraries(advanceIfNeeded: false)
    let eqMetrics = simulateBenchmark(name: "新版 v1.2.1（原均衡模式+√N作者+300首记忆）", draws: draws, pool: pool) { _ in
        eqEngine.next(isManual: false)
        return eqEngine.currentPoem!
    }

    var recSettings = eqSettings
    recSettings.categoryWeightMode = .recommended
    let recEngine = RotationEngine(settings: recSettings, persistChanges: false)
    recEngine.reloadLibraries(advanceIfNeeded: false)
    let recMetrics = simulateBenchmark(name: "新版 v1.2.1（推荐比例 30/15/40/15+动态补偿）", draws: draws, pool: pool) { _ in
        recEngine.next(isManual: false)
        return recEngine.currentPoem!
    }

    print("=== 10,000 次轮播模拟对比（诗库总数：\(pool.count) 首）===")
    for m in [oldMetrics, eqMetrics, recMetrics] {
        let cov = Double(m.uniquePoems) * 100.0 / Double(m.totalPool)
        let cPct = Double(m.groupCounts[.classical] ?? 0) * 100.0 / Double(m.totalDraws)
        let mPct = Double(m.groupCounts[.modernChinese] ?? 0) * 100.0 / Double(m.totalDraws)
        let pPct = Double(m.groupCounts[.privateModern] ?? 0) * 100.0 / Double(m.totalDraws)
        let fPct = Double(m.groupCounts[.foreign] ?? 0) * 100.0 / Double(m.totalDraws)
        print("\n[\(m.name)]")
        print(String(format: "  分类分布: 古典 %.1f%% | 近现代 %.1f%% | 私人现当代 %.1f%% | 外国 %.1f%%", cPct, mPct, pPct, fPct))
        print(String(format: "  作品覆盖: %d / %d (%.1f%%)", m.uniquePoems, m.totalPool, cov))
        print(String(format: "  300首近期重复: %d 次 | 日均160次重复: %.1f 次 | 5首内同作者重复: %d 次", m.recent300Repeats, m.avgDaily160Repeats, m.recent5AuthorRepeats))
        print(String(format: "  16位单首外国诗人总占比: %.2f%%", m.singlePoemForeignSharePct))
    }

    // 5-scenario seasonal simulation (2,000 draws each)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    let scenarios: [(label: String, seasonalOn: Bool, date: Date)] = [
        ("春季清晨（清明 07:00）", true, cal.date(from: DateComponents(year: 2026, month: 4, day: 5, hour: 7))!),
        ("夏季正午（夏至 13:00）", true, cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 13))!),
        ("秋季黄昏（秋分 18:00）", true, cal.date(from: DateComponents(year: 2026, month: 9, day: 23, hour: 18))!),
        ("冬季深夜（冬至 23:30）", true, cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 23, minute: 30))!),
        ("应时关闭基线（同冬至夜）", false, cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 23, minute: 30))!),
    ]

    let simIndex = SeasonalImageryIndex()
    simIndex.rebuildSync(poems: pool)
    let simDraws = 2_000
    print("\n=== 五场景应时选诗模拟（各 \(simDraws) 次，推荐比例 30/15/40/15）===")
    for sc in scenarios {
        var scSettings = recSettings
        scSettings.seasonalSelection = sc.seasonalOn
        let scEngine = RotationEngine(settings: scSettings, persistChanges: false)
        scEngine.reloadLibraries(advanceIfNeeded: false)
        let ctx = SeasonalClock.context(for: sc.date, calendar: cal)
        var seasonalMatchedHits = 0
        let scMetrics = simulateBenchmark(name: sc.label, draws: simDraws, pool: pool) { _ in
            scEngine.next(isManual: false, at: sc.date)
            let p = scEngine.currentPoem!
            if simIndex.weightMultiplier(for: p.key, context: ctx) > 1.001 {
                seasonalMatchedHits += 1
            }
            return p
        }
        let cPct = Double(scMetrics.groupCounts[.classical] ?? 0) * 100.0 / Double(simDraws)
        let mPct = Double(scMetrics.groupCounts[.modernChinese] ?? 0) * 100.0 / Double(simDraws)
        let pPct = Double(scMetrics.groupCounts[.privateModern] ?? 0) * 100.0 / Double(simDraws)
        let fPct = Double(scMetrics.groupCounts[.foreign] ?? 0) * 100.0 / Double(simDraws)
        let hitPct = Double(seasonalMatchedHits) * 100.0 / Double(simDraws)
        print(String(format: "  [%@] 分类 %.1f%%/%.1f%%/%.1f%%/%.1f%% | 应时命中 %.1f%% | 300内重复 %d", sc.label, cPct, mPct, pPct, fPct, hitPct, scMetrics.recent300Repeats))
    }
    return 0
}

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

private func runCaptureScreenshots(outputDir: String) -> Int32 {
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

private func runCaptureVerticalMetrics(outputDir: String) -> Int32 {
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

private func runCaptureExcerptScreenshots(outputDir: String) -> Int32 {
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

private func runUpdateCheck() -> Int32 {
    let current = UpdateChecker.currentVersion()
    print("Current: \(current)")
    let semaphore = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var result: Result<UpdateRelease, Error>?
    UpdateChecker.fetchLatest { value in
        lock.lock()
        result = value
        lock.unlock()
        semaphore.signal()
    }
    if semaphore.wait(timeout: .now() + 25) == .timedOut {
        print("UPDATE-CHECK FAIL: timed out")
        return 1
    }
    lock.lock()
    let finalResult = result
    lock.unlock()
    guard let finalResult else {
        print("UPDATE-CHECK FAIL: no result")
        return 1
    }
    switch finalResult {
    case .success(let release):
        print("Latest: \(release.version)")
        print("Release: \(release.htmlURL.absoluteString)")
        if let download = release.downloadURL {
            print("DMG: \(download.absoluteString)")
        }
        if UpdateChecker.isNewer(release.version, than: current) {
            print("UPDATE-AVAILABLE \(release.version)")
            return 2
        }
        print("UP-TO-DATE")
        return 0
    case .failure(let error):
        print("UPDATE-CHECK FAIL: \(error.localizedDescription)")
        return 1
    }
}

if let flagIdx = CommandLine.arguments.firstIndex(of: "--library-dir"),
   flagIdx + 1 < CommandLine.arguments.count {
    LibraryStore.libraryDirectoryOverride = URL(fileURLWithPath: CommandLine.arguments[flagIdx + 1], isDirectory: true)
}

if let path = commandLineValue(for: "--app-support-dir") {
    LibraryStore.appSupportDirectoryOverride = URL(fileURLWithPath: path, isDirectory: true)
}
if let path = commandLineValue(for: "--legacy-library-dir") {
    LibraryStore.legacyLibraryOverride = URL(fileURLWithPath: path, isDirectory: true)
}

if let scenario = commandLineValue(for: "--library-upgrade-test") {
    guard let root = commandLineValue(for: "--test-root") else {
        print("--library-upgrade-test requires --test-root <directory>")
        exit(1)
    }
    exit(runLibraryUpgradeTest(
        scenario: scenario,
        testRootPath: root,
        oldPublicPath: commandLineValue(for: "--old-public"),
        customLibraryPath: commandLineValue(for: "--custom-library-dir")
    ))
}
if CommandLine.arguments.contains("--library-watch-test") {
    exit(runLibraryWatchTest())
}
if CommandLine.arguments.contains("--startup-test") {
    exit(runStartupTest())
}
if CommandLine.arguments.contains("--excerpt-test") {
    exit(runExcerptTest())
}
if CommandLine.arguments.contains("--rc2-settings-test") {
    exit(runRC2SettingsTest())
}
if CommandLine.arguments.contains("--management-test") {
    exit(runManagementTest())
}
if let outputDir = commandLineValue(for: "--ui-acceptance-test") {
    exit(runUIAcceptanceTest(outputDir: outputDir))
}
if CommandLine.arguments.contains("--desktop-menu-test") {
    exit(runDesktopMenuTest())
}
if CommandLine.arguments.contains("--legacy-recycle-probe") {
    guard let phase = commandLineValue(for: "--legacy-recycle-probe"),
          let root = commandLineValue(for: "--test-root") else {
        print("--legacy-recycle-probe requires write|read and --test-root")
        exit(2)
    }
    exit(runLegacyRecycleProbe(phase: phase, rootPath: root))
}
if CommandLine.arguments.contains("--settings-write-test") {
    exit(runSettingsWriteProbe())
}
if CommandLine.arguments.contains("--settings-read-test") {
    exit(runSettingsReadProbe())
}
if let outputDir = commandLineValue(for: "--lookup-test") {
    exit(runLookupTest(outputDir: outputDir))
}

if CommandLine.arguments.contains("--self-test") {
    exit(runSelfTest())
} else if CommandLine.arguments.contains("--benchmark") {
    exit(runBenchmark())
} else if CommandLine.arguments.contains("--smoke-test") {
    exit(runSmokeTest())
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--capture-screenshots"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runCaptureScreenshots(outputDir: CommandLine.arguments[capIdx + 1]))
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--capture-vertical-metrics"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runCaptureVerticalMetrics(outputDir: CommandLine.arguments[capIdx + 1]))
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--capture-excerpt-screenshots"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runCaptureExcerptScreenshots(outputDir: CommandLine.arguments[capIdx + 1]))
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--capture-management-screenshots"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runCaptureManagementScreenshots(outputDir: CommandLine.arguments[capIdx + 1]))
} else if CommandLine.arguments.contains("--check-update") {
    exit(runUpdateCheck())
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
