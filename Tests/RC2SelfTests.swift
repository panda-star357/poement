import AppKit
import Foundation

// RC2 regression tests.  These exercise the real production paths with an
// injected temporary state directory; no user data is read or written.

private func rc2Fail(_ message: String) -> Int32 {
    print("RC2-TEST FAIL: \(message)")
    return 1
}

@discardableResult
private func rc2Assert(_ condition: @autoclosure () -> Bool, _ message: String) -> Bool {
    if !condition() {
        print("RC2-TEST ASSERT FAIL: \(message)")
        return false
    }
    return true
}

private let rc2PublicJSON = """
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
    "id": "rc2-second",
    "title": "第二首",
    "author": "测试作者",
    "era": "唐",
    "language": "zh",
    "category": "classical",
    "text": "第一行，\\n第二行。"
  }
]
"""

private let rc2PrivateJSON = "[]\n"

private func rc2WriteLibrary(to dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try rc2PublicJSON.data(using: .utf8)!.write(to: dir.appendingPathComponent("public-poems.json"), options: .atomic)
    try rc2PrivateJSON.data(using: .utf8)!.write(to: dir.appendingPathComponent("my-poems.json"), options: .atomic)
    try "{\"version\":1}\n".data(using: .utf8)!.write(to: dir.appendingPathComponent("revisit-state.json"), options: .atomic)
}

private func rc2SettingsOnDisk() -> Bool {
    LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled
}

func runRC2SettingsTest() -> Int32 {
    let fm = FileManager.default
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("poement-rc2-settings-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        try? fm.removeItem(at: tmp)
        LibraryStore.libraryDirectoryOverride = nil
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil
    }

    do {
        try? fm.removeItem(at: tmp)
        try rc2WriteLibrary(to: tmp)
        LibraryStore.libraryDirectoryOverride = tmp
        LibraryStore.appSupportDirectoryOverride = nil
        LibraryStore.legacyLibraryOverride = nil

        var seeded = AppSettings()
        seeded.seasonalSelection = false
        seeded.balanceCategories = false
        seeded.balanceAuthors = false
        seeded.revisitExcerptsEnabled = true
        try LibraryStore.saveSettings(seeded)

        guard rc2Assert(rc2SettingsOnDisk(), "seeded setting should be true on disk") else { return 1 }

        var settings = LibraryStore.loadSettings(seedOnly: true)
        let engine = RotationEngine(settings: settings, libraryDir: tmp, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        defer { engine.stop() }

        // Case 1: no excerpt displayed.  Turning the switch off must persist.
        engine.updateSettings { $0.revisitExcerptsEnabled = false }
        guard rc2Assert(!engine.settings.revisitExcerptsEnabled, "memory setting should be off"),
              rc2Assert(!rc2SettingsOnDisk(), "disabled setting was not written to disk") else { return 1 }

        // Case 2: turn it back on, let a real revisit appear, then turn it off.
        engine.updateSettings { $0.revisitExcerptsEnabled = true }
        guard rc2Assert(rc2SettingsOnDisk(), "re-enabled setting was not written to disk") else { return 1 }

        guard let poem = engine.publicPoems.first(where: { $0.id == "li-bai-jing-ye-si" }) else {
            return rc2Fail("synthetic poem missing")
        }
        let oldDate = Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(-8 * 24 * 60 * 60)
        guard case .success = engine.addExcerpt(
            poem: poem,
            selectedText: "床前明月光",
            textType: .original,
            settings: engine.settings,
            now: oldDate
        ) else {
            return rc2Fail("could not seed an excerpt")
        }
        // The enable transition reset the counter; run the 21 normal ticks that
        // the production policy requires before a revisit can appear.
        engine.randomProvider = { 0.01 }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<21 {
            engine.next(isManual: false, at: base, allowRevisitExcerpt: true)
        }
        guard rc2Assert(engine.currentExcerpt != nil, "revisit excerpt did not appear for the disable test") else { return 1 }

        var restoreCalled = false
        engine.onPoemChanged = { _, _, _ in restoreCalled = true }
        engine.updateSettings { $0.revisitExcerptsEnabled = false }
        guard rc2Assert(engine.currentExcerpt == nil, "disabling did not immediately remove the excerpt"),
              rc2Assert(restoreCalled, "disabling did not restore the poem card"),
              rc2Assert(!engine.settings.revisitExcerptsEnabled, "memory setting should be off after disabling"),
              rc2Assert(!rc2SettingsOnDisk(), "disabling while an excerpt was displayed was not persisted") else { return 1 }

        engine.stop()

        // A fresh engine must read the persisted false value; do not hand it
        // the expected value in memory.
        settings = LibraryStore.loadSettings(seedOnly: true)
        guard rc2Assert(!settings.revisitExcerptsEnabled, "restart loaded a stale enabled value") else { return 1 }
        let restarted = RotationEngine(settings: settings, libraryDir: tmp, persistChanges: true)
        restarted.reloadLibraries(advanceIfNeeded: false)
        restarted.randomProvider = { 0.01 }
        for _ in 0..<60 {
            restarted.next(isManual: false, at: base.addingTimeInterval(86_400), allowRevisitExcerpt: true)
        }
        guard rc2Assert(restarted.currentExcerpt == nil, "a disabled restart still displayed a revisit excerpt") else { return 1 }
        restarted.stop()

        // Save failures must be visible and must not report success.
        var saveError: String?
        let failing = RotationEngine(settings: LibraryStore.loadSettings(seedOnly: true), libraryDir: tmp, persistChanges: true)
        failing.reloadLibraries(advanceIfNeeded: false)
        failing.onSaveError = { saveError = $0 }
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tmp.path)
        failing.updateSettings { $0.revisitExcerptsEnabled = true }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        guard rc2Assert(saveError != nil, "settings save failure did not surface an error"),
              rc2Assert(!failing.settings.revisitExcerptsEnabled, "settings state did not roll back after a save failure"),
              rc2Assert(!rc2SettingsOnDisk(), "failed save unexpectedly changed the settings file") else { return 1 }
        failing.stop()

        print("RC2-SETTINGS-TEST PASS")
        return 0
    } catch {
        return rc2Fail("settings test error: \(error.localizedDescription)")
    }
}

