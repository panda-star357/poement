import AppKit
import Foundation

// MARK: - Excerpt model

enum ExcerptTextType: String, Codable, CaseIterable {
    case original
    case translation
    case parallel
    case unknown

    var displayName: String {
        switch self {
        case .original: return localized("原文")
        case .translation: return localized("译文")
        case .parallel: return localized("对照")
        case .unknown: return localized("选文")
        }
    }
}

struct PoemExcerpt: Codable, Identifiable, Equatable {
    let id: String
    let createdAt: Date
    let poemKey: String
    let poemOrigin: String
    let poemID: String
    let title: String
    let author: String
    let originalTitle: String?
    let originalAuthor: String?
    let text: String
    let textType: ExcerptTextType
    let language: String
    let translator: String?
    let sourceCollection: String?
    let sourceNumber: Int?
    let sourceTextSnapshot: String?
    let translationSnapshot: String?
    /// Exact work identity at excerpt time (origin, id, canonical title and
    /// author).  This survives ordinary proofreading changes to the body text.
    let sourceIdentityFingerprint: String?
    /// Full-body fingerprint at excerpt time.  Used to recognise text
    /// revisions and to migrate excerpts created before stable identities
    /// existed; it is never the sole identity of a private work.
    let sourceFingerprint: String?
    /// Set only when the private source was permanently deleted by an explicit
    /// destructive action.  A temporary load failure must never set this.
    /// The excerpt snapshot remains readable, but it can never re-attach to a
    /// later same-ID work.
    let sourceDetached: Bool?

    var isSourceDetached: Bool { sourceDetached == true }

    var duplicateKey: String {
        // Include the exact private-source identity so a new work reusing an
        // old ID may create its own excerpt even if the selected text matches.
        "\(poemKey)\u{1F}\(textType.rawValue)\u{1F}\(sourceIdentityFingerprint ?? sourceFingerprint ?? "")\u{1F}\(text)"
    }

    func withSource(identity: String?, fingerprint: String?, detached: Bool?) -> PoemExcerpt {
        PoemExcerpt(
            id: id,
            createdAt: createdAt,
            poemKey: poemKey,
            poemOrigin: poemOrigin,
            poemID: poemID,
            title: title,
            author: author,
            originalTitle: originalTitle,
            originalAuthor: originalAuthor,
            text: text,
            textType: textType,
            language: language,
            translator: translator,
            sourceCollection: sourceCollection,
            sourceNumber: sourceNumber,
            sourceTextSnapshot: sourceTextSnapshot,
            translationSnapshot: translationSnapshot,
            sourceIdentityFingerprint: identity,
            sourceFingerprint: fingerprint,
            sourceDetached: detached
        )
    }
}

enum ExcerptSourceIdentity {
    static func fingerprint(
        origin: String,
        id: String,
        title: String,
        author: String,
        text: String
    ) -> String {
        let payload = [
            origin,
            id,
            title.trimmingCharacters(in: .whitespacesAndNewlines),
            author.trimmingCharacters(in: .whitespacesAndNewlines),
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        ].joined(separator: "\u{1F}")
        return PublicLibraryManager.sha256Hex(Data(payload.utf8))
    }

    static func fingerprint(for poem: NormalizedPoem) -> String {
        fingerprint(
            origin: poem.origin.rawValue,
            id: poem.id,
            title: poem.title,
            author: poem.author,
            text: poem.text
        )
    }

    static func fingerprint(for entry: RecycleEntry) -> String? {
        guard let object = entryObject(entry) else { return nil }
        let title = object["title"] as? String ?? entry.title
        let author = object["author"] as? String ?? entry.author
        let text = object["text"] as? String ?? ""
        return fingerprint(
            origin: PoemOrigin.privateLib.rawValue,
            id: entry.poemID,
            title: title,
            author: author,
            text: text
        )
    }

    // MARK: - Stable work identity

