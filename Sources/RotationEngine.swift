import AppKit
import Foundation

final class RotationEngine {
    private(set) var libraryDir: URL
    private(set) var publicPoems: [NormalizedPoem] = []
    private(set) var privatePoems: [NormalizedPoem] = []
    private(set) var warnings: [String] = []

    var settings: AppSettings
    private(set) var favoritesRecord: FavoritesRecord
    private(set) var favoriteKeys: Set<String> = []

    private(set) var history: [NormalizedPoem] = []
    private(set) var historyIndex: Int = -1
    private(set) var lastChangedAt: Date = .distantPast

    var currentPoem: NormalizedPoem? {
        guard historyIndex >= 0 && historyIndex < history.count else { return nil }
        return history[historyIndex]
    }

    var canGoPrevious: Bool {
        historyIndex > 0
    }

    var onPoemChanged: ((NormalizedPoem?, [String]) -> Void)?

    private var timer: Timer?
    private var dirFD: CInt = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var lastPubMod: Date?
    private var lastPrivMod: Date?
    private let maxHistory = 100
    private let persistChanges: Bool

    init(settings: AppSettings, libraryDir: URL = LibraryStore.resolveLibraryDirectory(), persistChanges: Bool = true) {
        self.libraryDir = libraryDir
        self.settings = settings
        self.persistChanges = persistChanges
        self.favoritesRecord = LibraryStore.loadFavoritesRecord()
    }

    deinit {
        stop()
    }

