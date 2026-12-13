import AppKit
import Foundation

struct ParallelLine: Codable, Equatable {
    let zh: String
    let en: String
    let stanzaStart: Bool?

    var isStanzaStart: Bool { stanzaStart == true }
}

struct RawPoem: Codable {
    let id: String?
    let title: String?
    let author: String?
    let era: String?
    let text: String?
    let language: String?
    let category: String?
    let titleZh: String?
    let authorZh: String?
    let translation: String?
    let parallelLines: [ParallelLine]?
    let tags: [String]?
    let favorite: Bool?
    let source: String?
    let rights: String?
}

enum PoemOrigin: String, Codable {
    case publicLib = "public"
    case privateLib = "private"
}

enum PoemGroup: String, CaseIterable {
    case classical
    case modernChinese = "modern-chinese"
    case foreign
    case privateModern = "private"
}

enum VisualTheme: String, Codable, CaseIterable {
    case transparent
    case frostedGlass
    case warmPaper

    var displayName: String {
        switch self {
        case .transparent: return localized("无框浮墨（纯透明）")
        case .frostedGlass: return localized("轻雾磨砂（玻璃卡片）")
        case .warmPaper: return localized("素笺宣纸（米黄纸卡）")
        }
    }
}

enum FontStyle: String, Codable, CaseIterable {
    case songti
    case kaiti
    case pingfang

    var displayName: String {
        switch self {
        case .songti: return localized("宋体书卷")
        case .kaiti: return localized("楷体雅韵")
        case .pingfang: return localized("苹方极简")
        }
    }
}

enum PoemScope: String, Codable, CaseIterable {
    case all
    case modernAndContemporary
    case privateOnly
    case classical
    case songCiMasters
    case foreign
    case favorites

    var displayName: String {
        switch self {
        case .all: return localized("全部混排")
        case .modernAndContemporary: return localized("现当代诗（全部）")
        case .privateOnly: return localized("私人现当代库")
        case .classical: return localized("古典诗词（全部）")
        case .songCiMasters: return localized("宋词六大家（苏/秦/贺/周/姜/黄）")
        case .foreign: return localized("外国诗")
        case .favorites: return localized("仅看收藏")
        }
    }
}

struct NormalizedPoem {
    let key: String
    let id: String
    let origin: PoemOrigin
    let group: PoemGroup
    let language: String
    let title: String
    let author: String
    let titleZh: String?
    let authorZh: String?
    let era: String
    let text: String
    let translation: String
    let parallelLines: [ParallelLine]?
    let tags: [String]
    let defaultFavorite: Bool
    let source: String?

    private static let songCiMastersSet: Set<String> = [
        "秦观", "苏轼", "贺铸", "周邦彦", "姜夔", "黄庭坚"
    ]

    var isSongCiMaster: Bool {
        Self.songCiMastersSet.contains(author) && group == .classical
    }

    var sealCharacter: String {
        switch group {
        case .classical:
            if tags.contains("宋词") || tags.contains("宋词选") || tags.contains("全宋词") || isSongCiMaster {
                return "词"
            }
            return "诗"
        case .modernChinese, .privateModern:
            return "新"
        case .foreign:
            return "译"
        }
    }

