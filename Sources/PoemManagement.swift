import Foundation

// MARK: - User management preferences

struct PoemPreferencesFile: Codable, Equatable {
    var version: Int = 1
    var excludedPoemKeys: [String] = []
    var hiddenPoemKeys: [String] = []
    var lastUpdated: String?
}

struct RecycleEntry: Codable, Equatable {
    let entryID: String
    let poemID: String
    let poemKey: String
    let deletedAt: Date
    let originalIndex: Int
    let title: String
    let author: String
    /// Canonical JSON object bytes for the original private record.  Unknown
    /// extension fields survive a move to the recycle bin and back.
    let rawObjectJSON: String
    /// SHA-256 of rawObjectJSON, used to distinguish "the same record" from a
    /// later re-import that happens to reuse the same ID.
    let fingerprint: String
}

struct RecycleBinFile: Codable, Equatable {
    var version: Int = 1
    var entries: [RecycleEntry] = []
    var pendingOperation: String?
    var pendingIDs: [String] = []
}

enum PoemManagementError: LocalizedError {
    case corruptExisting(String)
    case unsupportedVersion(Int)
    case writeBusy(String)
    case writeFailed(String)
    case verificationFailed(String)
    case rollbackFailed(String)
    case invalidSelection(String)
    case notFound(String)
    case restoreConflict(String)
    case sourceUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .corruptExisting(let detail):
            return localized("管理文件异常，已拒绝覆盖：%@", String(describing: detail))
        case .unsupportedVersion(let version):
            return localized("管理文件版本 %@ 不受支持，已拒绝覆盖。", String(describing: version))
        case .writeBusy(let detail):
            return localized("管理文件正在被其他操作更新，请稍后重试：%@", String(describing: detail))
        case .writeFailed(let detail):
            return localized("管理文件保存失败，已保留原状态：%@", String(describing: detail))
        case .verificationFailed(let detail):
            return localized("管理文件写入后校验失败：%@", String(describing: detail))
        case .rollbackFailed(let detail):
            return localized("管理文件回滚失败，备份已保留：%@", String(describing: detail))
        case .invalidSelection(let detail):
            return localized("所选作品无法执行此操作：%@", String(describing: detail))
        case .notFound(let detail):
            return localized("找不到记录：%@", String(describing: detail))
        case .restoreConflict(let detail):
            return localized("回收站恢复冲突，未覆盖现有作品：%@", String(describing: detail))
        case .sourceUnavailable(let detail):
            return localized("来源不可用：%@", String(describing: detail))
        }
    }
}

// MARK: - File names

enum PoemManagementFiles {
    static func preferencesURL(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("poem-preferences.json")
    }

    static func recycleURL(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("recycle-bin.json")
    }

    static func backupsDirectory(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("backups", isDirectory: true)
    }
}

// MARK: - Preferences store

enum PoemPreferencesStore {
    static func load(from libraryDir: URL) -> Result<(PoemPreferencesFile, Data?), PoemManagementError> {
        let url = PoemManagementFiles.preferencesURL(in: libraryDir)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .success((PoemPreferencesFile(), nil))
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return .failure(.corruptExisting(localized("文件不可读或为空")))
        }
        let decoder = JSONDecoder()
        guard let file = try? decoder.decode(PoemPreferencesFile.self, from: data) else {
            return .failure(.corruptExisting(localized("JSON 解析失败")))
        }
        guard file.version == 1 else {
            return .failure(.unsupportedVersion(file.version))
        }
        var excluded = Set<String>()
        var hidden = Set<String>()
        for key in file.excludedPoemKeys {
            guard !key.isEmpty, excluded.insert(key).inserted else {
                return .failure(.corruptExisting(localized("排除列表包含空值或重复项")))
            }
        }
        for key in file.hiddenPoemKeys {
            guard !key.isEmpty, hidden.insert(key).inserted else {
                return .failure(.corruptExisting(localized("隐藏列表包含空值或重复项")))
            }
        }
        return .success((file, data))
    }

    static func save(
        _ file: PoemPreferencesFile,
        to libraryDir: URL,
        previousData: Data?
    ) throws -> Data {
        var normalized = file
        normalized.version = 1
        normalized.excludedPoemKeys = Array(Set(file.excludedPoemKeys)).sorted()
        normalized.hiddenPoemKeys = Array(Set(file.hiddenPoemKeys)).sorted()
        normalized.lastUpdated = ISO8601DateFormatter().string(from: Date())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(normalized)
        try ManagementFileWriter.write(
            data,
            to: PoemManagementFiles.preferencesURL(in: libraryDir),
            previousData: previousData,
            backupPrefix: "poem-preferences",
            in: libraryDir
        )
        return data
    }
}

