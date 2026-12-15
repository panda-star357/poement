import CryptoKit
import Darwin
import Foundation

// MARK: - Manifest

struct PublicLibraryFileSpec: Codable {
    let file: String
    let sha256: String
    let entryCount: Int?
    let idSetSha256: String?
}

struct KnownOfficialLibrary: Codable {
    let sha256: String
    let entryCount: Int?
    let versions: [String]
}

struct PublicLibraryManifest: Codable {
    let schemaVersion: Int
    let libraryVersion: String
    let revisionDate: String?
    let revisionNotes: [String]?
    let publicPoems: PublicLibraryFileSpec
    let notices: PublicLibraryFileSpec?
    let knownOfficialLibraries: [KnownOfficialLibrary]?
    let knownOfficialNotices: [String]?

    var knownOfficialHashes: Set<String> {
        Set((knownOfficialLibraries ?? []).map(\.sha256))
    }

    func knownOfficialVersion(for sha256: String) -> String? {
        guard let entry = knownOfficialLibraries?.first(where: { $0.sha256 == sha256 }) else {
            return nil
        }
        return entry.versions.last
    }
}

// MARK: - Persistent state and journal

struct PublicLibraryState: Codable {
    var libraryVersion: String
    var sha256: String
    var entryCount: Int
    var installedAt: String
    var source: String
    var previousVersion: String?
    var previousSHA256: String?
    var backupFileName: String?
    var noticesStatus: String?
}

struct PublicLibraryUpgradeJournal: Codable {
    var fromSHA256: String
    var toSHA256: String
    var toVersion: String
    var fromVersion: String?
    var backupFileName: String
    var tempFileName: String
    var stage: String
    var startedAt: String
}

// MARK: - Backup naming and ordering

enum PublicLibraryBackupKind {
    case publicLibrary
    case notices
}

/// A recognized backup file in `public-library-backups/`.
///
/// Two public-library layouts are understood:
///   * time-first (current): `public-poems-<yyyyMMdd-HHmmss-SSS>-<seq>-<hash12>.json`
///   * hash-first (legacy):  `public-poems-<hash12>-<yyyyMMdd-HHmmss-SSS>-<seq>.json`
///
/// Notices backups keep their time-first layout:
///   `THIRD-PARTY-NOTICES-<yyyyMMdd-HHmmss-SSS>-<seq>.txt`
///
/// Ordering is chronological: timestamp, then numeric sequence, then layout
/// rank (legacy hash-first before current time-first when both share the same
/// timestamp and sequence), then file name purely as a deterministic total
/// tie-break.  The hash prefix never decides which backup is newer.
struct PublicLibraryBackupEntry: Equatable {
    let url: URL
    let fileName: String
    let timestamp: String
    let sequence: Int
    let layoutRank: Int
    let hashPrefix: String?
}

// MARK: - Test hooks

#if POEMENT_SELF_TESTS
struct PublicLibraryUpgradeHooks {
    var failBackup = false
    var failStageWrite = false
    var failReplace = false
    var failPostWriteVerification = false
    var failRollback = false
    var stopAfterReplace = false
    var failPrune = false
    var fixedTimestamp: String?
    /// Test-only concurrent editor simulation.  Writing real bytes (rather
    /// than touching mtimes) lets the test assert that user content survives.
    var externalEditBeforeReplace: Data?
    var externalEditAfterReplace: Data?
}
#endif

// MARK: - Errors

enum PublicLibraryError: LocalizedError {
    case manifestMissing
    case invalidManifest(String)
    case invalidBundledLibrary(String)
    case hashMismatch(expected: String, actual: String)
    case entryCountMismatch(expected: Int, actual: Int)
    case idSetMismatch
    case corruptContent(String)
    case backupFailed(String)
    case stageFailed(String)
    case replaceFailed(String)
    case verificationFailed(String)
    case rollbackFailed(String)
    case concurrentModification
    case symlink
    case notRegularFile
    case interrupted
    case recoveryNeedsAttention(String)

    var errorDescription: String? {
        switch self {
        case .manifestMissing:
            return localized("内置公版诗库清单缺失")
        case .invalidManifest(let detail):
            return localized("内置公版诗库清单无效：%@", String(describing: detail))
        case .invalidBundledLibrary(let detail):
            return localized("内置公版诗库校验失败：%@", String(describing: detail))
        case .hashMismatch(let expected, let actual):
            return localized("公版诗库 SHA-256 不一致（期望 %@，实际 %@）", String(describing: expected), String(describing: actual))
        case .entryCountMismatch(let expected, let actual):
            return localized("公版诗库条目数不一致（期望 %@，实际 %@）", String(describing: expected), String(describing: actual))
        case .idSetMismatch:
            return localized("公版诗库 ID 集合与清单不一致")
        case .corruptContent(let detail):
            return localized("公版诗库包含损坏字符：%@", String(describing: detail))
        case .backupFailed(let detail):
            return localized("公版诗库备份失败，已中止覆盖：%@", String(describing: detail))
        case .stageFailed(let detail):
            return localized("公版诗库暂存失败，已中止覆盖：%@", String(describing: detail))
        case .replaceFailed(let detail):
            return localized("公版诗库替换失败：%@", String(describing: detail))
        case .verificationFailed(let detail):
            return localized("公版诗库写入后校验失败：%@", String(describing: detail))
        case .rollbackFailed(let detail):
            return localized("公版诗库回滚失败，备份已保留：%@", String(describing: detail))
        case .concurrentModification:
            return localized("公版诗库在升级期间被外部修改，已中止覆盖")
        case .symlink:
            return localized("公版诗库是符号链接，未自动覆盖")
        case .notRegularFile:
            return localized("公版诗库不是普通文件，未自动覆盖")
        case .interrupted:
            return localized("公版诗库更新被中断")
        case .recoveryNeedsAttention(let detail):
            return localized("公版诗库中断恢复需要处理：%@", String(describing: detail))
        }
    }
}

// MARK: - Status