    static func identityFingerprint(
        origin: String,
        id: String,
        title: String,
        author: String
    ) -> String {
        let payload = [
            origin,
            id,
            title.trimmingCharacters(in: .whitespacesAndNewlines),
            author.trimmingCharacters(in: .whitespacesAndNewlines)
        ].joined(separator: "\u{1F}")
        return PublicLibraryManager.sha256Hex(Data(payload.utf8))
    }

    static func identityFingerprint(for poem: NormalizedPoem) -> String {
        identityFingerprint(
            origin: poem.origin.rawValue,
            id: poem.id,
            title: poem.title,
            author: poem.author
        )
    }

    static func identityFingerprint(for excerpt: PoemExcerpt) -> String {
        identityFingerprint(
            origin: excerpt.poemOrigin,
            id: excerpt.poemID,
            title: excerpt.originalTitle ?? excerpt.title,
            author: excerpt.originalAuthor ?? excerpt.author
        )
    }

    static func identityFingerprint(for entry: RecycleEntry) -> String? {
        guard let object = entryObject(entry) else { return nil }
        let title = object["title"] as? String ?? entry.title
        let author = object["author"] as? String ?? entry.author
        return identityFingerprint(
            origin: PoemOrigin.privateLib.rawValue,
            id: entry.poemID,
            title: title,
            author: author
        )
    }

    /// Resolves a stable identity for an excerpt that predates
    /// `sourceIdentityFingerprint`, but only with reliable evidence: either
    /// the exact full-body snapshot still matches, or the canonical title and
    /// author match and the quoted text is still present.  A bare ID match is
    /// never enough.
    static func reliableIdentity(for excerpt: PoemExcerpt, poem: NormalizedPoem) -> String? {
        let identity = identityFingerprint(for: poem)
        if let stored = excerpt.sourceIdentityFingerprint {
            return stored == identity ? identity : nil
        }
        if let full = excerpt.sourceFingerprint,
           full == fingerprint(for: poem) {
            return identity
        }
        guard canonicalTitle(of: excerpt) == poem.title.trimmingCharacters(in: .whitespacesAndNewlines),
              canonicalAuthor(of: excerpt) == poem.author.trimmingCharacters(in: .whitespacesAndNewlines),
              excerptTextMatches(excerpt, poem: poem) else {
            return nil
        }
        return identity
    }

    static func reliableIdentity(for excerpt: PoemExcerpt, entry: RecycleEntry) -> String? {
        guard let object = entryObject(entry) else { return nil }
        let entryTitle = (object["title"] as? String ?? entry.title).trimmingCharacters(in: .whitespacesAndNewlines)
        let entryAuthor = (object["author"] as? String ?? entry.author).trimmingCharacters(in: .whitespacesAndNewlines)
        if let full = excerpt.sourceFingerprint,
           full == fingerprint(for: entry) {
            return identityFingerprint(for: entry)
        }
        guard canonicalTitle(of: excerpt) == entryTitle,
              canonicalAuthor(of: excerpt) == entryAuthor,
              excerptTextMatches(excerpt, entry: entry) else {
            return nil
        }
        return identityFingerprint(for: entry)
    }