// MARK: - Recycle bin store

enum RecycleBinStore {
    static func load(from libraryDir: URL) -> Result<(RecycleBinFile, Data?), PoemManagementError> {
        let url = PoemManagementFiles.recycleURL(in: libraryDir)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .success((RecycleBinFile(), nil))
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return .failure(.corruptExisting(localized("回收站文件不可读或为空")))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(RecycleBinFile.self, from: data) else {
            return .failure(.corruptExisting(localized("回收站 JSON 解析失败")))
        }
        guard file.version == 1 else {
            return .failure(.unsupportedVersion(file.version))
        }
        var entryIDs = Set<String>()
        for entry in file.entries {
            guard !entry.entryID.isEmpty, entryIDs.insert(entry.entryID).inserted,
                  !entry.poemID.isEmpty, !entry.poemKey.isEmpty,
                  let objectData = entry.rawObjectJSON.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: objectData) as? [String: Any],
                  (object["id"] as? String) == entry.poemID,
                  PublicLibraryManager.sha256Hex(objectData) == entry.fingerprint else {
                return .failure(.corruptExisting(localized("回收站记录字段不完整、ID 重复或指纹不一致")))
            }
        }
        return .success((file, data))
    }

    static func save(
        _ file: RecycleBinFile,
        to libraryDir: URL,
        previousData: Data?
    ) throws -> Data {
        var normalized = file
        normalized.version = 1
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(normalized)
        try ManagementFileWriter.write(
            data,
            to: PoemManagementFiles.recycleURL(in: libraryDir),
            previousData: previousData,
            backupPrefix: "recycle-bin",
            in: libraryDir
        )
        return data
    }

    /// Completes or rolls back an interrupted move/restore by comparing the
    /// persisted recycle entries with the actual private library.
    static func reconcile(
        _ file: RecycleBinFile,
        privateObjects: [String: [String: Any]],
        in libraryDir: URL,
        previousData: Data?
    ) -> (RecycleBinFile, Data?, [String]) {
        guard let operation = file.pendingOperation, !file.pendingIDs.isEmpty else {
            return (file, previousData, [])
        }
        var updated = file
        var messages: [String] = []
        let pendingSet = Set(file.pendingIDs)

        switch operation {
        case "delete":
            updated.entries.removeAll { entry in
                guard pendingSet.contains(entry.entryID) else { return false }
                guard let current = privateObjects[entry.poemID] else {
                    // The private write succeeded; keep the recycle entry.
                    return false
                }
                let currentFingerprint = Self.fingerprint(of: current)
                if currentFingerprint == entry.fingerprint {
                    // The private write never committed; do not pretend it was deleted.
                    messages.append(localized("发现未完成的删除，已将作品保留在私人诗库中"))
                    return true
                }
                // The old record was deleted and a different same-ID record was
                // imported afterwards.  Keep the old recycle entry.
                return false
            }
        case "restore":
            updated.entries.removeAll { entry in
                guard pendingSet.contains(entry.entryID) else { return false }
                guard let current = privateObjects[entry.poemID] else {
                    // Restore did not commit; keep the entry available.
                    return false
                }
                if Self.fingerprint(of: current) == entry.fingerprint {
                    // Restore committed; the entry is no longer needed.
                    return true
                }
                return false
            }
        default:
            messages.append(localized("回收站存在未知的未完成操作，已保留现场"))
            return (file, previousData, messages)
        }

        updated.pendingOperation = nil
        updated.pendingIDs = []
        do {
            let data = try save(updated, to: libraryDir, previousData: previousData)
            return (updated, data, messages)
        } catch {
            messages.append(localized("回收站恢复记录未能写回：%@", error.localizedDescription))
            return (file, previousData, messages)
        }
    }

    static func fingerprint(of object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return ""
        }
        return PublicLibraryManager.sha256Hex(data)
    }
}