enum PublicLibraryStatus: Equatable {
    case freshInstall(version: String)
    case upToDate(version: String)
    case upgraded(from: String, to: String, backup: URL)
    case userModified
    case unknown
    case legacyDirectory
    case customDirectory
    case symlink
    case failed(String)
    case recovered(String)
    case rollbackFailed(String)
    case notAvailable

    var needsAttention: Bool {
        switch self {
        case .userModified, .unknown, .symlink, .failed, .rollbackFailed:
            return true
        case .freshInstall, .upToDate, .upgraded, .legacyDirectory, .customDirectory, .recovered, .notAvailable:
            return false
        }
    }

    var shortDescription: String {
        switch self {
        case .freshInstall(let version):
            return localized("已初始化 %@", String(describing: version))
        case .upToDate(let version):
            return localized("%@ 已是最新", String(describing: version))
        case .upgraded(let from, let to, _):
            return localized("已从 %@ 更新到 %@", String(describing: from), String(describing: to))
        case .userModified:
            return localized("检测到手动修改，已保留")
        case .unknown:
            return localized("未识别的版本，已保留")
        case .legacyDirectory:
            return localized("旧 Übersicht 目录，未自动升级")
        case .customDirectory:
            return localized("自定义目录，未自动升级")
        case .symlink:
            return localized("符号链接，未自动覆盖")
        case .failed:
            return localized("需要处理")
        case .recovered(let message):
            return message
        case .rollbackFailed:
            return localized("回滚未完成，备份已保留")
        case .notAvailable:
            return localized("未找到内置诗库")
        }
    }
}

struct PublicLibraryBootstrapResult {
    let status: PublicLibraryStatus
    let libraryVersion: String?
    let currentSHA256: String?
    let backupURL: URL?
    let detail: String?
}

// MARK: - Manager

enum PublicLibraryManager {
    #if POEMENT_SELF_TESTS
    static var testHooks = PublicLibraryUpgradeHooks()
    #endif

    private static let fm = FileManager.default


    private static var appDir: URL { LibraryStore.appSupportDir }
    private static var publicURL: URL { appDir.appendingPathComponent("public-poems.json") }
    private static var noticesURL: URL { appDir.appendingPathComponent("THIRD-PARTY-NOTICES.txt") }
    private static var stateURL: URL { appDir.appendingPathComponent("public-library-state.json") }
    private static var journalURL: URL { appDir.appendingPathComponent("public-library-upgrade.json") }
    private static var backupsDir: URL { appDir.appendingPathComponent("public-library-backups", isDirectory: true) }

    // MARK: Public entry points

    static func bootstrap() -> PublicLibraryBootstrapResult {
        if LibraryStore.libraryDirectoryOverride != nil {
            return result(.customDirectory, detail: localized("使用 --library-dir 或自定义诗库目录，未执行公版诗库初始化与升级。"))
        }

        guard let bundledDir = LibraryStore.bundledLibraryDirectory() else {
            return result(.notAvailable, detail: localized("应用资源中未找到 DefaultLibrary/public-poems.json。"))
        }
        guard let manifest = loadManifest(from: bundledDir) else {
            return result(.notAvailable, detail: PublicLibraryError.manifestMissing.localizedDescription)
        }
        let bundledPublic = bundledDir.appendingPathComponent("public-poems.json")
        guard let bundledData = try? Data(contentsOf: bundledPublic) else {
            return result(.notAvailable, detail: localized("无法读取内置公版诗库。"))
        }
        do {
            _ = try validate(data: bundledData, expected: manifest.publicPoems, origin: .publicLib, fileName: "bundled public-poems.json")
        } catch {
            return result(.failed(error.localizedDescription), libraryVersion: manifest.libraryVersion)
        }

        // Recover an interrupted update before deciding whether to start a new one.
        if let recovery = recoverInterruptedUpgrade(manifest: manifest) {
            return recovery
        }

        let ownPublicExists = fm.fileExists(atPath: publicURL.path)
        if ownPublicExists {
            return upgradeExisting(bundledData: bundledData, manifest: manifest, bundledDir: bundledDir)
        }

        let legacyPublic = LibraryStore.defaultUbersichtLib.appendingPathComponent("public-poems.json")
        if fm.fileExists(atPath: legacyPublic.path) {
            return result(
                .legacyDirectory,
                libraryVersion: manifest.libraryVersion,
                currentSHA256: sha256Hex(of: legacyPublic),
                detail: localized("检测到旧 Übersicht 诗库目录。为保护现有私人诗库，未自动迁移或覆盖；应用继续按原优先级读取旧目录。")
            )
        }

        return installFresh(bundledData: bundledData, manifest: manifest, bundledDir: bundledDir)
    }

    /// Explicit user action: replace the current app-managed public library with the
    /// bundled revision. The original file is always backed up first.
    static func installBundledLibrary(force: Bool) -> PublicLibraryBootstrapResult {
        guard LibraryStore.libraryDirectoryOverride == nil else {
            return result(.customDirectory, detail: localized("自定义诗库目录不参与官方公版诗库升级。"))
        }
        guard let bundledDir = LibraryStore.bundledLibraryDirectory(),
              let manifest = loadManifest(from: bundledDir) else {
            return result(.notAvailable, detail: PublicLibraryError.manifestMissing.localizedDescription)
        }
        let bundledPublic = bundledDir.appendingPathComponent("public-poems.json")
        guard let bundledData = try? Data(contentsOf: bundledPublic) else {
            return result(.notAvailable, detail: localized("无法读取内置公版诗库。"))
        }
        do {
            _ = try validate(data: bundledData, expected: manifest.publicPoems, origin: .publicLib, fileName: "bundled public-poems.json")
        } catch {
            return result(.failed(error.localizedDescription), libraryVersion: manifest.libraryVersion)
        }

        // A manual reinstall must settle any unfinished upgrade before touching
        // the library.  `force` never bypasses a failed/conflicting/unknown
        // recovery state.
        if let recovery = recoverInterruptedUpgrade(manifest: manifest) {
            if case .recovered = recovery.status {
                if let current = sha256Hex(of: publicURL), current == manifest.publicPoems.sha256,
                   isRegularFile(publicURL), !isSymlink(publicURL) {
                    return recovery
                }
                // The unfinished transaction was safely cleared before commit;
                // continue with the explicit install below.
            } else {
                return recovery
            }
        }

        if fm.fileExists(atPath: publicURL.path) {
            return upgradeExisting(
                bundledData: bundledData,
                manifest: manifest,
                bundledDir: bundledDir,
                force: force
            )
        }
        let legacyPublic = LibraryStore.defaultUbersichtLib.appendingPathComponent("public-poems.json")
        if fm.fileExists(atPath: legacyPublic.path) {
            return result(
                .legacyDirectory,
                libraryVersion: manifest.libraryVersion,
                detail: localized("旧 Übersicht 目录不会被自动迁移。请先备份私人诗库，再手动迁移。")
            )
        }
        return installFresh(bundledData: bundledData, manifest: manifest, bundledDir: bundledDir)
    }