    private static func canonicalTitle(of excerpt: PoemExcerpt) -> String {
        (excerpt.originalTitle ?? excerpt.title).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func canonicalAuthor(of excerpt: PoemExcerpt) -> String {
        (excerpt.originalAuthor ?? excerpt.author).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the recorded excerpt text still appears in the poem's
    /// original text, translation or parallel body.  This is evidence that an
    /// old excerpt with no stored identity belongs to this work; it is not an
    /// identity by itself.
    static func excerptTextMatches(_ excerpt: PoemExcerpt, poem: NormalizedPoem) -> Bool {
        let needle = evidenceText(excerpt.text)
        guard !needle.isEmpty else { return false }
        switch excerpt.textType {
        case .original:
            return evidenceText(poem.text).contains(needle)
        case .translation:
            return evidenceText(poem.translation).contains(needle)
        case .parallel:
            return evidenceText(poem.text).contains(needle)
                || evidenceText(poem.translation).contains(needle)
                || (poem.parallelLines ?? []).contains {
                    evidenceText($0.zh).contains(needle) || evidenceText($0.en).contains(needle)
                }
        case .unknown:
            return evidenceText(poem.text).contains(needle)
                || evidenceText(poem.translation).contains(needle)
        }
    }

    static func excerptTextMatches(_ excerpt: PoemExcerpt, entry: RecycleEntry) -> Bool {
        guard let object = entryObject(entry) else { return false }
        let text = object["text"] as? String ?? ""
        let translation = object["translation"] as? String ?? ""
        let needle = evidenceText(excerpt.text)
        guard !needle.isEmpty else { return false }
        switch excerpt.textType {
        case .original:
            return evidenceText(text).contains(needle)
        case .translation:
            return evidenceText(translation).contains(needle)
        case .parallel:
            return evidenceText(text).contains(needle) || evidenceText(translation).contains(needle)
        case .unknown:
            return evidenceText(text).contains(needle) || evidenceText(translation).contains(needle)
        }
    }

    private static func entryObject(_ entry: RecycleEntry) -> [String: Any]? {
        guard let data = entry.rawObjectJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private static func evidenceText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .filter { !$0.isWhitespace }
    }
}

struct ExcerptStoreFile: Codable {
    var version: Int = 1
    var excerpts: [PoemExcerpt] = []
}

struct RevisitStateFile: Codable {
    var version: Int = 1
    var enabledAt: Date?
    var autoRotationCount: Int = 0
    var lastRevisitDay: String?
    var excerptLastShownAt: [String: Date] = [:]
}

// MARK: - Errors

enum ExcerptStoreError: LocalizedError {
    case emptySelection
    case invalidSource
    case duplicate
    case corruptExisting(String)
    case unsupportedVersion(Int)
    case writeFailed(String)
    case verificationFailed(String)
    case rollbackFailed(String)
    case notFound
    case sourceUnavailable
    case writeBusy

    var errorDescription: String? {
        switch self {
        case .emptySelection:
            return localized("请选择一段非空白的诗文。")
        case .invalidSource:
            return localized("无法确定选文来自哪一首诗。")
        case .duplicate:
            return localized("这段摘录已存在。")
        case .corruptExisting(let detail):
            return localized("现有私人诗摘文件异常，已拒绝覆盖：%@", String(describing: detail))
        case .unsupportedVersion(let version):
            return localized("私人诗摘文件版本 %@ 不受支持，已拒绝覆盖。", String(describing: version))
        case .writeFailed(let detail):
            return localized("私人诗摘保存失败，已保留原状态：%@", String(describing: detail))
        case .verificationFailed(let detail):
            return localized("私人诗摘写入后校验失败：%@", String(describing: detail))
        case .rollbackFailed(let detail):
            return localized("私人诗摘回滚失败，备份已保留：%@", String(describing: detail))
        case .notFound:
            return localized("这条摘录已不存在。")
        case .sourceUnavailable:
            return localized("原诗暂不可用")
        case .writeBusy:
            return localized("私人诗摘正在被其他操作更新，请稍后重试。")
        }
    }
}

// MARK: - Text normalization

enum ExcerptTextNormalizer {
    /// AppKit selections can use CRLF or CR.  Normalize only line endings;
    /// never trim leading/trailing whitespace or meaningful blank lines.
    static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Text classification

enum ExcerptTextClassifier {
    static func normalizedLines(_ selection: String) -> [String] {
        selection
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func classify(selection: String, poem: NormalizedPoem) -> ExcerptTextType {
        let lines = normalizedLines(selection)
        guard !lines.isEmpty else { return .unknown }

        let bodyText = poem.displayBodyText()
        let inOriginal = lines.allSatisfy { line in
            poem.text.contains(line) || bodyText.contains(line)
        }
        let inTranslation = !poem.translation.isEmpty && lines.allSatisfy { line in
            poem.translation.contains(line)
        }

        var inParallel = false
        if let pairs = poem.parallelLines, !pairs.isEmpty {
            inParallel = lines.allSatisfy { line in
                pairs.contains { $0.zh.contains(line) || $0.en.contains(line) }
            }
        }

        if inParallel && !inOriginal && !inTranslation { return .parallel }
        if inOriginal && !inTranslation { return .original }
        if inTranslation && !inOriginal { return .translation }
        if inParallel || (inOriginal && inTranslation) { return .parallel }
        return .unknown
    }
}

// MARK: - Date / season helpers

enum ExcerptDateFormatter {
    static func formatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func seasonLabel(for date: Date, calendar: Calendar = .current) -> String {
        let month = calendar.component(.month, from: date)
        let year = calendar.component(.year, from: date)
        let seasonEn: String
        let seasonZh: String
        switch month {
        case 3...5:
            seasonEn = "Spring"
            seasonZh = "春"
        case 6...8:
            seasonEn = "Summer"
            seasonZh = "夏"
        case 9...11:
            seasonEn = "Autumn"
            seasonZh = "秋"
        default:
            seasonEn = "Winter"
            seasonZh = "冬"
        }
        if InterfaceLanguage.isChinese {
            return "\(year) 年\(seasonZh)"
        }
        return "\(seasonEn) \(year)"
    }

    static func excerptedLabel(for date: Date) -> String {
        localized("摘于 %@", seasonLabel(for: date))
    }

    static func displayDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: InterfaceLanguage.isChinese ? "zh_Hans" : "en_US")
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: date)
    }
}

// MARK: - Store

#if POEMENT_SELF_TESTS
struct ExcerptStoreTestHooks {
    var failBackup = false
    var failWrite = false
    var failVerification = false
    /// Rewrites one stored body after the atomic write but before read-back.
    /// The record count and ID set stay identical, so only a byte/content
    /// comparison can detect the damage.
    var injectTextMismatchOnVerification = false
}
#endif

enum PoemExcerptStore {
    #if POEMENT_SELF_TESTS
    static var testHooks = ExcerptStoreTestHooks()
    #endif

