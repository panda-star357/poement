import Foundation

/// One poem parsed from an import source, before deduplication.
struct ImportDraft: Equatable {
    var title: String
    var author: String
    var era: String
    var text: String
    var sourceLabel: String
    var titleWasInferred: Bool = false
}

enum ImportStatus: Equatable {
    case new
    case existing(String)
    case suspected(String)
    case batchDuplicate
    case invalid(String)

    var isImportable: Bool {
        if case .invalid = self { return false }
        return true
    }

    var displayName: String {
        switch self {
        case .new: return localized("新增")
        case .existing: return localized("已在库")
        case .suspected: return localized("疑似重复")
        case .batchDuplicate: return localized("批内重复")
        case .invalid: return localized("无法导入")
        }
    }
}

struct ImportCandidate {
    var draft: ImportDraft
    var status: ImportStatus
    var selected: Bool
}

struct ImportSummary: Equatable {
    var new = 0
    var existing = 0
    var suspected = 0
    var batchDuplicate = 0
    var invalid = 0
}

/// Last import batch, so it can be undone even after a restart.
struct ImportRecord: Codable {
    var date: Date
    var source: String
    var ids: [String]

    static func url(in libraryDir: URL) -> URL {
        libraryDir.appendingPathComponent("last-import.json")
    }

    static func load(in libraryDir: URL) -> ImportRecord? {
        guard let data = try? Data(contentsOf: url(in: libraryDir)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(ImportRecord.self, from: data), !record.ids.isEmpty else { return nil }
        return record
    }

    func save(in libraryDir: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try LibraryStore.atomicWrite(data: try encoder.encode(self), to: ImportRecord.url(in: libraryDir))
    }

    static func clear(in libraryDir: URL) {
        try? FileManager.default.removeItem(at: url(in: libraryDir))
    }
}

enum PoemImportError: LocalizedError {
    case fileTooLarge(String)
    case unreadable(String)
    case invalidJSON(String)
    case nothingFound(String)

    var errorDescription: String? {
        switch self {
        case .fileTooLarge(let name): return localized("%@ 超过 20 MB，已跳过。", String(describing: name))
        case .unreadable(let name): return localized("%@ 无法按 UTF-8 文本读取。", String(describing: name))
        case .invalidJSON(let name): return localized("%@ 的 JSON 格式无效，已跳过。", name)
        case .nothingFound(let name): return localized("%@ 中没有识别到诗歌。", String(describing: name))
        }
    }
}

enum PoemImporter {
    static let supportedExtensions = ["json", "txt", "md", "markdown", "text"]
    static let maxFileBytes = 20 * 1024 * 1024
    static let maxTextCharacters = 20_000

    // MARK: Parsing