    static func describe(result: PublicLibraryBootstrapResult) -> String {
        var lines: [String] = []
        lines.append(result.status.shortDescription)
        if let version = result.libraryVersion {
            lines.append(localized("版本：%@", String(describing: version)))
        }
        if let sha = result.currentSHA256, !sha.isEmpty {
            lines.append(localized("SHA-256：%@…", String(describing: String(sha.prefix(12)))))
        }
        lines.append(localized("目录：%@", String(describing: appDir.path)))
        if let backup = result.backupURL {
            lines.append(localized("备份：%@", String(describing: backup.path)))
        }
        if let detail = result.detail, !detail.isEmpty {
            lines.append("")
            lines.append(detail)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Manifest and validation

    static func loadManifest(from directory: URL) -> PublicLibraryManifest? {
        let url = directory.appendingPathComponent("public-library-manifest.json")
        guard let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(PublicLibraryManifest.self, from: data) else {
            return nil
        }
        guard manifest.schemaVersion == 1,
              !manifest.libraryVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              manifest.publicPoems.file == "public-poems.json",
              manifest.publicPoems.sha256.count == 64 else {
            return nil
        }
        return manifest
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return sha256Hex(data)
    }

    static func idSetSHA256(_ ids: [String]) -> String {
        let payload = ids.sorted().joined(separator: "\n") + "\n"
        return sha256Hex(Data(payload.utf8))
    }

    @discardableResult
    static func validate(
        data: Data,
        expected: PublicLibraryFileSpec?,
        origin: PoemOrigin,
        fileName: String
    ) throws -> [NormalizedPoem] {
        if let expected {
            let actual = sha256Hex(data)
            guard actual == expected.sha256 else {
                throw PublicLibraryError.hashMismatch(expected: expected.sha256, actual: actual)
            }
        }

        if let text = String(data: data, encoding: .utf8) {
            if let bad = firstCorruptScalar(in: text) {
                throw PublicLibraryError.corruptContent(bad)
            }
        } else {
            throw PublicLibraryError.invalidBundledLibrary(localized("不是有效的 UTF-8 文本"))
        }

        let rawList: [RawPoem]
        do {
            rawList = try JSONDecoder().decode([RawPoem].self, from: data)
        } catch {
            throw PublicLibraryError.invalidBundledLibrary(localized("JSON 解析失败（%@）", String(describing: error.localizedDescription)))
        }
        let poems = try LibraryStore.normalize(rawList: rawList, fileName: fileName, origin: origin)
        if let expected {
            if let count = expected.entryCount, poems.count != count {
                throw PublicLibraryError.entryCountMismatch(expected: count, actual: poems.count)
            }
            if let idHash = expected.idSetSha256, !idHash.isEmpty {
                let actual = idSetSHA256(poems.map(\.id))
                guard actual == idHash else {
                    throw PublicLibraryError.idSetMismatch
                }
            }
        }
        return poems
    }

    private static func firstCorruptScalar(in text: String) -> String? {
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value == 0xFFFD || value == 0xFFFE || value == 0xFFFF {
                return String(format: "U+%04X", value)
            }
            if (0xE000...0xF8FF).contains(value) {
                return String(format: "私用区 U+%04X", value)
            }
            if value < 0x20, value != 0x09, value != 0x0A, value != 0x0D {
                return String(format: "控制字符 U+%04X", value)
            }
        }
        return nil
    }

    // MARK: Fresh install

    private static func installFresh(
        bundledData: Data,
        manifest: PublicLibraryManifest,
        bundledDir: URL
    ) -> PublicLibraryBootstrapResult {
        do {
            try fm.createDirectory(at: appDir, withIntermediateDirectories: true)
            try writeDataAndSync(bundledData, to: publicURL)
            let verifiedHash = try verifyPublicFile(at: publicURL, expected: manifest.publicPoems)
            let noticesStatus = try updateNoticesIfSafe(bundledDir: bundledDir, manifest: manifest)
            try createEmptyPrivateIfMissing()
            let state = PublicLibraryState(
                libraryVersion: manifest.libraryVersion,
                sha256: verifiedHash,
                entryCount: manifest.publicPoems.entryCount ?? 0,
                installedAt: timestamp(),
                source: "fresh-install",
                previousVersion: nil,
                previousSHA256: nil,
                backupFileName: nil,
                noticesStatus: noticesStatus
            )
            try saveState(state)
            return result(
                .freshInstall(version: manifest.libraryVersion),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: verifiedHash,
                detail: localized("已将内置公版诗库复制到应用目录。私人诗库未改动。")
            )
        } catch {
            return result(
                .failed(error.localizedDescription),
                libraryVersion: manifest.libraryVersion,
                detail: localized("新装初始化未完成，未覆盖任何已有私人文件。")
            )
        }
    }

    // MARK: Existing library / upgrade

    private static func upgradeExisting(
        bundledData: Data,
        manifest: PublicLibraryManifest,
        bundledDir: URL,
        force: Bool = false
    ) -> PublicLibraryBootstrapResult {
        if isSymlink(publicURL) {
            return result(
                .symlink,
                libraryVersion: manifest.libraryVersion,
                currentSHA256: sha256Hex(of: publicURL),
                detail: localized("检测到 public-poems.json 是符号链接。为免写入链接目标，未自动升级。")
            )
        }
        guard isRegularFile(publicURL) else {
            return result(
                .failed(localized("public-poems.json 不是普通文件")),
                libraryVersion: manifest.libraryVersion,
                detail: localized("现有公版诗库不是普通文件，未自动覆盖。")
            )
        }
        guard let currentData = try? Data(contentsOf: publicURL) else {
            return result(
                .failed(localized("无法读取现有公版诗库")),
                libraryVersion: manifest.libraryVersion,
                detail: localized("现有 public-poems.json 不可读，未自动覆盖。")
            )
        }
        let currentHash = sha256Hex(currentData)

        if currentHash == manifest.publicPoems.sha256 {
            let noticesStatus = try? updateNoticesIfSafe(bundledDir: bundledDir, manifest: manifest)
            try? saveState(PublicLibraryState(
                libraryVersion: manifest.libraryVersion,
                sha256: currentHash,
                entryCount: manifest.publicPoems.entryCount ?? 0,
                installedAt: timestamp(),
                source: "already-current",
                previousVersion: nil,
                previousSHA256: nil,
                backupFileName: nil,
                noticesStatus: noticesStatus
            ))
            return result(
                .upToDate(version: manifest.libraryVersion),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: currentHash,
                detail: localized("现有公版诗库与内置版本字节一致，未写入、未备份。")
            )
        }

        let isKnownOfficial = manifest.knownOfficialHashes.contains(currentHash)
        if !isKnownOfficial && !force {
            let validCurrent = (try? LibraryStore.loadLibrary(from: publicURL, origin: .publicLib)) != nil
            let status: PublicLibraryStatus = validCurrent ? .userModified : .unknown
            return result(
                status,
                libraryVersion: manifest.libraryVersion,
                currentSHA256: currentHash,
                detail: validCurrent
                    ? localized("现有公版诗库的 SHA-256 不在已知官方旧库列表中，视为手动修改或未知版本，已保留。")
                    : localized("现有公版诗库无法通过校验，视为未知/损坏版本，已保留，未自动覆盖。")
            )
        }

        let fromVersion = manifest.knownOfficialVersion(for: currentHash)
        do {
            let outcome = try performUpgrade(
                currentData: currentData,
                currentHash: currentHash,
                fromVersion: fromVersion,
                bundledData: bundledData,
                manifest: manifest,
                bundledDir: bundledDir
            )
            return outcome
        } catch PublicLibraryError.interrupted {
            return result(
                .failed(PublicLibraryError.interrupted.localizedDescription),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: sha256Hex(of: publicURL),
                backupURL: latestBackupURL(),
                detail: localized("更新已在替换后中断，升级日志已保留；下次启动会尝试完成或回滚。")
            )
        } catch {
            return result(
                .failed(error.localizedDescription),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: sha256Hex(of: publicURL),
                backupURL: latestBackupURL(),
                detail: localized("升级未完成。原公版诗库与私人诗库均保留。")
            )
        }
    }

    private static func performUpgrade(
        currentData: Data,
        currentHash: String,
        fromVersion: String?,
        bundledData: Data,
        manifest: PublicLibraryManifest,
        bundledDir: URL
    ) throws -> PublicLibraryBootstrapResult {
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)

        // 1. Validate the target before touching anything.
        _ = try validate(data: bundledData, expected: manifest.publicPoems, origin: .publicLib, fileName: "bundled public-poems.json")

        // 2. Backup the current bytes and verify the backup.  Retention is only
        // pruned after a successful commit, and the current backup is protected.
        #if POEMENT_SELF_TESTS
        if testHooks.failBackup {
            throw PublicLibraryError.backupFailed(localized("测试注入：备份阶段失败"))
        }
        #endif
        let backupURL = try createBackup(of: currentData, kind: .publicLibrary, in: backupsDir)
        guard ownedRegularFile(backupURL), (try? Data(contentsOf: backupURL)) == currentData else {
            throw PublicLibraryError.backupFailed(localized("备份文件缺失或内容不一致"))
        }

        // 3. Write a journal before replacing anything.
        let stamp = timestamp()
        let tempName = ".public-poems.upgrade.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString).tmp"
        let tempURL = appDir.appendingPathComponent(tempName)
        let journal = PublicLibraryUpgradeJournal(
            fromSHA256: currentHash,
            toSHA256: manifest.publicPoems.sha256,
            toVersion: manifest.libraryVersion,
            fromVersion: fromVersion,
            backupFileName: backupURL.lastPathComponent,
            tempFileName: tempName,
            stage: "staged",
            startedAt: stamp
        )
        try writeJSON(journal, to: journalURL)

        // Whether this invocation has actually committed its own bytes to the
        // target.  Rollback is only legal when this is true *and* the target
        // still contains exactly those bytes.
        var didReplace = false

        do {
            // 4. Stage on the same volume, fsync, and verify the staged bytes.
            #if POEMENT_SELF_TESTS
            if testHooks.failStageWrite {
                throw PublicLibraryError.stageFailed(localized("测试注入：暂存写入失败"))
            }
            #endif
            try writeStagedData(bundledData, to: tempURL)
            guard sha256Hex(of: tempURL) == manifest.publicPoems.sha256 else {
                throw PublicLibraryError.stageFailed(localized("暂存文件 SHA-256 不一致"))
            }

            // 5. Re-check the source just before replacing to catch concurrent edits.
            #if POEMENT_SELF_TESTS
            if let externalEdit = testHooks.externalEditBeforeReplace {
                try externalEdit.write(to: publicURL, options: .atomic)
            }
            #endif
            guard isRegularFile(publicURL), !isSymlink(publicURL),
                  let liveData = try? Data(contentsOf: publicURL),
                  sha256Hex(liveData) == currentHash else {
                throw PublicLibraryError.concurrentModification
            }

            // 6. Atomic replace.
            #if POEMENT_SELF_TESTS
            if testHooks.failReplace {
                throw PublicLibraryError.replaceFailed(localized("测试注入：替换阶段失败"))
            }
            #endif
            try atomicReplace(staged: tempURL, target: publicURL)
            didReplace = true

            #if POEMENT_SELF_TESTS
            if let externalEdit = testHooks.externalEditAfterReplace {
                try externalEdit.write(to: publicURL, options: .atomic)
            }

            if testHooks.stopAfterReplace {
                throw PublicLibraryError.interrupted
            }
            #endif

            // 7. Read back and fully validate the installed library.
            #if POEMENT_SELF_TESTS
            if testHooks.failPostWriteVerification {
                throw PublicLibraryError.verificationFailed(localized("测试注入：写入后校验失败"))
            }
            #endif
            let installedHash = try verifyPublicFile(at: publicURL, expected: manifest.publicPoems)

            // 8. Notices are best-effort; a failed notices update does not roll back poems.
            let noticesStatus = (try? updateNoticesIfSafe(bundledDir: bundledDir, manifest: manifest)) ?? "notices-update-failed"

            // 9. Commit state only after verification.
            let state = PublicLibraryState(
                libraryVersion: manifest.libraryVersion,
                sha256: installedHash,
                entryCount: manifest.publicPoems.entryCount ?? 0,
                installedAt: stamp,
                source: "auto-upgrade",
                previousVersion: fromVersion,
                previousSHA256: currentHash,
                backupFileName: backupURL.lastPathComponent,
                noticesStatus: noticesStatus
            )
            try saveState(state)
            try? fm.removeItem(at: tempURL)
            try? fm.removeItem(at: journalURL)

            // 10. Committed.  Retention cleanup is best-effort and can never
            // turn a committed upgrade into a rollback.
            pruneAfterCommit(protecting: [backupURL.lastPathComponent], kind: .publicLibrary)

            return result(
                .upgraded(
                    from: fromVersion ?? localized("旧官方版本"),
                    to: manifest.libraryVersion,
                    backup: backupURL
                ),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: installedHash,
                backupURL: backupURL,
                detail: localized("公版诗库已更新并回读校验通过；私人诗库、收藏、阅读历史与设置均未改动。")
            )
        } catch PublicLibraryError.interrupted {
            throw PublicLibraryError.interrupted
        } catch {
            let targetHash = sha256Hex(of: publicURL)
            let targetIsOurWrite = didReplace && targetHash == manifest.publicPoems.sha256

            if targetIsOurWrite {
                // The target still contains exactly the bytes this invocation
                // wrote, so rolling back to the verified backup is safe.
                do {
                    #if POEMENT_SELF_TESTS
                    if testHooks.failRollback {
                        throw PublicLibraryError.rollbackFailed(localized("测试注入：回滚阶段失败"))
                    }
                    #endif
                    try rollback(from: backupURL, expectedHash: currentHash)
                    try? fm.removeItem(at: tempURL)
                    try? fm.removeItem(at: journalURL)
                    pruneAfterCommit(protecting: [backupURL.lastPathComponent], kind: .publicLibrary)
                    return result(
                        .failed(localized("%@（已回滚到原版本）", error.localizedDescription)),
                        libraryVersion: manifest.libraryVersion,
                        currentSHA256: currentHash,
                        backupURL: backupURL,
                        detail: localized("写入后校验未通过，已自动回滚。原公版诗库仍可使用，备份保留。")
                    )
                } catch {
                    // Keep the journal and backup for the next launch / manual recovery.
                    return result(
                        .rollbackFailed(localized("%@；%@", error.localizedDescription, localized("备份：%@", backupURL.path))),
                        libraryVersion: manifest.libraryVersion,
                        currentSHA256: sha256Hex(of: publicURL),
                        backupURL: backupURL,
                        detail: localized("回滚未完成。备份与升级日志已保留；请勿删除 public-library-backups 目录。")
                    )
                }
            }

            // We did not replace the target, or it no longer contains our
            // bytes.  Never write the old library over content we do not own.
            try? fm.removeItem(at: tempURL)
            if didReplace {
                // Keep the journal so the next launch also refuses to touch
                // this unknown content, and keep the backup for manual recovery.
                return result(
                    .failed(localized("%@（替换后检测到外部修改，已保留现场）", error.localizedDescription)),
                    libraryVersion: manifest.libraryVersion,
                    currentSHA256: targetHash,
                    backupURL: backupURL,
                    detail: localized("替换后公版诗库被其他程序修改，未回滚、未覆盖。备份、升级日志与当前文件均已保留，请检查 public-library-upgrade.json。")
                )
            }
            try? fm.removeItem(at: journalURL)
            return result(
                .failed(localized("%@（未替换，外部修改已保留）", error.localizedDescription)),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: targetHash,
                backupURL: backupURL,
                detail: localized("替换前检测到外部修改、删除或链接变化，未写回旧库，未覆盖用户刚刚保存的内容。")
            )
        }
    }