    static func fileURL(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("excerpts.json")
    }

    static func backupsDirectory(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("backups", isDirectory: true)
    }

    static func load(from libraryDir: URL) -> Result<(ExcerptStoreFile, Data?), Error> {
        let url = fileURL(in: libraryDir)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .success((ExcerptStoreFile(), nil))
        }
        guard let data = try? Data(contentsOf: url) else {
            return .failure(ExcerptStoreError.corruptExisting(localized("文件不可读")))
        }
        guard !data.isEmpty else {
            return .failure(ExcerptStoreError.corruptExisting(localized("文件为空")))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(ExcerptStoreFile.self, from: data) else {
            return .failure(ExcerptStoreError.corruptExisting(localized("JSON 解析失败")))
        }
        guard file.version == 1 else {
            return .failure(ExcerptStoreError.unsupportedVersion(file.version))
        }
        guard validate(file) else {
            return .failure(ExcerptStoreError.corruptExisting(localized("记录字段不完整或 ID 重复")))
        }
        return .success((file, data))
    }

    static func validate(_ file: ExcerptStoreFile) -> Bool {
        var ids = Set<String>()
        for excerpt in file.excerpts {
            guard !excerpt.id.isEmpty,
                  !excerpt.poemKey.isEmpty,
                  !excerpt.poemID.isEmpty,
                  !excerpt.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !excerpt.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !excerpt.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  ids.insert(excerpt.id).inserted else {
                return false
            }
        }
        return true
    }

