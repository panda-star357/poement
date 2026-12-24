import AppKit
import Foundation

// MARK: - Self Test (Phases 1 - 4 + v1.2.1 Regression)

func runSelfTest() -> Int32 {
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

        // A decoding failure must never look like a new, empty library.
        let damaged = Data([0xff, 0xfe, 0x81])
        try damaged.write(to: privURL)
        let attempted = try? LibraryStore.appendPrivatePoem(title: "测试", author: "测试", era: "当代", text: "第一行\n第二行", in: tmpDir)
        guard assertCheck(attempted == nil && (try? Data(contentsOf: privURL)) == damaged,
                          "invalid private bytes overwritten") else { return 1 }
        let brokenImport = tmpDir.appendingPathComponent("broken.JSON")
        try invalidJSON.write(to: brokenImport)
        let parsed = try? PoemImporter.parseFile(brokenImport)
        guard assertCheck(parsed == nil, "malformed JSON imported as poetry") else { return 1 }

        try Data("[{\"title\":\"测试\",\"text\":\"一句\"}]".utf8).write(to: brokenImport)
        let validImport = try PoemImporter.parseFile(brokenImport)
        guard assertCheck(validImport.count == 1, "valid JSON import rejected") else { return 1 }
        let recovery = tmpDir.appendingPathComponent("recovery.json")
        try Data(validPrivSeed.utf8).write(to: recovery)
        let recovered = try LibraryStore.restorePrivateBackup(from: recovery, in: tmpDir)
        guard let preserved = recovered.preRestoreSnapshot,
              assertCheck((try? Data(contentsOf: preserved)) == damaged, "restore lost damaged original") else { return 1 }

        // A store appearing or disappearing is also a concurrent change.
        let conflictDir = tmpDir.appendingPathComponent("preferences-conflict")
        let prefURL = PoemManagementFiles.preferencesURL(in: conflictDir)
        let prefs = PoemPreferencesFile()
        let firstWrite = try PoemPreferencesStore.save(prefs, to: conflictDir, previousData: nil)
        do {
            _ = try PoemPreferencesStore.save(prefs, to: conflictDir, previousData: nil)
            _ = assertCheck(false, "overwrote newly created preferences")
            return 1
        } catch PoemManagementError.writeBusy { }
        guard assertCheck((try? Data(contentsOf: prefURL)) == firstWrite, "preferences changed") else { return 1 }
        try fm.removeItem(at: prefURL)
        do {
            _ = try PoemPreferencesStore.save(prefs, to: conflictDir, previousData: firstWrite)
            _ = assertCheck(false, "recreated deleted preferences")
            return 1
        } catch PoemManagementError.writeBusy { }
        guard assertCheck(!fm.fileExists(atPath: prefURL.path), "preferences unexpectedly recreated") else { return 1 }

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
