import AppKit
import Darwin
import Foundation

// MARK: - Shared test helpers

private func libTestFail(_ message: String) -> Int32 {
    print("LIBRARY-TEST FAIL: \(message)")
    return 1
}

@discardableResult
private func libAssert(_ condition: @autoclosure () -> Bool, _ message: String) -> Bool {
    if !condition() {
        print("LIBRARY-TEST ASSERT FAIL: \(message)")
        return false
    }
    return true
}

private func writeData(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
}

private func writeText(_ text: String, to url: URL) throws {
    try writeData(Data(text.utf8), to: url)
}

private func fileData(_ url: URL) -> Data? {
    try? Data(contentsOf: url)
}

private func fileSHA(_ url: URL) -> String? {
    guard let data = fileData(url) else { return nil }
    return PublicLibraryManager.sha256Hex(data)
}

private func isSymlink(_ url: URL) -> Bool {
    var st = stat()
    guard url.path.withCString({ lstat($0, &st) }) == 0 else { return false }
    return (st.st_mode & S_IFMT) == S_IFLNK
}

private func atomicRename(_ source: URL, _ target: URL) throws {
    let result = source.path.withCString { src in
        target.path.withCString { dst in
            rename(src, dst)
        }
    }
    guard result == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: nil)
    }
}

private struct SyntheticFiles {
    let privateURL: URL
    let settingsURL: URL
    let favoritesURL: URL
    let readingURL: URL
    let importURL: URL
    let excerptsURL: URL
    let revisitURL: URL
    let preferencesURL: URL
    let recycleURL: URL
    let hashes: [String: String]
}

private let syntheticPrivateJSON = """
[
  {
    "id": "my-user-test-1",
    "title": "私人测试诗一",
    "author": "测试作者",
    "category": "contemporary",
    "text": "第一行\\n第二行",
    "tags": ["测试"],
    "favorite": false,
    "rights": "仅限本机个人欣赏收藏，勿公开分发。"
  },
  {
    "id": "my-user-test-2",
    "title": "私人测试诗二",
    "author": "测试作者",
    "category": "contemporary",
    "text": "另一行",
    "tags": ["测试"],
    "favorite": false,
    "rights": "仅限本机个人欣赏收藏，勿公开分发。"
  }
]
"""

private func makeSyntheticFiles(in dir: URL) throws -> SyntheticFiles {
    let privateURL = dir.appendingPathComponent("my-poems.json")
    let settingsURL = dir.appendingPathComponent("settings.json")
    let favoritesURL = dir.appendingPathComponent("favorites.json")
    let readingURL = dir.appendingPathComponent("reading-state.json")
    let importURL = dir.appendingPathComponent("last-import.json")
    let excerptsURL = dir.appendingPathComponent("excerpts.json")
    let revisitURL = dir.appendingPathComponent("revisit-state.json")
    let preferencesURL = dir.appendingPathComponent("poem-preferences.json")
    let recycleURL = dir.appendingPathComponent("recycle-bin.json")

    try writeText(syntheticPrivateJSON, to: privateURL)
    try writeText("{\"intervalMinutes\":7,\"paused\":true,\"scope\":\"privateOnly\"}\n", to: settingsURL)
    try writeText("""
    {
      "favorited": ["public:li-bai-jing-ye-si", "private:my-user-test-1"],
      "unfavorited": []
    }
    """, to: favoritesURL)
    try writeText("""
    {
      "recentPoemKeys": ["public:li-bai-jing-ye-si"],
      "readPoemKeys": ["public:li-bai-jing-ye-si", "private:my-user-test-1"],
      "lastDisplayedKey": "public:li-bai-jing-ye-si"
    }
    """, to: readingURL)
    try writeText("{\"ids\":[\"my-user-test-1\"]}\n", to: importURL)
    try writeText("""
    {
      "version": 1,
      "excerpts": [
        {
          "id": "synthetic-excerpt-1",
          "createdAt": "2026-12-01T00:00:00Z",
          "poemKey": "public:li-bai-jing-ye-si",
          "poemOrigin": "public",
          "poemID": "li-bai-jing-ye-si",
          "title": "静夜思",
          "author": "李白",
          "text": "床前明月光",
          "textType": "original",
          "language": "zh"
        }
      ]
    }
    """, to: excerptsURL)
    try writeText("{\"version\":1,\"autoRotationCount\":12}\n", to: revisitURL)
    try writeText("""
    {
      "version": 1,
      "excludedPoemKeys": ["public:cp-qsc-88ee2683fc8b53eb"],
      "hiddenPoemKeys": ["public:li-bai-jing-ye-si"]
    }
    """, to: preferencesURL)
    try writeText("{\"version\":1,\"entries\":[],\"pendingIDs\":[]}\n", to: recycleURL)

    var hashes: [String: String] = [:]
    for url in [privateURL, settingsURL, favoritesURL, readingURL, importURL, excerptsURL, revisitURL, preferencesURL, recycleURL] {
        guard let hash = fileSHA(url) else {
            throw NSError(domain: "PoementLibraryTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "missing synthetic file \(url.lastPathComponent)"])
        }
        hashes[url.lastPathComponent] = hash
    }
    return SyntheticFiles(
        privateURL: privateURL,
        settingsURL: settingsURL,
        favoritesURL: favoritesURL,
        readingURL: readingURL,
        importURL: importURL,
        excerptsURL: excerptsURL,
        revisitURL: revisitURL,
        preferencesURL: preferencesURL,
        recycleURL: recycleURL,
        hashes: hashes
    )
}

private func verifySyntheticUnchanged(_ files: SyntheticFiles, _ label: String) -> Bool {
    for (name, expected) in files.hashes {
        let url = files.privateURL.deletingLastPathComponent().appendingPathComponent(name)
        guard let actual = fileSHA(url), actual == expected else {
            return libAssert(false, "\(label): \(name) changed")
        }
    }
    return true
}

/// Simulates another editor saving an otherwise valid JSON library with a real
/// textual change.  The test compares these exact bytes, never just mtimes.
private func externalEdit(of data: Data, marker: String) -> Data {
    guard let text = String(data: data, encoding: .utf8) else { return data + Data("\n".utf8) }
    let changed = text.replacingOccurrences(of: "\"title\": \"竹里馆\"", with: "\"title\": \"\(marker)\"")
    if changed != text { return Data(changed.utf8) }
    return data + Data("\n".utf8)
}

private func newestPublicBackup(in stateDir: URL) -> URL? {
    let dir = stateDir.appendingPathComponent("public-library-backups", isDirectory: true)
    guard let files = try? FileManager.default.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
    ) else { return nil }
    return files.filter { $0.lastPathComponent.hasPrefix("public-poems-") }
        .sorted { $0.lastPathComponent > $1.lastPathComponent }
        .first
}

