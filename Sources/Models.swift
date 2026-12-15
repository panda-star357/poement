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
    let translationCredit: String?
    let translationSource: String?
    let sourceCollection: String?
    let sourceNumber: Int?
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

    var displayName: String {
        switch self {
        case .classical: return localized("古典诗词")
        case .modernChinese: return localized("近现代公版")
        case .foreign: return localized("外国诗歌")
        case .privateModern: return localized("私人现当代")
        }
    }
}

enum VisualTheme: String, Codable, CaseIterable {
    case transparent
    case frostedGlass
    case warmPaper
    case moonWhite
    case celadon
    case nightInk

    var displayName: String {
        switch self {
        case .transparent: return localized("无框浮墨（纯透明）")
        case .frostedGlass: return localized("轻雾磨砂（玻璃卡片）")
        case .warmPaper: return localized("素笺宣纸（米黄纸卡）")
        case .moonWhite: return localized("月白（素雅浅灰）")
        case .celadon: return localized("青瓷（温润淡青）")
        case .nightInk: return localized("夜墨（沉静深色）")
        }
    }

    var isDarkTheme: Bool {
        self == .nightInk
    }
}

enum ClassicalLayoutMode: String, Codable, CaseIterable {
    case left
    case centered
    case vertical

    var displayName: String {
        switch self {
        case .left: return localized("横排 · 左对齐")
        case .centered: return localized("横排 · 居中（词左对齐）")
        case .vertical: return localized("竖排 · 传统（五七言）")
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

enum ForeignDisplayMode: String, Codable, CaseIterable {
    case bilingual
    case zhOnly
    case originalOnly

    var displayName: String {
        switch self {
        case .bilingual: return localized("逐行双语（中英对照）")
        case .zhOnly: return localized("仅显示中文译文")
        case .originalOnly: return localized("仅显示外文原文")
        }
    }
}

enum LongPoemMode: String, Codable, CaseIterable {
    case excerpt
    case scroll

    var displayName: String {
        switch self {
        case .excerpt: return localized("桌面节选（可展开全文）")
        case .scroll: return localized("桌面直接滚动")
        }
    }
}

enum CategoryWeightMode: String, Codable, CaseIterable {
    case equal
    case recommended
    case custom

    var displayName: String {
        switch self {
        case .equal: return localized("四类均衡（原模式）")
        case .recommended: return localized("推荐比例（现当代40 · 古典30 · 近代15 · 外国15）")
        case .custom: return localized("自定义比例")
        }
    }
}

struct CategoryWeights: Codable, Equatable {
    var classical: Double = 30.0
    var modernChinese: Double = 15.0
    var privateModern: Double = 40.0
    var foreign: Double = 15.0

    func weight(for group: PoemGroup) -> Double {
        let raw: Double
        switch group {
        case .classical: raw = classical
        case .modernChinese: raw = modernChinese
        case .privateModern: raw = privateModern
        case .foreign: raw = foreign
        }
        return raw.isFinite ? max(0.0, raw) : 0.0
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
    case author

    static var menuCases: [PoemScope] {
        [.all, .modernAndContemporary, .privateOnly, .classical, .songCiMasters, .foreign, .favorites]
    }

    var displayName: String {
        switch self {
        case .all: return localized("全部混排")
        case .modernAndContemporary: return localized("现当代诗（全部）")
        case .privateOnly: return localized("私人现当代库")
        case .classical: return localized("古典诗词（全部）")
        case .songCiMasters: return localized("宋词六大家（苏/秦/贺/周/姜/黄）")
        case .foreign: return localized("外国诗")
        case .favorites: return localized("仅看收藏")
        case .author: return localized("仅轮播指定作者")
        }
    }
}

struct DisplayTitleParts {
    let mainTitle: String
    let subtitle: String?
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
    let translationCredit: String?
    let translationSource: String?
    let sourceCollection: String?
    let sourceNumber: Int?
    var customSealCharacter: String? = nil

    var isExcerptDisplay: Bool {
        key.hasPrefix("excerpt:")
    }

    private static let songCiMastersSet: Set<String> = [
        "秦观", "苏轼", "贺铸", "周邦彦", "姜夔", "黄庭坚"
    ]

    var isSongCiMaster: Bool {
        Self.songCiMastersSet.contains(author) && group == .classical
    }

    var isCi: Bool {
        guard group == .classical, !tags.contains("古诗") else { return false }
        return tags.contains("宋词") || tags.contains("宋词选") || tags.contains("全宋词") || tags.contains("词")
    }

    static func isEditorialNoteMarker(_ trimmedLine: String) -> Bool {
        switch trimmedLine {
        case "【注释】", "【注】", "【题解】", "【说明】", "【按】":
            return true
        default:
            return trimmedLine.hasPrefix("注释：") || trimmedLine.hasPrefix("注：")
        }
    }

    private static let versePunctuationSet = CharacterSet(charactersIn: "，。！？、；：（）《》“”‘’[]【】〔〕「」『』,.!?;:-·・")

    private static func strippedVerseText(_ s: String) -> String {
        let strippedScalars = s.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) && !versePunctuationSet.contains(scalar)
        }
        return String(String.UnicodeScalarView(strippedScalars))
    }

    /// Regular classical verse (五言/七言绝句、律诗等齐言诗); excludes 宋词 and 杂言乐府.
    var isRegularClassicalVerse: Bool {
        guard group == .classical, !isCi else { return false }
        let lengths = text.components(separatedBy: CharacterSet.newlines)
            .map { Self.strippedVerseText($0).count }
            .filter { $0 > 0 }
        guard let minLen = lengths.min(), let maxLen = lengths.max() else { return false }
        return maxLen <= 9 && (maxLen - minLen) <= 2
    }

    /// Strict eligibility for native CoreText vertical layout: 5-char or 7-char quatrains (4 lines) and octaves (8 lines).
    var isVerticalEligible: Bool {
        guard group == .classical, !isCi, language == "zh" else { return false }
        let lines = text.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count == 4 || lines.count == 8 else { return false }
        let lengths = lines.map { Self.strippedVerseText($0).count }
        guard let firstLen = lengths.first, firstLen == 5 || firstLen == 7 else { return false }
        guard lengths.allSatisfy({ $0 == firstLen }) else { return false }
        let mainTitle = displayTitleParts(readingMode: "zh-first").mainTitle
        return mainTitle.count <= 12
    }

    func displayBodyText() -> String {
        let base = isCi ? CiStanzaSplitter.formattedText(for: self) : text
        guard group == .classical, base.contains("[") else { return base }
        return base.replacingOccurrences(
            of: #"\[([\p{Han}])\]"#,
            with: "$1",
            options: .regularExpression
        )
    }

    func shouldCenterBody(settings: AppSettings) -> Bool {
        (settings.classicalLayoutMode == .centered || settings.classicalLayoutMode == .vertical) && isRegularClassicalVerse
    }

    func shouldUseVerticalLayout(settings: AppSettings) -> Bool {
        settings.classicalLayoutMode == .vertical && isVerticalEligible
    }

    var sealCharacter: String {
        if let customSealCharacter, !customSealCharacter.isEmpty {
            return customSealCharacter
        }
        switch group {
        case .classical:
            return isCi ? "词" : "诗"
        case .modernChinese, .privateModern:
            return "新"
        case .foreign:
            return "译"
        }
    }

    func displayTitleParts(readingMode: String, foreignMode: ForeignDisplayMode = .bilingual) -> DisplayTitleParts {
        let locTitle = localizedTitle(readingMode: readingMode, foreignMode: foreignMode)
        guard isCi else {
            return DisplayTitleParts(mainTitle: locTitle, subtitle: nil)
        }
        let splitRange = locTitle.range(of: " · ") ?? locTitle.range(of: "·")
        guard let range = splitRange else {
            return DisplayTitleParts(mainTitle: locTitle, subtitle: nil)
        }
        let cipai = String(locTitle[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSub = String(locTitle[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cipai.isEmpty else {
            return DisplayTitleParts(mainTitle: locTitle, subtitle: nil)
        }
        guard !rawSub.isEmpty else {
            return DisplayTitleParts(mainTitle: cipai, subtitle: nil)
        }
        let firstLine = text.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        let strippedSub = Self.strippedVerseText(rawSub)
        let strippedFirst = Self.strippedVerseText(firstLine)
        if !strippedSub.isEmpty && !strippedFirst.isEmpty && strippedFirst.hasPrefix(strippedSub) {
            return DisplayTitleParts(mainTitle: cipai, subtitle: nil)
        }
        return DisplayTitleParts(mainTitle: cipai, subtitle: rawSub)
    }

    var nonEmptyLineCount: Int {
        text.components(separatedBy: CharacterSet.newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
    }

    func effectiveForeignMode(settings: AppSettings) -> ForeignDisplayMode {
        if settings.readingMode == "original" || !settings.showTranslation {
            return .originalOnly
        }
        return settings.foreignDisplayMode
    }

    func localizedTitle(readingMode: String, foreignMode: ForeignDisplayMode = .bilingual) -> String {
        if language != "zh", (readingMode == "original" || foreignMode == .originalOnly) {
            return title
        }
        if readingMode != "original", let zh = titleZh?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
            return zh
        }
        return title
    }

    func localizedAuthor(readingMode: String, foreignMode: ForeignDisplayMode = .bilingual) -> String {
        if language != "zh", (readingMode == "original" || foreignMode == .originalOnly) {
            return author
        }
        if readingMode != "original", let zh = authorZh?.trimmingCharacters(in: .whitespacesAndNewlines), !zh.isEmpty {
            return zh
        }
        return author
    }

    func hasReadableContent(readingMode: String, showTranslation: Bool, foreignMode: ForeignDisplayMode = .bilingual) -> Bool {
        if language == "zh" || readingMode == "original" || !showTranslation || foreignMode == .originalOnly {
            return true
        }
        if language == "en" {
            if foreignMode == .zhOnly {
                return !translation.isEmpty || !text.isEmpty
            }
            return true
        }
        return !translation.isEmpty
    }

    func effectiveParallelPairs(readingMode: String, showTranslation: Bool, foreignMode: ForeignDisplayMode = .bilingual) -> [ParallelLine]? {
        guard readingMode != "original", showTranslation, foreignMode == .bilingual, language == "en",
              let pairs = parallelLines, !pairs.isEmpty else {
            return nil
        }
        return pairs
    }

    func displayWidth(baseWidth: Double, fontSize: Double, titleFontSize: Double = 20.0, autoWidth: Bool) -> CGFloat {
        guard autoWidth, language == "zh" else {
            return CGFloat(baseWidth)
        }
        func textUnits(_ s: String) -> Double {
            var u = 0.0
            for scalar in s.unicodeScalars {
                u += scalar.value <= 0x7F ? 0.65 : 1.0
            }
            return u
        }
        let rawLines = text.components(separatedBy: CharacterSet.newlines)
        var verseLines: [String] = []
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.isEditorialNoteMarker(trimmed) {
                break
            }
            if !trimmed.isEmpty {
                verseLines.append(trimmed)
            }
        }
        let linesForWidth = verseLines.isEmpty ? rawLines : verseLines
        let longest = linesForWidth.map(textUnits).max() ?? 0.0
        if group == .classical {
            let titleParts = displayTitleParts(readingMode: "zh-first")
            let locAuthor = localizedAuthor(readingMode: "zh-first")
            let meta = era.isEmpty ? locAuthor : "\(locAuthor) · \(era)"
            let subtitleW = titleParts.subtitle.map { textUnits($0) * max(12.5, fontSize * 0.76) } ?? 0.0
            let headerW = ceil(max(textUnits(titleParts.mainTitle) * titleFontSize, subtitleW, textUnits(meta) * fontSize * 0.72) + 28.0)

            if isRegularClassicalVerse {
                let bodyW = ceil(longest * fontSize + fontSize * 1.8)
                let needed = max(bodyW, headerW)
                if needed < baseWidth {
                    return CGFloat(max(220.0, min(baseWidth, needed)))
                }
                return CGFloat(min(560.0, needed))
            }
            // Ci and irregular classical poems stay left-aligned at comfortable book-like widths
            let bodyW = ceil(longest * fontSize + fontSize * 0.8)
            let needed = max(bodyW, headerW)
            return CGFloat(max(baseWidth, min(460.0, needed)))
        }
        let computed = ceil(longest * fontSize + fontSize)
        return CGFloat(max(baseWidth, min(560.0, computed)))
    }

    func copyableText(readingMode: String, showTranslation: Bool, foreignMode: ForeignDisplayMode = .bilingual) -> String {
        let t = localizedTitle(readingMode: readingMode, foreignMode: foreignMode)
        let a = localizedAuthor(readingMode: readingMode, foreignMode: foreignMode)
        let header = era.isEmpty ? "\(t)\n\(a)" : "\(t)\n\(a) · \(era)"
        if let pairs = effectiveParallelPairs(readingMode: readingMode, showTranslation: showTranslation, foreignMode: foreignMode) {
            let body = pairs.map { "\($0.zh)\n\($0.en)" }.joined(separator: "\n\n")
            return "\(header)\n\n\(body)"
        }
        if language != "zh", readingMode != "original", showTranslation, foreignMode != .originalOnly, !translation.isEmpty {
            if foreignMode == .zhOnly || language != "en" {
                return "\(header)\n\n\(translation)"
            }
            return "\(header)\n\n\(translation)\n\n\(text)"
        }
        return "\(header)\n\n\(text)"
    }
}

struct SearchEntry {
    let poem: NormalizedPoem
    let titleLower: String
    let titleZhLower: String
    let authorLower: String
    let authorZhLower: String
    let eraLower: String
    let tagsLower: [String]

    init(poem: NormalizedPoem) {
        self.poem = poem
        self.titleLower = poem.title.lowercased()
        self.titleZhLower = (poem.titleZh ?? "").lowercased()
        self.authorLower = poem.author.lowercased()
        self.authorZhLower = (poem.authorZh ?? "").lowercased()
        self.eraLower = poem.era.lowercased()
        self.tagsLower = poem.tags.map { $0.lowercased() }
    }

    func matches(_ query: String, lowercased queryLower: String) -> Bool {
        if queryLower.isEmpty { return true }
        return titleLower.contains(queryLower)
            || titleZhLower.contains(queryLower)
            || authorLower.contains(queryLower)
            || authorZhLower.contains(queryLower)
            || eraLower.contains(queryLower)
            || tagsLower.contains { $0.contains(queryLower) }
            || poem.text.range(of: query, options: .caseInsensitive) != nil
            || (!poem.translation.isEmpty && poem.translation.range(of: query, options: .caseInsensitive) != nil)
    }
}

struct AppSettings: Codable {
    var intervalMinutes: Double = 5.0
    var paused: Bool = false
    var scope: PoemScope = .all
    var pinnedAuthor: String? = nil
    var visualTheme: VisualTheme = .transparent
    var importedFontName: String?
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
    var foreignDisplayMode: ForeignDisplayMode = .bilingual
    var classicalCentered: Bool = false
    var classicalLayoutMode: ClassicalLayoutMode = .left
    var minimalMode: Bool = false
    var seasonalSelection: Bool = true
    var followSystemAppearance: Bool = false
    var lightTheme: VisualTheme = .frostedGlass
    var darkTheme: VisualTheme = .nightInk
    var longPoemMode: LongPoemMode = .scroll
    var enableFadeTransition: Bool = true
    var pauseOnHoverOrScroll: Bool = true
    var balanceCategories: Bool = true
    var balanceAuthors: Bool = true
    var categoryWeightMode: CategoryWeightMode = .equal
    var categoryWeights: CategoryWeights = CategoryWeights()
    var useSqrtAuthorWeight: Bool = true
    var showHoverControls: Bool = true
    var revisitExcerptsEnabled: Bool = false

    func resolvedTheme(isSystemDark: Bool) -> VisualTheme {
        guard followSystemAppearance else { return visualTheme }
        return isSystemDark ? darkTheme : lightTheme
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        intervalMinutes = try c.decodeIfPresent(Double.self, forKey: .intervalMinutes) ?? 5.0
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        scope = try c.decodeIfPresent(PoemScope.self, forKey: .scope) ?? .all
        pinnedAuthor = try c.decodeIfPresent(String.self, forKey: .pinnedAuthor)
        visualTheme = try c.decodeIfPresent(VisualTheme.self, forKey: .visualTheme) ?? .transparent
        importedFontName = try c.decodeIfPresent(String.self, forKey: .importedFontName)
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

        if let fMode = try c.decodeIfPresent(ForeignDisplayMode.self, forKey: .foreignDisplayMode) {
            foreignDisplayMode = fMode
        } else if readingMode == "original" || !showTranslation {
            foreignDisplayMode = .originalOnly
        } else {
            foreignDisplayMode = .bilingual
        }

        let decodedCentered = try c.decodeIfPresent(Bool.self, forKey: .classicalCentered) ?? false
        classicalLayoutMode = try c.decodeIfPresent(ClassicalLayoutMode.self, forKey: .classicalLayoutMode)
            ?? (decodedCentered ? .centered : .left)
        classicalCentered = (classicalLayoutMode == .centered)
        minimalMode = try c.decodeIfPresent(Bool.self, forKey: .minimalMode) ?? false
        seasonalSelection = try c.decodeIfPresent(Bool.self, forKey: .seasonalSelection) ?? true
        followSystemAppearance = try c.decodeIfPresent(Bool.self, forKey: .followSystemAppearance) ?? false
        lightTheme = try c.decodeIfPresent(VisualTheme.self, forKey: .lightTheme) ?? .frostedGlass
        darkTheme = try c.decodeIfPresent(VisualTheme.self, forKey: .darkTheme) ?? .nightInk
        longPoemMode = try c.decodeIfPresent(LongPoemMode.self, forKey: .longPoemMode) ?? .scroll
        enableFadeTransition = try c.decodeIfPresent(Bool.self, forKey: .enableFadeTransition) ?? true
        pauseOnHoverOrScroll = try c.decodeIfPresent(Bool.self, forKey: .pauseOnHoverOrScroll) ?? true
        balanceCategories = try c.decodeIfPresent(Bool.self, forKey: .balanceCategories) ?? true
        balanceAuthors = try c.decodeIfPresent(Bool.self, forKey: .balanceAuthors) ?? true
        categoryWeightMode = try c.decodeIfPresent(CategoryWeightMode.self, forKey: .categoryWeightMode) ?? .equal
        categoryWeights = try c.decodeIfPresent(CategoryWeights.self, forKey: .categoryWeights) ?? CategoryWeights()
        useSqrtAuthorWeight = try c.decodeIfPresent(Bool.self, forKey: .useSqrtAuthorWeight) ?? true
        showHoverControls = try c.decodeIfPresent(Bool.self, forKey: .showHoverControls) ?? true
        revisitExcerptsEnabled = try c.decodeIfPresent(Bool.self, forKey: .revisitExcerptsEnabled) ?? false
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
        if copy.scope == .author && (copy.pinnedAuthor?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            copy.scope = .all
            copy.pinnedAuthor = nil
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

struct ReadingState: Codable {
    var recentPoemKeys: [String] = []
    var readPoemKeys: [String] = []
    var lastDisplayedKey: String? = nil
    var pinnedPoemKey: String? = nil
    var pinExpiresAt: Date? = nil
    var pinUntilManual: Bool = false
}

enum LibraryError: LocalizedError {
    case invalidArray(String)
    case missingFields(String, Int)
    case duplicateID(String, String)
    case invalidParallelLines(String, Int)
    case parallelMismatch(String, Int)
    case corruptPrivateFile(String)
    case externalModification(String)
    case postWriteValidationFailed(String)
    case backupVerificationFailed(String)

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
        case .corruptPrivateFile(let detail):
            return localized("现有私人诗库文件异常，已拒绝覆盖：%@", String(describing: detail))
        case .externalModification(let name):
            return localized("%@ 在保存期间被外部修改，已中止覆盖。", String(describing: name))
        case .postWriteValidationFailed(let detail):
            return localized("写入后校验失败，已自动回滚原诗库：%@", String(describing: detail))
        case .backupVerificationFailed(let detail):
            return localized("备份创建或完整性校验失败，已中止覆盖原诗库：%@", String(describing: detail))
        }
    }
}

struct PrivatePoemDraft {
    var title: String
    var author: String
    var era: String
    var text: String
    var language: String?
    var category: String
    var tags: [String]
    var source: String?

    func jsonObject(id: String) -> [String: Any] {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEra = era.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var obj: [String: Any] = [
            "id": id,
            "title": cleanTitle,
            "author": cleanAuthor,
            "category": category,
            "text": cleanText,
            "tags": tags.filter { !$0.isEmpty },
            "favorite": false,
            "rights": "仅限本机个人欣赏收藏，勿公开分发。"
        ]
        if !cleanEra.isEmpty { obj["era"] = cleanEra }
        if let language, !language.isEmpty { obj["language"] = language }
        if let source, !source.isEmpty { obj["source"] = source }
        return obj
    }
}

enum PrivateBackupKind {
    case regular
    case preRestore

    var prefix: String {
        switch self {
        case .regular: return "my-poems-"
        case .preRestore: return "my-poems-pre-restore-"
        }
    }

    var excludePrefix: String? {
        switch self {
        case .regular: return "my-poems-pre-restore-"
        case .preRestore: return nil
        }
    }

    var retentionLimit: Int {
        switch self {
        case .regular: return 10
        case .preRestore: return 5
        }
    }
}

final class LibraryStore {
    static var libraryDirectoryOverride: URL?
    #if POEMENT_SELF_TESTS
    static var appSupportDirectoryOverride: URL?
    static var legacyLibraryOverride: URL?
    #endif
    static var publicLibraryBootstrapResult: PublicLibraryBootstrapResult?

    static let realDefaultUbersichtLib = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/Übersicht/widgets/poetry-desktop/lib", isDirectory: true)

    static let realAppSupportDir = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/PianKeShi", isDirectory: true)

    #if POEMENT_SELF_TESTS
    /// Test builds never fall back to the real production directories when a
    /// test clears an override.  Unset overrides resolve under the temporary
    /// directory instead.
    private static let testUnsetAppSupportDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("poement-test-unset-appsupport-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    private static let testUnsetLegacyDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("poement-test-unset-legacy-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    #endif

    static var defaultUbersichtLib: URL {
        #if POEMENT_SELF_TESTS
        return legacyLibraryOverride ?? testUnsetLegacyDir
        #else
        return realDefaultUbersichtLib
        #endif
    }

    static var appSupportDir: URL {
        #if POEMENT_SELF_TESTS
        return appSupportDirectoryOverride ?? testUnsetAppSupportDir
        #else
        return realAppSupportDir
        #endif
    }

    static var stateDir: URL {
        libraryDirectoryOverride ?? appSupportDir
    }

    static var settingsURL: URL { stateDir.appendingPathComponent("settings.json") }
    static var favoritesURL: URL { stateDir.appendingPathComponent("favorites.json") }
    static var readingStateURL: URL { stateDir.appendingPathComponent("reading-state.json") }

    #if POEMENT_SELF_TESTS
    /// Test-build safety guard: refuse isolation overrides that point at the
    /// real production app-support or legacy library locations (or their
    /// ancestors).  This is a pure path comparison and never touches disk.
    static func isUnsafeIsolationPath(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL.path
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let guarded = [
            realAppSupportDir.standardizedFileURL.path,
            realDefaultUbersichtLib.standardizedFileURL.path,
            home.appendingPathComponent("Library/Application Support").standardizedFileURL.path
        ]
        for real in guarded {
            if standardized == real || standardized.hasPrefix(real + "/") || real.hasPrefix(standardized + "/") {
                return true
            }
        }
        return false
    }
    #endif

    static func bundledLibraryDirectory() -> URL? {
        guard let resURL = Bundle.main.resourceURL else { return nil }
        let dir = resURL.appendingPathComponent("DefaultLibrary", isDirectory: true)
        let pub = dir.appendingPathComponent("public-poems.json")
        return FileManager.default.fileExists(atPath: pub.path) ? dir : nil
    }

    static func bootstrapLibraryIfNeeded() {
        publicLibraryBootstrapResult = PublicLibraryManager.bootstrap()
        if let result = publicLibraryBootstrapResult,
           case .failed(let message) = result.status {
            NSLog("Poement public library bootstrap: %@", message)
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
        if libraryDirectoryOverride == nil,
           let data = try? Data(contentsOf: legacyURL),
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
            if seeded.readingMode == "original" || !seeded.showTranslation {
                seeded.foreignDisplayMode = .originalOnly
            }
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
            try? saveSettings(final)
        }
        return final
    }

    static func saveSettings(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings.clamped())
        try atomicWrite(data: data, to: settingsURL)
    }

    static func loadFavoritesRecord() -> FavoritesRecord {
        if let data = try? Data(contentsOf: favoritesURL),
           let record = try? JSONDecoder().decode(FavoritesRecord.self, from: data) {
            return record
        }
        return FavoritesRecord()
    }

    static func saveFavoritesRecord(_ record: FavoritesRecord) throws {
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(record)
        try atomicWrite(data: data, to: favoritesURL)
    }

    static func loadReadingState() -> ReadingState {
        if let data = try? Data(contentsOf: readingStateURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let state = try? decoder.decode(ReadingState.self, from: data) {
                return state
            }
        }
        return ReadingState()
    }

    static func saveReadingState(_ state: ReadingState) throws {
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try atomicWrite(data: data, to: readingStateURL)
    }

    static func loadLibrary(from url: URL, origin: PoemOrigin) throws -> [NormalizedPoem] {
        try autoreleasepool {
            let data = try Data(contentsOf: url)
            let rawList: [RawPoem]
            do {
                rawList = try JSONDecoder().decode([RawPoem].self, from: data)
            } catch {
                throw LibraryError.invalidArray(url.lastPathComponent)
            }
            return try normalize(rawList: rawList, fileName: url.lastPathComponent, origin: origin)
        }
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
                source: raw.source,
                translationCredit: raw.translationCredit,
                translationSource: raw.translationSource,
                sourceCollection: raw.sourceCollection,
                sourceNumber: raw.sourceNumber
            ))
        }
        return output
    }

    static func backupsDirectory(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("backups", isDirectory: true)
    }

    static func createPrivateBackup(of sourceURL: URL, in libraryDir: URL, kind: PrivateBackupKind = .regular) throws -> URL {
        let fm = FileManager.default
        let dir = backupsDirectory(in: libraryDir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let sourceData = try Data(contentsOf: sourceURL)

        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = fmt.string(from: Date())

        var seq = 1
        var backupURL = dir.appendingPathComponent(String(format: "%@%@-%03d.json", kind.prefix, stamp, seq))
        while fm.fileExists(atPath: backupURL.path) {
            seq += 1
            backupURL = dir.appendingPathComponent(String(format: "%@%@-%03d.json", kind.prefix, stamp, seq))
        }

        // Write fresh backup bytes rather than copyItem so source file mtime is never inherited
        try sourceData.write(to: backupURL, options: .atomic)

        let sorted = listPrivateBackups(in: libraryDir, kind: kind)
        if sorted.count > kind.retentionLimit {
            for old in sorted.dropFirst(kind.retentionLimit) where old.standardizedFileURL != backupURL.standardizedFileURL {
                try? fm.removeItem(at: old)
            }
        }

        guard fm.fileExists(atPath: backupURL.path),
              let writtenData = try? Data(contentsOf: backupURL),
              writtenData == sourceData else {
            throw LibraryError.backupVerificationFailed(localized("备份文件 %@ 缺失或内容不一致", String(describing: backupURL.lastPathComponent)))
        }

        return backupURL
    }

    private static func backupSortKey(url: URL, kind: PrivateBackupKind, creationDate: Date) -> (timestamp: String, seq: Int, created: Date, name: String) {
        let name = url.lastPathComponent
        var stem = name
        if stem.hasPrefix(kind.prefix) {
            stem.removeFirst(kind.prefix.count)
        }
        if stem.hasSuffix(".json") {
            stem.removeLast(5)
        }
        let parts = stem.split(separator: "-").map(String.init)
        if parts.count >= 2 && parts[0].count == 8 && parts[1].count == 6 {
            let millis: String
            let seq: Int
            if parts.count >= 3 && parts[2].count == 3 {
                millis = parts[2]
                seq = parts.count >= 4 ? (Int(parts[3]) ?? 0) : 0
            } else {
                millis = "000"
                seq = parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0
            }
            return ("\(parts[0])-\(parts[1])-\(millis)", seq, creationDate, name)
        }
        return ("00000000-000000-000", 0, creationDate, name)
    }

    static func listPrivateBackups(in libraryDir: URL, kind: PrivateBackupKind) -> [URL] {
        let dir = backupsDirectory(in: libraryDir)
        let keys: [URLResourceKey] = [.creationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return []
        }
        return files.filter { url in
            let name = url.lastPathComponent
            guard name.hasPrefix(kind.prefix), url.pathExtension == "json" else { return false }
            if let ex = kind.excludePrefix, name.hasPrefix(ex) { return false }
            return true
        }.sorted { a, b in
            let ca = ((try? a.resourceValues(forKeys: Set(keys)))?.creationDate) ?? .distantPast
            let cb = ((try? b.resourceValues(forKeys: Set(keys)))?.creationDate) ?? .distantPast
            let ka = backupSortKey(url: a, kind: kind, creationDate: ca)
            let kb = backupSortKey(url: b, kind: kind, creationDate: cb)
            if ka.timestamp != kb.timestamp { return ka.timestamp > kb.timestamp }
            if ka.seq != kb.seq { return ka.seq > kb.seq }
            if ka.created != kb.created { return ka.created > kb.created }
            return ka.name.localizedStandardCompare(kb.name) == .orderedDescending
        }
    }

    static func latestPrivateBackup(in libraryDir: URL) -> URL? {
        listPrivateBackups(in: libraryDir, kind: .regular).first
    }

    static func latestPreRestoreSnapshot(in libraryDir: URL) -> URL? {
        listPrivateBackups(in: libraryDir, kind: .preRestore).first
    }

    static func restorePrivateBackup(
        from backupURL: URL,
        in libraryDir: URL,
        verifyAfterWrite: (([NormalizedPoem]) throws -> Void)? = nil
    ) throws -> (restoredCount: Int, preRestoreSnapshot: URL?) {
        let poems = try loadLibrary(from: backupURL, origin: .privateLib)
        let expectedIDs = Set(poems.map(\.id))
        let data = try Data(contentsOf: backupURL)
        let myURL = libraryDir.appendingPathComponent("my-poems.json")

        var snapshot: URL? = nil
        if FileManager.default.fileExists(atPath: myURL.path),
           let curData = try? Data(contentsOf: myURL),
           !(String(data: curData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            snapshot = try createPrivateBackup(of: myURL, in: libraryDir, kind: .preRestore)
        }

        do {
            try atomicWrite(data: data, to: myURL)
            let verified = try loadLibrary(from: myURL, origin: .privateLib)
            guard verified.count == poems.count, Set(verified.map(\.id)) == expectedIDs else {
                throw LibraryError.postWriteValidationFailed(localized("恢复后数量或作品 ID 校验不一致"))
            }
            try verifyAfterWrite?(verified)
            return (verified.count, snapshot)
        } catch {
            if let snapshot, let snapData = try? Data(contentsOf: snapshot) {
                try? atomicWrite(data: snapData, to: myURL)
                _ = try? loadLibrary(from: myURL, origin: .privateLib)
            }
            if error is LibraryError {
                throw error
            }
            throw LibraryError.postWriteValidationFailed(error.localizedDescription)
        }
    }

    static func appendPrivatePoem(title: String, author: String, era: String, text: String, in libraryDir: URL) throws -> NormalizedPoem {
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEra = era.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = PrivatePoemDraft(
            title: title,
            author: cleanAuthor,
            era: cleanEra.isEmpty ? "当代" : cleanEra,
            text: text,
            language: "zh",
            category: "contemporary",
            tags: ["中国", "现当代诗", cleanAuthor],
            source: nil
        )
        let result = try appendPrivatePoems([draft], in: libraryDir)
        guard let added = result.added.first else {
            throw LibraryError.postWriteValidationFailed(localized("数量或作品 ID 校验不一致"))
        }
        return added
    }

    /// Reads and validates my-poems.json for a read-modify-write cycle and takes a regular backup first.
    private static func loadPrivateForWrite(_ myURL: URL, libraryDir: URL) throws -> (array: [[String: Any]], ids: Set<String>, modDate: Date?, backup: URL?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: myURL.path) else { return ([], [], nil, nil) }
        let modDate = (try? fm.attributesOfItem(atPath: myURL.path)[.modificationDate]) as? Date
        let data = try Data(contentsOf: myURL)
        let trimmedText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedText.isEmpty else { return ([], [], modDate, nil) }
        let obj: Any
        do {
            obj = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw LibraryError.corruptPrivateFile(localized("JSON 解析失败（%@）", String(describing: error.localizedDescription)))
        }
        guard let existingArray = obj as? [[String: Any]] else {
            throw LibraryError.corruptPrivateFile(localized("根节点必须是 JSON 对象数组"))
        }
        let validatedExisting = try loadLibrary(from: myURL, origin: .privateLib)
        let backup = try createPrivateBackup(of: myURL, in: libraryDir, kind: .regular)
        return (existingArray, Set(validatedExisting.map(\.id)), modDate, backup)
    }

    private static func ensureUnmodified(_ myURL: URL, since expected: Date?) throws {
        guard let expected, FileManager.default.fileExists(atPath: myURL.path) else { return }
        let current = (try? FileManager.default.attributesOfItem(atPath: myURL.path)[.modificationDate]) as? Date
        if current != expected {
            throw LibraryError.externalModification("my-poems.json")
        }
    }

    /// Appends several poems in one atomic write with a single backup, post-write verification and rollback.
    static func appendPrivatePoems(_ drafts: [PrivatePoemDraft], idPrefix: String = "my-user-", in libraryDir: URL) throws -> (added: [NormalizedPoem], backup: URL?) {
        guard !drafts.isEmpty else { return ([], nil) }
        let fm = FileManager.default
        try fm.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        let myURL = libraryDir.appendingPathComponent("my-poems.json")

        let loaded = try loadPrivateForWrite(myURL, libraryDir: libraryDir)
        var array = loaded.array
        let existingIDs = loaded.ids
        var usedIDs = existingIDs
        var newIDs: [String] = []

        for draft in drafts {
            var id = "\(idPrefix)\(UUID().uuidString.prefix(8).lowercased())"
            while usedIDs.contains(id) {
                id = "\(idPrefix)\(UUID().uuidString.prefix(8).lowercased())"
            }
            usedIDs.insert(id)
            newIDs.append(id)
            array.append(draft.jsonObject(id: id))
        }
        let expectedCount = array.count
        let outData = try JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])

        try ensureUnmodified(myURL, since: loaded.modDate)
        try atomicWrite(data: outData, to: myURL)

        do {
            let reloaded = try loadLibrary(from: myURL, origin: .privateLib)
            let reloadedIDs = Set(reloaded.map(\.id))
            guard reloaded.count == expectedCount,
                  existingIDs.isSubset(of: reloadedIDs),
                  Set(newIDs).isSubset(of: reloadedIDs) else {
                throw LibraryError.postWriteValidationFailed(localized("数量或作品 ID 校验不一致"))
            }
            let byID = Dictionary(reloaded.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return (newIDs.compactMap { byID[$0] }, loaded.backup)
        } catch {
            if let backup = loaded.backup {
                try? _ = restorePrivateBackup(from: backup, in: libraryDir)
            }
            if error is LibraryError {
                throw error
            }
            throw LibraryError.postWriteValidationFailed(error.localizedDescription)
        }
    }

    /// Removes poems by id (used to undo an import). Returns the number actually removed.
    @discardableResult
    static func removePrivatePoems(ids: Set<String>, in libraryDir: URL) throws -> Int {
        let myURL = libraryDir.appendingPathComponent("my-poems.json")
        guard !ids.isEmpty, FileManager.default.fileExists(atPath: myURL.path) else { return 0 }
        let loaded = try loadPrivateForWrite(myURL, libraryDir: libraryDir)
        let kept = loaded.array.filter { obj in
            guard let id = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return true }
            return !ids.contains(id)
        }
        let removed = loaded.array.count - kept.count
        guard removed > 0 else { return 0 }
        let expectedIDs = loaded.ids.subtracting(ids)
        let outData = try JSONSerialization.data(withJSONObject: kept, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])

        try ensureUnmodified(myURL, since: loaded.modDate)
        try atomicWrite(data: outData, to: myURL)

        do {
            let reloaded = try loadLibrary(from: myURL, origin: .privateLib)
            guard reloaded.count == kept.count, Set(reloaded.map(\.id)) == expectedIDs else {
                throw LibraryError.postWriteValidationFailed(localized("数量或作品 ID 校验不一致"))
            }
            return removed
        } catch {
            if let backup = loaded.backup {
                try? _ = restorePrivateBackup(from: backup, in: libraryDir)
            }
            if error is LibraryError {
                throw error
            }
            throw LibraryError.postWriteValidationFailed(error.localizedDescription)
        }
    }

    static func atomicWrite(data: Data, to url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try data.write(to: url, options: .atomic)
            return
        }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp.\(ProcessInfo.processInfo.processIdentifier)")
        try data.write(to: tmp, options: .atomic)
        _ = try fm.replaceItemAt(url, withItemAt: tmp, backupItemName: nil, options: [])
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
