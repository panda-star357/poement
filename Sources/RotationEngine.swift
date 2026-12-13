import AppKit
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

    // Interaction & temporary pin pause states
    private(set) var isHoverPaused: Bool = false
    private(set) var isScrollPaused: Bool = false
    private(set) var isReaderOpen: Bool = false

    private var hoverResumeWork: DispatchWorkItem?
    private var scrollResumeWork: DispatchWorkItem?
    private var pinExpireTimer: Timer?
    private var rotationTimer: Timer?

    private var dirFD: CInt = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var lastPubMod: Date?
    private var lastPrivMod: Date?
    private let maxSessionHistory = 100
    private let maxRecentDedup = 300
    private let persistChanges: Bool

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
        settings.paused || isHoverPaused || isScrollPaused || isReaderOpen || isPinnedActive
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

    init(settings: AppSettings, libraryDir: URL = LibraryStore.resolveLibraryDirectory(), persistChanges: Bool = true) {
        self.libraryDir = libraryDir
        self.settings = settings
        self.persistChanges = persistChanges
        self.favoritesRecord = persistChanges ? LibraryStore.loadFavoritesRecord() : FavoritesRecord()
        self.readingState = persistChanges ? LibraryStore.loadReadingState() : ReadingState()
        self.readKeySet = Set(readingState.readPoemKeys)
    }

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
        debounceWorkItem?.cancel()
        dirSource?.cancel()
        dirSource = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleWake(_ note: Notification) {
        handleSystemWake(now: Date())
    }

    func handleSystemWake(now: Date = Date()) {
        checkPinExpiration()
        guard !isEffectivelyPaused else { return }
        let elapsed = now.timeIntervalSince(lastChangedAt)
        if elapsed >= settings.intervalMinutes * 60.0 {
            next(isManual: false)
        }
        rescheduleTimer()
    }

    private func restoreInitialPoemOrAdvance() {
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

    func reloadLibraries(advanceIfNeeded: Bool = false) {
        libraryDir = LibraryStore.resolveLibraryDirectory()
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
            } catch {
                if !prevPrivate.isEmpty {
                    loadedPriv = prevPrivate
                    newWarnings.append(localized("my-poems.json 加载失败（已保留上次有效诗库）：%@", String(describing: error.localizedDescription)))
                } else {
                    newWarnings.append("my-poems.json：\(error.localizedDescription)")
                }
            }
        }

        publicPoems = loadedPub
        privatePoems = loadedPriv
        allPoems = loadedPub + loadedPriv
        poemsByKey = Dictionary(uniqueKeysWithValues: allPoems.map { ($0.key, $0) })
        _searchIndex = nil
        if settings.seasonalSelection {
            if persistChanges {
                seasonalIndex.rebuildAsync(poems: allPoems)
            } else {
                seasonalIndex.rebuildSync(poems: allPoems)
            }
        } else {
            seasonalIndex.clear()
        }
        warnings = newWarnings
        lastPubMod = fileModDate(pubURL)
        lastPrivMod = fileModDate(privURL)

        rebuildFavoriteKeys()
        onLibraryReloaded?()

        if let cur = currentPoem {
            let pool = filteredPool()
            if let updated = pool.first(where: { $0.key == cur.key }) {
                sessionHistory[sessionHistoryIndex] = updated
                onPoemChanged?(updated, warnings, false)
                return
            }
        }

        if advanceIfNeeded {
            next(isManual: false)
        } else if currentPoem != nil {
            onPoemChanged?(currentPoem, warnings, false)
        }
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

        if persistChanges {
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

    func filteredPool(for scope: PoemScope? = nil, authorOverride: String? = nil) -> [NormalizedPoem] {
        let targetScope = scope ?? settings.scope
        let scoped: [NormalizedPoem]
        switch targetScope {
        case .all:
            scoped = allPoems
        case .modernAndContemporary:
            scoped = allPoems.filter { $0.group == .modernChinese || $0.group == .privateModern }
        case .privateOnly:
            scoped = privatePoems
        case .classical:
            scoped = publicPoems.filter { $0.group == .classical }
        case .songCiMasters:
            scoped = publicPoems.filter { $0.isSongCiMaster }
        case .foreign:
            scoped = publicPoems.filter { $0.group == .foreign }
        case .favorites:
            scoped = allPoems.filter { favoriteKeys.contains($0.key) }
        case .author:
            let targetAuthor = authorOverride ?? settings.pinnedAuthor ?? ""
            scoped = targetAuthor.isEmpty ? allPoems : allPoems.filter { $0.author == targetAuthor }
        }
        let fMode = settings.foreignDisplayMode
        return scoped.filter {
            $0.hasReadableContent(readingMode: settings.readingMode, showTranslation: settings.showTranslation, foreignMode: fMode)
        }
    }

    func count(for scope: PoemScope) -> Int {
        filteredPool(for: scope).count
    }

    func recentPoems() -> [NormalizedPoem] {
        readingState.recentPoemKeys.reversed().compactMap { poemsByKey[$0] }
    }

    func unreadPoems() -> [NormalizedPoem] {
        allPoems.filter { !readKeySet.contains($0.key) }
    }

    func authorSummaryList() -> [(author: String, count: Int, readCount: Int)] {
        let grouped = Dictionary(grouping: allPoems, by: \.author)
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

    func next(isManual: Bool = true, recordMemory: Bool = true, at now: Date = Date()) {
        if isManual && isPinnedActive {
            clearPin(save: persistChanges)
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
        guard canGoPrevious else { return }
        if isPinnedActive {
            clearPin(save: persistChanges)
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
        if isPinnedActive && currentPoem?.key != poem.key {
            clearPin(save: persistChanges)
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
        guard persistChanges else { return }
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
            clearPin(save: persistChanges)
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
            clearPin(save: persistChanges)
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
            self.clearPin(save: self.persistChanges)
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

    // MARK: - Settings & Timer

    func updateOffsetsOnly(right: Double, top: Double) {
        settings.right = right
        settings.top = top
        settings = settings.clamped()
        if persistChanges {
            do {
                try LibraryStore.saveSettings(settings)
            } catch {
                NSLog("Poement saveSettings error: %@", error.localizedDescription)
            }
        }
    }

    func updateSettings(_ mutator: (inout AppSettings) -> Void, advanceIfOutOfScope: Bool = false) {
        let oldScope = settings.scope
        let oldAuthor = settings.pinnedAuthor
        let oldInterval = settings.intervalMinutes
        let oldPaused = settings.paused
        let oldPauseHover = settings.pauseOnHoverOrScroll
        let oldSeasonalSelection = settings.seasonalSelection

        mutator(&settings)
        settings = settings.clamped()

        if settings.seasonalSelection != oldSeasonalSelection {
            if settings.seasonalSelection {
                if persistChanges {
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

        if persistChanges {
            do {
                try LibraryStore.saveSettings(settings)
            } catch {
                onSaveError?(localized("设置保存失败：%@", String(describing: error.localizedDescription)))
            }
        }

        if settings.intervalMinutes != oldInterval || settings.paused != oldPaused {
            rescheduleTimer()
        }

        let scopeChanged = (settings.scope != oldScope) || (settings.scope == .author && settings.pinnedAuthor != oldAuthor)
        if advanceIfOutOfScope || scopeChanged {
            let pool = filteredPool()
            if let cur = currentPoem, pool.contains(where: { $0.key == cur.key }), !scopeChanged {
                onPoemChanged?(cur, warnings, false)
            } else {
                sessionHistory.removeAll()
                sessionHistoryIndex = -1
                next(isManual: true)
            }
        } else {
            onPoemChanged?(currentPoem, warnings, false)
        }
    }

    func rescheduleTimer() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard !isEffectivelyPaused else { return }
        let interval = max(30.0, settings.intervalMinutes * 60.0)
        rotationTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.next(isManual: false)
        }
        rotationTimer?.tolerance = min(5.0, interval * 0.05)
    }

    // MARK: - Directory Watcher

    private func startWatchingLibraryDirectory() {
        dirFD = open(libraryDir.path, O_EVTONLY)
        guard dirFD >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: dirFD,
            eventMask: [.write, .rename, .delete, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleFileCheck()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.dirFD, fd >= 0 {
                close(fd)
                self?.dirFD = -1
            }
        }
        source.resume()
        dirSource = source
    }

    private func scheduleFileCheck() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let pubMod = self.fileModDate(self.libraryDir.appendingPathComponent("public-poems.json"))
            let privMod = self.fileModDate(self.libraryDir.appendingPathComponent("my-poems.json"))
            if pubMod != self.lastPubMod || privMod != self.lastPrivMod {
                self.reloadLibraries(advanceIfNeeded: false)
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func fileModDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}