    static func add(
        _ excerpt: PoemExcerpt,
        to libraryDir: URL,
        previousData: Data?
    ) throws -> ExcerptStoreFile {
        let currentResult = load(from: libraryDir)
        let current: ExcerptStoreFile
        let currentData: Data?
        switch currentResult {
        case .success(let pair):
            current = pair.0
            currentData = pair.1
        case .failure(let error):
            throw error
        }
        if currentData != previousData {
            // The file changed since the caller loaded it.
            throw ExcerptStoreError.writeBusy
        }
        if current.excerpts.contains(where: { $0.duplicateKey == excerpt.duplicateKey }) {
            throw ExcerptStoreError.duplicate
        }
        var updated = current
        updated.excerpts.insert(excerpt, at: 0)
        try save(updated, to: libraryDir, previousData: currentData)
        return updated
    }

    static func remove(
        id: String,
        from libraryDir: URL,
        previousData: Data?
    ) throws -> (ExcerptStoreFile, PoemExcerpt, Int) {
        let currentResult = load(from: libraryDir)
        let current: ExcerptStoreFile
        let currentData: Data?
        switch currentResult {
        case .success(let pair):
            current = pair.0
            currentData = pair.1
        case .failure(let error):
            throw error
        }
        guard currentData == previousData else { throw ExcerptStoreError.writeBusy }
        guard let index = current.excerpts.firstIndex(where: { $0.id == id }) else {
            throw ExcerptStoreError.notFound
        }
        let removed = current.excerpts[index]
        var updated = current
        updated.excerpts.remove(at: index)
        try save(updated, to: libraryDir, previousData: currentData)
        return (updated, removed, index)
    }

    static func insert(
        _ excerpt: PoemExcerpt,
        at index: Int,
        in libraryDir: URL,
        previousData: Data?
    ) throws -> ExcerptStoreFile {
        let currentResult = load(from: libraryDir)
        let current: ExcerptStoreFile
        let currentData: Data?
        switch currentResult {
        case .success(let pair):
            current = pair.0
            currentData = pair.1
        case .failure(let error):
            throw error
        }
        guard currentData == previousData else { throw ExcerptStoreError.writeBusy }
        var updated = current
        updated.excerpts.removeAll { $0.id == excerpt.id }
        let safeIndex = max(0, min(index, updated.excerpts.count))
        updated.excerpts.insert(excerpt, at: safeIndex)
        try save(updated, to: libraryDir, previousData: currentData)
        return updated
    }

    static func save(
        _ file: ExcerptStoreFile,
        to libraryDir: URL,
        previousData: Data?
    ) throws {
        guard validate(file) else {
            throw ExcerptStoreError.verificationFailed(localized("记录字段不完整或 ID 重复"))
        }
        let url = fileURL(in: libraryDir)
        let existingData = try LibraryStore.readIfPresent(url)
        guard existingData == previousData else { throw ExcerptStoreError.writeBusy }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(file)

        #if POEMENT_SELF_TESTS
        if testHooks.failBackup {
            throw ExcerptStoreError.writeFailed(localized("测试注入：备份失败"))
        }
        #endif
        var backupURL: URL?
        if let existingData {
            backupURL = try createBackup(of: existingData, in: libraryDir)
        }

        #if POEMENT_SELF_TESTS
        if testHooks.failWrite {
            throw ExcerptStoreError.writeFailed(localized("测试注入：写入失败"))
        }
        #endif
        guard try LibraryStore.readIfPresent(url) == existingData else { throw ExcerptStoreError.writeBusy }
        do {
            try LibraryStore.atomicWrite(data: data, to: url)
        } catch {
            throw ExcerptStoreError.writeFailed(error.localizedDescription)
        }

        do {
            #if POEMENT_SELF_TESTS
            if testHooks.failVerification {
                throw ExcerptStoreError.verificationFailed(localized("测试注入：写入后校验失败"))
            }
            if testHooks.injectTextMismatchOnVerification,
               var object = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
               var list = object["excerpts"] as? [[String: Any]],
               !list.isEmpty {
                list[0]["text"] = "测试注入：同 ID 不同正文"
                object["excerpts"] = list
                let tampered = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                try tampered.write(to: url, options: .atomic)
            }
            #endif
            guard let writtenData = try? Data(contentsOf: url), writtenData == data else {
                throw ExcerptStoreError.verificationFailed(localized("写入后的文件字节与预期不一致"))
            }
            let verifyResult = load(from: libraryDir)
            guard case .success(let pair) = verifyResult else {
                throw ExcerptStoreError.verificationFailed(localized("写入后无法重新读取"))
            }
            guard sameContent(pair.0.excerpts, file.excerpts) else {
                throw ExcerptStoreError.verificationFailed(localized("写入后的完整摘录内容不一致"))
            }
        } catch {
            var rollbackError: Error?
            if let backupURL, let backupData = try? Data(contentsOf: backupURL) {
                do {
                    try LibraryStore.atomicWrite(data: backupData, to: url)
                    guard (try? Data(contentsOf: url)) == backupData else {
                        throw ExcerptStoreError.writeFailed(localized("回滚后文件字节不一致"))
                    }
                } catch {
                    rollbackError = error
                }
            } else if existingData == nil {
                try? FileManager.default.removeItem(at: url)
                if FileManager.default.fileExists(atPath: url.path) {
                    rollbackError = ExcerptStoreError.writeFailed(localized("回滚后文件仍然存在"))
                }
            }
            if let rollbackError {
                let backupPath = backupURL?.path ?? localized("（无备份）")
                throw ExcerptStoreError.rollbackFailed(localized("%@；备份：%@", rollbackError.localizedDescription, backupPath))
            }
            if error is ExcerptStoreError {
                throw error
            }
            throw ExcerptStoreError.verificationFailed(error.localizedDescription)
        }
    }