    func localizedTitle(readingMode: String) -> String {
        if readingMode != "original", let zh = titleZh?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
            return zh
        }
        return title
    }

    func localizedAuthor(readingMode: String) -> String {
        if readingMode != "original", let zh = authorZh?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
            return zh
        }
        return author
    }

    func hasReadableContent(readingMode: String, showTranslation: Bool) -> Bool {
        if readingMode == "original" || !showTranslation {
            return true
        }
        if language == "zh" || language == "en" {
            return true
        }
        return !translation.isEmpty
    }

    func effectiveParallelPairs(readingMode: String, showTranslation: Bool) -> [ParallelLine]? {
        guard readingMode != "original", showTranslation, language == "en",
              let pairs = parallelLines, !pairs.isEmpty else {
            return nil
        }
        return pairs
    }

    func displayWidth(baseWidth: Double, fontSize: Double, autoWidth: Bool) -> CGFloat {
        guard autoWidth, language == "zh" else {
            return CGFloat(baseWidth)
        }
        let lines = text.components(separatedBy: CharacterSet.newlines)
        var longest = 0.0
        for line in lines {
            var units = 0.0
            for scalar in line.unicodeScalars {
                units += scalar.value <= 0x7F ? 0.65 : 1.0
            }
            if units > longest {
                longest = units
            }
        }
        let computed = ceil(longest * fontSize + fontSize)
        return CGFloat(max(baseWidth, min(560.0, computed)))
    }

    func copyableText(readingMode: String, showTranslation: Bool) -> String {
        let t = localizedTitle(readingMode: readingMode)
        let a = localizedAuthor(readingMode: readingMode)
        let header = era.isEmpty ? "\(t)\n\(a)" : "\(t)\n\(a) · \(era)"
        if let pairs = effectiveParallelPairs(readingMode: readingMode, showTranslation: showTranslation) {
            let body = pairs.map { "\($0.zh)\n\($0.en)" }.joined(separator: "\n\n")
            return "\(header)\n\n\(body)"
        }
        if readingMode != "original", showTranslation, language != "zh", !translation.isEmpty {
            if language == "en" {
                return "\(header)\n\n\(translation)\n\n\(text)"
            }
            return "\(header)\n\n\(translation)"
        }
        return "\(header)\n\n\(text)"
    }
}

struct AppSettings: Codable {
    var intervalMinutes: Double = 5.0
    var paused: Bool = false
    var scope: PoemScope = .all
    var visualTheme: VisualTheme = .transparent
    var fontStyle: FontStyle = .songti
    var right: Double = 48.0
    var top: Double = 120.0
    var width: Double = 320.0
    var fontSize: Double = 18.0
    var titleFontSize: Double = 20.0
    var autoWidth: Bool = true
    var textColorHex: String = "#fffdf7"
    var showTranslation: Bool = true
    var readingMode: String = "zh-first"
    var balanceCategories: Bool = true
    var balanceAuthors: Bool = true
    var showHoverControls: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        intervalMinutes = try c.decodeIfPresent(Double.self, forKey: .intervalMinutes) ?? 5.0
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        scope = try c.decodeIfPresent(PoemScope.self, forKey: .scope) ?? .all
        visualTheme = try c.decodeIfPresent(VisualTheme.self, forKey: .visualTheme) ?? .transparent
        fontStyle = try c.decodeIfPresent(FontStyle.self, forKey: .fontStyle) ?? .songti
        right = try c.decodeIfPresent(Double.self, forKey: .right) ?? 48.0
        top = try c.decodeIfPresent(Double.self, forKey: .top) ?? 120.0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 320.0
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 18.0
        titleFontSize = try c.decodeIfPresent(Double.self, forKey: .titleFontSize) ?? 20.0
        autoWidth = try c.decodeIfPresent(Bool.self, forKey: .autoWidth) ?? true
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex) ?? "#fffdf7"
        showTranslation = try c.decodeIfPresent(Bool.self, forKey: .showTranslation) ?? true
        readingMode = try c.decodeIfPresent(String.self, forKey: .readingMode) ?? "zh-first"
        balanceCategories = try c.decodeIfPresent(Bool.self, forKey: .balanceCategories) ?? true
        balanceAuthors = try c.decodeIfPresent(Bool.self, forKey: .balanceAuthors) ?? true
        showHoverControls = try c.decodeIfPresent(Bool.self, forKey: .showHoverControls) ?? true
    }

    func clamped() -> AppSettings {
        var copy = self
        copy.intervalMinutes = min(525600.0, max(0.5, intervalMinutes.isFinite ? intervalMinutes : 5.0))
        copy.right = min(2000.0, max(0.0, right.isFinite ? right : 48.0))
        copy.top = min(2000.0, max(0.0, top.isFinite ? top : 120.0))
        copy.width = min(800.0, max(180.0, width.isFinite ? width : 320.0))
        copy.fontSize = min(40.0, max(12.0, fontSize.isFinite ? fontSize : 18.0))
        copy.titleFontSize = min(44.0, max(14.0, titleFontSize.isFinite ? titleFontSize : 20.0))
        if copy.readingMode != "original" {
            copy.readingMode = "zh-first"
        }
        if !Self.isValidHex(copy.textColorHex) {
            copy.textColorHex = "#fffdf7"
        }
        return copy
    }

    static func isValidHex(_ s: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.first == "#" else { return false }
        return trimmed.dropFirst().allSatisfy { $0.isHexDigit }
    }

    var textColor: NSColor {
        NSColor(hex: textColorHex) ?? NSColor(calibratedRed: 1, green: 0.992, blue: 0.969, alpha: 1)
    }
}

