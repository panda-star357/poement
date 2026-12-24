import AppKit
import Darwin
import Foundation

enum PinOption: Equatable {
    case none
    case minutes(Int)
    case untilEndOfToday
    case untilManual

    var displayName: String {
        switch self {
        case .none: return localized("未固定")
        case .minutes(let m): return localized("%@ 分钟", String(describing: m))
        case .untilEndOfToday: return localized("今天不再切换")
        case .untilManual: return localized("直到手动解除")
        }
    }
}

/// Whether a management file could be read.  A missing or unreadable file is
/// an unknown state, not proof that its records were deleted.
enum LibraryFileLoadState: Equatable {
    case loaded
    case missing
    case failed
}

final class RotationEngine {
    private(set) var libraryDir: URL
    private(set) var publicPoems: [NormalizedPoem] = []
    private(set) var privatePoems: [NormalizedPoem] = []
    private(set) var allPoems: [NormalizedPoem] = []
    private(set) var poemsByKey: [String: NormalizedPoem] = [:]
    private var _searchIndex: [SearchEntry]? = nil
    private let seasonalIndex = SeasonalImageryIndex()
    var searchIndex: [SearchEntry] {
        if let existing = _searchIndex { return existing }
        let built = allPoems.map { SearchEntry(poem: $0) }
        _searchIndex = built
        return built
    }
    private(set) var warnings: [String] = []

    var settings: AppSettings
    private(set) var favoritesRecord: FavoritesRecord
    private(set) var favoriteKeys: Set<String> = []
    private(set) var readingState: ReadingState
    private(set) var readKeySet: Set<String> = []

    private(set) var sessionHistory: [NormalizedPoem] = []
    private(set) var sessionHistoryIndex: Int = -1
    private(set) var lastChangedAt: Date = .distantPast

    // Private excerpts and optional "revisit past excerpts" state.
    private(set) var excerpts: [PoemExcerpt] = []
    private(set) var excerptStoreWarning: String?
    private var excerptFileData: Data?
    private var revisitState = RevisitStateFile()
    private(set) var currentExcerpt: PoemExcerpt?

    // User management preferences and the private recycle bin.  These are
    // independent of public-poems.json and of private poem records.
    private(set) var preferences = PoemPreferencesFile()
    private var preferencesData: Data?
    private(set) var excludedKeySet: Set<String> = []
    private(set) var hiddenKeySet: Set<String> = []
    private(set) var recycleEntries: [RecycleEntry] = []
    private var recycleData: Data?
    private(set) var privateLibraryLoadState: LibraryFileLoadState = .missing
    private(set) var recycleBinLoadState: LibraryFileLoadState = .missing
    private(set) var managementWarning: String?
    private(set) var managementStateUnavailable = false
    private(set) var lastRemovedExcerpt: PoemExcerpt?
    private var lastRemovedExcerptIndex: Int = 0
    var nowProvider: () -> Date = { Date() }
    var randomProvider: () -> Double = { Double.random(in: 0..<1) }
    var onExcerptsChanged: (() -> Void)?
    var onRevisitExcerptDisplay: ((PoemExcerpt?) -> Void)?

    var canUndoExcerptRemoval: Bool { lastRemovedExcerpt != nil }

    // Interaction & temporary pin pause states
    private(set) var isHoverPaused: Bool = false
    private(set) var isScrollPaused: Bool = false
    private(set) var isReaderOpen: Bool = false
    private(set) var isSelectionInteractionPaused: Bool = false

    private var hoverResumeWork: DispatchWorkItem?
    private var scrollResumeWork: DispatchWorkItem?
    private var pinExpireTimer: Timer?
    private var rotationTimer: Timer?

    private var dirWatcher: FileSystemWatcher?
    private var publicWatcher: FileSystemWatcher?
    private var privateWatcher: FileSystemWatcher?
    private var watchDebounceWorkItem: DispatchWorkItem?
    private var lastPublicWatchState: WatchedFileState = .missing
    private var lastPrivateWatchState: WatchedFileState = .missing
    private var isWatchingLibrary = false
    private let maxSessionHistory = 100
    private let maxRecentDedup = 300
    private let writesState: Bool

    var currentPoem: NormalizedPoem? {
        guard sessionHistoryIndex >= 0 && sessionHistoryIndex < sessionHistory.count else { return nil }
        return sessionHistory[sessionHistoryIndex]
    }

    var canGoPrevious: Bool {
        sessionHistoryIndex > 0
    }

    var isPinnedActive: Bool {
        guard let pinnedKey = readingState.pinnedPoemKey else { return false }
        guard currentPoem?.key == pinnedKey else { return false }
        if readingState.pinUntilManual { return true }
        if let exp = readingState.pinExpiresAt {
            return exp > Date()
        }
        return false
    }

    var pinStatusText: String? {
        guard isPinnedActive else { return nil }
        if readingState.pinUntilManual {
            return localized("已固定（直到手动解除）")
        }
        if let exp = readingState.pinExpiresAt {
            let mins = max(1, Int(ceil(exp.timeIntervalSinceNow / 60.0)))
            if mins > 120 {
                return localized("今日已固定")
            }
            return localized("已固定（剩余约 %@ 分钟）", String(describing: mins))
        }
        return nil
    }

    var isEffectivelyPaused: Bool {
        settings.paused || isHoverPaused || isScrollPaused || isReaderOpen || isSelectionInteractionPaused || isPinnedActive
    }

    var hasPrivateBackup: Bool {
        LibraryStore.latestPrivateBackup(in: libraryDir) != nil
    }

    var nextScheduledFireDate: Date? {
        rotationTimer?.isValid == true ? rotationTimer?.fireDate : nil
    }

    /// `(poem, warnings, isNewPoem)`
    var onPoemChanged: ((NormalizedPoem?, [String], Bool) -> Void)?
    var onSaveError: ((String) -> Void)?
    var onLibraryReloaded: (() -> Void)?

    private init(settings: AppSettings, libraryDir: URL, writesState: Bool) {
        self.libraryDir = libraryDir
        self.settings = settings
        self.writesState = writesState
        self.favoritesRecord = writesState ? LibraryStore.loadFavoritesRecord() : FavoritesRecord()
        self.readingState = writesState ? LibraryStore.loadReadingState() : ReadingState()
        self.readKeySet = Set(readingState.readPoemKeys)
    }

    convenience init(settings: AppSettings, libraryDir: URL = LibraryStore.resolveLibraryDirectory()) {
        self.init(settings: settings, libraryDir: libraryDir, writesState: true)
    }

    #if POEMENT_SELF_TESTS
    convenience init(settings: AppSettings, libraryDir: URL = LibraryStore.resolveLibraryDirectory(), persistChanges: Bool) {
        self.init(settings: settings, libraryDir: libraryDir, writesState: persistChanges)
    }
    var readingStateForTesting: ReadingState { readingState }
    #endif

    deinit {
        stop()
    }