    /// ISO-8601 encoding intentionally stores whole seconds, so compare all
    /// semantic fields while allowing sub-second date truncation.  Exact disk
    /// bytes were already compared above.
    private static func sameContent(_ lhs: [PoemExcerpt], _ rhs: [PoemExcerpt]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (a, b) in zip(lhs, rhs) {
            guard a.id == b.id,
                  abs(a.createdAt.timeIntervalSince(b.createdAt)) < 1.0,
                  a.poemKey == b.poemKey,
                  a.poemOrigin == b.poemOrigin,
                  a.poemID == b.poemID,
                  a.title == b.title,
                  a.author == b.author,
                  a.originalTitle == b.originalTitle,
                  a.originalAuthor == b.originalAuthor,
                  a.text == b.text,
                  a.textType == b.textType,
                  a.language == b.language,
                  a.translator == b.translator,
                  a.sourceCollection == b.sourceCollection,
                  a.sourceNumber == b.sourceNumber,
                  a.sourceTextSnapshot == b.sourceTextSnapshot,
                  a.translationSnapshot == b.translationSnapshot,
                  a.sourceFingerprint == b.sourceFingerprint,
                  a.sourceDetached == b.sourceDetached else {
                return false
            }
        }
        return true
    }

    private static func createBackup(of data: Data, in libraryDir: URL) throws -> URL {
        let dir = backupsDirectory(in: libraryDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = fmt.string(from: Date())
        var seq = 1
        var url = dir.appendingPathComponent(String(format: "excerpts-%@-%03d.json", stamp, seq))
        while FileManager.default.fileExists(atPath: url.path) {
            seq += 1
            url = dir.appendingPathComponent(String(format: "excerpts-%@-%03d.json", stamp, seq))
        }
        try data.write(to: url, options: .atomic)
        guard (try? Data(contentsOf: url)) == data else {
            throw ExcerptStoreError.writeFailed(localized("备份文件缺失或内容不一致"))
        }
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            let excerptsBackups = files
                .filter { $0.lastPathComponent.hasPrefix("excerpts-") }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in excerptsBackups.dropFirst(10) {
                try? FileManager.default.removeItem(at: old)
            }
        }
        return url
    }
}

// MARK: - Revisit state store

enum RevisitStateStore {
    static func fileURL(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("revisit-state.json")
    }