// MARK: - Atomic management-file writer

enum ManagementFileWriter {
    static func write(
        _ data: Data,
        to url: URL,
        previousData: Data?,
        backupPrefix: String,
        in libraryDir: URL
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existingData: Data?
        if fm.fileExists(atPath: url.path) {
            guard let current = try? Data(contentsOf: url) else {
                throw PoemManagementError.corruptExisting(url.lastPathComponent)
            }
            if let previousData, current != previousData {
                throw PoemManagementError.writeBusy(url.lastPathComponent)
            }
            existingData = current
        } else {
            existingData = nil
        }

        var backupURL: URL?
        if let existingData {
            backupURL = try createBackup(
                of: existingData,
                prefix: backupPrefix,
                in: PoemManagementFiles.backupsDirectory(in: libraryDir)
            )
        }

        var didWrite = false
        do {
            try LibraryStore.atomicWrite(data: data, to: url)
            didWrite = true
            guard let readBack = try? Data(contentsOf: url), readBack == data else {
                throw PoemManagementError.verificationFailed(localized("写入后的文件字节与预期不一致"))
            }
        } catch {
            var rollbackError: Error?
            let current = try? Data(contentsOf: url)
            if didWrite, current != data {
                // Another writer replaced our bytes; do not overwrite them.
                rollbackError = PoemManagementError.verificationFailed(localized("回滚前检测到外部修改，已保留外部内容"))
            } else if let backupURL, let backupData = try? Data(contentsOf: backupURL) {
                do {
                    try LibraryStore.atomicWrite(data: backupData, to: url)
                    guard (try? Data(contentsOf: url)) == backupData else {
                        throw PoemManagementError.verificationFailed(localized("回滚后文件字节不一致"))
                    }
                } catch {
                    rollbackError = error
                }
            } else if existingData == nil {
                try? fm.removeItem(at: url)
                if fm.fileExists(atPath: url.path) {
                    rollbackError = PoemManagementError.writeFailed(localized("回滚后文件仍然存在"))
                }
            }
            if let rollbackError {
                throw PoemManagementError.rollbackFailed(localized("%@；备份：%@", rollbackError.localizedDescription, backupURL?.path ?? localized("（无备份）")))
            }
            if error is PoemManagementError {
                throw error
            }
            throw PoemManagementError.writeFailed(error.localizedDescription)
        }
    }

    static func createBackup(of data: Data, prefix: String, in dir: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = fmt.string(from: Date())
        var seq = 1
        var url = dir.appendingPathComponent(String(format: "%@-%@-%03d.json", prefix, stamp, seq))
        while fm.fileExists(atPath: url.path) {
            seq += 1
            url = dir.appendingPathComponent(String(format: "%@-%@-%03d.json", prefix, stamp, seq))
        }
        try data.write(to: url, options: .atomic)
        guard (try? Data(contentsOf: url)) == data else {
            throw PoemManagementError.writeFailed(localized("备份文件缺失或内容不一致"))
        }
        if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let matching = files
                .filter { $0.lastPathComponent.hasPrefix("\(prefix)-") }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in matching.dropFirst(10) {
                try? fm.removeItem(at: old)
            }
        }
        return url
    }
}

// MARK: - Private library transactions

#if POEMENT_SELF_TESTS
struct PoemManagementStoreTestHooks {
    var externalEditBeforePrivateWrite: Data?
    var failRecycleCommitSave = false
}
#endif

enum PoemManagementStore {
    #if POEMENT_SELF_TESTS
    static var testHooks = PoemManagementStoreTestHooks()
    #endif

    struct PrivateSnapshot {
        let data: Data
        let objects: [[String: Any]]
        let objectsByID: [String: [String: Any]]
        let poems: [NormalizedPoem]
    }