    // MARK: Recovery

    private static func recoverInterruptedUpgrade(
        manifest: PublicLibraryManifest
    ) -> PublicLibraryBootstrapResult? {
        guard fm.fileExists(atPath: journalURL.path) else { return nil }
        // Never follow a symlink or act on a non-regular public library while
        // resolving an interrupted transaction.
        guard !isSymlink(publicURL),
              (!fm.fileExists(atPath: publicURL.path) || isRegularFile(publicURL)) else {
            return result(
                .failed(localized("公版诗库升级日志存在，但当前公版诗库不是普通文件，未自动恢复")),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: sha256Hex(of: publicURL),
                backupURL: latestBackupURL(),
                detail: localized("请检查 public-poems.json 与 public-library-upgrade.json。")
            )
        }
        guard let data = try? Data(contentsOf: journalURL),
              let journal = try? JSONDecoder().decode(PublicLibraryUpgradeJournal.self, from: data),
              isSafeChildName(journal.backupFileName),
              isSafeChildName(journal.tempFileName) else {
            return result(
                .failed(localized("公版诗库升级日志损坏，已保留现有文件与备份")),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: sha256Hex(of: publicURL),
                backupURL: latestBackupURL(),
                detail: localized("请检查 public-library-upgrade.json 与 public-library-backups 目录。")
            )
        }
        let backupURL = backupsDir.appendingPathComponent(journal.backupFileName)
        let tempURL = appDir.appendingPathComponent(journal.tempFileName)
        let currentHash = sha256Hex(of: publicURL)
        let backupHash = ownedRegularFile(backupURL) ? sha256Hex(of: backupURL) : nil

        if currentHash == journal.toSHA256 {
            guard journal.toSHA256 == manifest.publicPoems.sha256 else {
                return result(
                    .failed(localized("中断日志的目标版本与当前内置清单不一致，未提交")),
                    libraryVersion: manifest.libraryVersion,
                    currentSHA256: currentHash,
                    backupURL: backupURL,
                    detail: localized("请保留备份并检查版本是否被替换。")
                )
            }
            do {
                _ = try verifyPublicFile(at: publicURL, expected: manifest.publicPoems)
                let state = PublicLibraryState(
                    libraryVersion: journal.toVersion,
                    sha256: currentHash ?? "",
                    entryCount: manifest.publicPoems.entryCount ?? 0,
                    installedAt: journal.startedAt,
                    source: "recovered-after-interrupt",
                    previousVersion: journal.fromVersion,
                    previousSHA256: journal.fromSHA256,
                    backupFileName: journal.backupFileName,
                    noticesStatus: "recovered"
                )
                try saveState(state)
                try? fm.removeItem(at: tempURL)
                try? fm.removeItem(at: journalURL)
                // The backup referenced by the recovered state (and by the
                // journal if removal failed) is protected from retention.
                pruneAfterCommit(protecting: [journal.backupFileName], kind: .publicLibrary)
                return result(
                    .recovered(localized("已恢复并完成上次中断的公版诗库更新")),
                    libraryVersion: manifest.libraryVersion,
                    currentSHA256: currentHash,
                    backupURL: backupURL,
                    detail: localized("回读校验通过，升级状态已提交。")
                )
            } catch {
                return result(
                    .failed(error.localizedDescription),
                    libraryVersion: manifest.libraryVersion,
                    currentSHA256: currentHash,
                    backupURL: backupURL,
                    detail: localized("当前文件已是目标版本但校验失败，未提交状态。")
                )
            }
        }

        if currentHash == journal.fromSHA256 || (backupHash != nil && currentHash == backupHash) {
            try? fm.removeItem(at: tempURL)
            try? fm.removeItem(at: journalURL)
            return result(
                .recovered(localized("上次公版诗库更新未完成，已保持原版本")),
                libraryVersion: manifest.libraryVersion,
                currentSHA256: currentHash,
                backupURL: backupURL,
                detail: localized("未提交新版本，原文件保持不变。")
            )
        }

        return result(
            .failed(localized("检测到中断的公版诗库更新，当前文件哈希未知")),
            libraryVersion: manifest.libraryVersion,
            currentSHA256: currentHash,
            backupURL: backupURL,
            detail: localized("为避免覆盖未知内容，未自动回滚。备份保留在 %@。", String(describing: backupURL.path))
        )
    }