private struct LegacyUbersichtConfig: Decodable {
    let intervalMinutes: Double?
    let mode: String?
    let right: Double?
    let top: Double?
    let width: Double?
    let fontSize: Double?
    let autoWidth: Bool?
    let textColor: String?
    let showTranslation: Bool?
    let readingMode: String?
    let balanceCategories: Bool?
    let balanceAuthors: Bool?
}

struct FavoritesRecord: Codable {
    var favorited: [String] = []
    var unfavorited: [String] = []
}

enum LibraryError: LocalizedError {
    case invalidArray(String)
    case missingFields(String, Int)
    case duplicateID(String, String)
    case invalidParallelLines(String, Int)
    case parallelMismatch(String, Int)

    var errorDescription: String? {
        switch self {
        case .invalidArray(let name):
            return localized("%@ 必须是 JSON 数组", String(describing: name))
        case .missingFields(let name, let idx):
            return localized("%@ 第 %@ 条缺少有效的 title、author 或 text", String(describing: name), String(describing: idx))
        case .duplicateID(let name, let id):
            return localized("%@ 存在重复 id：%@", String(describing: name), String(describing: id))
        case .invalidParallelLines(let name, let idx):
            return localized("%@ 第 %@ 条的 parallelLines 无效", String(describing: name), String(describing: idx))
        case .parallelMismatch(let name, let idx):
            return localized("%@ 第 %@ 条的逐行对照与原文或译文不一致", String(describing: name), String(describing: idx))
        }
    }
}

final class LibraryStore {
    static var libraryDirectoryOverride: URL?

    static let defaultUbersichtLib = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/Übersicht/widgets/poetry-desktop/lib", isDirectory: true)

    static let appSupportDir = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/PianKeShi", isDirectory: true)

    static var settingsURL: URL { appSupportDir.appendingPathComponent("settings.json") }
    static var favoritesURL: URL { appSupportDir.appendingPathComponent("favorites.json") }

    static func bundledLibraryDirectory() -> URL? {
        guard let resURL = Bundle.main.resourceURL else { return nil }
        let dir = resURL.appendingPathComponent("DefaultLibrary", isDirectory: true)
        let pub = dir.appendingPathComponent("public-poems.json")
        return FileManager.default.fileExists(atPath: pub.path) ? dir : nil
    }

    static func bootstrapLibraryIfNeeded() {
        guard libraryDirectoryOverride == nil else { return }
        let fm = FileManager.default
        let ownPublic = appSupportDir.appendingPathComponent("public-poems.json")
        if fm.fileExists(atPath: ownPublic.path) {
            return
        }
        let legacyPublic = defaultUbersichtLib.appendingPathComponent("public-poems.json")
        if fm.fileExists(atPath: legacyPublic.path) {
            return
        }
        guard let bundledDir = bundledLibraryDirectory() else { return }
        do {
            try fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            let bundledPublic = bundledDir.appendingPathComponent("public-poems.json")
            try fm.copyItem(at: bundledPublic, to: ownPublic)

            let bundledNotices = bundledDir.appendingPathComponent("THIRD-PARTY-NOTICES.txt")
            let ownNotices = appSupportDir.appendingPathComponent("THIRD-PARTY-NOTICES.txt")
            if fm.fileExists(atPath: bundledNotices.path), !fm.fileExists(atPath: ownNotices.path) {
                try? fm.copyItem(at: bundledNotices, to: ownNotices)
            }

            let ownPrivate = appSupportDir.appendingPathComponent("my-poems.json")
            if !fm.fileExists(atPath: ownPrivate.path) {
                try "[]\n".data(using: .utf8)?.write(to: ownPrivate, options: .atomic)
            }
        } catch {
            NSLog("Poement bootstrapLibraryIfNeeded error: %@", error.localizedDescription)
        }
    }

