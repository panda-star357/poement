import AppKit
import Darwin
import Foundation

private func commandLineValue(for flag: String) -> String? {
    guard let index = CommandLine.arguments.firstIndex(of: flag),
          index + 1 < CommandLine.arguments.count else { return nil }
    let value = CommandLine.arguments[index + 1]
    return value.hasPrefix("--") ? nil : value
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

#if POEMENT_SELF_TESTS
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

private let testModeFlags: Set<String> = [
    "--library-upgrade-test", "--library-watch-test", "--startup-test", "--excerpt-test",
    "--rc2-settings-test", "--management-test", "--ui-acceptance-test", "--desktop-menu-test",
    "--legacy-recycle-probe", "--settings-write-test", "--settings-read-test", "--lookup-test",
    "--self-test", "--benchmark", "--smoke-test", "--capture-screenshots",
    "--capture-vertical-metrics", "--capture-excerpt-screenshots", "--capture-management-screenshots",
    "--capture-showcase", "--reader-render-test", "--desktop-selection-live",
    "--desktop-pin-live"
]
let invokedTestMode = CommandLine.arguments.contains { testModeFlags.contains($0) }
if invokedTestMode {
    guard LibraryStore.appSupportDirectoryOverride != nil,
          LibraryStore.legacyLibraryOverride != nil else {
        fputs("TEST BUILD: --app-support-dir and --legacy-library-dir are required for test modes.\n", stderr)
        exit(2)
    }
    if LibraryStore.isUnsafeIsolationPath(LibraryStore.appSupportDirectoryOverride!)
        || LibraryStore.isUnsafeIsolationPath(LibraryStore.legacyLibraryOverride!)
        || (LibraryStore.libraryDirectoryOverride.map { LibraryStore.isUnsafeIsolationPath($0) } ?? false) {
        fputs("TEST BUILD: refusing unsafe isolation path.\n", stderr)
        exit(2)
    }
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
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--capture-showcase"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runCaptureShowcase(outputDir: CommandLine.arguments[capIdx + 1]))
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--reader-render-test"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runReaderRenderTest(outputDir: CommandLine.arguments[capIdx + 1]))
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--desktop-selection-live"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runDesktopSelectionLive(outputDir: CommandLine.arguments[capIdx + 1]))
} else if let capIdx = CommandLine.arguments.firstIndex(of: "--desktop-pin-live"),
          capIdx + 1 < CommandLine.arguments.count {
    exit(runDesktopPinLive(outputDir: CommandLine.arguments[capIdx + 1]))
} else if CommandLine.arguments.contains("--check-update") {
    exit(runUpdateCheck())
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
#else
// Production build: only documented user-facing flags are accepted.  Unknown
// long options (including old test switches) exit before any user data is
// touched and never fall through to launching the GUI.
var productionCheckUpdate = false
var productionSawLibraryDir = false
var argIndex = 0
let productionArgs = Array(CommandLine.arguments.dropFirst())
while argIndex < productionArgs.count {
    let arg = productionArgs[argIndex]
    switch arg {
    case "--library-dir":
        guard !productionSawLibraryDir, argIndex + 1 < productionArgs.count else {
            fputs("Poement: --library-dir requires a directory path.\n", stderr)
            exit(2)
        }
        let value = productionArgs[argIndex + 1]
        guard !value.isEmpty, !value.hasPrefix("--") else {
            fputs("Poement: --library-dir requires a directory path.\n", stderr)
            exit(2)
        }
        LibraryStore.libraryDirectoryOverride = URL(fileURLWithPath: value, isDirectory: true)
        productionSawLibraryDir = true
        argIndex += 2
    case "--check-update":
        productionCheckUpdate = true
        argIndex += 1
    default:
        if arg.hasPrefix("--") {
            fputs("Poement: unsupported option: \(arg)\n", stderr)
            exit(2)
        }
        // System-supplied single-dash arguments (for example -psn_…) are ignored.
        argIndex += 1
    }
}
if productionCheckUpdate {
    exit(runUpdateCheck())
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
#endif