// Used by the shell test to write the switch through the real engine in one
// process, then re-read it in another independent process.
func runSettingsWriteProbe() -> Int32 {
    guard let dir = LibraryStore.libraryDirectoryOverride else {
        print("SETTINGS-WRITE FAIL: --library-dir is required")
        return 2
    }
    do {
        if !FileManager.default.fileExists(atPath: dir.appendingPathComponent("public-poems.json").path) {
            try rc2WriteLibrary(to: dir)
        }
        var settings = LibraryStore.loadSettings(seedOnly: true)
        settings.seasonalSelection = false
        settings.revisitExcerptsEnabled = true
        try LibraryStore.saveSettings(settings)
        let engine = RotationEngine(settings: settings, libraryDir: dir, persistChanges: true)
        engine.reloadLibraries(advanceIfNeeded: false)
        engine.updateSettings { $0.revisitExcerptsEnabled = false }
        engine.stop()
        print("SETTINGS-WRITE revisitExcerptsEnabled=false")
        return 0
    } catch {
        print("SETTINGS-WRITE FAIL: \(error.localizedDescription)")
        return 1
    }
}

// Used by the shell test to re-read the persisted value in an independent
// process.  The directory is supplied through --library-dir.
func runSettingsReadProbe() -> Int32 {
    let value = LibraryStore.loadSettings(seedOnly: true).revisitExcerptsEnabled
    print("SETTINGS-READ revisitExcerptsEnabled=\(value ? "true" : "false")")
    return value ? 3 : 0
}