    func start() {
        reloadLibraries(advanceIfNeeded: false)
        restoreInitialPoemOrAdvance()
        rescheduleTimer()
        schedulePinExpirationIfNeeded()
        startWatchingLibraryDirectory()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func stop() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        pinExpireTimer?.invalidate()
        pinExpireTimer = nil
        hoverResumeWork?.cancel()
        scrollResumeWork?.cancel()
        stopWatchingLibrary()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleWake(_ note: Notification) {
        handleSystemWake(now: Date())
    }

    func handleSystemWake(now: Date = Date()) {
        checkPinExpiration()
        guard !managementStateUnavailable else {
            showManagementUnavailableState()
            return
        }
        guard !isEffectivelyPaused else { return }
        let elapsed = now.timeIntervalSince(lastChangedAt)
        if elapsed >= settings.intervalMinutes * 60.0 {
            next(isManual: false)
        }
        rescheduleTimer()
    }

    private func restoreInitialPoemOrAdvance() {
        guard !managementStateUnavailable else {
            showManagementUnavailableState()
            return
        }
        let pool = filteredPool()
        let poolByKey = Dictionary(uniqueKeysWithValues: pool.map { ($0.key, $0) })

        checkPinExpiration()
        if let pinnedKey = readingState.pinnedPoemKey, let pinnedPoem = poolByKey[pinnedKey], isPinnedKeyValidInState() {
            sessionHistory = [pinnedPoem]
            sessionHistoryIndex = 0
            lastChangedAt = Date()
            onPoemChanged?(pinnedPoem, warnings, true)
            return
        }

        if let lastKey = readingState.lastDisplayedKey, let lastPoem = poolByKey[lastKey] {
            sessionHistory = [lastPoem]
            sessionHistoryIndex = 0
            lastChangedAt = Date()
            onPoemChanged?(lastPoem, warnings, true)
            return
        }

        next(isManual: false)
    }

    private func isPinnedKeyValidInState() -> Bool {
        if readingState.pinUntilManual { return true }
        if let exp = readingState.pinExpiresAt { return exp > Date() }
        return false
    }

    func reloadLibraries(advanceIfNeeded: Bool = false, resolveDirectory: Bool = true) {
        if resolveDirectory {
            libraryDir = LibraryStore.resolveLibraryDirectory()
        }
        var newWarnings: [String] = []
        let prevPublic = publicPoems
        let prevPrivate = privatePoems

        var loadedPub: [NormalizedPoem] = []
        let pubURL = libraryDir.appendingPathComponent("public-poems.json")
        do {
            loadedPub = try LibraryStore.loadLibrary(from: pubURL, origin: .publicLib)
        } catch {
            if !prevPublic.isEmpty {
                loadedPub = prevPublic
                newWarnings.append(localized("public-poems.json 加载失败（已保留上次有效诗库）：%@", String(describing: error.localizedDescription)))
            } else {
                newWarnings.append("public-poems.json：\(error.localizedDescription)")
            }
        }

        var loadedPriv: [NormalizedPoem] = []
        let privURL = libraryDir.appendingPathComponent("my-poems.json")
        if FileManager.default.fileExists(atPath: privURL.path) {
            do {
                loadedPriv = try LibraryStore.loadLibrary(from: privURL, origin: .privateLib)
                privateLibraryLoadState = .loaded
            } catch {
                privateLibraryLoadState = .failed
                if !prevPrivate.isEmpty {
                    loadedPriv = prevPrivate
                    newWarnings.append(localized("my-poems.json 加载失败（已保留上次有效诗库）：%@", String(describing: error.localizedDescription)))
                } else {
                    newWarnings.append("my-poems.json：\(error.localizedDescription)")
                }
            }
        } else {
            privateLibraryLoadState = .missing
            if !prevPrivate.isEmpty {
                // A missing file can be a transient state during an atomic replace.
                // Keep the last valid private library until the file reappears.
                loadedPriv = prevPrivate
                newWarnings.append(localized("my-poems.json 不存在（已保留上次有效私人诗库）"))
            }
        }

        publicPoems = loadedPub
        privatePoems = loadedPriv
        allPoems = loadedPub + loadedPriv
        poemsByKey = Dictionary(uniqueKeysWithValues: allPoems.map { ($0.key, $0) })
        let wasManagementUnavailable = managementStateUnavailable
        loadManagementState()
        if let managementWarning {
            newWarnings.append(managementWarning)
        }
        loadExcerptState()
        if let excerptStoreWarning {
            newWarnings.append(excerptStoreWarning)
        }
        if privateLibraryLoadState != .loaded,
           excerpts.contains(where: { $0.poemOrigin == PoemOrigin.privateLib.rawValue && !$0.isSourceDetached }) {
            newWarnings.append(localized("私人诗库暂不可用，旧摘来源暂不解析；诗摘内容仍保留。"))
        }
        _searchIndex = nil
        if settings.seasonalSelection {
            if writesState {
                seasonalIndex.rebuildAsync(poems: allPoems)
            } else {
                seasonalIndex.rebuildSync(poems: allPoems)
            }
        } else {
            seasonalIndex.clear()
        }
        warnings = newWarnings

        rebuildFavoriteKeys()
        let removedCurrent = pruneHiddenFromHistory()
        onLibraryReloaded?()
        onExcerptsChanged?()

        if managementStateUnavailable {
            showManagementUnavailableState()
            return
        }

        if currentExcerpt != nil {
            // Keep the excerpt card visible while refreshing the underlying
            // poem/history.  Do not let a library reload replace it.
            if let cur = currentPoem, let updated = allPoems.first(where: { $0.key == cur.key }) {
                sessionHistory[sessionHistoryIndex] = updated
            }
            return
        }

        if let cur = currentPoem {
            let pool = filteredPool()
            if let updated = pool.first(where: { $0.key == cur.key }) {
                sessionHistory[sessionHistoryIndex] = updated
                onPoemChanged?(updated, warnings, false)
                return
            }
            // The displayed poem no longer exists in the loaded pool (for
            // example, a public-library revision removed it).  Move to a
            // valid poem instead of leaving a stale card on screen.
            next(isManual: false)
            return
        }

        if wasManagementUnavailable {
            rescheduleTimer()
            if currentPoem == nil {
                restoreInitialPoemOrAdvance()
                return
            }
        }

        if removedCurrent && currentPoem == nil && !filteredPool().isEmpty {
            next(isManual: false)
            return
        }

        if advanceIfNeeded {
            next(isManual: false)
        }
    }

    // MARK: - Private excerpts

    private func loadExcerptState() {
        let stateDir = LibraryStore.stateDir
        switch PoemExcerptStore.load(from: stateDir) {
        case .success(let pair):
            excerpts = pair.0.excerpts
            excerptFileData = pair.1
            excerptStoreWarning = nil
        case .failure(let error):
            excerpts = []
            excerptFileData = nil
            excerptStoreWarning = error.localizedDescription
        }
        revisitState = RevisitStateStore.load(from: stateDir)
        reconcileExcerptSources()
        if managementStateUnavailable, currentExcerpt != nil {
            currentExcerpt = nil
            onRevisitExcerptDisplay?(nil)
        }
        if let current = currentExcerpt {
            let stillExists = excerpts.contains { $0.id == current.id }
            let sourceEligible = excerptSourceIsEligible(current)
            if !stillExists || !sourceEligible {
                currentExcerpt = nil
                onRevisitExcerptDisplay?(nil)
            }
        }
    }

    /// Adds stable private-source identities to older excerpts when reliable
    /// evidence exists.  It never turns a temporary load failure or a missing
    /// file into a permanent detachment: detachment is reserved for explicit
    /// destructive actions (permanent delete / empty trash / import undo).
    private func reconcileExcerptSources() {
        guard !excerpts.isEmpty else { return }
        // While the private library is missing or unreadable, the current
        // absence of a poem is not evidence of deletion.  Do not write any
        // migration or detachment state during this period.
        guard privateLibraryLoadState == .loaded else { return }
        var updated = excerpts
        var changed = false
        for index in updated.indices {
            let excerpt = updated[index]
            guard excerpt.poemOrigin == PoemOrigin.privateLib.rawValue,
                  !excerpt.isSourceDetached,
                  excerpt.sourceIdentityFingerprint == nil else { continue }

            if let source = poemsByKey[excerpt.poemKey],
               let identity = ExcerptSourceIdentity.reliableIdentity(for: excerpt, poem: source) {
                updated[index] = excerpt.withSource(
                    identity: identity,
                    fingerprint: excerpt.sourceFingerprint ?? ExcerptSourceIdentity.fingerprint(for: source),
                    detached: excerpt.sourceDetached
                )
                changed = true
                continue
            }

            // The work may be waiting in the recycle bin.  A recoverable
            // record is not a confirmed deletion and may supply the missing
            // identity.  An unreadable recycle bin is unknown, not empty.
            guard recycleBinLoadState == .loaded else { continue }
            let candidates = recycleEntries.filter { $0.poemKey == excerpt.poemKey }
            let matches = candidates.compactMap { entry -> (RecycleEntry, String)? in
                guard let identity = ExcerptSourceIdentity.reliableIdentity(for: excerpt, entry: entry) else {
                    return nil
                }
                return (entry, identity)
            }
            guard matches.count == 1, let match = matches.first else { continue }
            updated[index] = excerpt.withSource(
                identity: match.1,
                fingerprint: excerpt.sourceFingerprint ?? ExcerptSourceIdentity.fingerprint(for: match.0),
                detached: excerpt.sourceDetached
            )
            changed = true
        }
        guard changed else { return }
        excerpts = updated
        if let current = currentExcerpt, let refreshed = updated.first(where: { $0.id == current.id }) {
            currentExcerpt = refreshed
        }
        do {
            let file = ExcerptStoreFile(version: 1, excerpts: updated)
            try PoemExcerptStore.save(file, to: LibraryStore.stateDir, previousData: excerptFileData)
            excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: LibraryStore.stateDir))
        } catch {
            excerptStoreWarning = localized("私人诗摘来源关联保存失败：%@", error.localizedDescription)
        }
        onExcerptsChanged?()
    }

    private func detachExcerpts(for entries: [RecycleEntry], persist: Bool) -> Result<Int, Error> {
        guard !entries.isEmpty else { return .success(0) }
        var updated = excerpts
        var changed = 0
        for index in updated.indices {
            let excerpt = updated[index]
            guard excerpt.poemOrigin == PoemOrigin.privateLib.rawValue,
                  !excerpt.isSourceDetached else { continue }
            let matchesEntry = entries.contains { entry in
                guard entry.poemKey == excerpt.poemKey else { return false }
                if let identity = excerpt.sourceIdentityFingerprint {
                    return ExcerptSourceIdentity.identityFingerprint(for: entry) == identity
                }
                // Migration for pre-identity excerpts: use the exact full-body
                // snapshot, or title/author plus quoted-text evidence.  A bare
                // ID match must never detach a different same-ID work.
                return ExcerptSourceIdentity.reliableIdentity(for: excerpt, entry: entry) != nil
            }
            guard matchesEntry else { continue }
            updated[index] = excerpt.withSource(
                identity: excerpt.sourceIdentityFingerprint,
                fingerprint: excerpt.sourceFingerprint,
                detached: true
            )
            changed += 1
        }
        guard changed > 0 else { return .success(0) }
        excerpts = updated
        if let current = currentExcerpt, let refreshed = updated.first(where: { $0.id == current.id }) {
            currentExcerpt = refreshed
            onRevisitExcerptDisplay?(refreshed)
        }
        if persist {
            do {
                let file = ExcerptStoreFile(version: 1, excerpts: updated)
                try PoemExcerptStore.save(file, to: LibraryStore.stateDir, previousData: excerptFileData)
                excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: LibraryStore.stateDir))
            } catch {
                return .failure(error)
            }
        }
        onExcerptsChanged?()
        return .success(changed)
    }

    /// Explicit private removal (for example "undo import") is a confirmed
    /// deletion.  Unlike an unreadable or temporarily missing library file it
    /// may detach matching excerpts permanently.
    @discardableResult
    func detachExcerptsForPrivateRemoval(poemKeys: Set<String>) -> Result<Int, Error> {
        guard !poemKeys.isEmpty else { return .success(0) }
        var updated = excerpts
        var changed = 0
        for index in updated.indices {
            let excerpt = updated[index]
            guard excerpt.poemOrigin == PoemOrigin.privateLib.rawValue,
                  !excerpt.isSourceDetached,
                  poemKeys.contains(excerpt.poemKey) else { continue }
            if let poem = poemsByKey[excerpt.poemKey],
               ExcerptSourceIdentity.reliableIdentity(for: excerpt, poem: poem) == nil {
                continue
            }
            updated[index] = excerpt.withSource(
                identity: excerpt.sourceIdentityFingerprint,
                fingerprint: excerpt.sourceFingerprint,
                detached: true
            )
            changed += 1
        }
        guard changed > 0 else { return .success(0) }
        excerpts = updated
        if let current = currentExcerpt, let refreshed = updated.first(where: { $0.id == current.id }) {
            currentExcerpt = refreshed
            onRevisitExcerptDisplay?(refreshed)
        }
        do {
            let file = ExcerptStoreFile(version: 1, excerpts: updated)
            try PoemExcerptStore.save(file, to: LibraryStore.stateDir, previousData: excerptFileData)
            excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: LibraryStore.stateDir))
        } catch {
            return .failure(error)
        }
        onExcerptsChanged?()
        return .success(changed)
    }

    private func restoreExcerptDetachment(_ previous: [String: Bool?]) {
        guard !previous.isEmpty else { return }
        var updated = excerpts
        for index in updated.indices where previous[updated[index].id] != nil {
            let excerpt = updated[index]
            updated[index] = excerpt.withSource(
                identity: excerpt.sourceIdentityFingerprint,
                fingerprint: excerpt.sourceFingerprint,
                detached: previous[excerpt.id] ?? false
            )
        }
        excerpts = updated
        do {
            let file = ExcerptStoreFile(version: 1, excerpts: updated)
            try PoemExcerptStore.save(file, to: LibraryStore.stateDir, previousData: excerptFileData)
            excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: LibraryStore.stateDir))
        } catch {
            excerptStoreWarning = localized("私人诗摘来源关联恢复失败：%@", error.localizedDescription)
        }
        onExcerptsChanged?()
    }

    private func loadManagementState() {
        let stateDir = LibraryStore.stateDir
        var messages: [String] = []

        switch PoemPreferencesStore.load(from: stateDir) {
        case .success(let pair):
            preferences = pair.0
            preferencesData = pair.1
            excludedKeySet = Set(pair.0.excludedPoemKeys)
            hiddenKeySet = Set(pair.0.hiddenPoemKeys)
            managementStateUnavailable = false
        case .failure(let error):
            preferences = PoemPreferencesFile()
            preferencesData = nil
            excludedKeySet = []
            hiddenKeySet = []
            managementStateUnavailable = true
            messages.append(localized("管理偏好读取失败，已停止自动展示并保留原文件：%@", error.localizedDescription))
        }

        // Recycle records are scoped to the effective library directory.  A
        // file left in the app-support directory by an intermediate build is
        // preserved but never merged or cleared automatically.
        let stateRecycleURL = PoemManagementFiles.recycleURL(in: stateDir)
        if libraryDir.standardizedFileURL != stateDir.standardizedFileURL,
           FileManager.default.fileExists(atPath: stateRecycleURL.path) {
            messages.append(localized("检测到应用状态目录中的回收站文件，已保留但未使用；当前使用诗库目录。"))
        }

        switch RecycleBinStore.load(from: libraryDir) {
        case .success(let pair):
            recycleBinLoadState = .loaded
            var file = pair.0
            var data = pair.1
            let privateURL = libraryDir.appendingPathComponent("my-poems.json")
            if file.pendingOperation != nil, FileManager.default.fileExists(atPath: privateURL.path) {
                do {
                    let privateSnapshot = try PoemManagementStore.readPrivate(in: libraryDir)
                    let reconciled = RecycleBinStore.reconcile(
                        file,
                        privateObjects: privateSnapshot.objectsByID,
                        in: libraryDir,
                        previousData: data
                    )
                    file = reconciled.0
                    data = reconciled.1
                    messages.append(contentsOf: reconciled.2)
                } catch {
                    messages.append(localized("回收站恢复检查失败：%@", error.localizedDescription))
                }
            }
            recycleEntries = file.entries
            recycleData = data
        case .failure(let error):
            recycleBinLoadState = .failed
            recycleEntries = []
            recycleData = nil
            messages.append(localized("回收站读取失败：%@", error.localizedDescription))
        }

        managementWarning = messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    private func excerptSourceIsEligible(_ excerpt: PoemExcerpt) -> Bool {
        guard let source = excerptSourcePoem(for: excerpt) else { return false }
        return !hiddenKeySet.contains(source.key) && !excludedKeySet.contains(source.key)
    }

    func isHidden(_ poem: NormalizedPoem?) -> Bool {
        guard let poem else { return false }
        return hiddenKeySet.contains(poem.key)
    }

    func isExcluded(_ poem: NormalizedPoem?) -> Bool {
        guard let poem else { return false }
        return excludedKeySet.contains(poem.key)
    }

    private func isReadable(_ poem: NormalizedPoem) -> Bool {
        poem.hasReadableContent(
            readingMode: settings.readingMode,
            showTranslation: settings.showTranslation,
            foreignMode: settings.foreignDisplayMode
        )
    }

    private func scopedPoems(for targetScope: PoemScope, authorOverride: String? = nil) -> [NormalizedPoem] {
        switch targetScope {
        case .all:
            return allPoems
        case .modernAndContemporary:
            return allPoems.filter { $0.group == .modernChinese || $0.group == .privateModern }
        case .privateOnly:
            return privatePoems
        case .classical:
            return publicPoems.filter { $0.group == .classical }
        case .songCiMasters:
            return publicPoems.filter { $0.isSongCiMaster }
        case .foreign:
            return publicPoems.filter { $0.group == .foreign }
        case .favorites:
            return allPoems.filter { favoriteKeys.contains($0.key) }
        case .author:
            let targetAuthor = authorOverride ?? settings.pinnedAuthor ?? ""
            return targetAuthor.isEmpty ? allPoems : allPoems.filter { $0.author == targetAuthor }
        }
    }

    /// Manual browsing hides logically removed poems but still includes poems
    /// the user has merely excluded from automatic rotation.
    func browsablePool(for scope: PoemScope? = nil, authorOverride: String? = nil) -> [NormalizedPoem] {
        guard !managementStateUnavailable else { return [] }
        let targetScope = scope ?? settings.scope
        return scopedPoems(for: targetScope, authorOverride: authorOverride).filter {
            !hiddenKeySet.contains($0.key) && isReadable($0)
        }
    }

    /// Automatic rotation additionally excludes "不再轮播" poems.
    func filteredPool(for scope: PoemScope? = nil, authorOverride: String? = nil) -> [NormalizedPoem] {
        browsablePool(for: scope, authorOverride: authorOverride).filter {
            !excludedKeySet.contains($0.key)
        }
    }

    func count(for scope: PoemScope) -> Int {
        filteredPool(for: scope).count
    }

    func browsableCount(for scope: PoemScope) -> Int {
        browsablePool(for: scope).count
    }

    func excerptSourcePoem(for excerpt: PoemExcerpt) -> NormalizedPoem? {
        guard !excerpt.isSourceDetached,
              let poem = poemsByKey[excerpt.poemKey] else { return nil }
        if poem.origin == .privateLib {
            // A missing or unreadable private library is an unknown state.
            // Stop source navigation and automatic revisit display, but keep
            // the excerpt association intact for when the file returns.
            guard privateLibraryLoadState == .loaded else { return nil }
            if let identity = excerpt.sourceIdentityFingerprint {
                // Identity is id + canonical title/author.  A body revision
                // (including the quoted line) is a version change, not a new
                // work, so it must not break the association.
                return identity == ExcerptSourceIdentity.identityFingerprint(for: poem) ? poem : nil
            }
            // Pre-identity excerpts need reliable evidence, never an ID-only
            // match.  A successful reconcile normally fills the identity in
            // before this lookup.
            return ExcerptSourceIdentity.reliableIdentity(for: excerpt, poem: poem) != nil ? poem : nil
        }
        return poem
    }

    @discardableResult
    func addExcerpt(
        poem: NormalizedPoem,
        selectedText: String,
        textType: ExcerptTextType = .unknown,
        settings: AppSettings? = nil,
        now: Date = Date()
    ) -> Result<PoemExcerpt, Error> {
        let normalized = ExcerptTextNormalizer.normalizeLineEndings(selectedText)
        guard !ExcerptTextNormalizer.isBlank(normalized) else {
            return .failure(ExcerptStoreError.emptySelection)
        }
        let effectiveSettings = settings ?? self.settings
        let fMode = poem.effectiveForeignMode(settings: effectiveSettings)
        let title = poem.localizedTitle(readingMode: effectiveSettings.readingMode, foreignMode: fMode)
        let author = poem.localizedAuthor(readingMode: effectiveSettings.readingMode, foreignMode: fMode)
        let resolvedType = textType == .unknown
            ? ExcerptTextClassifier.classify(selection: normalized, poem: poem)
            : textType
        let excerpt = PoemExcerpt(
            id: UUID().uuidString.lowercased(),
            createdAt: now,
            poemKey: poem.key,
            poemOrigin: poem.origin.rawValue,
            poemID: poem.id,
            title: title,
            author: author,
            originalTitle: poem.title,
            originalAuthor: poem.author,
            text: normalized,
            textType: resolvedType,
            language: poem.language,
            translator: poem.translationCredit,
            sourceCollection: poem.sourceCollection,
            sourceNumber: poem.sourceNumber,
            sourceTextSnapshot: poem.language == "zh" ? nil : poem.text,
            translationSnapshot: poem.language == "zh" ? nil : poem.translation,
            sourceIdentityFingerprint: poem.origin == .privateLib ? ExcerptSourceIdentity.identityFingerprint(for: poem) : nil,
            sourceFingerprint: poem.origin == .privateLib ? ExcerptSourceIdentity.fingerprint(for: poem) : nil,
            sourceDetached: false
        )
        do {
            let stateDir = LibraryStore.stateDir
            let updated = try PoemExcerptStore.add(excerpt, to: stateDir, previousData: excerptFileData)
            excerpts = updated.excerpts
            excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: stateDir))
            excerptStoreWarning = nil
            lastRemovedExcerpt = nil
            onExcerptsChanged?()
            return .success(excerpt)
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    func removeExcerpt(id: String) -> Result<PoemExcerpt, Error> {
        do {
            let stateDir = LibraryStore.stateDir
            let (updated, removed, index) = try PoemExcerptStore.remove(
                id: id,
                from: stateDir,
                previousData: excerptFileData
            )
            excerpts = updated.excerpts
            excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: stateDir))
            lastRemovedExcerpt = removed
            lastRemovedExcerptIndex = index
            if currentExcerpt?.id == id {
                dismissExcerpt(restorePoem: true)
            }
            onExcerptsChanged?()
            return .success(removed)
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    func undoLastExcerptRemoval() -> Result<PoemExcerpt, Error> {
        guard let removed = lastRemovedExcerpt else {
            return .failure(ExcerptStoreError.notFound)
        }
        do {
            let stateDir = LibraryStore.stateDir
            let updated = try PoemExcerptStore.insert(
                removed,
                at: lastRemovedExcerptIndex,
                in: stateDir,
                previousData: excerptFileData
            )
            excerpts = updated.excerpts
            excerptFileData = try? Data(contentsOf: PoemExcerptStore.fileURL(in: stateDir))
            lastRemovedExcerpt = nil
            onExcerptsChanged?()
            return .success(removed)
        } catch {
            return .failure(error)
        }
    }

    func shouldShowRevisitExcerpt(at now: Date) -> Bool {
        guard !managementStateUnavailable,
              settings.revisitExcerptsEnabled,
              settings.scope == .all,
              !isEffectivelyPaused,
              currentExcerpt == nil,
              revisitState.autoRotationCount >= 20 else {
            return false
        }
        let today = ExcerptDateFormatter.dayKey(for: now)
        guard revisitState.lastRevisitDay != today else { return false }
        return !revisitCandidates(at: now).isEmpty
    }

    private func revisitCandidates(at now: Date) -> [PoemExcerpt] {
        excerpts.filter { excerpt in
            guard excerptSourceIsEligible(excerpt) else { return false }
            guard now.timeIntervalSince(excerpt.createdAt) >= 7 * 24 * 60 * 60 else { return false }
            if let last = revisitState.excerptLastShownAt[excerpt.id],
               now.timeIntervalSince(last) < 30 * 24 * 60 * 60 {
                return false
            }
            return true
        }
    }

    private func pickRevisitExcerpt(at now: Date) -> PoemExcerpt? {
        guard shouldShowRevisitExcerpt(at: now) else { return nil }
        let candidates = revisitCandidates(at: now)
        guard !candidates.isEmpty else { return nil }
        guard randomProvider() < 0.05 else { return nil }
        let index = min(candidates.count - 1, max(0, Int(randomProvider() * Double(candidates.count))))
        return candidates[index]
    }

    private func showRevisitExcerpt(_ excerpt: PoemExcerpt, at now: Date) {
        currentExcerpt = excerpt
        revisitState.lastRevisitDay = ExcerptDateFormatter.dayKey(for: now)
        revisitState.excerptLastShownAt[excerpt.id] = now
        saveRevisitState()
        onRevisitExcerptDisplay?(excerpt)
    }

    func dismissExcerpt(restorePoem: Bool) {
        guard currentExcerpt != nil else { return }
        currentExcerpt = nil
        onRevisitExcerptDisplay?(nil)
        if restorePoem {
            onPoemChanged?(currentPoem, warnings, false)
            rescheduleTimer()
        }
    }

    private func saveRevisitState() {
        revisitState.version = 1
        RevisitStateStore.save(revisitState, to: LibraryStore.stateDir)
    }

    #if POEMENT_SELF_TESTS
    /// Fixed revisit evaluation clock. Candidate checks must not depend on the
    /// wall-clock date of the machine running the tests.
    static let testingRevisitEvaluationDate = Date(timeIntervalSince1970: 1_800_000_000)
    /// Default forced-display time: 31 days before the evaluation clock, so a
    /// later candidate check is outside the 30-day cooldown unless a test
    /// passes an explicit `at:` date.
    static let testingRevisitShownDate = testingRevisitEvaluationDate.addingTimeInterval(-31 * 24 * 60 * 60)

    var testingRevisitState: RevisitStateFile { revisitState }
    var testingRevisitCandidateIDs: [String] {
        testingRevisitCandidateIDs(at: Self.testingRevisitEvaluationDate)
    }

    func testingRevisitCandidateIDs(at date: Date) -> [String] {
        revisitCandidates(at: date).map(\.id)
    }

    @discardableResult
    func testingShowExcerpt(id: String, at date: Date = RotationEngine.testingRevisitShownDate) -> Bool {
        guard let excerpt = excerpts.first(where: { $0.id == id }) else { return false }
        showRevisitExcerpt(excerpt, at: date)
        return true
    }
    #endif

    private func showManagementUnavailableState() {
        if currentExcerpt != nil {
            currentExcerpt = nil
            onRevisitExcerptDisplay?(nil)
        }
        sessionHistory = []
        sessionHistoryIndex = -1
        onPoemChanged?(nil, warnings, true)
    }

    private func rebuildFavoriteKeys() {
        var keys = Set<String>()
        let unfavorited = Set(favoritesRecord.unfavorited)
        for p in allPoems where p.defaultFavorite && !unfavorited.contains(p.key) {
            keys.insert(p.key)
        }
        for k in favoritesRecord.favorited where !unfavorited.contains(k) {
            keys.insert(k)
        }
        favoriteKeys = keys
    }

    func isFavorite(_ poem: NormalizedPoem?) -> Bool {
        guard let poem else { return false }
        return favoriteKeys.contains(poem.key)
    }

    @discardableResult
    func toggleFavoriteCurrent() -> Result<Bool, Error> {
        guard let poem = currentPoem else { return .success(false) }
        return setFavorite(poem, isFavorite: !favoriteKeys.contains(poem.key))
    }

    @discardableResult
    func setFavorite(_ poem: NormalizedPoem, isFavorite makeFav: Bool) -> Result<Bool, Error> {
        let prevKeys = favoriteKeys
        let prevRecord = favoritesRecord

        if makeFav {
            favoriteKeys.insert(poem.key)
            favoritesRecord.unfavorited.removeAll { $0 == poem.key }
            if !favoritesRecord.favorited.contains(poem.key) {
                favoritesRecord.favorited.append(poem.key)
            }
        } else {
            favoriteKeys.remove(poem.key)
            favoritesRecord.favorited.removeAll { $0 == poem.key }
            if poem.defaultFavorite && !favoritesRecord.unfavorited.contains(poem.key) {
                favoritesRecord.unfavorited.append(poem.key)
            }
        }

        if writesState {
            do {
                try LibraryStore.saveFavoritesRecord(favoritesRecord)
            } catch {
                favoriteKeys = prevKeys
                favoritesRecord = prevRecord
                let msg = localized("收藏状态保存失败，已恢复原状态：%@", String(describing: error.localizedDescription))
                onSaveError?(msg)
                return .failure(error)
            }
        }

        if settings.scope == .favorites && !makeFav && currentPoem?.key == poem.key {
            next(isManual: true)
        } else if currentPoem?.key == poem.key {
            onPoemChanged?(currentPoem, warnings, false)
        }
        onLibraryReloaded?()
        return .success(makeFav)
    }

    @discardableResult
    func setFavorites(_ poems: [NormalizedPoem], isFavorite makeFav: Bool) -> Result<Int, Error> {
        let unique = Dictionary(poems.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }).values
        guard !unique.isEmpty else { return .success(0) }
        let prevKeys = favoriteKeys
        let prevRecord = favoritesRecord
        var changed = 0

        for poem in unique {
            let wasFav = favoriteKeys.contains(poem.key)
            guard wasFav != makeFav else { continue }
            changed += 1
            if makeFav {
                favoriteKeys.insert(poem.key)
                favoritesRecord.unfavorited.removeAll { $0 == poem.key }
                if !favoritesRecord.favorited.contains(poem.key) {
                    favoritesRecord.favorited.append(poem.key)
                }
            } else {
                favoriteKeys.remove(poem.key)
                favoritesRecord.favorited.removeAll { $0 == poem.key }
                if poem.defaultFavorite && !favoritesRecord.unfavorited.contains(poem.key) {
                    favoritesRecord.unfavorited.append(poem.key)
                }
            }
        }
        guard changed > 0 else { return .success(0) }

        if writesState {
            do {
                try LibraryStore.saveFavoritesRecord(favoritesRecord)
            } catch {
                favoriteKeys = prevKeys
                favoritesRecord = prevRecord
                let msg = localized("收藏状态保存失败，已恢复原状态：%@", error.localizedDescription)
                onSaveError?(msg)
                return .failure(error)
            }
        }

        if settings.scope == .favorites, let cur = currentPoem, !favoriteKeys.contains(cur.key) {
            next(isManual: true)
        } else {
            onPoemChanged?(currentPoem, warnings, false)
        }
        onLibraryReloaded?()
        return .success(changed)
    }

    // MARK: - Management preferences

    private func savePreferences(
        mutating: (inout PoemPreferencesFile) -> Void
    ) -> Result<Bool, Error> {
        guard !managementStateUnavailable else {
            return .failure(PoemManagementError.corruptExisting(localized("管理偏好不可用，已拒绝覆盖原文件")))
        }
        var updated = preferences
        mutating(&updated)
        updated.version = 1
        let newExcluded = Set(updated.excludedPoemKeys)
        let newHidden = Set(updated.hiddenPoemKeys)
        guard newExcluded != excludedKeySet || newHidden != hiddenKeySet else {
            return .success(false)
        }
        if writesState {
            do {
                let data = try PoemPreferencesStore.save(updated, to: LibraryStore.stateDir, previousData: preferencesData)
                preferencesData = data
            } catch {
                onSaveError?(localized("管理偏好保存失败，已保留原状态：%@", error.localizedDescription))
                return .failure(error)
            }
        }
        preferences = updated
        excludedKeySet = newExcluded
        hiddenKeySet = newHidden
        return .success(true)
    }

    @discardableResult
    func setExcluded(_ poems: [NormalizedPoem], isExcluded: Bool, switchAwayIfCurrent: Bool = true) -> Result<Int, Error> {
        let keys = Set(poems.map(\.key))
        guard !keys.isEmpty else { return .success(0) }
        let changedKeys = keys.filter { excludedKeySet.contains($0) != isExcluded }
        guard !changedKeys.isEmpty else { return .success(0) }

        switch savePreferences(mutating: { file in
            var set = Set(file.excludedPoemKeys)
            if isExcluded {
                set.formUnion(changedKeys)
            } else {
                set.subtract(changedKeys)
            }
            file.excludedPoemKeys = Array(set).sorted()
        }) {
        case .failure(let error):
            return .failure(error)
        case .success(let wrote):
            if wrote {
                reconcileCurrentAfterManagement(switchAwayFromExcluded: isExcluded && switchAwayIfCurrent)
            }
            return .success(changedKeys.count)
        }
    }

    @discardableResult
    func setHidden(_ poems: [NormalizedPoem], isHidden: Bool) -> Result<Int, Error> {
        let keys = Set(poems.map(\.key))
        guard !keys.isEmpty else { return .success(0) }
        let changedKeys = keys.filter { hiddenKeySet.contains($0) != isHidden }
        guard !changedKeys.isEmpty else { return .success(0) }

        switch savePreferences(mutating: { file in
            var set = Set(file.hiddenPoemKeys)
            if isHidden {
                set.formUnion(changedKeys)
            } else {
                set.subtract(changedKeys)
            }
            file.hiddenPoemKeys = Array(set).sorted()
        }) {
        case .failure(let error):
            return .failure(error)
        case .success(let wrote):
            if wrote {
                if isHidden {
                    pruneHiddenFromHistory()
                    reconcileCurrentAfterManagement(switchAwayFromExcluded: true)
                } else {
                    reconcileCurrentAfterManagement(switchAwayFromExcluded: false)
                }
            }
            return .success(changedKeys.count)
        }
    }

    @discardableResult
    private func pruneHiddenFromHistory() -> Bool {
        let currentKey = currentPoem?.key
        let filtered = sessionHistory.filter {
            poemsByKey[$0.key] != nil && !hiddenKeySet.contains($0.key)
        }
        guard filtered.count != sessionHistory.count else { return false }
        sessionHistory = filtered
        if let currentKey, let index = filtered.firstIndex(where: { $0.key == currentKey }) {
            sessionHistoryIndex = index
            return false
        }
        sessionHistoryIndex = -1
        return true
    }

    func reconcileCurrentAfterManagement(switchAwayFromExcluded: Bool) {
        if let excerpt = currentExcerpt, !excerptSourceIsEligible(excerpt) {
            dismissExcerpt(restorePoem: true)
        }
        let pool = filteredPool()
        if let current = currentPoem {
            let mustLeave = hiddenKeySet.contains(current.key)
                || (switchAwayFromExcluded && excludedKeySet.contains(current.key))
                || !pool.contains(where: { $0.key == current.key })
            if mustLeave {
                if readingState.pinnedPoemKey == current.key {
                    clearPin(save: writesState)
                }
                if !pool.isEmpty {
                    next(isManual: true)
                } else {
                    sessionHistory = []
                    sessionHistoryIndex = -1
                    onPoemChanged?(nil, warnings, true)
                }
            } else {
                onPoemChanged?(current, warnings, false)
            }
        } else if !pool.isEmpty {
            next(isManual: true)
        }
    }

    // MARK: - Recycle bin

    @discardableResult
    func movePoemsToTrash(poemKeys: Set<String>) -> Result<[RecycleEntry], Error> {
        guard !poemKeys.isEmpty,
              poemKeys.allSatisfy({ $0.hasPrefix("private:") && poemsByKey[$0] != nil }) else {
            let error = PoemManagementError.invalidSelection(localized("混选包含公版诗、已失效作品或非私人作品"))
            onSaveError?(localized("移入回收站失败：%@", error.localizedDescription))
            return .failure(error)
        }
        do {
            let entries = try PoemManagementStore.moveToTrash(poemKeys: poemKeys, libraryDir: libraryDir, recycleDir: libraryDir)
            reloadLibraries(advanceIfNeeded: false)
            reconcileCurrentAfterManagement(switchAwayFromExcluded: true)
            return .success(entries)
        } catch {
            onSaveError?(localized("移入回收站失败：%@", error.localizedDescription))
            return .failure(error)
        }
    }

    @discardableResult
    func restoreTrashEntries(entryIDs: Set<String>) -> Result<[RecycleEntry], Error> {
        do {
            let entries = try PoemManagementStore.restore(entryIDs: entryIDs, libraryDir: libraryDir, recycleDir: libraryDir)
            reloadLibraries(advanceIfNeeded: false)
            onPoemChanged?(currentPoem, warnings, false)
            return .success(entries)
        } catch {
            onSaveError?(localized("从回收站恢复失败：%@", error.localizedDescription))
            return .failure(error)
        }
    }

    @discardableResult
    func permanentlyDeleteTrashEntries(entryIDs: Set<String>) -> Result<[RecycleEntry], Error> {
        let targets = recycleEntries.filter { entryIDs.contains($0.entryID) }
        guard targets.count == entryIDs.count else {
            let error = PoemManagementError.notFound(localized("部分回收站记录已不存在"))
            onSaveError?(localized("永久删除失败：%@", error.localizedDescription))
            return .failure(error)
        }
        let previous = Dictionary(uniqueKeysWithValues: excerpts
            .filter { excerpt in targets.contains(where: { $0.poemKey == excerpt.poemKey }) }
            .map { ($0.id, $0.sourceDetached) })
        switch detachExcerpts(for: targets, persist: true) {
        case .failure(let error):
            onSaveError?(localized("永久删除前解除诗摘来源关联失败：%@", error.localizedDescription))
            return .failure(error)
        case .success:
            break
        }
        do {
            let entries = try PoemManagementStore.permanentlyDelete(entryIDs: entryIDs, recycleDir: libraryDir)
            purgeReferences(for: entries)
            reloadLibraries(advanceIfNeeded: false)
            return .success(entries)
        } catch {
            restoreExcerptDetachment(previous)
            onSaveError?(localized("永久删除失败：%@", error.localizedDescription))
            return .failure(error)
        }
    }

    @discardableResult
    func emptyRecycleBin() -> Result<[RecycleEntry], Error> {
        let targets = recycleEntries
        let previous = Dictionary(uniqueKeysWithValues: excerpts
            .filter { excerpt in targets.contains(where: { $0.poemKey == excerpt.poemKey }) }
            .map { ($0.id, $0.sourceDetached) })
        switch detachExcerpts(for: targets, persist: true) {
        case .failure(let error):
            onSaveError?(localized("清空回收站前解除诗摘来源关联失败：%@", error.localizedDescription))
            return .failure(error)
        case .success:
            break
        }
        do {
            let entries = try PoemManagementStore.emptyTrash(recycleDir: libraryDir)
            purgeReferences(for: entries)
            reloadLibraries(advanceIfNeeded: false)
            return .success(entries)
        } catch {
            restoreExcerptDetachment(previous)
            onSaveError?(localized("清空回收站失败：%@", error.localizedDescription))
            return .failure(error)
        }
    }

    /// Permanent deletion removes now-dangling favorites, reading history and
    /// management preferences.  Excerpt snapshots are deliberately untouched.
    private func purgeReferences(for entries: [RecycleEntry]) {
        guard !entries.isEmpty else { return }
        // If the same stable key was re-imported after deletion, its current
        // favorites/preferences belong to the new record and must be kept.
        let keys = Set(entries.map(\.poemKey).filter { poemsByKey[$0] == nil })
        var favChanged = false
        if favoritesRecord.favorited.contains(where: keys.contains) {
            favoritesRecord.favorited.removeAll { keys.contains($0) }
            favChanged = true
        }
        if favoritesRecord.unfavorited.contains(where: keys.contains) {
            favoritesRecord.unfavorited.removeAll { keys.contains($0) }
            favChanged = true
        }
        if favChanged {
            do {
                try LibraryStore.saveFavoritesRecord(favoritesRecord)
                rebuildFavoriteKeys()
            } catch {
                onSaveError?(localized("清理收藏引用失败：%@", error.localizedDescription))
            }
        }

        let beforeRecent = readingState.recentPoemKeys.count
        let beforeRead = readingState.readPoemKeys.count
        readingState.recentPoemKeys.removeAll { keys.contains($0) }
        readingState.readPoemKeys.removeAll { keys.contains($0) }
        if let last = readingState.lastDisplayedKey, keys.contains(last) {
            readingState.lastDisplayedKey = nil
        }
        if let pinned = readingState.pinnedPoemKey, keys.contains(pinned) {
            readingState.pinnedPoemKey = nil
            readingState.pinExpiresAt = nil
            readingState.pinUntilManual = false
        }
        if beforeRecent != readingState.recentPoemKeys.count || beforeRead != readingState.readPoemKeys.count {
            readKeySet = Set(readingState.readPoemKeys)
            saveReadingStateIfAllowed()
        }

        guard !managementStateUnavailable else { return }
        guard excludedKeySet.contains(where: keys.contains) || hiddenKeySet.contains(where: keys.contains) else {
            return
        }
        _ = savePreferences(mutating: { file in
            var excluded = Set(file.excludedPoemKeys)
            var hidden = Set(file.hiddenPoemKeys)
            excluded.subtract(keys)
            hidden.subtract(keys)
            file.excludedPoemKeys = Array(excluded).sorted()
            file.hiddenPoemKeys = Array(hidden).sorted()
        })
    }

    func recentPoems() -> [NormalizedPoem] {
        guard !managementStateUnavailable else { return [] }
        return readingState.recentPoemKeys.reversed().compactMap { poemsByKey[$0] }.filter { !isHidden($0) }
    }

    func unreadPoems() -> [NormalizedPoem] {
        guard !managementStateUnavailable else { return [] }
        return allPoems.filter { !readKeySet.contains($0.key) && !isHidden($0) }
    }

    func authorSummaryList() -> [(author: String, count: Int, readCount: Int)] {
        guard !managementStateUnavailable else { return [] }
        let visible = allPoems.filter { !isHidden($0) }
        let grouped = Dictionary(grouping: visible, by: \.author)
        return grouped.map { author, poems in
            let r = poems.filter { readKeySet.contains($0.key) }.count
            return (author: author, count: poems.count, readCount: r)
        }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.author < $1.author
        }
    }

    func releaseSearchIndex() {
        _searchIndex = nil
    }

    // MARK: - Memory-Aware Weighted Selection

    private func targetCategoryWeight(for group: PoemGroup) -> Double {
        switch settings.categoryWeightMode {
        case .equal:
            return 1.0
        case .recommended:
            return CategoryWeights().weight(for: group)
        case .custom:
            return settings.categoryWeights.weight(for: group)
        }
    }

    var seasonalIndexedPoemCount: Int {
        seasonalIndex.indexedCount
    }

    func seasonalMultiplier(for poem: NormalizedPoem, at date: Date = Date()) -> Double {
        seasonalIndex.weightMultiplier(for: poem.key, at: date)
    }

    func pickNextPoem(excludingKey: String? = nil, at now: Date = Date()) -> NormalizedPoem? {
        let rawPool = filteredPool()
        guard !rawPool.isEmpty else { return nil }
        let seasonalCtx: SeasonalContext? = settings.seasonalSelection ? SeasonalClock.context(for: now) : nil
        let seasonalFlagsMap: [String: ImageryFlags] = settings.seasonalSelection ? seasonalIndex.flagsSnapshot() : [:]

        // Strictly honor positive category weights: zero-weight categories are never drawn when any positive category exists.
        var pool = rawPool
        if settings.balanceCategories && settings.scope != .author {
            let positiveGroups = Set(rawPool.map(\.group)).filter { targetCategoryWeight(for: $0) > 0 }
            if !positiveGroups.isEmpty && positiveGroups.count < Set(rawPool.map(\.group)).count {
                pool = rawPool.filter { positiveGroups.contains($0.group) }
            }
        }
        if pool.count == 1 { return pool[0] }

        let poemWindow = min(maxRecentDedup, max(0, pool.count - 1))
        let uniqueAuthors = Set(pool.map(\.author)).count
        let authorWindow = min(5, max(0, uniqueAuthors - 1))

        let recentKeysSlice = Array(readingState.recentPoemKeys.suffix(poemWindow))
        let recentKeySet = Set(recentKeysSlice)
        let recentAuthors = Set(readingState.recentPoemKeys.suffix(authorWindow).compactMap { poemsByKey[$0]?.author })

        func filterCandidates(excludeRecentPoems: Int, excludeRecentAuthors: Bool) -> [NormalizedPoem] {
            let excludedKeys: Set<String>
            if excludeRecentPoems >= poemWindow {
                excludedKeys = recentKeySet
            } else if excludeRecentPoems > 0 {
                excludedKeys = Set(readingState.recentPoemKeys.suffix(excludeRecentPoems))
            } else {
                excludedKeys = excludingKey.map { Set([$0]) } ?? Set<String>()
            }

            return pool.filter { poem in
                if let ex = excludingKey, poem.key == ex { return false }
                if excludedKeys.contains(poem.key) { return false }
                if excludeRecentAuthors && recentAuthors.contains(poem.author) { return false }
                return true
            }
        }

        // Progressive relaxation tiers
        var candidates = filterCandidates(excludeRecentPoems: poemWindow, excludeRecentAuthors: authorWindow > 0)
        if candidates.isEmpty {
            candidates = filterCandidates(excludeRecentPoems: poemWindow, excludeRecentAuthors: false)
        }
        if candidates.isEmpty, poemWindow > 1 {
            candidates = filterCandidates(excludeRecentPoems: poemWindow / 2, excludeRecentAuthors: false)
        }
        if candidates.isEmpty {
            candidates = filterCandidates(excludeRecentPoems: 0, excludeRecentAuthors: false)
        }
        if candidates.isEmpty {
            candidates = pool
        }

        // Step 1: Deficit-compensated weighted category pick with soft streak damping
        var groupCandidates = candidates
        if settings.balanceCategories && settings.scope != .author {
            let byGroup = Dictionary(grouping: candidates, by: \.group)
            if byGroup.count >= 2 {
                let presentGroups = Array(byGroup.keys)
                let baseWeights = Dictionary(uniqueKeysWithValues: presentGroups.map { ($0, max(0.0, targetCategoryWeight(for: $0))) })
                let totalBase = baseWeights.values.reduce(0.0, +)

                let recent100Groups = readingState.recentPoemKeys.suffix(100).compactMap { poemsByKey[$0]?.group }.filter { presentGroups.contains($0) }
                let lastTwoGroups = readingState.recentPoemKeys.suffix(2).compactMap { poemsByKey[$0]?.group }
                let streakGroup: PoemGroup? = (lastTwoGroups.count == 2 && lastTwoGroups[0] == lastTwoGroups[1]) ? lastTwoGroups[0] : nil

                let weightedGroups: [(PoemGroup, Double)] = presentGroups.map { group in
                    let w = baseWeights[group] ?? 0.0
                    guard w > 0, totalBase > 0 else { return (group, 0.0) }
                    let targetShare = w / totalBase
                    var eff = w
                    if recent100Groups.count >= 10 {
                        let actualCount = recent100Groups.filter { $0 == group }.count
                        let actualShare = Double(actualCount) / Double(recent100Groups.count)
                        let factor = min(2.5, max(0.25, 1.0 + 2.5 * (targetShare - actualShare)))
                        eff *= factor
                    }
                    if streakGroup == group && targetShare < 0.85 {
                        eff *= 0.35
                    }
                    return (group, eff)
                }
                if let chosenGroup = weightedRandomPick(weightedGroups), let list = byGroup[chosenGroup] {
                    groupCandidates = list
                }
            }
        }

        // Step 2: Author pick (sqrt(N) weighting by default + gentle seasonal nudge)
        var authorCandidates = groupCandidates
        if settings.balanceAuthors && settings.scope != .author {
            let byAuthor = Dictionary(grouping: groupCandidates, by: \.author)
            if byAuthor.count >= 2 {
                let weightedAuthors: [(String, Double)] = byAuthor.map { author, poems in
                    var w = settings.useSqrtAuthorWeight ? sqrt(Double(poems.count)) : 1.0
                    if let ctx = seasonalCtx {
                        let sumSeasonal = poems.reduce(0.0) {
                            $0 + SeasonalImageryIndex.weightMultiplier(flags: seasonalFlagsMap[$1.key], context: ctx)
                        }
                        let meanSeasonal = sumSeasonal / Double(poems.count)
                        w *= min(1.25, meanSeasonal)
                    }
                    return (author, w)
                }
                if let chosenAuthor = weightedRandomPick(weightedAuthors), let list = byAuthor[chosenAuthor] {
                    authorCandidates = list
                }
            }
        }

        // Step 3: Poem pick (slight unread freshness boost + seasonal/time-of-day weight)
        let weightedPoems = authorCandidates.map { poem -> (NormalizedPoem, Double) in
            var w = readKeySet.contains(poem.key) ? 1.0 : 1.25
            if let ctx = seasonalCtx {
                w *= SeasonalImageryIndex.weightMultiplier(flags: seasonalFlagsMap[poem.key], context: ctx)
            }
            return (poem, w)
        }
        return weightedRandomPick(weightedPoems) ?? authorCandidates.randomElement()
    }

    private func weightedRandomPick<T>(_ items: [(T, Double)]) -> T? {
        guard !items.isEmpty else { return nil }
        let total = items.reduce(0.0) { $0 + max(0.0, $1.1) }
        guard total > 0 else {
            return items.randomElement()?.0
        }
        var threshold = Double.random(in: 0..<total)
        for (item, w) in items {
            let cw = max(0.0, w)
            if cw <= 0 { continue }
            if threshold < cw {
                return item
            }
            threshold -= cw
        }
        return items.last?.0
    }

    func next(
        isManual: Bool = true,
        recordMemory: Bool = true,
        at now: Date = Date(),
        allowRevisitExcerpt: Bool = false
    ) {
        guard !managementStateUnavailable else {
            showManagementUnavailableState()
            return
        }
        let wasShowingExcerpt = currentExcerpt != nil
        if wasShowingExcerpt {
            // The excerpt has had its normal interval (or the user moved on).
            // Clear it without immediately chaining another excerpt.
            dismissExcerpt(restorePoem: false)
        }
        if isManual && isPinnedActive {
            clearPin(save: writesState)
        }

        if allowRevisitExcerpt && !isManual && !wasShowingExcerpt {
            if settings.revisitExcerptsEnabled && settings.scope == .all && !isEffectivelyPaused {
                let countBefore = revisitState.autoRotationCount
                revisitState.autoRotationCount += 1
                saveRevisitState()
                if countBefore >= 20, let excerpt = pickRevisitExcerpt(at: now) {
                    showRevisitExcerpt(excerpt, at: now)
                    rescheduleTimer()
                    return
                }
            }
        }

        if sessionHistoryIndex + 1 < sessionHistory.count {
            let poolKeys = Set(filteredPool().map(\.key))
            let nextPoem = sessionHistory[sessionHistoryIndex + 1]
            if poolKeys.contains(nextPoem.key) {
                sessionHistoryIndex += 1
                lastChangedAt = Date()
                if recordMemory {
                    recordDisplayed(nextPoem)
                }
                if isManual {
                    rescheduleTimer()
                }
                onPoemChanged?(nextPoem, warnings, true)
                return
            }
        }

        guard let picked = pickNextPoem(excludingKey: currentPoem?.key, at: now) else {
            sessionHistory = []
            sessionHistoryIndex = -1
            onPoemChanged?(nil, warnings, true)
            return
        }

        if sessionHistoryIndex + 1 < sessionHistory.count {
            sessionHistory.removeSubrange((sessionHistoryIndex + 1)..<sessionHistory.count)
        }
        sessionHistory.append(picked)
        if sessionHistory.count > maxSessionHistory {
            sessionHistory.removeFirst(sessionHistory.count - maxSessionHistory)
        }
        sessionHistoryIndex = sessionHistory.count - 1
        lastChangedAt = Date()
        if recordMemory {
            recordDisplayed(picked)
        }
        if isManual {
            rescheduleTimer()
        }
        onPoemChanged?(picked, warnings, true)
    }

    func previous() {
        guard !managementStateUnavailable else {
            showManagementUnavailableState()
            return
        }
        if currentExcerpt != nil {
            dismissExcerpt(restorePoem: true)
            return
        }
        guard canGoPrevious else { return }
        if isPinnedActive {
            clearPin(save: writesState)
        }
        sessionHistoryIndex -= 1
        lastChangedAt = Date()
        if let cur = currentPoem {
            readingState.lastDisplayedKey = cur.key
            saveReadingStateIfAllowed()
        }
        rescheduleTimer()
        onPoemChanged?(currentPoem, warnings, true)
    }

    func showSpecificPoem(_ poem: NormalizedPoem) {
        guard !managementStateUnavailable else {
            showManagementUnavailableState()
            return
        }
        if currentExcerpt != nil {
            dismissExcerpt(restorePoem: false)
        }
        if isPinnedActive && currentPoem?.key != poem.key {
            clearPin(save: writesState)
        }
        if sessionHistoryIndex + 1 < sessionHistory.count {
            sessionHistory.removeSubrange((sessionHistoryIndex + 1)..<sessionHistory.count)
        }
        sessionHistory.append(poem)
        if sessionHistory.count > maxSessionHistory {
            sessionHistory.removeFirst(sessionHistory.count - maxSessionHistory)
        }
        sessionHistoryIndex = sessionHistory.count - 1
        lastChangedAt = Date()
        recordDisplayed(poem)
        rescheduleTimer()
        onPoemChanged?(poem, warnings, true)
    }

    private func recordDisplayed(_ poem: NormalizedPoem) {
        readingState.lastDisplayedKey = poem.key
        readingState.recentPoemKeys.removeAll { $0 == poem.key }
        readingState.recentPoemKeys.append(poem.key)
        if readingState.recentPoemKeys.count > maxRecentDedup {
            readingState.recentPoemKeys.removeFirst(readingState.recentPoemKeys.count - maxRecentDedup)
        }
        if readKeySet.insert(poem.key).inserted {
            readingState.readPoemKeys.append(poem.key)
        }
        saveReadingStateIfAllowed()
    }

    func clearDedupMemory() {
        readingState.recentPoemKeys = currentPoem.map { [$0.key] } ?? []
        readingState.readPoemKeys = currentPoem.map { [$0.key] } ?? []
        readKeySet = Set(readingState.readPoemKeys)
        saveReadingStateIfAllowed()
        onLibraryReloaded?()
    }

    private func saveReadingStateIfAllowed() {
        guard writesState else { return }
        do {
            try LibraryStore.saveReadingState(readingState)
        } catch {
            NSLog("Poement saveReadingState error: %@", error.localizedDescription)
        }
    }

    // MARK: - Temporary Pin & Interaction Pauses

    func pinCurrentPoem(_ option: PinOption) {
        guard let cur = currentPoem else { return }
        switch option {
        case .none:
            clearPin(save: writesState)
        case .minutes(let mins):
            readingState.pinnedPoemKey = cur.key
            readingState.pinUntilManual = false
            readingState.pinExpiresAt = Date().addingTimeInterval(TimeInterval(mins) * 60.0)
            saveReadingStateIfAllowed()
        case .untilEndOfToday:
            let cal = Calendar.current
            let startOfTomorrow = cal.nextDate(
                after: Date(),
                matching: DateComponents(hour: 0, minute: 0, second: 0),
                matchingPolicy: .nextTime
            ) ?? Date().addingTimeInterval(12 * 3600)
            readingState.pinnedPoemKey = cur.key
            readingState.pinUntilManual = false
            readingState.pinExpiresAt = startOfTomorrow
            saveReadingStateIfAllowed()
        case .untilManual:
            readingState.pinnedPoemKey = cur.key
            readingState.pinUntilManual = true
            readingState.pinExpiresAt = nil
            saveReadingStateIfAllowed()
        }
        schedulePinExpirationIfNeeded()
        rescheduleTimer()
        onPoemChanged?(cur, warnings, false)
    }

    func clearPin(save: Bool = true) {
        readingState.pinnedPoemKey = nil
        readingState.pinExpiresAt = nil
        readingState.pinUntilManual = false
        pinExpireTimer?.invalidate()
        pinExpireTimer = nil
        if save {
            saveReadingStateIfAllowed()
        }
        rescheduleTimer()
    }

    private func checkPinExpiration() {
        guard readingState.pinnedPoemKey != nil, !readingState.pinUntilManual else { return }
        if let exp = readingState.pinExpiresAt, exp <= Date() {
            clearPin(save: writesState)
        }
    }

    private func schedulePinExpirationIfNeeded() {
        pinExpireTimer?.invalidate()
        pinExpireTimer = nil
        guard let exp = readingState.pinExpiresAt, !readingState.pinUntilManual, readingState.pinnedPoemKey != nil else {
            return
        }
        let delay = max(1.0, exp.timeIntervalSinceNow)
        pinExpireTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.clearPin(save: self.writesState)
            if !self.isEffectivelyPaused {
                self.next(isManual: false)
            } else {
                self.onPoemChanged?(self.currentPoem, self.warnings, false)
            }
        }
    }

    func setHoverPaused(_ hovering: Bool) {
        guard settings.pauseOnHoverOrScroll else {
            if isHoverPaused {
                isHoverPaused = false
                rescheduleTimer()
            }
            return
        }
        hoverResumeWork?.cancel()
        hoverResumeWork = nil
        if hovering {
            if !isHoverPaused {
                isHoverPaused = true
                rescheduleTimer()
            }
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.isHoverPaused = false
                self.rescheduleTimer()
            }
            hoverResumeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 12.0, execute: work)
        }
    }

    func notifyScrollActivity() {
        guard settings.pauseOnHoverOrScroll else { return }
        scrollResumeWork?.cancel()
        if !isScrollPaused {
            isScrollPaused = true
            rescheduleTimer()
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isScrollPaused = false
            self.rescheduleTimer()
        }
        scrollResumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0, execute: work)
    }

    func setReaderOpen(_ open: Bool) {
        if isReaderOpen != open {
            isReaderOpen = open
            rescheduleTimer()
        }
    }

    /// Keeps the displayed poem stable while the user is dragging a text
    /// selection or interacting with its context menu.  Clearing this flag
    /// restores whatever pause/rotation state was configured before (the
    /// timer is only rescheduled when not otherwise paused).
    func setSelectionInteractionPaused(_ paused: Bool) {
        if isSelectionInteractionPaused != paused {
            isSelectionInteractionPaused = paused
            rescheduleTimer()
        }
    }

    // MARK: - Settings & Timer

    func updateOffsetsOnly(right: Double, top: Double) {
        settings.right = right
        settings.top = top
        settings = settings.clamped()
        if writesState {
            do {
                try LibraryStore.saveSettings(settings)
            } catch {
                NSLog("Poement saveSettings error: %@", error.localizedDescription)
            }
        }
    }

    func updateSettings(_ mutator: (inout AppSettings) -> Void, advanceIfOutOfScope: Bool = false) {
        let oldSettings = settings
        let oldScope = oldSettings.scope
        let oldAuthor = oldSettings.pinnedAuthor
        let oldInterval = oldSettings.intervalMinutes
        let oldPaused = oldSettings.paused
        let oldPauseHover = oldSettings.pauseOnHoverOrScroll
        let oldSeasonalSelection = oldSettings.seasonalSelection
        let oldRevisitExcerptsEnabled = oldSettings.revisitExcerptsEnabled

        mutator(&settings)
        settings = settings.clamped()

        // Persist before applying any visible side effect.  A failed write must
        // not leave the UI claiming a setting that will silently revert on the
        // next launch (the RC2 stale-switch bug).
        if writesState {
            do {
                try LibraryStore.saveSettings(settings)
            } catch {
                settings = oldSettings
                onSaveError?(localized("设置保存失败：%@", String(describing: error.localizedDescription)))
                onPoemChanged?(currentPoem, warnings, false)
                return
            }
        }

        var didDismissExcerpt = false
        if oldRevisitExcerptsEnabled && !settings.revisitExcerptsEnabled {
            // No early return here: the switch itself still has to be saved.
            // Dismiss immediately, keep the normal poem's pause state, then
            // continue with the remaining settings bookkeeping.
            dismissExcerpt(restorePoem: true)
            didDismissExcerpt = true
        } else if !oldRevisitExcerptsEnabled && settings.revisitExcerptsEnabled {
            revisitState.enabledAt = Date()
            revisitState.autoRotationCount = 0
            saveRevisitState()
        }

        if settings.seasonalSelection != oldSeasonalSelection {
            if settings.seasonalSelection {
                if writesState {
                    seasonalIndex.rebuildAsync(poems: allPoems)
                } else {
                    seasonalIndex.rebuildSync(poems: allPoems)
                }
            } else {
                seasonalIndex.clear()
            }
        }

        if !settings.pauseOnHoverOrScroll && oldPauseHover {
            isHoverPaused = false
            isScrollPaused = false
            hoverResumeWork?.cancel()
            scrollResumeWork?.cancel()
        }

        if settings.intervalMinutes != oldInterval || settings.paused != oldPaused || didDismissExcerpt {
            rescheduleTimer()
        }

        let scopeChanged = (settings.scope != oldScope) || (settings.scope == .author && settings.pinnedAuthor != oldAuthor)
        if advanceIfOutOfScope || scopeChanged {
            let pool = filteredPool()
            if let cur = currentPoem, pool.contains(where: { $0.key == cur.key }), !scopeChanged {
                if !didDismissExcerpt {
                    onPoemChanged?(cur, warnings, false)
                }
            } else {
                sessionHistory.removeAll()
                sessionHistoryIndex = -1
                next(isManual: true)
            }
        } else if !didDismissExcerpt {
            onPoemChanged?(currentPoem, warnings, false)
        }
    }

    func rescheduleTimer() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard !managementStateUnavailable else { return }
        guard !isEffectivelyPaused else { return }
        let interval = max(30.0, settings.intervalMinutes * 60.0)
        rotationTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.next(isManual: false, allowRevisitExcerpt: true)
        }
        rotationTimer?.tolerance = min(5.0, interval * 0.05)
    }

    // MARK: - Library File Watcher

    private var publicLibraryURL: URL {
        libraryDir.appendingPathComponent("public-poems.json")
    }

    private var privateLibraryURL: URL {
        libraryDir.appendingPathComponent("my-poems.json")
    }

    private func startWatchingLibraryDirectory() {
        stopWatchingLibrary()
        isWatchingLibrary = true
        rebindDirectoryWatcher()
        rebindFileWatchers()
        lastPublicWatchState = watchedState(of: publicLibraryURL)
        lastPrivateWatchState = watchedState(of: privateLibraryURL)
        if !FileManager.default.fileExists(atPath: libraryDir.path) {
            scheduleFileCheck(delay: 2.0)
        }
    }

    private func rebindDirectoryWatcher() {
        if let existing = dirWatcher, !existing.isStillValid {
            existing.cancel()
            dirWatcher = nil
        }
        guard dirWatcher == nil, FileManager.default.fileExists(atPath: libraryDir.path) else { return }
        dirWatcher = FileSystemWatcher(
            path: libraryDir.path,
            eventMask: [.write, .rename, .delete],
            queue: .main
        ) { [weak self] in
            self?.scheduleFileCheck()
        }
    }

    private func stopWatchingLibrary() {
        isWatchingLibrary = false
        watchDebounceWorkItem?.cancel()
        watchDebounceWorkItem = nil
        dirWatcher?.cancel()
        dirWatcher = nil
        publicWatcher?.cancel()
        publicWatcher = nil
        privateWatcher?.cancel()
        privateWatcher = nil
    }

    private func rebindFileWatchers() {
        guard isWatchingLibrary else { return }
        rebindFileWatcher(&publicWatcher, path: publicLibraryURL.path)
        rebindFileWatcher(&privateWatcher, path: privateLibraryURL.path)
    }

    private func rebindFileWatcher(_ watcher: inout FileSystemWatcher?, path: String) {
        if let existing = watcher, !existing.isStillValid {
            existing.cancel()
            watcher = nil
        }
        guard watcher == nil, FileManager.default.fileExists(atPath: path) else { return }
        watcher = FileSystemWatcher(
            path: path,
            eventMask: [.write, .extend, .delete, .rename, .attrib],
            queue: .main
        ) { [weak self] in
            self?.scheduleFileCheck()
        }
    }

    private func scheduleFileCheck(delay: TimeInterval = 0.35) {
        guard isWatchingLibrary else { return }
        watchDebounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isWatchingLibrary else { return }

            // If the library directory itself disappears (for example during
            // a manual move), keep a low-frequency recovery check until it is
            // back.  This is not a general background poll.
            guard FileManager.default.fileExists(atPath: self.libraryDir.path) else {
                self.dirWatcher?.cancel()
                self.dirWatcher = nil
                self.scheduleFileCheck(delay: 2.0)
                return
            }

            // Atomic replacements unlink the old inode.  Check and rebind
            // before comparing content so the next save is still watched.
            self.rebindDirectoryWatcher()
            self.rebindFileWatchers()
            let pubState = self.watchedState(of: self.publicLibraryURL)
            let privState = self.watchedState(of: self.privateLibraryURL)
            guard pubState != self.lastPublicWatchState || privState != self.lastPrivateWatchState else {
                return
            }
            self.lastPublicWatchState = pubState
            self.lastPrivateWatchState = privState
            self.reloadLibraries(advanceIfNeeded: false, resolveDirectory: false)
        }
        watchDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func watchedState(of url: URL) -> WatchedFileState {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        // Compare content, not modification time.  Same-length edits and
        // editors that preserve mtime must still trigger a reload.
        return .digest(PublicLibraryManager.sha256Hex(data))
    }
}