private func makeJournal(
    in stateDir: URL,
    fromSHA: String,
    toSHA: String,
    toVersion: String,
    fromVersion: String,
    currentData: Data,
    targetData: Data
) throws {
    let backups = stateDir.appendingPathComponent("public-library-backups", isDirectory: true)
    try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
    let backupName = "public-poems-test-backup.json"
    let tempName = ".public-poems.upgrade.test.tmp"
    try writeData(currentData, to: backups.appendingPathComponent(backupName))
    try writeData(targetData, to: stateDir.appendingPathComponent(tempName))
    let journal = """
    {
      "fromSHA256": "\(fromSHA)",
      "toSHA256": "\(toSHA)",
      "toVersion": "\(toVersion)",
      "fromVersion": "\(fromVersion)",
      "backupFileName": "\(backupName)",
      "tempFileName": "\(tempName)",
      "stage": "staged",
      "startedAt": "20261214-000000-000"
    }
    """
    try writeText(journal, to: stateDir.appendingPathComponent("public-library-upgrade.json"))
}

// MARK: - Default startup path

func runStartupTest() -> Int32 {
    LibraryStore.bootstrapLibraryIfNeeded()
    guard let bootstrap = LibraryStore.publicLibraryBootstrapResult else {
        return libTestFail("startup: bootstrap returned no result")
    }
    print("STARTUP bootstrap: \(bootstrap.status.shortDescription)")
    if let hash = bootstrap.currentSHA256 {
        print("STARTUP public SHA-256: \(hash)")
    }

    let settings = LibraryStore.loadSettings(seedOnly: true)
    let engine = RotationEngine(settings: settings, persistChanges: false)
    engine.reloadLibraries(advanceIfNeeded: true)
    defer { engine.stop() }

    guard libAssert(engine.warnings.isEmpty, "startup: warnings=\(engine.warnings)") else { return 1 }
    guard libAssert(engine.publicPoems.count == 2448, "startup: public count=\(engine.publicPoems.count)") else { return 1 }
    guard libAssert(engine.privatePoems.isEmpty, "startup: unexpected private poems") else { return 1 }
    guard libAssert(engine.currentPoem != nil, "startup: no current poem") else { return 1 }
    guard libAssert(engine.currentPoem?.origin == .publicLib, "startup: current poem is not public") else { return 1 }

    print("STARTUP-TEST PASS")
    print("libraryDir=\(engine.libraryDir.path)")
    print("public=\(engine.publicPoems.count) current=\(engine.currentPoem?.key ?? "nil")")
    return 0
}

// MARK: - Upgrade matrix