    static func parseFile(_ url: URL) throws -> [ImportDraft] {
        let name = url.lastPathComponent
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attrs?[.size] as? NSNumber, size.intValue > maxFileBytes {
            throw PoemImportError.fileTooLarge(name)
        }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw PoemImportError.unreadable(name)
        }
        if url.pathExtension.lowercased() == "json" {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) else {
                throw PoemImportError.invalidJSON(name)
            }
            var drafts: [ImportDraft] = []
            collectJSON(object, context: JSONContext(), sourceName: name, depth: 0, into: &drafts)
            guard !drafts.isEmpty else { throw PoemImportError.nothingFound(name) }
            return drafts
        }
        let drafts = parse(text: text, sourceName: name)
        guard !drafts.isEmpty else { throw PoemImportError.nothingFound(name) }
        return drafts
    }

    /// Detects JSON automatically; anything else is treated as plain text / Markdown.
    static func parse(text: String, sourceName: String) -> [ImportDraft] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if let first = trimmed.first, first == "[" || first == "{",
           let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            var out: [ImportDraft] = []
            collectJSON(obj, context: JSONContext(), sourceName: sourceName, depth: 0, into: &out)
            return out
        }
        return parsePlainText(trimmed, sourceName: sourceName)
    }

    private struct JSONContext {
        var author = ""
        var era = ""
    }

    private static let titleKeys = ["title", "titleZh", "name", "rhythmic", "诗名", "标题", "题目", "作品", "work", "出处", "from", "source"]
    private static let authorKeys = ["author", "authorZh", "poet", "作者", "诗人"]
    private static let eraKeys = ["era", "dynasty", "朝代", "年代", "时代"]
    private static let textKeys = ["text", "content", "body", "paragraphs", "lines", "verse", "poem", "正文", "内容", "quote", "摘句", "句子", "名句"]

    private static func stringValue(_ dict: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            if let s = dict[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            } else if let arr = dict[key] as? [Any] {
                let lines = arr.compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespaces) }
                if !lines.isEmpty, lines.count == arr.count {
                    let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty { return joined }
                }
            }
        }
        return ""
    }

    private static func collectJSON(_ obj: Any, context: JSONContext, sourceName: String, depth: Int, into out: inout [ImportDraft]) {
        guard depth < 10 else { return }
        if let arr = obj as? [Any] {
            for item in arr {
                collectJSON(item, context: context, sourceName: sourceName, depth: depth + 1, into: &out)
            }
            return
        }
        guard let dict = obj as? [String: Any] else { return }

        var ctx = context
        let author = stringValue(dict, authorKeys)
        let era = stringValue(dict, eraKeys)
        if !author.isEmpty { ctx.author = author }
        if !era.isEmpty { ctx.era = era }

        let body = stringValue(dict, textKeys)
        if !body.isEmpty {
            var title = cleanTitle(stringValue(dict, titleKeys))
            var inferred = false
            if title.isEmpty {
                title = inferTitle(from: body)
                inferred = true
            }
            var draftAuthor = ctx.author
            var draftEra = ctx.era
            if !draftAuthor.isEmpty {
                let spec = parseAuthorSpec(draftAuthor)
                draftAuthor = spec.author
                if draftEra.isEmpty { draftEra = spec.era }
            }
            out.append(ImportDraft(
                title: title,
                author: draftAuthor,
                era: draftEra,
                text: normalizeBody(body),
                sourceLabel: "\(sourceName) #\(out.count + 1)",
                titleWasInferred: inferred
            ))
            return
        }
        for key in dict.keys.sorted() {
            guard let value = dict[key] else { continue }
            if value is [Any] || value is [String: Any] {
                collectJSON(value, context: ctx, sourceName: sourceName, depth: depth + 1, into: &out)
            }
        }
    }

    static func parsePlainText(_ text: String, sourceName: String) -> [ImportDraft] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\u{3000}", with: " ").trimmingCharacters(in: .whitespaces) }

        var blocks: [[String]] = []
        var current: [String] = []
        var blankRun = 0
        func flush() {
            while current.last?.isEmpty == true { current.removeLast() }
            while current.first?.isEmpty == true { current.removeFirst() }
            if !current.isEmpty { blocks.append(current) }
            current = []
        }
        for line in lines {
            if line.range(of: "^(-{3,}|={3,}|\\*{3,}|_{3,}|～{3,}|~{3,})$", options: .regularExpression) != nil {
                flush()
                blankRun = 0
                continue
            }
            if line.hasPrefix("#") {
                flush()
                blankRun = 0
                current.append(line)
                continue
            }
            if line.isEmpty {
                blankRun += 1
                if blankRun >= 2 { flush() } else { current.append("") }
                continue
            }
            blankRun = 0
            current.append(line)
        }
        flush()

        var out: [ImportDraft] = []
        for block in blocks {
            if let draft = parseBlock(block, sourceLabel: "\(sourceName) #\(out.count + 1)") {
                out.append(draft)
            }
        }
        return out
    }

    private static func parseBlock(_ block: [String], sourceLabel: String) -> ImportDraft? {
        var lines = block
        guard !lines.isEmpty else { return nil }
        var titleLine = lines.removeFirst()
        titleLine = titleLine.replacingOccurrences(of: "^#{1,6}\\s*", with: "", options: .regularExpression)
        titleLine = titleLine.replacingOccurrences(of: "^(\\d{1,4}[.、．)]|[一二三四五六七八九十百]+、)\\s*", with: "", options: .regularExpression)
        titleLine = titleLine.replacingOccurrences(of: "^(标题|题目|诗名)[:：]\\s*", with: "", options: .regularExpression)

        var title = titleLine
        var author = ""
        var era = ""

        // 《静夜思》 李白  /  《静夜思》[唐] 李白
        if let m = firstMatch("^《(.+?)》\\s*(.*)$", in: titleLine) {
            title = m[1]
            if !m[2].isEmpty {
                let spec = parseAuthorSpec(m[2])
                author = spec.author
                era = spec.era
            }
        } else if let m = firstMatch("^(.+?)\\s+[—–\\-－/|｜]{1,2}\\s+(.{1,20})$", in: titleLine) {
            // 静夜思 — 李白   (" · " is kept because Ci titles use it)
            title = m[1]
            let spec = parseAuthorSpec(m[2])
            author = spec.author
            era = spec.era
        }

        while lines.first?.isEmpty == true { lines.removeFirst() }

        if author.isEmpty, let candidate = lines.first, looksLikeAuthorLine(candidate, remaining: lines.count - 1) {
            let spec = parseAuthorSpec(candidate)
            author = spec.author
            era = spec.era
            lines.removeFirst()
        }

        // Trailing signature: "—— 顾城"
        while lines.last?.isEmpty == true { lines.removeLast() }
        if author.isEmpty, let last = lines.last, last.range(of: "^(——|—|--)\\s*\\S", options: .regularExpression) != nil, last.count <= 24 {
            let spec = parseAuthorSpec(last)
            author = spec.author
            era = spec.era
            lines.removeLast()
        }

        var body = normalizeBody(lines.joined(separator: "\n"))
        var inferred = false
        if body.isEmpty {
            // A single line block is treated as a quote without title.
            body = normalizeBody(titleLine)
            title = inferTitle(from: body)
            inferred = true
        }
        title = cleanTitle(title)
        if title.isEmpty {
            title = inferTitle(from: body)
            inferred = true
        }
        guard !body.isEmpty else { return nil }
        return ImportDraft(title: title, author: author, era: era, text: body, sourceLabel: sourceLabel, titleWasInferred: inferred)
    }

    private static let eraNames = "先秦|秦|汉|西汉|东汉|魏|晋|魏晋|南北朝|南朝|北朝|隋|唐|五代|五代十国|宋|北宋|南宋|辽|金|元|明|清|近代|现代|当代|民国"

    private static func looksLikeAuthorLine(_ line: String, remaining: Int) -> Bool {
        if line.range(of: "^(作者|诗人)[:：]", options: .regularExpression) != nil { return true }
        if line.range(of: "^(——|—|--|by\\s|By\\s)", options: .regularExpression) != nil { return true }
        if line.range(of: "^[\\[【〔（(](\(eraNames))[代朝]?[\\]】〕）)]", options: .regularExpression) != nil { return true }
        if line.range(of: "^(\(eraNames))[代朝]?\\s*[·・ ]\\s*\\S{1,10}$", options: .regularExpression) != nil { return true }
        if line.range(of: "^\\S{1,10}\\s*[（(](\(eraNames))[代朝]?[)）]$", options: .regularExpression) != nil { return true }
        // A short, punctuation-free line followed by a real body is very likely the author.
        guard remaining >= 2, line.count <= 8 else { return false }
        return line.rangeOfCharacter(from: CharacterSet(charactersIn: "，。！？；、：,.!?;:“”\"")) == nil
    }

    static func parseAuthorSpec(_ raw: String) -> (author: String, era: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "^(作者|诗人)[:：]\\s*", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "^(——|—|--|-|by\\s+|By\\s+)\\s*", with: "", options: .regularExpression)
        if let m = firstMatch("^[\\[【〔（(](.+?)[\\]】〕）)]\\s*(.+)$", in: s) {
            return (m[2].trimmingCharacters(in: .whitespaces), m[1].trimmingCharacters(in: .whitespaces))
        }
        if let m = firstMatch("^(.+?)\\s*[（(\\[〔【](.+?)[)）\\]〕】]$", in: s) {
            return (m[1].trimmingCharacters(in: .whitespaces), m[2].trimmingCharacters(in: .whitespaces))
        }
        if let m = firstMatch("^(\(eraNames))[代朝]?\\s*[·・ ]\\s*(.+)$", in: s) {
            return (m[2].trimmingCharacters(in: .whitespaces), m[1])
        }
        return (s, "")
    }

    private static func cleanTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("《") && t.hasSuffix("》") && t.count >= 2 {
            t = String(t.dropFirst().dropLast())
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func inferTitle(from body: String) -> String {
        let first = body.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let segments = first.components(separatedBy: CharacterSet(charactersIn: "，。！？；：,.!?;:"))
        let head = segments.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? first
        let trimmed = head.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 16 ? String(trimmed.prefix(16)) + "…" : trimmed
    }

    /// Keeps single blank lines as stanza breaks, trims lines, drops runs of blank lines.
    static func normalizeBody(_ raw: String) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        for line in lines {
            if line.isEmpty {
                if let last = out.last, !last.isEmpty { out.append("") }
            } else {
                out.append(line)
            }
        }
        while out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    private static func firstMatch(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { idx in
            let r = m.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    // MARK: Deduplication

    /// Letters and digits only, lowercased, Traditional folded to Simplified, collation brackets ignored.
    static func matchKey(_ s: String, foldTraditional: Bool = true) -> String {
        var t = s
        if foldTraditional, let folded = t.applyingTransform(StringTransform(rawValue: "Hant-Hans"), reverse: false) {
            t = folded
        }
        var scalars = String.UnicodeScalarView()
        let keep = CharacterSet.letters.union(.decimalDigits)
        for u in t.lowercased().unicodeScalars where keep.contains(u) {
            scalars.append(u)
        }
        return String(scalars)
    }

    struct ExistingEntry {
        let titleKey: String
        let bodyKey: String
        let bigrams: Set<String>
        let label: String
    }

    struct ExistingIndex {
        let byAuthor: [String: [ExistingEntry]]
        let byBodyPrefix: [String: String]
    }

    static func bigrams(of s: String) -> Set<String> {
        let chars = Array(s)
        guard chars.count >= 2 else { return [] }
        var result = Set<String>()
        result.reserveCapacity(chars.count - 1)
        for i in 0..<(chars.count - 1) {
            result.insert(String([chars[i], chars[i + 1]]))
        }
        return result
    }

    static func bigramContainment(_ a: Set<String>, in b: Set<String>) -> Double {
        a.isEmpty ? 0 : Double(a.intersection(b).count) / Double(a.count)
    }

    static func buildIndex(existing: [NormalizedPoem]) -> ExistingIndex {
        var byAuthor: [String: [ExistingEntry]] = [:]
        var byBodyPrefix: [String: String] = [:]
        for p in existing {
            let bodyKey = matchKey(p.text, foldTraditional: true)
            let entry = ExistingEntry(
                titleKey: matchKey(p.title, foldTraditional: true),
                bodyKey: bodyKey,
                bigrams: bigrams(of: bodyKey),
                label: "《\(p.title)》\(p.author)"
            )
            byAuthor[matchKey(p.author, foldTraditional: true), default: []].append(entry)
            if bodyKey.count >= 12 {
                byBodyPrefix[String(bodyKey.prefix(24))] = entry.label
            }
        }
        return ExistingIndex(byAuthor: byAuthor, byBodyPrefix: byBodyPrefix)
    }

    static func analyze(_ drafts: [ImportDraft], existing: [NormalizedPoem], defaultAuthor: String = "") -> [ImportCandidate] {
        analyze(drafts, index: buildIndex(existing: existing), defaultAuthor: defaultAuthor)
    }

    static func analyze(_ drafts: [ImportDraft], index: ExistingIndex, defaultAuthor: String = "") -> [ImportCandidate] {
        let fallbackAuthor = defaultAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        var seenInBatch = Set<String>()
        var out: [ImportCandidate] = []
        out.reserveCapacity(drafts.count)

        for var draft in drafts {
            if draft.author.isEmpty, !fallbackAuthor.isEmpty {
                draft.author = fallbackAuthor
            }
            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !draft.text.isEmpty {
                draft.title = inferTitle(from: draft.text)
                draft.titleWasInferred = true
            }
            let status: ImportStatus
            if draft.text.isEmpty || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = .invalid(localized("正文为空"))
            } else if draft.author.isEmpty {
                status = .invalid(localized("未识别到作者"))
            } else if draft.text.count > maxTextCharacters {
                status = .invalid(localized("正文超过 2 万字"))
            } else {
                let aKey = matchKey(draft.author)
                let tKey = matchKey(draft.title)
                let bKey = matchKey(draft.text)
                let batchKey = aKey + "|" + String(bKey.prefix(32))
                if let hitStatus = findExisting(authorKey: aKey, titleKey: tKey, bodyKey: bKey, index: index) {
                    status = hitStatus
                } else if !seenInBatch.insert(batchKey).inserted {
                    status = .batchDuplicate
                } else {
                    status = .new
                }
            }
            out.append(ImportCandidate(draft: draft, status: status, selected: status == .new))
        }
        return out
    }

    private static func findExisting(authorKey: String, titleKey: String, bodyKey: String, index: ExistingIndex) -> ImportStatus? {
        if bodyKey.count >= 12, let label = index.byBodyPrefix[String(bodyKey.prefix(24))] {
            return .existing(label)
        }
        let authorEntries = index.byAuthor[authorKey] ?? []
        for e in authorEntries {
            if e.bodyKey == bodyKey {
                return .existing(e.label)
            }
            // Quote / excerpt of a poem already in the library, or a longer version of it.
            if (bodyKey.count >= 8 && e.bodyKey.contains(bodyKey)) || (e.bodyKey.count >= 8 && bodyKey.contains(e.bodyKey)) {
                return .existing(e.label)
            }
        }
        let draftBigrams = bigrams(of: bodyKey)
        if !draftBigrams.isEmpty {
            for e in authorEntries {
                if !titleKey.isEmpty, e.titleKey == titleKey {
                    if bigramContainment(draftBigrams, in: e.bigrams) >= 0.45 || bigramContainment(e.bigrams, in: draftBigrams) >= 0.45 {
                        return .suspected(e.label)
                    }
                }
                if bodyKey.count >= 10 {
                    if bigramContainment(draftBigrams, in: e.bigrams) >= 0.72 || (e.bodyKey.count >= 10 && bigramContainment(e.bigrams, in: draftBigrams) >= 0.72) {
                        return .suspected(e.label)
                    }
                }
            }
        }
        return nil
    }

    static func summarize(_ candidates: [ImportCandidate]) -> ImportSummary {
        var s = ImportSummary()
        for c in candidates {
            switch c.status {
            case .new: s.new += 1
            case .existing: s.existing += 1
            case .suspected: s.suspected += 1
            case .batchDuplicate: s.batchDuplicate += 1
            case .invalid: s.invalid += 1
            }
        }
        return s
    }

    static func privateDraft(from d: ImportDraft) -> PrivatePoemDraft {
        PrivatePoemDraft(
            title: d.title,
            author: d.author,
            era: d.era,
            text: d.text,
            language: nil,
            category: "imported",
            tags: ["导入", d.author],
            source: localized("导入：%@", d.sourceLabel)
        )
    }

    static func batchIDPrefix(now: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd"
        return "my-import-\(fmt.string(from: now))-"
    }
}