    // MARK: Retention

    /// Best-effort retention after a committed transaction (or a completed
    /// rollback).  Cleanup failure is logged and never propagates, so a
    /// committed upgrade can never be turned into a rollback by cleanup.
    private static func pruneAfterCommit(protecting: Set<String>, kind: PublicLibraryBackupKind) {
        do {
            #if POEMENT_SELF_TESTS
            if testHooks.failPrune {
                throw PublicLibraryError.backupFailed(localized("测试注入：清理旧备份失败"))
            }
            #endif
            try pruneBackups(in: backupsDir, kind: kind, keep: 10, protecting: protecting)
        } catch {
            NSLog("Poement public library backup cleanup skipped: %@", error.localizedDescription)
        }
    }

    // MARK: Notices

    private static func updateNoticesIfSafe(
        bundledDir: URL,
        manifest: PublicLibraryManifest
    ) throws -> String {
        guard let spec = manifest.notices else { return "no-notices-spec" }
        let bundledNotices = bundledDir.appendingPathComponent(spec.file)
        guard let newData = try? Data(contentsOf: bundledNotices) else {
            return "bundled-notices-missing"
        }
        guard sha256Hex(newData) == spec.sha256 else {
            return "bundled-notices-hash-mismatch"
        }
        if !fm.fileExists(atPath: noticesURL.path) {
            try writeDataAndSync(newData, to: noticesURL)
            return "installed"
        }
        guard let currentData = try? Data(contentsOf: noticesURL) else {
            return "current-notices-unreadable"
        }
        let currentHash = sha256Hex(currentData)
        if currentHash == spec.sha256 {
            return "up-to-date"
        }
        let officialOld = Set(manifest.knownOfficialNotices ?? []).contains(currentHash)
        if officialOld {
            let oldNoticesBackup = try createBackup(of: currentData, kind: .notices, in: backupsDir)
            try writeDataAndSync(newData, to: noticesURL)
            _ = try? pruneBackups(
                in: backupsDir,
                kind: .notices,
                keep: 10,
                protecting: [oldNoticesBackup.lastPathComponent]
            )
            guard sha256Hex(of: noticesURL) == spec.sha256 else {
                return "notices-written-but-verification-failed"
            }
            return "updated"
        }
        // Preserve a user-edited notices file, and add the new one alongside it.
        let sidecar = appDir.appendingPathComponent("THIRD-PARTY-NOTICES-\(manifest.libraryVersion).txt")
        if !fm.fileExists(atPath: sidecar.path) {
            try? writeDataAndSync(newData, to: sidecar)
        }
        return "preserved-user-copy"
    }