    static func readPrivate(in libraryDir: URL) throws -> PrivateSnapshot {
        let url = libraryDir.appendingPathComponent("my-poems.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            return PrivateSnapshot(data: Data("[]\n".utf8), objects: [], objectsByID: [:], poems: [])
        }
        guard let data = try? Data(contentsOf: url) else {
            throw PoemManagementError.corruptExisting("my-poems.json")
        }
        let trimmed = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return PrivateSnapshot(data: Data("[]\n".utf8), objects: [], objectsByID: [:], poems: [])
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw PoemManagementError.corruptExisting(localized("my-poems.json JSON 解析失败（%@）", error.localizedDescription))
        }
        guard let objects = object as? [[String: Any]] else {
            throw PoemManagementError.corruptExisting(localized("my-poems.json 根节点必须是对象数组"))
        }
        let poems = try LibraryStore.loadLibrary(from: url, origin: .privateLib)
        var byID: [String: [String: Any]] = [:]
        for obj in objects {
            guard let id = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty,
                  byID[id] == nil else {
                throw PoemManagementError.corruptExisting(localized("私人诗库存在缺失或重复的稳定 ID，已拒绝破坏性写入"))
            }
            byID[id] = obj
        }
        return PrivateSnapshot(data: data, objects: objects, objectsByID: byID, poems: poems)
    }

    static func moveToTrash(
        poemKeys: Set<String>,
        libraryDir: URL,
        recycleDir: URL,
        now: Date = Date()
    ) throws -> [RecycleEntry] {
        let ids = Set(poemKeys.compactMap { key -> String? in
            guard key.hasPrefix("private:") else { return nil }
            return String(key.dropFirst("private:".count))
        })
        guard !ids.isEmpty else { throw PoemManagementError.invalidSelection(localized("没有可移入回收站的私人诗")) }

        let privateSnapshot = try readPrivate(in: libraryDir)
        let titleByID = Dictionary(uniqueKeysWithValues: privateSnapshot.poems.map { ($0.id, $0.title) })
        let authorByID = Dictionary(uniqueKeysWithValues: privateSnapshot.poems.map { ($0.id, $0.author) })
        var newEntries: [RecycleEntry] = []
        for (index, object) in privateSnapshot.objects.enumerated() {
            guard let id = (object["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  ids.contains(id) else { continue }
            let raw = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
            guard let rawText = String(data: raw, encoding: .utf8) else {
                throw PoemManagementError.writeFailed(localized("无法保存私人诗字段"))
            }
            newEntries.append(RecycleEntry(
                entryID: UUID().uuidString.lowercased(),
                poemID: id,
                poemKey: "private:\(id)",
                deletedAt: now,
                originalIndex: index,
                title: titleByID[id] ?? "",
                author: authorByID[id] ?? "",
                rawObjectJSON: rawText,
                fingerprint: PublicLibraryManager.sha256Hex(raw)
            ))
        }
        guard newEntries.count == ids.count else {
            throw PoemManagementError.invalidSelection(localized("部分作品不存在或不是有效的私人诗"))
        }

        let recycleResult = RecycleBinStore.load(from: recycleDir)
        let recycleFile: RecycleBinFile
        let recycleData: Data?
        switch recycleResult {
        case .success(let pair):
            recycleFile = pair.0
            recycleData = pair.1
        case .failure(let error):
            throw error
        }

        var updatedRecycle = recycleFile
        updatedRecycle.entries.append(contentsOf: newEntries)
        updatedRecycle.pendingOperation = "delete"
        updatedRecycle.pendingIDs = newEntries.map(\.entryID)
        let newRecycleData = try RecycleBinStore.save(updatedRecycle, to: recycleDir, previousData: recycleData)

        var privateCommitted = false
        do {
            try removePrivateObjects(ids: ids, from: privateSnapshot, in: libraryDir)
            privateCommitted = true
            #if POEMENT_SELF_TESTS
            if testHooks.failRecycleCommitSave {
                throw PoemManagementError.writeFailed(localized("测试注入：回收站提交失败"))
            }
            #endif
            var committed = updatedRecycle
            committed.pendingOperation = nil
            committed.pendingIDs = []
            _ = try RecycleBinStore.save(committed, to: recycleDir, previousData: newRecycleData)
            return newEntries
        } catch {
            if privateCommitted {
                // The private poems were already removed.  Keep the persisted
                // pending recycle file so the next load can reconcile it; never
                // roll the journal back to a state without those entries.
                return newEntries
            }
            // Restore the recycle file to its exact pre-operation bytes.
            if let recycleData {
                try? LibraryStore.atomicWrite(data: recycleData, to: PoemManagementFiles.recycleURL(in: recycleDir))
            } else {
                try? FileManager.default.removeItem(at: PoemManagementFiles.recycleURL(in: recycleDir))
            }
            if error is PoemManagementError { throw error }
            throw PoemManagementError.writeFailed(error.localizedDescription)
        }
    }

    private static func removePrivateObjects(
        ids: Set<String>,
        from snapshot: PrivateSnapshot,
        in libraryDir: URL
    ) throws {
        let kept = snapshot.objects.filter { object in
            guard let id = (object["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return true }
            return !ids.contains(id)
        }
        let output = try JSONSerialization.data(withJSONObject: kept, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let url = libraryDir.appendingPathComponent("my-poems.json")
        #if POEMENT_SELF_TESTS
        if let external = testHooks.externalEditBeforePrivateWrite {
            try external.write(to: url, options: .atomic)
        }
        #endif
        guard let liveData = try? Data(contentsOf: url), liveData == snapshot.data else {
            throw PoemManagementError.writeBusy("my-poems.json")
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try LibraryStore.createPrivateBackup(of: url, in: libraryDir)
        }
        try LibraryStore.atomicWrite(data: output, to: url)
        guard let readBack = try? Data(contentsOf: url), readBack == output else {
            throw PoemManagementError.verificationFailed(localized("私人诗库写入后字节不一致"))
        }
        let reloaded = try LibraryStore.loadLibrary(from: url, origin: .privateLib)
        let expectedIDs = Set(snapshot.poems.map(\.id)).subtracting(ids)
        guard Set(reloaded.map(\.id)) == expectedIDs else {
            // Roll back only if the file still contains exactly our write.
            if (try? Data(contentsOf: url)) == output {
                try? LibraryStore.atomicWrite(data: snapshot.data, to: url)
            }
            throw PoemManagementError.verificationFailed(localized("私人诗库写入后数量或 ID 不一致"))
        }
    }

    static func restore(
        entryIDs: Set<String>,
        libraryDir: URL,
        recycleDir: URL
    ) throws -> [RecycleEntry] {
        let recycleResult = RecycleBinStore.load(from: recycleDir)
        let recycleFile: RecycleBinFile
        let recycleData: Data?
        switch recycleResult {
        case .success(let pair):
            recycleFile = pair.0
            recycleData = pair.1
        case .failure(let error):
            throw error
        }
        let entries = recycleFile.entries.filter { entryIDs.contains($0.entryID) }
        guard entries.count == entryIDs.count else {
            throw PoemManagementError.notFound(localized("部分回收站记录已不存在"))
        }
        let snapshot = try readPrivate(in: libraryDir)
        let conflicts = entries.filter { snapshot.objectsByID[$0.poemID] != nil }
        if !conflicts.isEmpty {
            throw PoemManagementError.restoreConflict(conflicts.map { "《\($0.title)》 \($0.poemID)" }.joined(separator: "、"))
        }

        var restoredObjects: [(entry: RecycleEntry, object: [String: Any])] = []
        for entry in entries {
            guard let data = entry.rawObjectJSON.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (object["id"] as? String) == entry.poemID,
                  RecycleBinStore.fingerprint(of: object) == entry.fingerprint else {
                throw PoemManagementError.corruptExisting(localized("回收站记录《%@》无法还原", entry.title))
            }
            restoredObjects.append((entry, object))
        }

        var merged = snapshot.objects
        for item in restoredObjects.sorted(by: { $0.entry.originalIndex < $1.entry.originalIndex }) {
            let index = min(max(0, item.entry.originalIndex), merged.count)
            merged.insert(item.object, at: index)
        }
        let output = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let myURL = libraryDir.appendingPathComponent("my-poems.json")

        var marked = recycleFile
        marked.pendingOperation = "restore"
        marked.pendingIDs = entries.map(\.entryID)
        let markedData = try RecycleBinStore.save(marked, to: recycleDir, previousData: recycleData)

        do {
            #if POEMENT_SELF_TESTS
            if let external = testHooks.externalEditBeforePrivateWrite {
                try external.write(to: myURL, options: .atomic)
            }
            #endif
            guard let liveData = try? Data(contentsOf: myURL), liveData == snapshot.data else {
                throw PoemManagementError.writeBusy("my-poems.json")
            }
            if FileManager.default.fileExists(atPath: myURL.path) {
                _ = try LibraryStore.createPrivateBackup(of: myURL, in: libraryDir)
            }
            try LibraryStore.atomicWrite(data: output, to: myURL)
            guard let readBack = try? Data(contentsOf: myURL), readBack == output else {
                throw PoemManagementError.verificationFailed(localized("恢复后私人诗库字节不一致"))
            }
            let reloaded = try LibraryStore.loadLibrary(from: myURL, origin: .privateLib)
            let expectedIDs = Set(snapshot.poems.map(\.id)).union(entries.map(\.poemID))
            guard Set(reloaded.map(\.id)) == expectedIDs else {
                throw PoemManagementError.verificationFailed(localized("恢复后数量或 ID 不一致"))
            }
            let objectsAfter = try readPrivate(in: libraryDir).objectsByID
            for entry in entries {
                guard let object = objectsAfter[entry.poemID],
                      RecycleBinStore.fingerprint(of: object) == entry.fingerprint else {
                    throw PoemManagementError.verificationFailed(localized("恢复后的《%@》内容不一致", entry.title))
                }
            }
            var committed = marked
            committed.entries.removeAll { entryIDs.contains($0.entryID) }
            committed.pendingOperation = nil
            committed.pendingIDs = []
            _ = try RecycleBinStore.save(committed, to: recycleDir, previousData: markedData)
            return entries
        } catch {
            let currentPrivate = try? Data(contentsOf: myURL)
            if let managementError = error as? PoemManagementError,
               case .writeBusy = managementError {
                // A concurrent editor changed my-poems.json.  Never write the
                // snapshot back over their bytes; only roll back our journal.
            } else if currentPrivate == output {
                // Only undo our own write.  If someone else saved after us,
                // preserve their bytes and report the failure.
                try? LibraryStore.atomicWrite(data: snapshot.data, to: myURL)
            }
            if let recycleData {
                try? LibraryStore.atomicWrite(data: recycleData, to: PoemManagementFiles.recycleURL(in: recycleDir))
            } else {
                try? FileManager.default.removeItem(at: PoemManagementFiles.recycleURL(in: recycleDir))
            }
            if error is PoemManagementError { throw error }
            throw PoemManagementError.writeFailed(error.localizedDescription)
        }
    }

    @discardableResult
    static func permanentlyDelete(entryIDs: Set<String>, recycleDir: URL) throws -> [RecycleEntry] {
        let result = RecycleBinStore.load(from: recycleDir)
        let file: RecycleBinFile
        let data: Data?
        switch result {
        case .success(let pair):
            file = pair.0
            data = pair.1
        case .failure(let error):
            throw error
        }
        let removed = file.entries.filter { entryIDs.contains($0.entryID) }
        guard !removed.isEmpty else { throw PoemManagementError.notFound(localized("回收站记录已不存在")) }
        var updated = file
        updated.entries.removeAll { entryIDs.contains($0.entryID) }
        _ = try RecycleBinStore.save(updated, to: recycleDir, previousData: data)
        return removed
    }

    @discardableResult
    static func emptyTrash(recycleDir: URL) throws -> [RecycleEntry] {
        let result = RecycleBinStore.load(from: recycleDir)
        let file: RecycleBinFile
        let data: Data?
        switch result {
        case .success(let pair):
            file = pair.0
            data = pair.1
        case .failure(let error):
            throw error
        }
        guard !file.entries.isEmpty else { return [] }
        var updated = file
        updated.entries = []
        updated.pendingOperation = nil
        updated.pendingIDs = []
        _ = try RecycleBinStore.save(updated, to: recycleDir, previousData: data)
        return file.entries
    }
}