    static func load(from libraryDir: URL) -> RevisitStateFile {
        let url = fileURL(in: libraryDir)
        guard let data = try? Data(contentsOf: url) else { return RevisitStateFile() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let state = try? decoder.decode(RevisitStateFile.self, from: data),
              state.version == 1 else {
            return RevisitStateFile()
        }
        return state
    }

    static func save(_ state: RevisitStateFile, to libraryDir: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(state) else { return }
        try? FileManager.default.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try? LibraryStore.atomicWrite(data: data, to: fileURL(in: libraryDir))
    }
}

// MARK: - Excerpt display poem

enum ReaderDocumentScroll {
    case top
    case preserveOrigin
    case preserveOriginClamped
}

enum ExcerptDisplayBuilder {
    static func poem(for excerpt: PoemExcerpt) -> NormalizedPoem {
        let language: String
        if excerpt.textType == .translation || excerpt.textType == .parallel {
            language = "zh"
        } else {
            language = excerpt.language.isEmpty ? "zh" : excerpt.language
        }
        var eraParts: [String] = [ExcerptDateFormatter.excerptedLabel(for: excerpt.createdAt)]
        if let translator = excerpt.translator?.trimmingCharacters(in: .whitespacesAndNewlines), !translator.isEmpty {
            eraParts.append(localized("译者 · %@", translator))
        }
        return NormalizedPoem(
            key: "excerpt:\(excerpt.id)",
            id: excerpt.id,
            origin: .privateLib,
            group: .privateModern,
            language: language,
            title: excerpt.title,
            author: excerpt.author,
            titleZh: excerpt.title,
            authorZh: excerpt.author,
            era: eraParts.joined(separator: " · "),
            text: excerpt.text,
            translation: "",
            parallelLines: nil,
            tags: ["私人诗摘"],
            defaultFavorite: false,
            source: nil,
            translationCredit: excerpt.translator,
            translationSource: nil,
            sourceCollection: excerpt.sourceCollection,
            sourceNumber: excerpt.sourceNumber,
            customSealCharacter: "摘"
        )
    }