    static func resolveLibraryDirectory() -> URL {
        if let override = libraryDirectoryOverride {
            return override
        }
        let fm = FileManager.default
        let ownPublic = appSupportDir.appendingPathComponent("public-poems.json")
        if fm.fileExists(atPath: ownPublic.path) {
            return appSupportDir
        }
        let legacyPublic = defaultUbersichtLib.appendingPathComponent("public-poems.json")
        if fm.fileExists(atPath: legacyPublic.path) {
            return defaultUbersichtLib
        }
        if let bundled = bundledLibraryDirectory() {
            return bundled
        }
        return appSupportDir
    }

    static func loadSettings(seedOnly: Bool = false) -> AppSettings {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? decoder.decode(AppSettings.self, from: data) {
            return decoded.clamped()
        }

        var seeded = AppSettings()
        let legacyURL = defaultUbersichtLib.appendingPathComponent("config.json")
        if let data = try? Data(contentsOf: legacyURL),
           let legacy = try? decoder.decode(LegacyUbersichtConfig.self, from: data) {
            if let v = legacy.intervalMinutes { seeded.intervalMinutes = v }
            if let v = legacy.right { seeded.right = v }
            if let v = legacy.top { seeded.top = v }
            if let v = legacy.width { seeded.width = v }
            if let v = legacy.fontSize { seeded.fontSize = v }
            if let v = legacy.autoWidth { seeded.autoWidth = v }
            if let v = legacy.textColor { seeded.textColorHex = v }
            if let v = legacy.showTranslation { seeded.showTranslation = v }
            if let v = legacy.readingMode { seeded.readingMode = v }
            if let v = legacy.balanceCategories { seeded.balanceCategories = v }
            if let v = legacy.balanceAuthors { seeded.balanceAuthors = v }
            if let mode = legacy.mode {
                switch mode {
                case "private": seeded.scope = .privateOnly
                case "favorites": seeded.scope = .favorites
                default: seeded.scope = .all
                }
            }
        }
        let final = seeded.clamped()
        if !seedOnly {
            saveSettings(final)
        }
        return final
    }