private enum WatchedFileState: Equatable {
    case missing
    case unreadable
    case digest(String)
}

private final class FileSystemWatcher {
    private var fd: CInt = -1
    private var source: DispatchSourceFileSystemObject?
    private let path: String

    init?(
        path: String,
        eventMask: DispatchSource.FileSystemEvent,
        queue: DispatchQueue,
        handler: @escaping () -> Void
    ) {
        let descriptor = path.withCString { open($0, O_EVTONLY) }
        guard descriptor >= 0 else { return nil }
        self.path = path
        self.fd = descriptor

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: eventMask,
            queue: queue
        )
        src.setEventHandler(handler: handler)
        src.setCancelHandler {
            // Each watcher owns exactly one descriptor.  The cancel handler
            // closes that descriptor once, even if the object is deallocated.
            close(descriptor)
        }
        source = src
        src.resume()
    }

    var isStillValid: Bool {
        guard fd >= 0 else { return false }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0 else { return false }
        var pathStat = stat()
        guard path.withCString({ stat($0, &pathStat) }) == 0 else { return false }
        return fileStat.st_ino == pathStat.st_ino && fileStat.st_dev == pathStat.st_dev
    }

    func cancel() {
        source?.cancel()
        source = nil
        fd = -1
    }

    deinit {
        cancel()
    }
}