    // MARK: File helpers

    // MARK: Backup naming, ordering and retention

    static func createBackup(of data: Data, kind: PublicLibraryBackupKind, in directory: URL) throws -> URL {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        #if POEMENT_SELF_TESTS
        let stamp = testHooks.fixedTimestamp ?? timestamp()
        #else
        let stamp = timestamp()
        #endif
        let existing = orderedBackups(in: directory, kind: kind)
        var seq = (existing.filter { $0.timestamp == stamp }.map(\.sequence).max() ?? 0) + 1
        let dataHash = sha256Hex(data)
        func candidate(_ value: Int) -> URL {
            let seqText = String(format: "%03d", value)
            switch kind {
            case .publicLibrary:
                return directory.appendingPathComponent("public-poems-\(stamp)-\(seqText)-\(dataHash.prefix(12)).json")
            case .notices:
                return directory.appendingPathComponent("THIRD-PARTY-NOTICES-\(stamp)-\(seqText).txt")
            }
        }
        var url = candidate(seq)
        while fm.fileExists(atPath: url.path) || isSymlink(url) {
            seq += 1
            url = candidate(seq)
        }
        try writeStagedData(data, to: url)
        guard ownedRegularFile(url), (try? Data(contentsOf: url)) == data else {
            throw PublicLibraryError.backupFailed(localized("备份文件缺失或内容不一致"))
        }
        return url
    }