    static func saveSettings(_ settings: AppSettings) {
        do {
            try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings.clamped())
            try atomicWrite(data: data, to: settingsURL)
        } catch {
            NSLog("Poement saveSettings error: %@", error.localizedDescription)
        }
    }

    static func loadFavoritesRecord() -> FavoritesRecord {
        if let data = try? Data(contentsOf: favoritesURL),
           let record = try? JSONDecoder().decode(FavoritesRecord.self, from: data) {
            return record
        }
        return FavoritesRecord()
    }

    static func saveFavoritesRecord(_ record: FavoritesRecord) {
        do {
            try FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(record)
            try atomicWrite(data: data, to: favoritesURL)
        } catch {
            NSLog("Poement saveFavoritesRecord error: %@", error.localizedDescription)
        }
    }

    static func loadLibrary(from url: URL, origin: PoemOrigin) throws -> [NormalizedPoem] {
        let data = try Data(contentsOf: url)
        let rawList: [RawPoem]
        do {
            rawList = try JSONDecoder().decode([RawPoem].self, from: data)
        } catch {
            throw LibraryError.invalidArray(url.lastPathComponent)
        }
        return try normalize(rawList: rawList, fileName: url.lastPathComponent, origin: origin)
    }

    static func normalize(rawList: [RawPoem], fileName: String, origin: PoemOrigin) throws -> [NormalizedPoem] {
        var seenIDs = Set<String>()
        var output: [NormalizedPoem] = []
        output.reserveCapacity(rawList.count)

        for (index, raw) in rawList.enumerated() {
            let title = raw.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let author = raw.author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let text = raw.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty, !author.isEmpty, !text.isEmpty else {
                throw LibraryError.missingFields(fileName, index + 1)
            }

            let rawID = raw.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let id = rawID.isEmpty ? String(index) : rawID
            if !seenIDs.insert(id).inserted {
                throw LibraryError.duplicateID(fileName, id)
            }

            let translation = raw.translation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var normalizedPairs: [ParallelLine]? = nil
            if let pairs = raw.parallelLines {
                guard !pairs.isEmpty else {
                    throw LibraryError.invalidParallelLines(fileName, index + 1)
                }
                var cleaned: [ParallelLine] = []
                cleaned.reserveCapacity(pairs.count)
                for p in pairs {
                    let zh = p.zh.trimmingCharacters(in: .whitespacesAndNewlines)
                    let en = p.en.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !zh.isEmpty, !en.isEmpty else {
                        throw LibraryError.invalidParallelLines(fileName, index + 1)
                    }
                    cleaned.append(ParallelLine(zh: zh, en: en, stanzaStart: p.stanzaStart == true ? true : nil))
                }
                let enJoined = nonEmptyTrimmedLines(text).joined(separator: "\n")
                let zhJoined = nonEmptyTrimmedLines(translation).joined(separator: "\n")
                if enJoined != cleaned.map(\.en).joined(separator: "\n") ||
                    zhJoined != cleaned.map(\.zh).joined(separator: "\n") {
                    throw LibraryError.parallelMismatch(fileName, index + 1)
                }
                normalizedPairs = cleaned
            }

            let lang = detectLanguage(explicit: raw.language, text: text)
            let group: PoemGroup
            if origin == .privateLib {
                group = .privateModern
            } else if let cat = raw.category, let parsed = PoemGroup(rawValue: cat) {
                group = parsed
            } else {
                group = (lang == "zh") ? .classical : .foreign
            }

            output.append(NormalizedPoem(
                key: "\(origin.rawValue):\(id)",
                id: id,
                origin: origin,
                group: group,
                language: lang,
                title: title,
                author: author,
                titleZh: raw.titleZh,
                authorZh: raw.authorZh,
                era: raw.era?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                text: text,
                translation: translation,
                parallelLines: normalizedPairs,
                tags: raw.tags ?? [],
                defaultFavorite: raw.favorite == true,
                source: raw.source
            ))
        }
        return output
    }

    static func appendPrivatePoem(title: String, author: String, era: String, text: String, in libraryDir: URL) throws -> NormalizedPoem {
        let myURL = libraryDir.appendingPathComponent("my-poems.json")
        var array: [[String: Any]] = []
        if FileManager.default.fileExists(atPath: myURL.path) {
            let data = try Data(contentsOf: myURL)
            if let existing = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                array = existing
            }
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEra = era.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let id = "my-user-\(UUID().uuidString.prefix(8).lowercased())"

        let newObj: [String: Any] = [
            "id": id,
            "title": cleanTitle,
            "author": cleanAuthor,
            "era": cleanEra.isEmpty ? "当代" : cleanEra,
            "language": "zh",
            "category": "contemporary",
            "text": cleanText,
            "tags": ["中国", "现当代诗", cleanAuthor],
            "favorite": false,
            "rights": "仅限本机个人欣赏收藏，勿公开分发。"
        ]
        array.append(newObj)

        let outData = try JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try atomicWrite(data: outData, to: myURL)

        let normalized = try normalize(
            rawList: [RawPoem(
                id: id, title: cleanTitle, author: cleanAuthor,
                era: cleanEra.isEmpty ? "当代" : cleanEra, text: cleanText,
                language: "zh", category: "contemporary",
                titleZh: nil, authorZh: nil, translation: nil,
                parallelLines: nil, tags: ["中国", "现当代诗", cleanAuthor],
                favorite: false, source: nil, rights: nil
            )],
            fileName: "my-poems.json",
            origin: .privateLib
        )
        return normalized[0]
    }

    static func atomicWrite(data: Data, to url: URL) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp.\(ProcessInfo.processInfo.processIdentifier)")
        try data.write(to: tmp, options: .atomic)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp, backupItemName: nil, options: [])
    }

    private static func nonEmptyTrimmedLines(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func detectLanguage(explicit: String?, text: String) -> String {
        if let exp = explicit?.trimmingCharacters(in: .whitespacesAndNewlines),
           exp.range(of: "^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]+)*$", options: .regularExpression) != nil {
            return exp.lowercased().components(separatedBy: "-").first ?? "zh"
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x30FF).contains(v) { return "ja" }
            if (0xAC00...0xD7AF).contains(v) { return "ko" }
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) { return "zh" }
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) { return "en" }
        }
        return "und"
    }
}

extension NSColor {
    convenience init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.first == "#" else { return nil }
        guard let value = UInt32(trimmed.dropFirst(), radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    var luminance: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        return (c.redComponent * 255.0 * 0.2126) + (c.greenComponent * 255.0 * 0.7152) + (c.blueComponent * 255.0 * 0.0722)
    }
}