    static func metaText(for excerpt: PoemExcerpt, includeTitle: Bool = true) -> String {
        var parts: [String] = []
        if includeTitle { parts.append(excerpt.title) }
        parts.append(excerpt.author)
        parts.append(ExcerptDateFormatter.excerptedLabel(for: excerpt.createdAt))
        parts.append(excerpt.textType.displayName)
        if let translator = excerpt.translator?.trimmingCharacters(in: .whitespacesAndNewlines), !translator.isEmpty {
            parts.append(localized("译者 · %@", translator))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Text view with excerpt menu

final class ExcerptTextView: NSTextView {
    var onPrepareExtract: ((String) -> Bool)?
    var onExtractSelection: (() -> Void)?

    private static let extractTag = 9_417
    private static let separatorTag = 9_418

    /// Shared reader configuration.  An NSTextView created with `ExcerptTextView()`
    /// starts with a zero frame; on some SDK-linked runtimes (e.g. apps linked
    /// against the macOS 15 SDK running on macOS 27) the scroll view does not
    /// grow that zero width on its own, so the text container width becomes
    /// negative and the body paints blank even though textStorage is populated.
    /// Always assign an explicit width before installing the view as documentView.
    func configureReaderDocument(initialWidth: CGFloat = 480, insets: NSSize) {
        drawsBackground = false
        isEditable = false
        isSelectable = true
        isRichText = true
        textContainerInset = insets
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let width = max(120, initialWidth)
        frame = NSRect(x: 0, y: 0, width: width, height: 10)
        textContainer?.widthTracksTextView = true
        textContainer?.containerSize = NSSize(
            width: max(40, width - insets.width * 2),
            height: .greatestFiniteMagnitude
        )
    }

    /// Recomputes document width/height from the scroll view's actual content
    /// area, lays out the full text, and clamps the scroll origin.  Returns the
    /// computed document height.
    @discardableResult
    func layoutReaderDocument(in scrollView: NSScrollView, scroll: ReaderDocumentScroll = .top) -> CGFloat {
        scrollView.layoutSubtreeIfNeeded()
        let previousOrigin = scrollView.contentView.bounds.origin
        let insets = textContainerInset
        func availableWidth() -> CGFloat {
            let size = scrollView.contentSize
            return max(120, size.width > 40 ? size.width : max(160, scrollView.bounds.width))
        }
        var width = availableWidth()
        var documentHeight: CGFloat = 10
        // Two passes let a legacy/always-visible scroller claim its width and
        // reflow the text without leaving the document view wider than the clip.
        for pass in 0..<2 {
            let clipHeight = max(1, scrollView.contentSize.height)
            textContainer?.widthTracksTextView = true
            textContainer?.containerSize = NSSize(width: max(40, width - insets.width * 2), height: .greatestFiniteMagnitude)
            frame = NSRect(x: 0, y: 0, width: width, height: max(10, frame.height))
            layoutManager?.ensureLayout(for: textContainer!)
            let used = layoutManager?.usedRect(for: textContainer!) ?? .zero
            let textHeight = ceil(used.height) + insets.height * 2 + 2
            documentHeight = max(10, max(textHeight, clipHeight))
            frame = NSRect(x: 0, y: 0, width: width, height: documentHeight)
            layoutManager?.ensureLayout(for: textContainer!)
            if pass == 0 {
                scrollView.tile()
                scrollView.layoutSubtreeIfNeeded()
                let newWidth = availableWidth()
                if abs(newWidth - width) > 0.5 {
                    width = newWidth
                    continue
                }
            }
            break
        }
        let clipHeight = max(0, scrollView.contentSize.height)
        let maxY = max(0, documentHeight - clipHeight)
        switch scroll {
        case .top:
            scrollView.contentView.scroll(to: .zero)
        case .preserveOrigin, .preserveOriginClamped:
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, previousOrigin.y), maxY)))
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
        needsDisplay = true
        return documentHeight
    }

    /// Replaces the reader text, then sizes the document view explicitly for
    /// the current scroll view width/height and resets or preserves the origin.
    @discardableResult
    func setReaderText(_ attributedString: NSAttributedString, in scrollView: NSScrollView, scroll: ReaderDocumentScroll = .top) -> CGFloat {
        textStorage?.setAttributedString(attributedString)
        return layoutReaderDocument(in: scrollView, scroll: scroll)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // Capture the selection before AppKit interprets the click.  A right
        // click near, but not exactly on, the selected glyphs can otherwise
        // move the insertion point before the context menu is built.
        let range = selectedRange()
        let capturedText: String
        if range.length > 0, let swiftRange = Range(range, in: string) {
            capturedText = ExcerptTextNormalizer.normalizeLineEndings(String(string[swiftRange]))
        } else {
            capturedText = ""
        }

        guard let menu = super.menu(for: event) else { return nil }
        menu.items.removeAll {
            $0.tag == Self.extractTag || $0.tag == Self.separatorTag
        }
        guard !ExcerptTextNormalizer.isBlank(capturedText) else {
            return menu
        }
        guard onPrepareExtract?(capturedText) == true else {
            return menu
        }

        let extract = NSMenuItem(
            title: localized("摘录选文"),
            action: #selector(extractSelectionAction(_:)),
            keyEquivalent: ""
        )
        extract.target = self
        extract.tag = Self.extractTag
        extract.image = NSImage(systemSymbolName: "text.quote", accessibilityDescription: localized("摘录选文"))

        let separator = NSMenuItem.separator()
        separator.tag = Self.separatorTag
        menu.insertItem(separator, at: 0)
        menu.insertItem(extract, at: 0)
        return menu
    }

    @objc private func extractSelectionAction(_ sender: Any?) {
        onExtractSelection?()
    }
}