    /// Recognized, correctly owned regular backup files, ordered oldest to
    /// newest.  Latest lookup and retention share this exact total order.
    static func orderedBackups(in directory: URL, kind: PublicLibraryBackupKind) -> [PublicLibraryBackupEntry] {
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var entries: [PublicLibraryBackupEntry] = []
        for url in files {
            if let entry = parseBackupEntry(url, kind: kind) {
                entries.append(entry)
            }
        }
        return entries.sorted(by: backupEntryComesBefore)
    }

    /// Chronological order: timestamp, numeric sequence, layout rank (legacy
    /// hash-first before time-first on an exact tie), then file name solely as
    /// a deterministic final tie-break.  The hash prefix never decides age.
    static func backupEntryComesBefore(_ lhs: PublicLibraryBackupEntry, _ rhs: PublicLibraryBackupEntry) -> Bool {
        if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
        if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
        if lhs.layoutRank != rhs.layoutRank { return lhs.layoutRank < rhs.layoutRank }
        return lhs.fileName < rhs.fileName
    }

    static func parseBackupEntry(_ url: URL, kind: PublicLibraryBackupKind) -> PublicLibraryBackupEntry? {
        let name = url.lastPathComponent
        switch kind {
        case .publicLibrary:
            guard name.hasSuffix(".json") else { return nil }
            let stem = String(name.dropLast(5))
            let parts = stem.components(separatedBy: "-")
            guard parts.count == 7, parts[0] == "public", parts[1] == "poems" else { return nil }
            // Current time-first: public-poems-<date>-<time>-<ms>-<seq>-<hash12>.json
            if parts[2].count == 8, parts[3].count == 6, parts[4].count == 3,
               let seq = parseSequence(parts[5]),
               isLowerHex(parts[6], count: 12),
               isStampParts(date: parts[2], time: parts[3], millis: parts[4]) {
                guard ownedRegularFile(url) else { return nil }
                let stamp = parts[2] + "-" + parts[3] + "-" + parts[4]
                return PublicLibraryBackupEntry(url: url, fileName: name, timestamp: stamp, sequence: seq, layoutRank: 1, hashPrefix: parts[6])
            }
            // Legacy hash-first: public-poems-<hash12>-<date>-<time>-<ms>-<seq>.json
            if isLowerHex(parts[2], count: 12),
               parts[3].count == 8, parts[4].count == 6, parts[5].count == 3,
               let seq = parseSequence(parts[6]),
               isStampParts(date: parts[3], time: parts[4], millis: parts[5]) {
                guard ownedRegularFile(url) else { return nil }
                let stamp = parts[3] + "-" + parts[4] + "-" + parts[5]
                return PublicLibraryBackupEntry(url: url, fileName: name, timestamp: stamp, sequence: seq, layoutRank: 0, hashPrefix: parts[2])
            }
            return nil
        case .notices:
            guard name.hasSuffix(".txt") else { return nil }
            let stem = String(name.dropLast(4))
            let prefix = "THIRD-PARTY-NOTICES-"
            guard stem.hasPrefix(prefix) else { return nil }
            let parts = String(stem.dropFirst(prefix.count)).components(separatedBy: "-")
            guard parts.count == 4,
                  parts[0].count == 8, parts[1].count == 6, parts[2].count == 3,
                  let seq = parseSequence(parts[3]),
                  isStampParts(date: parts[0], time: parts[1], millis: parts[2]),
                  ownedRegularFile(url) else { return nil }
            let stamp = parts[0] + "-" + parts[1] + "-" + parts[2]
            return PublicLibraryBackupEntry(url: url, fileName: name, timestamp: stamp, sequence: seq, layoutRank: 1, hashPrefix: nil)
        }
    }

    @discardableResult
    static func pruneBackups(
        in directory: URL,
        kind: PublicLibraryBackupKind,
        keep: Int,
        protecting: Set<String> = []
    ) throws -> [String] {
        guard keep >= 0 else { return [] }
        let entries = orderedBackups(in: directory, kind: kind)
        guard entries.count > keep else { return [] }
        let protectedNames = protecting.union(protectedBackupFileNames())
        var removed: [String] = []
        var firstError: Error?
        for entry in entries.dropLast(keep) {
            if protectedNames.contains(entry.fileName) { continue }
            guard ownedRegularFile(entry.url) else { continue }
            let result = entry.url.path.withCString { unlink($0) }
            if result == 0 {
                removed.append(entry.fileName)
            } else if errno != ENOENT, firstError == nil {
                firstError = PublicLibraryError.backupFailed(
                    localized("清理旧备份失败：%@（errno %@）", entry.fileName, String(errno))
                )
            }
        }
        if let firstError { throw firstError }
        return removed
    }