    func start() {
        reloadLibraries(advanceIfNeeded: true)
        rescheduleTimer()
        startWatchingLibraryDirectory()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        debounceWorkItem?.cancel()
        dirSource?.cancel()
        dirSource = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleWake(_ note: Notification) {
        guard !settings.paused else { return }
        let elapsed = Date().timeIntervalSince(lastChangedAt)
        if elapsed >= settings.intervalMinutes * 60.0 {
            next()
        }
    }

    func reloadLibraries(advanceIfNeeded: Bool = false) {
        libraryDir = LibraryStore.resolveLibraryDirectory()
        var newWarnings: [String] = []
        var loadedPub: [NormalizedPoem] = []
        var loadedPriv: [NormalizedPoem] = []

        let pubURL = libraryDir.appendingPathComponent("public-poems.json")
        do {
            loadedPub = try LibraryStore.loadLibrary(from: pubURL, origin: .publicLib)
        } catch {
            newWarnings.append("public-poems.json：\(error.localizedDescription)")
        }

        let privURL = libraryDir.appendingPathComponent("my-poems.json")
        if FileManager.default.fileExists(atPath: privURL.path) {
            do {
                loadedPriv = try LibraryStore.loadLibrary(from: privURL, origin: .privateLib)
            } catch {
                newWarnings.append("my-poems.json：\(error.localizedDescription)")
            }
        }

        publicPoems = loadedPub
        privatePoems = loadedPriv
        warnings = newWarnings
        lastPubMod = fileModDate(pubURL)
        lastPrivMod = fileModDate(privURL)

        rebuildFavoriteKeys()

        if let cur = currentPoem {
            let pool = filteredPool()
            if let updated = pool.first(where: { $0.key == cur.key }) {
                history[historyIndex] = updated
                onPoemChanged?(updated, warnings)
                return
            }
        }

        if advanceIfNeeded || currentPoem == nil {
            next()
        } else {
            onPoemChanged?(currentPoem, warnings)
        }
    }

    private func rebuildFavoriteKeys() {
        var keys = Set<String>()
        let unfavorited = Set(favoritesRecord.unfavorited)
        for p in publicPoems where p.defaultFavorite && !unfavorited.contains(p.key) {
            keys.insert(p.key)
        }
        for p in privatePoems where p.defaultFavorite && !unfavorited.contains(p.key) {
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

    func toggleFavoriteCurrent() -> Bool {
        guard let poem = currentPoem else { return false }
        let nowFav: Bool
        if favoriteKeys.contains(poem.key) {
            favoriteKeys.remove(poem.key)
            favoritesRecord.favorited.removeAll { $0 == poem.key }
            if poem.defaultFavorite && !favoritesRecord.unfavorited.contains(poem.key) {
                favoritesRecord.unfavorited.append(poem.key)
            }
            nowFav = false
        } else {
            favoriteKeys.insert(poem.key)
            favoritesRecord.unfavorited.removeAll { $0 == poem.key }
            if !favoritesRecord.favorited.contains(poem.key) {
                favoritesRecord.favorited.append(poem.key)
            }
            nowFav = true
        }
        if persistChanges {
            LibraryStore.saveFavoritesRecord(favoritesRecord)
        }
        if settings.scope == .favorites && !nowFav {
            next()
        } else {
            onPoemChanged?(currentPoem, warnings)
        }
        return nowFav
    }

    func filteredPool(for scope: PoemScope? = nil) -> [NormalizedPoem] {
        let targetScope = scope ?? settings.scope
        let combined = publicPoems + privatePoems
        let scoped: [NormalizedPoem]
        switch targetScope {
        case .all:
            scoped = combined
        case .modernAndContemporary:
            scoped = combined.filter { $0.group == .modernChinese || $0.group == .privateModern }
        case .privateOnly:
            scoped = privatePoems
        case .classical:
            scoped = publicPoems.filter { $0.group == .classical }
        case .songCiMasters:
            scoped = publicPoems.filter { $0.isSongCiMaster }
        case .foreign:
            scoped = publicPoems.filter { $0.group == .foreign }
        case .favorites:
            scoped = combined.filter { favoriteKeys.contains($0.key) }
        }
        return scoped.filter {
            $0.hasReadableContent(readingMode: settings.readingMode, showTranslation: settings.showTranslation)
        }
    }

    func count(for scope: PoemScope) -> Int {
        filteredPool(for: scope).count
    }

    func pickNextPoem(excludingKey: String?) -> NormalizedPoem? {
        let pool = filteredPool()
        guard !pool.isEmpty else { return nil }
        let choices = pool.count > 1 && excludingKey != nil ? pool.filter { $0.key != excludingKey } : pool
        var candidates = choices

        if settings.balanceCategories {
            let grouped = Dictionary(grouping: choices, by: \.group)
            if let pickedGroup = grouped.keys.randomElement(), let groupPoems = grouped[pickedGroup] {
                candidates = groupPoems
            }
        }

        if settings.balanceAuthors {
            let byAuthor = Dictionary(grouping: candidates, by: \.author)
            if let pickedAuthor = byAuthor.keys.randomElement(), let authorPoems = byAuthor[pickedAuthor] {
                candidates = authorPoems
            }
        }

        return candidates.randomElement()
    }

    func next() {
        if historyIndex + 1 < history.count {
            let poolKeys = Set(filteredPool().map(\.key))
            if poolKeys.contains(history[historyIndex + 1].key) {
                historyIndex += 1
                lastChangedAt = Date()
                onPoemChanged?(currentPoem, warnings)
                return
            }
        }

        guard let picked = pickNextPoem(excludingKey: currentPoem?.key) else {
            history = []
            historyIndex = -1
            onPoemChanged?(nil, warnings)
            return
        }

        if historyIndex + 1 < history.count {
            history.removeSubrange((historyIndex + 1)..<history.count)
        }
        history.append(picked)
        if history.count > maxHistory {
            history.removeFirst(history.count - maxHistory)
        }
        historyIndex = history.count - 1
        lastChangedAt = Date()
        onPoemChanged?(picked, warnings)
    }

    func previous() {
        guard canGoPrevious else { return }
        historyIndex -= 1
        lastChangedAt = Date()
        onPoemChanged?(currentPoem, warnings)
    }

    func showSpecificPoem(_ poem: NormalizedPoem) {
        if historyIndex + 1 < history.count {
            history.removeSubrange((historyIndex + 1)..<history.count)
        }
        history.append(poem)
        if history.count > maxHistory {
            history.removeFirst(history.count - maxHistory)
        }
        historyIndex = history.count - 1
        lastChangedAt = Date()
        onPoemChanged?(poem, warnings)
    }

    func updateSettings(_ mutator: (inout AppSettings) -> Void, advanceIfOutOfScope: Bool = false) {
        let oldScope = settings.scope
        let oldInterval = settings.intervalMinutes
        let oldPaused = settings.paused
        mutator(&settings)
        settings = settings.clamped()
        if persistChanges {
            LibraryStore.saveSettings(settings)
        }

        if settings.intervalMinutes != oldInterval || settings.paused != oldPaused {
            rescheduleTimer()
        }

        if advanceIfOutOfScope || settings.scope != oldScope {
            let pool = filteredPool()
            if let cur = currentPoem, pool.contains(where: { $0.key == cur.key }), settings.scope == oldScope {
                onPoemChanged?(cur, warnings)
            } else {
                history.removeAll()
                historyIndex = -1
                next()
            }
        } else {
            onPoemChanged?(currentPoem, warnings)
        }
    }

    func rescheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard !settings.paused else { return }
        let interval = max(30.0, settings.intervalMinutes * 60.0)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.next()
        }
        timer?.tolerance = min(5.0, interval * 0.05)
    }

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
