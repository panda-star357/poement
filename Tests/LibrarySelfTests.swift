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
    return PublicLibraryManager.orderedBackups(in: dir, kind: .publicLibrary).last?.url
}

private func allPublicBackups(in stateDir: URL) -> [PublicLibraryBackupEntry] {
    let dir = stateDir.appendingPathComponent("public-library-backups", isDirectory: true)
    return PublicLibraryManager.orderedBackups(in: dir, kind: .publicLibrary)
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

// MARK: - Backup naming, ordering and retention checks

private func runBackupOpsChecks(root: URL) -> Bool {
    let fm = FileManager.default
    let unit = root.appendingPathComponent("backup-ops-unit", isDirectory: true)
    let symlinkTarget = unit.appendingPathComponent("symlink-target.txt")
    try? fm.removeItem(at: unit)
    do {
        try fm.createDirectory(at: unit, withIntermediateDirectories: true)
    } catch {
        return libAssert(false, "backup-ops: mkdir failed: \(error.localizedDescription)")
    }

    // 1. Mixed legacy hash-first and current time-first names.  Ordering uses
    // timestamp + sequence + layout rank; the hash text never decides age.
    let orderDir = unit.appendingPathComponent("order", isDirectory: true)
    let fixtures: [(String, String)] = [
        ("public-poems-aaaaaaaaaaaa-20261215-120000-000-001.json", "legacy-t1-s1"),
        ("public-poems-20261215-120000-000-001-ffffffffffff.json", "time-t1-s1"),
        ("public-poems-000000000000-20261215-120000-000-002.json", "legacy-t1-s2"),
        ("public-poems-aaaaaaaaaaaa-20261215-120001-000-001.json", "legacy-t2-s1"),
        ("public-poems-20261215-120001-000-001-000000000000.json", "time-t2-s1-zero"),
        ("public-poems-20261215-120001-000-001-ffffffffffff.json", "time-t2-s1-ffff"),
    ]
    let expectedOrder = [
        "public-poems-aaaaaaaaaaaa-20261215-120000-000-001.json",
        "public-poems-20261215-120000-000-001-ffffffffffff.json",
        "public-poems-000000000000-20261215-120000-000-002.json",
        "public-poems-aaaaaaaaaaaa-20261215-120001-000-001.json",
        "public-poems-20261215-120001-000-001-000000000000.json",
        "public-poems-20261215-120001-000-001-ffffffffffff.json",
    ]
    do {
        try fm.createDirectory(at: orderDir, withIntermediateDirectories: true)
        for (name, marker) in fixtures {
            try writeText(marker, to: orderDir.appendingPathComponent(name))
        }
        // Unrelated files, directories, symlinks, invalid stamps, wrong kind.
        let unrelatedDir = orderDir.appendingPathComponent("public-poems-20261215-130000-000-001-aaaaaaaaaaaa.json", isDirectory: true)
        try fm.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
        try writeText("do-not-touch", to: symlinkTarget)
        try fm.createSymbolicLink(
            at: orderDir.appendingPathComponent("public-poems-20261215-130000-000-002-aaaaaaaaaaaa.json"),
            withDestinationURL: symlinkTarget
        )
        for name in [
            "public-poems-notes.json",
            "public-poems-test-backup.json",
            "public-poems-20261399-120000-000-001-aaaaaaaaaaaa.json",
            "public-poems-20260230-120000-000-001-aaaaaaaaaaaa.json",
            "public-poems-20261215-120000-000-001-AAAAAAAAAAAA.json",
            "public-poems-20261215-120000-000-001-aaaaaaaaaaaa.JSON",
            "random.txt"
        ] {
            try writeText("unrelated", to: orderDir.appendingPathComponent(name))
        }
        let noticesName = "THIRD-PARTY-NOTICES-20261215-120000-000-001.txt"
        try writeText("notices-backup", to: orderDir.appendingPathComponent(noticesName))

        let ordered = PublicLibraryManager.orderedBackups(in: orderDir, kind: .publicLibrary)
        guard libAssert(ordered.map(\.fileName) == expectedOrder, "backup-ops: mixed ordering unexpected: \(ordered.map(\.fileName))") else { return false }
        guard libAssert(ordered.map { $0.timestamp }.sorted() == ordered.map { $0.timestamp }, "backup-ops: timestamps not ordered") else { return false }
        guard libAssert(ordered.last?.fileName == "public-poems-20261215-120001-000-001-ffffffffffff.json", "backup-ops: latest is not the chronological newest") else { return false }
        // Repeated queries on the same directory are deterministic.
        let orderedAgain = PublicLibraryManager.orderedBackups(in: orderDir, kind: .publicLibrary)
        guard libAssert(orderedAgain.map(\.fileName) == expectedOrder, "backup-ops: ordering not deterministic") else { return false }
        let noticeEntries = PublicLibraryManager.orderedBackups(in: orderDir, kind: .notices)
        guard libAssert(noticeEntries.map(\.fileName) == [noticesName], "backup-ops: notices ordering polluted") else { return false }
        guard libAssert(fileData(orderDir.appendingPathComponent(noticesName)) == Data("notices-backup".utf8), "backup-ops: notices content changed") else { return false }
    } catch {
        return libAssert(false, "backup-ops: order fixture failed: \(error.localizedDescription)")
    }

    // 2. Rapid same-millisecond backups get increasing sequence numbers and
    // exact bytes; pruning protects the referenced old backup and ignores
    // unrelated entries.
    let pruneDir = unit.appendingPathComponent("prune", isDirectory: true)
    do {
        try fm.createDirectory(at: pruneDir, withIntermediateDirectories: true)
        let fixed = "20261215-140000-000"
        PublicLibraryManager.testHooks.fixedTimestamp = fixed
        defer { PublicLibraryManager.testHooks.fixedTimestamp = nil }
        var created: [URL] = []
        var rapidData: [String: Data] = [:]
        for i in 1...12 {
            let data = Data("rapid-backup-\(i)".utf8)
            let url = try PublicLibraryManager.createBackup(of: data, kind: .publicLibrary, in: pruneDir)
            created.append(url)
            rapidData[url.lastPathComponent] = data
            let name = url.lastPathComponent
            guard libAssert(
                name.hasPrefix("public-poems-\(fixed)-\(String(format: "%03d", i))-"),
                "backup-ops: rapid backup \(i) unexpected name \(name)"
            ) else { return false }
            let expectedHash = String(PublicLibraryManager.sha256Hex(data).prefix(12))
            guard libAssert(name.hasSuffix("-\(expectedHash).json"), "backup-ops: rapid backup \(i) hash suffix wrong") else { return false }
            guard libAssert(fileData(url) == data, "backup-ops: rapid backup \(i) bytes differ") else { return false }
        }
        // A candidate path occupied by a symlink must be skipped, never followed.
        let collisionData = Data("collision-data".utf8)
        let collisionName = "public-poems-20261215-150000-000-001-\(PublicLibraryManager.sha256Hex(collisionData).prefix(12)).json"
        let collisionURL = pruneDir.appendingPathComponent(collisionName)
        let collisionTarget = unit.appendingPathComponent("collision-target.txt")
        try writeText("collision-target", to: collisionTarget)
        try fm.createSymbolicLink(at: collisionURL, withDestinationURL: collisionTarget)
        PublicLibraryManager.testHooks.fixedTimestamp = "20261215-150000-000"
        let collisionBackup = try PublicLibraryManager.createBackup(of: collisionData, kind: .publicLibrary, in: pruneDir)
        guard libAssert(collisionBackup.lastPathComponent.hasPrefix("public-poems-20261215-150000-000-002-"), "backup-ops: symlink collision did not advance sequence") else { return false }
        guard libAssert(isSymlink(collisionURL) && fileData(collisionTarget) == Data("collision-target".utf8), "backup-ops: symlink collision target touched") else { return false }
        PublicLibraryManager.testHooks.fixedTimestamp = fixed

        // Ancient backup with the largest possible hash prefix and a valid
        // notices backup, an unknown file, a directory and a symlink.
        let ancientName = "public-poems-ffffffffffff-20250101-000000-000-001.json"
        let ancientData = Data("ancient-referenced".utf8)
        try writeData(ancientData, to: pruneDir.appendingPathComponent(ancientName))
        let unknownURL = pruneDir.appendingPathComponent("public-poems-notes.json")
        try writeText("keep-unknown", to: unknownURL)
        let noticesURL = pruneDir.appendingPathComponent("THIRD-PARTY-NOTICES-20261215-140000-000-001.txt")
        try writeText("keep-notices", to: noticesURL)
        let dirAsBackup = pruneDir.appendingPathComponent("public-poems-20261215-160000-000-001-aaaaaaaaaaaa.json", isDirectory: true)
        try fm.createDirectory(at: dirAsBackup, withIntermediateDirectories: true)
        let symlinkAsBackup = pruneDir.appendingPathComponent("public-poems-20261215-160000-000-002-aaaaaaaaaaaa.json")
        try fm.createSymbolicLink(at: symlinkAsBackup, withDestinationURL: collisionTarget)

        // 13 recognized public backups: ancient + 12 rapid + 1 collision.
        let before = PublicLibraryManager.orderedBackups(in: pruneDir, kind: .publicLibrary)
        guard libAssert(before.count == 14, "backup-ops: expected 14 recognized backups, got \(before.count)") else { return false }
        let removed = try PublicLibraryManager.pruneBackups(
            in: pruneDir,
            kind: .publicLibrary,
            keep: 10,
            protecting: [ancientName]
        )
        // Newest 10 = rapid 004...012 plus collision(150000-002)? Wait: rapid are 140000-001..012; collision is 150000-002 => newest is collision, so newest 10 = rapid 004..012 (9) + collision (1) = 10; surplus = ancient(protected), rapid 001,002,003 -> remove 3.
        let remaining = PublicLibraryManager.orderedBackups(in: pruneDir, kind: .publicLibrary)
        let removedRapid = removed.filter { $0.hasPrefix("public-poems-\(fixed)-") }
        guard libAssert(removedRapid.count == 3, "backup-ops: expected 3 surplus rapid backups removed, got \(removed)") else { return false }
        guard libAssert(remaining.count == 11, "backup-ops: expected 10 newest + protected ancient, got \(remaining.count)") else { return false }
        guard libAssert(remaining.first?.fileName == ancientName, "backup-ops: protected ancient backup was not kept oldest") else { return false }
        guard libAssert(fileData(pruneDir.appendingPathComponent(ancientName)) == ancientData, "backup-ops: protected ancient backup bytes changed") else { return false }
        for name in rapidData.keys {
            let exists = fm.fileExists(atPath: pruneDir.appendingPathComponent(name).path)
            let isKept = remaining.contains { $0.fileName == name }
            if let idx = Int(name.split(separator: "-")[5]), idx <= 3 {
                guard libAssert(!exists && !isKept, "backup-ops: surplus \(name) not removed") else { return false }
            } else {
                guard libAssert(exists && isKept && fileData(pruneDir.appendingPathComponent(name)) == rapidData[name], "backup-ops: kept backup \(name) bytes missing") else { return false }
            }
        }
        guard libAssert(remaining.last?.fileName == collisionBackup.lastPathComponent, "backup-ops: latest backup after prune is not collision backup") else { return false }
        guard libAssert(fileData(collisionTarget) == Data("collision-target".utf8), "backup-ops: symlink target changed by prune") else { return false }
        let orderSymlink = orderDir.appendingPathComponent("public-poems-20261215-130000-000-002-aaaaaaaaaaaa.json")
        guard libAssert(isSymlink(collisionURL) && isSymlink(symlinkAsBackup) && isSymlink(orderSymlink), "backup-ops: symlink was removed by prune") else { return false }
        guard libAssert(fileData(symlinkTarget) == Data("do-not-touch".utf8), "backup-ops: order symlink target changed") else { return false }
        guard libAssert(fileData(unknownURL) == Data("keep-unknown".utf8), "backup-ops: unknown file removed/changed") else { return false }
        guard libAssert(fileData(noticesURL) == Data("keep-notices".utf8), "backup-ops: notices backup removed/changed") else { return false }
        guard libAssert(fm.fileExists(atPath: dirAsBackup.path), "backup-ops: directory with backup-like name removed") else { return false }

        // Repeated prune is a no-op; without protection the ancient backup is
        // the next surplus entry and disappears while unrelated files stay.
        let again = try PublicLibraryManager.pruneBackups(in: pruneDir, kind: .publicLibrary, keep: 10, protecting: [ancientName])
        guard libAssert(again.isEmpty, "backup-ops: repeated prune was not a no-op: \(again)") else { return false }
        let removedFinal = try PublicLibraryManager.pruneBackups(in: pruneDir, kind: .publicLibrary, keep: 10)
        guard libAssert(removedFinal == [ancientName], "backup-ops: unprotected ancient backup was not the only removal: \(removedFinal)") else { return false }
        guard libAssert(!fm.fileExists(atPath: pruneDir.appendingPathComponent(ancientName).path), "backup-ops: ancient backup still present") else { return false }
        guard libAssert(fileData(unknownURL) != nil && fileData(noticesURL) != nil && fm.fileExists(atPath: dirAsBackup.path), "backup-ops: unrelated entries changed in final prune") else { return false }
    } catch {
        return libAssert(false, "backup-ops: prune fixture failed: \(error.localizedDescription)")
    }

    // 3. Same timestamp + sequence in different layouts: legacy is older and
    // time-first is newer, deterministically, regardless of hash text.
    let tieDir = unit.appendingPathComponent("tie", isDirectory: true)
    do {
        try fm.createDirectory(at: tieDir, withIntermediateDirectories: true)
        try writeText("legacy", to: tieDir.appendingPathComponent("public-poems-ffffffffffff-20261215-170000-000-001.json"))
        try writeText("current", to: tieDir.appendingPathComponent("public-poems-20261215-170000-000-001-000000000000.json"))
        let ordered = PublicLibraryManager.orderedBackups(in: tieDir, kind: .publicLibrary)
        guard libAssert(ordered.map(\.fileName) == [
            "public-poems-ffffffffffff-20261215-170000-000-001.json",
            "public-poems-20261215-170000-000-001-000000000000.json"
        ], "backup-ops: timestamp+sequence tie order wrong: \(ordered.map(\.fileName))") else { return false }
    } catch {
        return libAssert(false, "backup-ops: tie fixture failed: \(error.localizedDescription)")
    }

    // 4. Notices backups use their own time-first sequence and are untouched
    // by public-library retention.
    let noticeDir = unit.appendingPathComponent("notices", isDirectory: true)
    do {
        try fm.createDirectory(at: noticeDir, withIntermediateDirectories: true)
        PublicLibraryManager.testHooks.fixedTimestamp = "20261215-180000-000"
        defer { PublicLibraryManager.testHooks.fixedTimestamp = nil }
        for i in 1...12 {
            let url = try PublicLibraryManager.createBackup(of: Data("notices-\(i)".utf8), kind: .notices, in: noticeDir)
            guard libAssert(url.lastPathComponent == "THIRD-PARTY-NOTICES-20261215-180000-000-\(String(format: "%03d", i)).txt", "backup-ops: notices name wrong: \(url.lastPathComponent)") else { return false }
        }
        let removed = try PublicLibraryManager.pruneBackups(in: noticeDir, kind: .notices, keep: 10)
        guard libAssert(removed.count == 2, "backup-ops: notices prune removed \(removed.count)") else { return false }
        let kept = PublicLibraryManager.orderedBackups(in: noticeDir, kind: .notices)
        guard libAssert(kept.count == 10 && kept.first?.sequence == 3 && kept.last?.sequence == 12, "backup-ops: notices retention wrong") else { return false }
        guard libAssert(PublicLibraryManager.orderedBackups(in: noticeDir, kind: .publicLibrary).isEmpty, "backup-ops: notices parsed as public-library backups") else { return false }
    } catch {
        return libAssert(false, "backup-ops: notices fixture failed: \(error.localizedDescription)")
    }

    return true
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
    case "resume", "resume-again":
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
    var oldBackupNames: [String] = []
    var precommitBackupName: String?
    let backupsURL = stateDir.appendingPathComponent("public-library-backups", isDirectory: true)
    func seedOldFormatBackups(count: Int, data: Data? = nil) throws -> [String] {
        try fm.createDirectory(at: backupsURL, withIntermediateDirectories: true)
        var names: [String] = []
        for i in 1...count {
            let name = String(format: "public-poems-ffffffffffff-20260101-000000-000-%03d.json", i)
            try writeData(data ?? Data("old-backup-\(i)".utf8), to: backupsURL.appendingPathComponent(name))
            names.append(name)
        }
        return names
    }
    func seedRecognizedBackup(_ name: String, _ data: Data) throws {
        try fm.createDirectory(at: backupsURL, withIntermediateDirectories: true)
        try writeData(data, to: backupsURL.appendingPathComponent(name))
    }
    func writeJournalFile(from: String, to: String, toVersion: String, backupName: String, tempName: String = ".public-poems.upgrade.test.tmp") throws {
        let journal = """
        {
          "fromSHA256": "\(from)",
          "toSHA256": "\(to)",
          "toVersion": "\(toVersion)",
          "fromVersion": "v1.6.0",
          "backupFileName": "\(backupName)",
          "tempFileName": "\(tempName)",
          "stage": "staged",
          "startedAt": "20261214-000000-000"
        }
        """
        try writeText(journal, to: stateDir.appendingPathComponent("public-library-upgrade.json"))
    }
    let oldOfficialHash = "1a4b88c34dded01c3097af99f30c3992a7533299262ac4b17804b99e402d8915"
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
        case "backup-ops":
            break
        case "prune-old-new", "prune-old-new-fail-verify", "prune-cleanup-fail":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            synthetic = try makeSyntheticFiles(in: stateDir)
            oldBackupNames = try seedOldFormatBackups(count: 10)
            if scenario == "prune-old-new-fail-verify" {
                PublicLibraryManager.testHooks.failPostWriteVerification = true
            } else if scenario == "prune-cleanup-fail" {
                PublicLibraryManager.testHooks.failPrune = true
            }
        case "force-recover-commit":
            guard let old = oldData() else { return libTestFail("--old-public is required for force-recover-commit") }
            let backupName = "public-poems-20260101-000000-000-001-\(oldOfficialHash.prefix(12)).json"
            try writeData(bundledData, to: stateDir.appendingPathComponent("public-poems.json"))
            try seedRecognizedBackup(backupName, old)
            precommitBackupName = backupName
            try writeData(bundledData, to: stateDir.appendingPathComponent(".public-poems.upgrade.test.tmp"))
            try writeJournalFile(from: oldOfficialHash, to: manifest.publicPoems.sha256, toVersion: manifest.libraryVersion, backupName: backupName)
            synthetic = try makeSyntheticFiles(in: stateDir)
            expectedOldHash = oldOfficialHash
        case "force-recover-precommit":
            guard let old = seedOfficialOld() else { return 1 }
            let backupName = "public-poems-20260101-000000-000-001-\(oldOfficialHash.prefix(12)).json"
            try seedRecognizedBackup(backupName, old)
            precommitBackupName = backupName
            try writeData(bundledData, to: stateDir.appendingPathComponent(".public-poems.upgrade.test.tmp"))
            try writeJournalFile(from: oldOfficialHash, to: manifest.publicPoems.sha256, toVersion: manifest.libraryVersion, backupName: backupName)
            synthetic = try makeSyntheticFiles(in: stateDir)
            expectedOldHash = oldOfficialHash
        case "force-recover-unknown":
            guard let old = seedOfficialOld() else { return 1 }
            let edited = old + Data("\n".utf8)
            try writeData(edited, to: stateDir.appendingPathComponent("public-poems.json"))
            expectedExternalData = edited
            let backupName = "public-poems-20260101-000000-000-001-\(oldOfficialHash.prefix(12)).json"
            try seedRecognizedBackup(backupName, old)
            precommitBackupName = backupName
            try writeJournalFile(from: oldOfficialHash, to: manifest.publicPoems.sha256, toVersion: manifest.libraryVersion, backupName: backupName)
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "force-recover-corrupt":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            try writeText("{not a valid journal", to: stateDir.appendingPathComponent("public-library-upgrade.json"))
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "force-recover-mismatch":
            guard let old = seedOfficialOld() else { return 1 }
            let edited = old + Data("\n".utf8)
            try writeData(edited, to: stateDir.appendingPathComponent("public-poems.json"))
            expectedExternalData = edited
            let backupName = "public-poems-20260101-000000-000-001-\(oldOfficialHash.prefix(12)).json"
            try seedRecognizedBackup(backupName, old)
            precommitBackupName = backupName
            try writeJournalFile(
                from: oldOfficialHash,
                to: PublicLibraryManager.sha256Hex(edited),
                toVersion: "9.9.9",
                backupName: backupName
            )
            synthetic = try makeSyntheticFiles(in: stateDir)
        case "force-concurrent-before":
            guard let old = seedOfficialOld() else { return 1 }
            expectedOldHash = PublicLibraryManager.sha256Hex(old)
            synthetic = try makeSyntheticFiles(in: stateDir)
            let edited = externalEdit(of: old, marker: "竹里馆·强制替换前并发编辑")
            PublicLibraryManager.testHooks.externalEditBeforeReplace = edited
            expectedExternalData = edited
        case "protected-old-backup":
            guard let old = oldData() else { return libTestFail("--old-public is required for protected-old-backup") }
            try writeData(bundledData, to: stateDir.appendingPathComponent("public-poems.json"))
            let oldBackupName = "public-poems-\(oldOfficialHash.prefix(12))-20260101-000000-000-001.json"
            try seedRecognizedBackup(oldBackupName, old)
            for day in 1...11 {
                let name = String(format: "public-poems-202612%02d-120000-000-001-aaaaaaaaaaaa.json", day)
                try seedRecognizedBackup(name, Data("newer-backup-\(day)".utf8))
            }
            precommitBackupName = oldBackupName
            oldBackupNames = [oldBackupName]
            try writeData(bundledData, to: stateDir.appendingPathComponent(".public-poems.upgrade.test.tmp"))
            try writeJournalFile(from: oldOfficialHash, to: manifest.publicPoems.sha256, toVersion: manifest.libraryVersion, backupName: oldBackupName)
            expectedOldHash = oldOfficialHash
        case "resume-again":
            break
        default:
            return libTestFail("unknown scenario \(scenario)")
        }
    } catch {
        return libTestFail("prepare \(scenario) failed: \(error.localizedDescription)")
    }

    let forceScenarios: Set<String> = [
        "force-replace", "force-recover-commit", "force-recover-precommit",
        "force-recover-unknown", "force-recover-corrupt", "force-recover-mismatch",
        "force-concurrent-before"
    ]
    if forceScenarios.contains(scenario) {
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

    case "backup-ops":
        guard runBackupOpsChecks(root: scenarioRoot) else { return 1 }

    case "prune-old-new":
        guard let expected = expectedOldHash,
              let backup = newestPublicBackup(in: stateDir),
              let backupHash = fileSHA(backup),
              let entry = PublicLibraryManager.parseBackupEntry(backup, kind: .publicLibrary) else {
            return libTestFail("prune-old-new: missing new backup")
        }
        let backups = allPublicBackups(in: stateDir)
        let expectedHashPrefix = String(expected.prefix(12))
        let expectedNames = Array(oldBackupNames.dropFirst()) + [backup.lastPathComponent]
        guard libAssert(currentHash == targetHash, "prune-old-new: current not target"),
              libAssert(backupHash == expected, "prune-old-new: new backup bytes are not the old library"),
              libAssert(entry.layoutRank == 1 && entry.hashPrefix == expectedHashPrefix && entry.sequence == 1, "prune-old-new: new backup name not time-first/expected hash: \(backup.lastPathComponent)"),
              libAssert(backups.map(\.fileName) == expectedNames, "prune-old-new: retention wrong: \(backups.map(\.fileName)) expected \(expectedNames)"),
              libAssert(!fm.fileExists(atPath: backupsURL.appendingPathComponent(oldBackupNames[0]).path), "prune-old-new: oldest old backup should be pruned"),
              libAssert(verifySyntheticUnchanged(synthetic!, "prune-old-new"), "prune-old-new: synthetic changed") else { return 1 }
        for (idx, name) in oldBackupNames.dropFirst().enumerated() {
            guard libAssert(fileData(backupsURL.appendingPathComponent(name)) == Data("old-backup-\(idx + 2)".utf8), "prune-old-new: old backup bytes changed: \(name)") else { return 1 }
        }
        do {
            let restored = try LibraryStore.loadLibrary(from: backup, origin: .publicLib)
            guard libAssert(restored.count == 2448, "prune-old-new: new backup is not restorable (count=\(restored.count))") else { return 1 }
        } catch {
            return libTestFail("prune-old-new: new backup restore decode failed: \(error.localizedDescription)")
        }
        if case .upgraded(_, _, let reportedBackup) = result.status {
            guard libAssert(reportedBackup.lastPathComponent == backup.lastPathComponent, "prune-old-new: reported backup mismatch") else { return 1 }
        } else {
            return libTestFail("prune-old-new: unexpected status")
        }

    case "prune-old-new-fail-verify":
        guard let expected = expectedOldHash,
              let backup = newestPublicBackup(in: stateDir),
              let entry = PublicLibraryManager.parseBackupEntry(backup, kind: .publicLibrary) else {
            return libTestFail("prune-old-new-fail-verify: missing new backup")
        }
        let backups = allPublicBackups(in: stateDir)
        let expectedNames = Array(oldBackupNames.dropFirst()) + [backup.lastPathComponent]
        guard libAssert(currentHash == expected, "prune-old-new-fail-verify: not rolled back to old bytes"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "prune-old-new-fail-verify: journal should be removed after rollback"),
              libAssert(fileSHA(backup) == expected, "prune-old-new-fail-verify: rollback backup bytes missing"),
              libAssert(entry.layoutRank == 1 && entry.hashPrefix == String(expected.prefix(12)), "prune-old-new-fail-verify: new backup name unexpected"),
              libAssert(backups.map(\.fileName) == expectedNames, "prune-old-new-fail-verify: retention wrong: \(backups.map(\.fileName))"),
              libAssert(verifySyntheticUnchanged(synthetic!, "prune-old-new-fail-verify"), "prune-old-new-fail-verify: synthetic changed") else { return 1 }
        if case .failed(let message) = result.status {
            let rollbackMarker = localized("%@（已回滚到原版本）", "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard libAssert(message.contains(rollbackMarker), "prune-old-new-fail-verify: unexpected failure message: \(message)") else { return 1 }
        } else {
            return libTestFail("prune-old-new-fail-verify: unexpected status")
        }

    case "prune-cleanup-fail":
        guard let expected = expectedOldHash,
              let backup = newestPublicBackup(in: stateDir) else {
            return libTestFail("prune-cleanup-fail: missing new backup")
        }
        let backups = allPublicBackups(in: stateDir)
        guard libAssert(currentHash == targetHash, "prune-cleanup-fail: committed target was rolled back"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "prune-cleanup-fail: journal should be removed after commit"),
              libAssert(fileSHA(backup) == expected, "prune-cleanup-fail: backup bytes missing"),
              libAssert(backups.count == 11, "prune-cleanup-fail: prune should have failed before deleting; got \(backups.count) backups"),
              libAssert(backups.first?.fileName == oldBackupNames[0], "prune-cleanup-fail: oldest backup unexpectedly removed"),
              libAssert(verifySyntheticUnchanged(synthetic!, "prune-cleanup-fail"), "prune-cleanup-fail: synthetic changed") else { return 1 }
        do {
            let stateData = try Data(contentsOf: stateURL)
            let state = try JSONDecoder().decode(PublicLibraryState.self, from: stateData)
            guard libAssert(state.sha256 == targetHash && state.backupFileName == backup.lastPathComponent, "prune-cleanup-fail: committed state not saved: \(state)") else { return 1 }
        } catch {
            return libTestFail("prune-cleanup-fail: state read failed: \(error.localizedDescription)")
        }
        if case .upgraded(_, _, let reportedBackup) = result.status {
            guard libAssert(reportedBackup.lastPathComponent == backup.lastPathComponent, "prune-cleanup-fail: reported backup mismatch") else { return 1 }
        } else {
            return libTestFail("prune-cleanup-fail: unexpected status \(result.status.shortDescription)")
        }
        // A later launch must keep the committed target.
        LibraryStore.bootstrapLibraryIfNeeded()
        guard let second = LibraryStore.publicLibraryBootstrapResult else { return libTestFail("prune-cleanup-fail: second bootstrap missing") }
        if case .upToDate = second.status {} else { return libTestFail("prune-cleanup-fail: second launch not up to date") }
        guard libAssert(fileSHA(publicURL) == targetHash, "prune-cleanup-fail: target changed after second launch") else { return 1 }

    case "force-recover-commit":
        guard let expected = expectedOldHash,
              let precommit = precommitBackupName,
              let backupURL = newestPublicBackup(in: stateDir) else { return libTestFail("force-recover-commit: missing backup") }
        guard libAssert(backupURL.lastPathComponent == precommit && fileSHA(backupURL) == expected, "force-recover-commit: backup bytes changed"),
              libAssert(currentHash == targetHash, "force-recover-commit: target not installed"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "force-recover-commit: journal not removed"),
              libAssert(!fm.fileExists(atPath: stateDir.appendingPathComponent(".public-poems.upgrade.test.tmp").path), "force-recover-commit: temp not removed") else { return 1 }
        do {
            let state = try JSONDecoder().decode(PublicLibraryState.self, from: Data(contentsOf: stateURL))
            guard libAssert(state.source == "recovered-after-interrupt" && state.sha256 == targetHash && state.backupFileName == precommit, "force-recover-commit: state mismatch \(state)") else { return 1 }
        } catch {
            return libTestFail("force-recover-commit: state missing/corrupt: \(error.localizedDescription)")
        }
        if case .recovered = result.status {} else { return libTestFail("force-recover-commit: expected recovered, got \(result.status.shortDescription)") }
        // Repeated recovery is an idempotent up-to-date read.
        let again = PublicLibraryManager.installBundledLibrary(force: true)
        guard libAssert(fileSHA(publicURL) == targetHash, "force-recover-commit: repeat changed target"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "force-recover-commit: repeat recreated journal") else { return 1 }
        if case .upToDate = again.status {} else { return libTestFail("force-recover-commit: repeat expected upToDate, got \(again.status.shortDescription)") }

    case "force-recover-precommit":
        guard let expected = expectedOldHash,
              let precommit = precommitBackupName,
              let newBackup = newestPublicBackup(in: stateDir) else { return libTestFail("force-recover-precommit: missing backup") }
        guard libAssert(currentHash == targetHash, "force-recover-precommit: target not installed"),
              libAssert(newBackup.lastPathComponent != precommit, "force-recover-precommit: no fresh backup created"),
              libAssert(fileSHA(newBackup) == expected, "force-recover-precommit: fresh backup bytes wrong"),
              libAssert(fileSHA(backupsURL.appendingPathComponent(precommit)) == expected, "force-recover-precommit: pre-commit backup missing"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "force-recover-precommit: journal not removed"),
              libAssert(!fm.fileExists(atPath: stateDir.appendingPathComponent(".public-poems.upgrade.test.tmp").path), "force-recover-precommit: temp not removed"),
              libAssert(verifySyntheticUnchanged(synthetic!, "force-recover-precommit"), "force-recover-precommit: synthetic changed") else { return 1 }
        if case .upgraded(let from, _, let reported) = result.status {
            guard libAssert(from == "v1.6.0" && reported.lastPathComponent == newBackup.lastPathComponent, "force-recover-precommit: upgrade metadata wrong from=\(from)") else { return 1 }
        } else {
            return libTestFail("force-recover-precommit: unexpected status \(result.status.shortDescription)")
        }

    case "force-recover-unknown":
        guard let external = expectedExternalData, let precommit = precommitBackupName else { return 1 }
        guard libAssert(fileData(publicURL) == external, "force-recover-unknown: force bypassed unknown recovery state"),
              libAssert(fm.fileExists(atPath: journalURL.path), "force-recover-unknown: journal removed"),
              libAssert(!fm.fileExists(atPath: stateURL.path), "force-recover-unknown: state written"),
              libAssert(allPublicBackups(in: stateDir).map(\.fileName) == [precommit], "force-recover-unknown: backup set changed"),
              libAssert(verifySyntheticUnchanged(synthetic!, "force-recover-unknown"), "force-recover-unknown: synthetic changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("force-recover-unknown: expected failed, got \(result.status.shortDescription)") }

    case "force-recover-corrupt":
        guard let expected = expectedOldHash else { return 1 }
        guard libAssert(fileSHA(publicURL) == expected, "force-recover-corrupt: public changed"),
              libAssert(fileData(journalURL) == Data("{not a valid journal".utf8), "force-recover-corrupt: journal changed"),
              libAssert(!fm.fileExists(atPath: stateURL.path), "force-recover-corrupt: state written"),
              libAssert(allPublicBackups(in: stateDir).isEmpty, "force-recover-corrupt: unexpected backup"),
              libAssert(verifySyntheticUnchanged(synthetic!, "force-recover-corrupt"), "force-recover-corrupt: synthetic changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("force-recover-corrupt: expected failed") }

    case "force-recover-mismatch":
        guard let external = expectedExternalData, let precommit = precommitBackupName else { return 1 }
        guard libAssert(fileData(publicURL) == external, "force-recover-mismatch: public changed"),
              libAssert(fm.fileExists(atPath: journalURL.path), "force-recover-mismatch: journal removed"),
              libAssert(!fm.fileExists(atPath: stateURL.path), "force-recover-mismatch: state written"),
              libAssert(allPublicBackups(in: stateDir).map(\.fileName) == [precommit], "force-recover-mismatch: backup set changed"),
              libAssert(verifySyntheticUnchanged(synthetic!, "force-recover-mismatch"), "force-recover-mismatch: synthetic changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("force-recover-mismatch: expected failed") }

    case "force-concurrent-before":
        guard let expected = expectedOldHash, let external = expectedExternalData else { return 1 }
        guard libAssert(fileData(publicURL) == external, "force-concurrent-before: external edit overwritten"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "force-concurrent-before: journal should be removed"),
              libAssert(newestPublicBackup(in: stateDir).flatMap(fileSHA) == expected, "force-concurrent-before: original backup missing"),
              libAssert(verifySyntheticUnchanged(synthetic!, "force-concurrent-before"), "force-concurrent-before: synthetic changed") else { return 1 }
        if case .failed = result.status {} else { return libTestFail("force-concurrent-before: expected failed") }

    case "protected-old-backup":
        guard let expected = expectedOldHash, let oldBackupName = precommitBackupName else { return 1 }
        let backups = allPublicBackups(in: stateDir)
        let newerKept = (2...11).map { String(format: "public-poems-202612%02d-120000-000-001-aaaaaaaaaaaa.json", $0) }
        guard libAssert(currentHash == targetHash, "protected-old-backup: target not installed"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "protected-old-backup: journal not removed"),
              libAssert(backups.map(\.fileName) == [oldBackupName] + newerKept, "protected-old-backup: retention/protection wrong: \(backups.map(\.fileName))"),
              libAssert(fileSHA(backupsURL.appendingPathComponent(oldBackupName)) == expected, "protected-old-backup: referenced old backup bytes changed"),
              libAssert(!fm.fileExists(atPath: backupsURL.appendingPathComponent("public-poems-20261201-120000-000-001-aaaaaaaaaaaa.json").path), "protected-old-backup: unprotected oldest newer backup was not pruned") else { return 1 }
        for day in 2...11 {
            let name = String(format: "public-poems-202612%02d-120000-000-001-aaaaaaaaaaaa.json", day)
            guard libAssert(fileData(backupsURL.appendingPathComponent(name)) == Data("newer-backup-\(day)".utf8), "protected-old-backup: kept newer backup bytes changed: \(name)") else { return 1 }
        }
        do {
            let state = try JSONDecoder().decode(PublicLibraryState.self, from: Data(contentsOf: stateURL))
            guard libAssert(state.backupFileName == oldBackupName && state.sha256 == targetHash, "protected-old-backup: state does not reference protected backup") else { return 1 }
        } catch {
            return libTestFail("protected-old-backup: state missing: \(error.localizedDescription)")
        }
        if case .recovered = result.status {} else { return libTestFail("protected-old-backup: expected recovered") }
        LibraryStore.bootstrapLibraryIfNeeded()
        guard let second = LibraryStore.publicLibraryBootstrapResult else { return libTestFail("protected-old-backup: second bootstrap missing") }
        if case .upToDate = second.status {} else { return libTestFail("protected-old-backup: second launch not upToDate") }
        guard libAssert(allPublicBackups(in: stateDir).map(\.fileName) == [oldBackupName] + newerKept, "protected-old-backup: second launch changed backups") else { return 1 }

    case "resume-again":
        guard let backup = newestPublicBackup(in: stateDir) else { return libTestFail("resume-again: missing backup") }
        guard libAssert(currentHash == targetHash, "resume-again: target changed"),
              libAssert(!fm.fileExists(atPath: journalURL.path), "resume-again: journal exists"),
              libAssert(fm.fileExists(atPath: stateURL.path), "resume-again: state missing"),
              libAssert(fileSHA(backup) == oldOfficialHash, "resume-again: backup bytes wrong") else { return 1 }
        if case .upToDate = result.status {} else { return libTestFail("resume-again: expected upToDate, got \(result.status.shortDescription)") }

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