    private static func protectedBackupFileNames() -> Set<String> {
        var names = Set<String>()
        if let data = try? Data(contentsOf: journalURL),
           let journal = try? JSONDecoder().decode(PublicLibraryUpgradeJournal.self, from: data),
           isSafeChildName(journal.backupFileName) {
            names.insert(journal.backupFileName)
        }
        if let data = try? Data(contentsOf: stateURL),
           let state = try? JSONDecoder().decode(PublicLibraryState.self, from: data),
           let name = state.backupFileName, isSafeChildName(name) {
            names.insert(name)
        }
        return names
    }

    private static func latestBackupURL() -> URL? {
        orderedBackups(in: backupsDir, kind: .publicLibrary).last?.url
    }

    private static func ownedRegularFile(_ url: URL) -> Bool {
        var st = stat()
        guard url.path.withCString({ lstat($0, &st) }) == 0 else { return false }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return false }
        return st.st_uid == getuid()
    }

    private static func isSafeChildName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        return !name.contains("/") && !name.contains("\0")
    }

    private static func isDigits(_ value: String, count: Int) -> Bool {
        guard value.count == count, !value.isEmpty else { return false }
        return value.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    private static func isLowerHex(_ value: String, count: Int) -> Bool {
        guard value.count == count, !value.isEmpty else { return false }
        return value.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
        }
    }

    private static func parseSequence(_ value: String) -> Int? {
        guard value.count >= 3, value.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
              let number = Int(value), number >= 1 else { return nil }
        return number
    }

    private static func isStampParts(date: String, time: String, millis: String) -> Bool {
        guard isDigits(date, count: 8), isDigits(time, count: 6), isDigits(millis, count: 3) else { return false }
        let chars = Array(date)
        let year = Int(String(chars[0...3])) ?? 0
        let month = Int(String(chars[4...5])) ?? 0
        let day = Int(String(chars[6...7])) ?? 0
        let t = Array(time)
        let hour = Int(String(t[0...1])) ?? -1
        let minute = Int(String(t[2...3])) ?? -1
        let second = Int(String(t[4...5])) ?? -1
        guard (1...12).contains(month), (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let resolved = calendar.date(from: components) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: resolved)
        return back.year == year && back.month == month && back.day == day
    }

    private static func verifyPublicFile(at url: URL, expected: PublicLibraryFileSpec) throws -> String {
        guard let data = try? Data(contentsOf: url) else {
            throw PublicLibraryError.verificationFailed(localized("无法读取写入后的公版诗库"))
        }
        let hash = sha256Hex(data)
        guard hash == expected.sha256 else {
            throw PublicLibraryError.verificationFailed(localized("SHA-256 不一致"))
        }
        _ = try validate(data: data, expected: expected, origin: .publicLib, fileName: "public-poems.json")
        return hash
    }

    private static func rollback(from backupURL: URL, expectedHash: String) throws {
        guard ownedRegularFile(backupURL),
              let backupData = try? Data(contentsOf: backupURL),
              sha256Hex(backupData) == expectedHash else {
            throw PublicLibraryError.rollbackFailed(localized("备份缺失或哈希不一致"))
        }
        let temp = appDir.appendingPathComponent(".public-poems.rollback.\(UUID().uuidString).tmp")
        try writeStagedData(backupData, to: temp)
        guard sha256Hex(of: temp) == expectedHash else {
            throw PublicLibraryError.rollbackFailed(localized("回滚暂存文件校验失败"))
        }
        try atomicReplace(staged: temp, target: publicURL)
        guard sha256Hex(of: publicURL) == expectedHash else {
            throw PublicLibraryError.rollbackFailed(localized("回滚后哈希不一致"))
        }
    }

    private static func createEmptyPrivateIfMissing() throws {
        let url = appDir.appendingPathComponent("my-poems.json")
        guard !fm.fileExists(atPath: url.path) else { return }
        try writeDataAndSync(Data("[]\n".utf8), to: url)
    }

    private static func saveState(_ state: PublicLibraryState) throws {
        try writeJSON(state, to: stateURL)
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try writeDataAndSync(data, to: url)
    }

    private static func writeDataAndSync(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        try writeStagedData(data, to: temp)
        try atomicReplace(staged: temp, target: url)
    }

    private static func writeStagedData(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [])
        let fd = url.path.withCString { open($0, O_WRONLY) }
        guard fd >= 0 else {
            throw PublicLibraryError.stageFailed(localized("无法打开暂存文件：%@", String(describing: url.lastPathComponent)))
        }
        let syncResult = fsync(fd)
        close(fd)
        guard syncResult == 0 else {
            throw PublicLibraryError.stageFailed(localized("暂存文件 fsync 失败：%@", String(describing: url.lastPathComponent)))
        }
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    }

    private static func atomicReplace(staged: URL, target: URL) throws {
        let result = staged.path.withCString { src in
            target.path.withCString { dst in
                rename(src, dst)
            }
        }
        guard result == 0 else {
            throw PublicLibraryError.replaceFailed(localized("rename 失败（errno %@）", String(describing: errno)))
        }
        syncDirectory(target.deletingLastPathComponent())
    }

    private static func syncDirectory(_ url: URL) {
        let fd = url.path.withCString { open($0, O_RDONLY) }
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }

    private static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        guard url.path.withCString({ lstat($0, &st) }) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var st = stat()
        guard url.path.withCString({ lstat($0, &st) }) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    private static func timestamp() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return fmt.string(from: Date())
    }

    private static func result(
        _ status: PublicLibraryStatus,
        libraryVersion: String? = nil,
        currentSHA256: String? = nil,
        backupURL: URL? = nil,
        detail: String? = nil
    ) -> PublicLibraryBootstrapResult {
        PublicLibraryBootstrapResult(
            status: status,
            libraryVersion: libraryVersion,
            currentSHA256: currentSHA256,
            backupURL: backupURL,
            detail: detail
        )
    }
}