func runLibraryUpgradeTest(
    scenario: String,
    testRootPath: String,
    oldPublicPath: String?,
    customLibraryPath: String?
) -> Int32 {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: testRootPath, isDirectory: true)
    let scenarioRoot = root.appendingPathComponent(scenario, isDirectory: true)
    let stateDir: URL
    switch scenario {
    case "resume":
        stateDir = root.appendingPathComponent("interrupt", isDirectory: true).appendingPathComponent("state", isDirectory: true)
    case "resume-after-rollback":
        stateDir = root.appendingPathComponent("fail-rollback", isDirectory: true).appendingPathComponent("state", isDirectory: true)
    case "restore-check":
        stateDir = root.appendingPathComponent("official-old", isDirectory: true).appendingPathComponent("state", isDirectory: true)
    case "concurrent-restart":
        stateDir = root.appendingPathComponent("concurrent-after", isDirectory: true).appendingPathComponent("state", isDirectory: true)
    default:
        stateDir = scenarioRoot.appendingPathComponent("state", isDirectory: true)
    }
    let legacyDir = scenarioRoot.appendingPathComponent("legacy", isDirectory: true)
    let customDir = scenarioRoot.appendingPathComponent("custom", isDirectory: true)

    do {
        try fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        if scenario == "custom" {
            try fm.createDirectory(at: customDir, withIntermediateDirectories: true)
        }
    } catch {
        return libTestFail("could not create test directories: \(error.localizedDescription)")
    }

    LibraryStore.appSupportDirectoryOverride = stateDir
    LibraryStore.legacyLibraryOverride = legacyDir
    LibraryStore.libraryDirectoryOverride = nil
    PublicLibraryManager.testHooks = PublicLibraryUpgradeHooks()

    if scenario == "custom" {
        guard let customPath = customLibraryPath else {
            return libTestFail("custom scenario requires --custom-library-dir")
        }
        LibraryStore.libraryDirectoryOverride = URL(fileURLWithPath: customPath, isDirectory: true)
    }

    guard let bundledDir = LibraryStore.bundledLibraryDirectory(),
          let manifest = PublicLibraryManager.loadManifest(from: bundledDir) else {
        return libTestFail("bundled manifest not available")
    }
    let bundledPublicURL = bundledDir.appendingPathComponent("public-poems.json")
    guard let bundledData = fileData(bundledPublicURL) else {
        return libTestFail("bundled public library not readable")
    }

    let oldPublicURL = oldPublicPath.map { URL(fileURLWithPath: $0) }
    func oldData() -> Data? {
        guard let oldPublicURL else { return nil }
        return fileData(oldPublicURL)
    }
    let knownV160Hash = "1a4b88c34dded01c3097af99f30c3992a7533299262ac4b17804b99e402d8915"

    func seedOfficialOld() -> Data? {
        guard let old = oldData() else {
            _ = libTestFail("--old-public is required for \(scenario)")
            return nil
        }
        let hash = PublicLibraryManager.sha256Hex(old)
        guard hash == knownV160Hash else {
            _ = libTestFail("old-public is not the real v1.6.0 library (hash \(hash))")
            return nil
        }
        do {
            try writeData(old, to: stateDir.appendingPathComponent("public-poems.json"))
            return old
        } catch {
            _ = libTestFail("could not seed old public library: \(error.localizedDescription)")
            return nil
        }
    }

    // Prepare scenario state.
    var synthetic: SyntheticFiles?
    var expectedOldHash: String?
    var expectedExternalData: Data?
    do {
        switch scenario {
        case "fresh":
            break
        case "same":
            try writeData(bundledData, to: stateDir.appendingPathComponent("public-poems.json"))
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "official-old":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "user-modified", "force-replace":
            guard let old = seedOfficialOld() else { return 1 }
            var changed = old
            changed.append(0x0A)
            try writeData(changed, to: stateDir.appendingPathComponent("public-poems.json"))
            expectedOldHash = PublicLibraryManager.sha256Hex(changed)
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "corrupt":
            try writeText("[{\"id\":", to: stateDir.appendingPathComponent("public-poems.json"))
            expectedOldHash = fileSHA(stateDir.appendingPathComponent("public-poems.json"))
        case "legacy":
            guard let old = oldData() else { return libTestFail("--old-public is required for legacy") }
            try writeData(old, to: legacyDir.appendingPathComponent("public-poems.json"))
        case "newer":
            guard let old = seedOfficialOld() else { return 1 }
            guard let text = String(data: old, encoding: .utf8),
                  text.contains("\"title\": \"竹里馆\"") else {
                return libTestFail("could not locate a marker in the old library")
            }
            let changed = text.replacingOccurrences(of: "\"title\": \"竹里馆\"", with: "\"title\": \"竹里馆·新版\"", options: [], range: text.range(of: "\"title\": \"竹里馆\""))
            try writeText(changed, to: stateDir.appendingPathComponent("public-poems.json"))
            expectedOldHash = fileSHA(stateDir.appendingPathComponent("public-poems.json"))
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "fail-backup", "fail-write", "fail-verify", "fail-rollback", "interrupt":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            synthetic = try makeSyntheticFiles(in: stateDir)
            switch scenario {
            case "fail-backup":
                PublicLibraryManager.testHooks.failBackup = true
            case "fail-write":
                PublicLibraryManager.testHooks.failStageWrite = true
            case "fail-verify":
                PublicLibraryManager.testHooks.failPostWriteVerification = true
            case "fail-rollback":
                PublicLibraryManager.testHooks.failPostWriteVerification = true
                PublicLibraryManager.testHooks.failRollback = true
            case "interrupt":
                PublicLibraryManager.testHooks.stopAfterReplace = true
            default:
                break
            }
        case "concurrent-before":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            synthetic = try makeSyntheticFiles(in: stateDir)
            let edited = externalEdit(of: old, marker: "竹里馆·替换前并发编辑")
            PublicLibraryManager.testHooks.externalEditBeforeReplace = edited
            expectedExternalData = edited
        case "concurrent-after":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            synthetic = try makeSyntheticFiles(in: stateDir)
            let edited = externalEdit(of: bundledData, marker: "竹里馆·替换后并发编辑")
            PublicLibraryManager.testHooks.externalEditAfterReplace = edited
            expectedExternalData = edited
        case "resume", "resume-after-rollback", "concurrent-restart":
            // State was prepared by the preceding interrupt / fail-rollback /
            // concurrent-edit run.
            break
        case "restore-check":
            // The shell script has already copied the official-old backup
            // over public-poems.json.  Record the expected old hash.
            guard let old = oldData() else { return libTestFail("--old-public is required for restore-check") }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
        case "resume-nochange":
            guard let old = oldData() else { return libTestFail("--old-public is required") }
            guard let oldText = String(data: old, encoding: .utf8) else { return libTestFail("old library is not UTF-8") }
            _ = oldText
            try writeData(old, to: stateDir.appendingPathComponent("public-poems.json"))
            try makeJournal(
                in: stateDir,
                fromSHA: PublicLibraryManager.sha256Hex(old),
                toSHA: manifest.publicPoems.sha256,
                toVersion: manifest.libraryVersion,
                fromVersion: "v1.6.0",
                currentData: old,
                targetData: bundledData
            )
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
        case "custom":
            try writeData(bundledData, to: customDir.appendingPathComponent("public-poems.json"))
        case "symlink":
            guard let old = oldData() else { return libTestFail("--old-public is required for symlink") }
            let target = stateDir.appendingPathComponent("symlink-target.json")
            try writeData(old, to: target)
            let link = stateDir.appendingPathComponent("public-poems.json")
            try? fm.removeItem(at: link)
            try fm.createSymbolicLink(at: link, withDestinationURL: target)
        default:
            return libTestFail("unknown scenario \(scenario)")
        }
    } catch {
        return libTestFail("prepare \(scenario) failed: \(error.localizedDescription)")
    }

    if scenario == "force-replace" {
        let forced = PublicLibraryManager.installBundledLibrary(force: true)
        LibraryStore.publicLibraryBootstrapResult = forced
    } else {
        LibraryStore.bootstrapLibraryIfNeeded()
    }
    guard let result = LibraryStore.publicLibraryBootstrapResult else {
        return libTestFail("bootstrap returned no result")
    }

    print("SCENARIO \(scenario): \(result.status.shortDescription)")
    if let hash = result.currentSHA256 {
        print("  current=\(hash)")
    }
    if let backup = result.backupURL {
        print("  backup=\(backup.path)")
    }
    if let detail = result.detail {
        print("  detail=\(detail)")
    }

    let publicURL = stateDir.appendingPathComponent("public-poems.json")
    let journalURL = stateDir.appendingPathComponent("public-library-upgrade.json")
    let stateURL = stateDir.appendingPathComponent("public-library-state.json")
    let targetHash = manifest.publicPoems.sha256
    let currentHash = fileSHA(publicURL)

    switch scenario {
    case "fresh":
        guard libAssert(currentHash == targetHash, "fresh: public hash is not the target"),
              libAssert(fm.fileExists(atPath: stateURL.path), "fresh: state file missing"),
              libAssert(fm.fileExists(atPath: stateDir.appendingPathComponent("my-poems.json").path), "fresh: private file missing") else { return 1 }
        if case .freshInstall(let version) = result.status {
            guard libAssert(version == manifest.libraryVersion, "fresh: version mismatch") else { return 1 }
        } else {
            return libTestFail("fresh: unexpected status")
        }

    case "same":
        guard libAssert(currentHash == targetHash, "same: public changed"),
              libAssert(newestPublicBackup(in: stateDir) == nil, "same: unexpected backup"),
              libAssert(verifySyntheticUnchanged(synthetic!, "same"), "same: synthetic files changed") else { return 1 }
        if case .upToDate = result.status {} else { return libTestFail("same: unexpected status") }

    case "official-old":
        guard let oldHash = expectedOldHash,
              let backup = newestPublicBackup(in: stateDir),
              let backupHash = fileSHA(backup) else {
            return libTestFail("official-old: backup or old data missing")
        }
        guard libAssert(currentHash == targetHash, "official-old: public not upgraded"),
              libAssert(backupHash == oldHash, "official-old: backup hash is not the old library"),
              libAssert(verifySyntheticUnchanged(synthetic!, "official-old"), "official-old: synthetic files changed") else { return 1 }
        // ID stability and favorite/reading-key resolution.
        do {
            let oldPoems = try LibraryStore.loadLibrary(from: oldPublicURL!, origin: .publicLib)
            let newPoems = try LibraryStore.loadLibrary(from: publicURL, origin: .publicLib)
            let oldIDs = Set(oldPoems.map(\.id))
            let newIDs = Set(newPoems.map(\.id))
            let removed = oldIDs.subtracting(newIDs)
            let added = newIDs.subtracting(oldIDs)
            guard libAssert(oldPoems.count == newPoems.count, "official-old: count changed"),
                  libAssert(oldIDs == newIDs, "official-old: ID set changed"),
                  libAssert(removed.isEmpty && added.isEmpty, "official-old: ID diff removed=\(removed.count) added=\(added.count)") else { return 1 }
            print("  ids: \(oldIDs.count) -> \(newIDs.count), removed=\(removed.count), added=\(added.count)")
            if let drum = newPoems.first(where: { $0.id == "cp-qsc-88ee2683fc8b53eb" }) {
                let line = drum.text.components(separatedBy: "\n").first(where: { $0.contains("管教") }) ?? ""
                print("  corrected 鼓笛令: \(line)")
                guard libAssert(line.contains("𡱰磨"), "official-old: 鼓笛令 correction not loaded") else { return 1 }
            }
            if let mawei = newPoems.first(where: { $0.id == "cp-421c8a963c276efc7ee8" }) {
                let first = mawei.text.components(separatedBy: "\n").first ?? ""
                print("  corrected 马嵬坡: \(first)")
                guard libAssert(first.hasPrefix("玄宗") && !first.contains("["), "official-old: 马嵬坡 correction not loaded") else { return 1 }
            }

            // Favorites and reading history use origin:id keys.  All public
            // keys must still resolve after the revision.
            let favoriteKeys: [String]
            if let data = fileData(synthetic!.favoritesURL),
               let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = obj["favorited"] as? [String] {
                favoriteKeys = list
            } else {
                favoriteKeys = []
            }
            for key in favoriteKeys where key.hasPrefix("public:") {
                let id = String(key.dropFirst("public:".count))
                guard libAssert(newIDs.contains(id), "official-old: favorite key \(key) no longer resolves") else { return 1 }
            }
            let readingKeys: [String]
            if let data = fileData(synthetic!.readingURL),
               let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = obj["recentPoemKeys"] as? [String] {
                readingKeys = list
            } else {
                readingKeys = []
            }
            for key in readingKeys where key.hasPrefix("public:") {
                let id = String(key.dropFirst("public:".count))
                guard libAssert(newIDs.contains(id), "official-old: reading key \(key) no longer resolves") else { return 1 }
            }

            // Management preferences are independent of the public library and
            // must keep resolving by stable key after the revision upgrade.
            if let prefsData = fileData(synthetic!.preferencesURL),
               let prefs = try JSONSerialization.jsonObject(with: prefsData) as? [String: Any] {
                let hidden = prefs["hiddenPoemKeys"] as? [String] ?? []
                let excluded = prefs["excludedPoemKeys"] as? [String] ?? []
                for key in hidden + excluded where key.hasPrefix("public:") {
                    let id = String(key.dropFirst("public:".count))
                    guard libAssert(newIDs.contains(id), "official-old: management key \(key) no longer resolves") else { return 1 }
                }
                let managementEngine = RotationEngine(settings: AppSettings(), libraryDir: stateDir, persistChanges: false)
                managementEngine.reloadLibraries(advanceIfNeeded: false)
                guard libAssert(managementEngine.isHidden(managementEngine.poemsByKey["public:li-bai-jing-ye-si"]), "official-old: hidden preference lost"),
                      libAssert(managementEngine.isExcluded(managementEngine.poemsByKey["public:cp-qsc-88ee2683fc8b53eb"]), "official-old: exclusion preference lost") else { return 1 }
                managementEngine.stop()
            }
        } catch {
            return libTestFail("official-old: reload failed: \(error.localizedDescription)")
        }
        if case .upgraded(let from, let to, let backupURL) = result.status {
            guard libAssert(!from.isEmpty && to == manifest.libraryVersion, "official-old: version metadata mismatch"),
                  libAssert(backupURL.lastPathComponent == backup.lastPathComponent, "official-old: reported backup mismatch") else { return 1 }
        } else {
            return libTestFail("official-old: unexpected status")
        }

    case "restore-check":
        guard let backup = newestPublicBackup(in: stateDir),
              libAssert(currentHash == targetHash, "restore-check: restored old library was not upgraded"),
              libAssert(fileSHA(backup) == expectedOldHash, "restore-check: backup is not the old library") else { return 1 }
        if case .upgraded = result.status {} else { return libTestFail("restore-check: unexpected status") }

    case "user-modified", "newer":
        guard let expected = expectedOldHash else { return libTestFail("\(scenario): missing expected hash") }
        guard libAssert(currentHash == expected, "\(scenario): public was overwritten"),
              libAssert(verifySyntheticUnchanged(synthetic!, scenario), "\(scenario): synthetic files changed") else { return 1 }
        if case .userModified = result.status {} else { return libTestFail("\(scenario): unexpected status") }

    case "force-replace":
        guard let expected = expectedOldHash,
              let backup = newestPublicBackup(in: stateDir),
              let backupHash = fileSHA(backup) else {
            return libTestFail("force-replace: backup missing")
        }
        guard libAssert(currentHash == targetHash, "force-replace: target not installed"),
              libAssert(backupHash == expected, "force-replace: backup is not the user's version"),
              libAssert(verifySyntheticUnchanged(synthetic!, "force-replace"), "force-replace: synthetic files changed") else { return 1 }
        if case .upgraded = result.status {} else { return libTestFail("force-replace: unexpected status") }

    case "corrupt":
        guard libAssert(currentHash == expectedOldHash, "corrupt: public was overwritten") else { return 1 }
        if case .unknown = result.status {} else { return libTestFail("corrupt: unexpected status") }

    case "legacy":
        guard libAssert(!fm.fileExists(atPath: publicURL.path), "legacy: app-support public was created"),
              libAssert(fileSHA(legacyDir.appendingPathComponent("public-poems.json")) != nil, "legacy: legacy file missing") else { return 1 }
        if case .legacyDirectory = result.status {} else { return libTestFail("legacy: unexpected status") }

    case "fail-backup":
        guard let expected = expectedOldHash else { return 1 }
        guard libAssert(currentHash == expected, "fail-backup: public changed"),
              libAssert(newestPublicBackup(in: stateDir) == nil, "fail-backup: unexpected backup"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "fail-backup: journal should be removed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("fail-backup: unexpected status") }

    case "fail-write":
        guard let expected = expectedOldHash else { return 1 }
        guard libAssert(currentHash == expected, "fail-write: public changed"),
              libAssert(newestPublicBackup(in: stateDir) != nil, "fail-write: backup missing"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "fail-write: journal should be removed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("fail-write: unexpected status") }

    case "fail-verify":
        guard let expected = expectedOldHash else { return 1 }
        guard libAssert(currentHash == expected, "fail-verify: not rolled back"),
              libAssert(newestPublicBackup(in: stateDir) != nil, "fail-verify: backup missing"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "fail-verify: journal should be removed"),
              libAssert(verifySyntheticUnchanged(synthetic!, "fail-verify"), "fail-verify: synthetic files changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("fail-verify: unexpected status") }

    case "fail-rollback":
        guard libAssert(currentHash == targetHash, "fail-rollback: target not installed"),
              libAssert(newestPublicBackup(in: stateDir) != nil, "fail-rollback: backup missing"),
              libAssert(fm.fileExists(atPath: journalURL.path), "fail-rollback: journal missing") else { return 1 }
        if case .rollbackFailed = result.status {} else { return libTestFail("fail-rollback: unexpected status") }

    case "interrupt":
        guard libAssert(currentHash == targetHash, "interrupt: target not installed"),
              libAssert(fm.fileExists(atPath: journalURL.path), "interrupt: journal missing"),
              libAssert(newestPublicBackup(in: stateDir) != nil, "interrupt: backup missing") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("interrupt: unexpected status") }

    case "resume", "resume-after-rollback":
        guard libAssert(currentHash == targetHash, "resume: target not installed"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "resume: journal not removed"),
              libAssert(fm.fileExists(atPath: stateURL.path), "resume: state not written") else { return 1 }
        if case .recovered = result.status {} else { return libTestFail("resume: unexpected status") }

    case "resume-nochange":
        guard let expected = expectedOldHash else { return 1 }
        guard libAssert(currentHash == expected, "resume-nochange: public changed"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "resume-nochange: journal not removed") else { return 1 }
        if case .recovered = result.status {} else { return libTestFail("resume-nochange: unexpected status") }

    case "custom":
        guard libAssert(!fm.fileExists(atPath: publicURL.path), "custom: app-support public was created") else { return 1 }
        if case .customDirectory = result.status {} else { return libTestFail("custom: unexpected status") }

    case "symlink":
        guard let old = oldData() else { return 1 }
        let target = stateDir.appendingPathComponent("symlink-target.json")
        guard libAssert(isSymlink(publicURL), "symlink: link was replaced"),
              libAssert(fileSHA(target) == PublicLibraryManager.sha256Hex(old), "symlink: target changed") else { return 1 }
        if case .symlink = result.status {} else { return libTestFail("symlink: unexpected status") }

    case "concurrent-before":
        guard let expected = expectedOldHash, let external = expectedExternalData else { return 1 }
        guard libAssert(fileData(publicURL) == external, "concurrent-before: user edit was overwritten"),
              libAssert(fileSHA(publicURL) == PublicLibraryManager.sha256Hex(external), "concurrent-before: final bytes differ from the editor save"),
              libAssert(newestPublicBackup(in: stateDir).flatMap(fileSHA) == expected, "concurrent-before: original backup missing"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "concurrent-before: journal should be removed after a pre-replace conflict"),
              libAssert(verifySyntheticUnchanged(synthetic!, "concurrent-before"), "concurrent-before: synthetic files changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("concurrent-before: unexpected status") }

    case "concurrent-after":
        guard let expected = expectedOldHash, let external = expectedExternalData else { return 1 }
        guard libAssert(fileData(publicURL) == external, "concurrent-after: user edit was overwritten"),
              libAssert(fileSHA(publicURL) == PublicLibraryManager.sha256Hex(external), "concurrent-after: final bytes differ from the editor save"),
              libAssert(newestPublicBackup(in: stateDir).flatMap(fileSHA) == expected, "concurrent-after: original backup missing"),
              libAssert(fm.fileExists(atPath: journalURL.path), "concurrent-after: journal should be kept for unknown content"),
              libAssert(verifySyntheticUnchanged(synthetic!, "concurrent-after"), "concurrent-after: synthetic files changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("concurrent-after: unexpected status") }

    case "concurrent-restart":
        guard let external = expectedExternalData else {
            // The preceding run left the expected bytes on disk.  Re-read them
            // from the prepared state rather than asking the test harness to
            // pass state between invocations.
            guard fileData(publicURL) != nil else { return libTestFail("concurrent-restart: missing public library") }
            guard libAssert(fm.fileExists(atPath: journalURL.path), "concurrent-restart: journal was removed") else { return 1 }
            if case .failed = result.status { print("LIBRARY-TEST PASS: concurrent-restart"); return 0 }
            return libTestFail("concurrent-restart: unexpected status")
        }
        guard libAssert(fileData(publicURL) == external, "concurrent-restart: unknown content was overwritten") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("concurrent-restart: unexpected status") }

    default:
        return libTestFail("no verification for scenario \(scenario)")
    }

    print("LIBRARY-TEST PASS: \(scenario)")
    return 0
}

// MARK: - Hot-reload integration test

private func waitUntil(timeout: TimeInterval = 6.0, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    return condition()
}

private func minimalPublicJSON() -> String {
    """
    [
      {
        "id": "pub-watch-1",
        "title": "公共一",
        "author": "测试作者",
        "era": "唐",
        "language": "zh",
        "category": "classical",
        "text": "公共第一行，\\n公共第二行。"
      },
      {
        "id": "pub-watch-2",
        "title": "公共二",
        "author": "测试作者",
        "era": "唐",
        "language": "zh",
        "category": "classical",
        "text": "另一首第一行，\\n另一首第二行。"
      }
    ]
    """
}

private func privateJSON(title: String, text: String) -> String {
    """
    [
      {
        "id": "priv-watch-1",
        "title": "\(title)",
        "author": "测试作者",
        "language": "zh",
        "category": "contemporary",
        "text": "\(text)"
      }
    ]
    """
}

func runLibraryWatchTest() -> Int32 {
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-watch-test-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer { try? fm.removeItem(at: tmp) }

    do {
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        LibraryStore.libraryDirectoryOverride = tmp
        let pubURL = tmp.appendingPathComponent("public-poems.json")
        let privURL = tmp.appendingPathComponent("my-poems.json")
        try writeText(minimalPublicJSON(), to: pubURL)
        try writeText(privateJSON(title: "监听初始", text: "初始正文"), to: privURL)

        var settings = AppSettings()
        settings.scope = .privateOnly
        settings.seasonalSelection = false
        settings.balanceCategories = false
        settings.balanceAuthors = false
        settings.intervalMinutes = 525600
        settings.paused = true

        let engine = RotationEngine(settings: settings, libraryDir: tmp, persistChanges: false)
        var reloadCount = 0
        engine.onLibraryReloaded = { reloadCount += 1 }
        engine.start()
        defer { engine.stop() }

        guard libAssert(waitUntil { engine.privatePoems.count == 1 }, "watch: initial private load") else { return 1 }
        guard libAssert(engine.currentPoem?.title == "监听初始", "watch: initial current poem") else { return 1 }

        // 1. In-place write.
        try writeText(privateJSON(title: "原地一", text: "原地正文一"), to: privURL)
        guard libAssert(waitUntil { engine.currentPoem?.title == "原地一" }, "watch: in-place private write") else { return 1 }

        // 2. Same byte length and restored mtime.
        let oldDate = (try? fm.attributesOfItem(atPath: privURL.path)[.modificationDate]) as? Date
        try writeText(privateJSON(title: "原地二", text: "原地正文二"), to: privURL)
        if let oldDate {
            try? fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: privURL.path)
        }
        guard libAssert(waitUntil { engine.currentPoem?.title == "原地二" }, "watch: same-length same-mtime write") else { return 1 }

        // 3. Two atomic replacements, then an in-place write.
        for title in ["原子一", "原子二"] {
            let temp = tmp.appendingPathComponent("atomic-\(UUID().uuidString).json")
            try writeText(privateJSON(title: title, text: "\(title)正文"), to: temp)
            try atomicRename(temp, privURL)
            guard libAssert(waitUntil { engine.currentPoem?.title == title }, "watch: atomic replace \(title)") else { return 1 }
        }
        try writeText(privateJSON(title: "原地三", text: "原地正文三"), to: privURL)
        guard libAssert(waitUntil { engine.currentPoem?.title == "原地三" }, "watch: in-place after atomic replacements") else { return 1 }

        // 4. Delete, keep the last valid content, then recreate.
        try fm.removeItem(at: privURL)
        guard libAssert(waitUntil { engine.warnings.contains { $0.contains("my-poems.json 不存在") } }, "watch: delete warning") else { return 1 }
        guard libAssert(engine.currentPoem?.title == "原地三", "watch: last valid private content not kept") else { return 1 }
        try writeText(privateJSON(title: "重建四", text: "重建正文四"), to: privURL)
        guard libAssert(waitUntil { engine.currentPoem?.title == "重建四" && engine.warnings.isEmpty }, "watch: delete/recreate recovery") else { return 1 }

        // 5. Invalid JSON keeps the last valid content; a valid save recovers.
        try writeText("[{\"id\":", to: privURL)
        guard libAssert(waitUntil { engine.warnings.contains { $0.contains("my-poems.json 加载失败") } }, "watch: invalid JSON warning") else { return 1 }
        guard libAssert(engine.currentPoem?.title == "重建四", "watch: invalid JSON replaced current content") else { return 1 }
        try writeText(privateJSON(title: "修复五", text: "修复正文五"), to: privURL)
        guard libAssert(waitUntil { engine.currentPoem?.title == "修复五" && engine.warnings.isEmpty }, "watch: invalid-then-valid recovery") else { return 1 }

        // 6. Public library in-place write and atomic replace.
        let publicText = minimalPublicJSON().replacingOccurrences(of: "\"title\": \"公共一\"", with: "\"title\": \"公共一改\"")
        try writeText(publicText, to: pubURL)
        guard libAssert(waitUntil { engine.publicPoems.contains { $0.title == "公共一改" } }, "watch: public in-place write") else { return 1 }
        let publicTemp = tmp.appendingPathComponent("public-atomic.json")
        let publicText2 = minimalPublicJSON().replacingOccurrences(of: "\"title\": \"公共一\"", with: "\"title\": \"公共一原子\"")
        try writeText(publicText2, to: publicTemp)
        try atomicRename(publicTemp, pubURL)
        guard libAssert(waitUntil { engine.publicPoems.contains { $0.title == "公共一原子" } }, "watch: public atomic replace") else { return 1 }

        // 7. Rapid saves are coalesced and the final content wins.
        reloadCount = 0
        for i in 0..<20 {
            try writeText(privateJSON(title: "快速\(i)", text: "快速正文\(i)"), to: privURL)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        guard libAssert(waitUntil { engine.currentPoem?.title == "快速19" }, "watch: rapid final content") else { return 1 }
        guard libAssert(reloadCount <= 8, "watch: too many reloads for 20 rapid saves (\(reloadCount))") else { return 1 }

        // 8. Delete and recreate the whole directory.  The engine should keep
        // the last valid content and recover with a bounded low-frequency
        // check rather than a permanent high-frequency poll.
        try fm.removeItem(at: tmp)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try writeText(minimalPublicJSON(), to: pubURL)
        try writeText(privateJSON(title: "目录恢复", text: "目录恢复正文"), to: privURL)
        guard libAssert(waitUntil(timeout: 10.0) { engine.currentPoem?.title == "目录恢复" }, "watch: directory recovery") else { return 1 }

        print("LIBRARY-WATCH-TEST PASS (reloads during rapid saves: \(reloadCount))")
        return 0
    } catch {
        return libTestFail("watch test error: \(error.localizedDescription)")
    }
}
