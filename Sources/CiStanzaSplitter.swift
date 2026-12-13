import Foundation

/// Decouples Song Ci upper/lower stanza (上片 / 下片) formatting from stored poem text.
/// Never alters source text, IDs, favorites, or search behavior.
enum CiStanzaSplitter {
    private struct CipaiRule {
        let names: Set<String>
        let lineCount: Int?
        let splitAfter: Int?
        let upperRange: ClosedRange<Int>
        let lowerRange: ClosedRange<Int>
    }

    private static let singleStanzaNames: Set<String> = [
        "如梦令", "忆仙姿", "调笑令", "十六字令", "忆江南", "望江南",
        "竹枝", "捣练子", "长命女", "天净沙", "渔歌子", "苍梧谣", "醉妆词", "江南春"
    ]

    private static let verifiedRules: [CipaiRule] = [
        // Exact line-count double-tune rules verified against library patterns
        CipaiRule(names: ["浣溪沙", "减字浣溪沙", "摊破浣溪沙", "山花子"], lineCount: 5, splitAfter: 3, upperRange: 20...22, lowerRange: 20...22),
        CipaiRule(names: ["减字木兰花"], lineCount: 8, splitAfter: 4, upperRange: 21...23, lowerRange: 21...23),
        CipaiRule(names: ["减字木兰花"], lineCount: 6, splitAfter: 3, upperRange: 26...29, lowerRange: 26...29),
        CipaiRule(names: ["菩萨蛮"], lineCount: 8, splitAfter: 4, upperRange: 23...25, lowerRange: 19...21),
        CipaiRule(names: ["蝶恋花", "鹊踏枝", "凤栖梧"], lineCount: 8, splitAfter: 4, upperRange: 28...31, lowerRange: 29...31),
        CipaiRule(names: ["南乡子"], lineCount: 8, splitAfter: 4, upperRange: 27...29, lowerRange: 27...29),
        CipaiRule(names: ["南乡子"], lineCount: 6, splitAfter: 3, upperRange: 25...27, lowerRange: 25...27),
        CipaiRule(names: ["虞美人"], lineCount: 8, splitAfter: 4, upperRange: 27...29, lowerRange: 27...29),
        CipaiRule(names: ["点绛唇"], lineCount: 7, splitAfter: 3, upperRange: 19...21, lowerRange: 20...22),
        CipaiRule(names: ["鹧鸪天"], lineCount: 6, splitAfter: 3, upperRange: 27...29, lowerRange: 26...28),
        CipaiRule(names: ["鹧鸪天"], lineCount: 7, splitAfter: 4, upperRange: 27...29, lowerRange: 26...28),
        CipaiRule(names: ["南歌子"], lineCount: 6, splitAfter: 3, upperRange: 25...27, lowerRange: 25...27),
        CipaiRule(names: ["临江仙"], lineCount: 6, splitAfter: 3, upperRange: 28...31, lowerRange: 28...31),
        CipaiRule(names: ["满庭芳"], lineCount: 9, splitAfter: 4, upperRange: 47...49, lowerRange: 46...48),
        CipaiRule(names: ["满庭芳"], lineCount: 8, splitAfter: 4, upperRange: 47...49, lowerRange: 46...48),
        CipaiRule(names: ["西江月"], lineCount: 6, splitAfter: 3, upperRange: 24...26, lowerRange: 24...26),
        CipaiRule(names: ["西江月"], lineCount: 8, splitAfter: 4, upperRange: 24...26, lowerRange: 24...26),
        CipaiRule(names: ["阮郎归"], lineCount: 8, splitAfter: 4, upperRange: 23...25, lowerRange: 22...24),
        CipaiRule(names: ["定风波"], lineCount: 11, splitAfter: 5, upperRange: 29...31, lowerRange: 31...33),
        CipaiRule(names: ["清平乐"], lineCount: 7, splitAfter: 4, upperRange: 21...23, lowerRange: 23...25),
        CipaiRule(names: ["渔家傲"], lineCount: 10, splitAfter: 5, upperRange: 30...32, lowerRange: 30...32),
        CipaiRule(names: ["诉衷情"], lineCount: 6, splitAfter: 3, upperRange: 22...25, lowerRange: 20...23),
        CipaiRule(names: ["卜算子"], lineCount: 4, splitAfter: 2, upperRange: 21...23, lowerRange: 21...24),
        CipaiRule(names: ["玉楼春", "木兰花", "木兰花令"], lineCount: 6, splitAfter: 3, upperRange: 26...29, lowerRange: 26...29),
        CipaiRule(names: ["水龙吟"], lineCount: 9, splitAfter: 4, upperRange: 51...53, lowerRange: 49...51),
        CipaiRule(names: ["水龙吟"], lineCount: 8, splitAfter: 4, upperRange: 51...53, lowerRange: 49...51),
        CipaiRule(names: ["好事近"], lineCount: 4, splitAfter: 2, upperRange: 21...23, lowerRange: 22...24),
        CipaiRule(names: ["踏莎行"], lineCount: 6, splitAfter: 3, upperRange: 26...30, lowerRange: 28...30),
        CipaiRule(names: ["念奴娇", "百字令", "酹江月", "大江东去"], lineCount: 8, splitAfter: 4, upperRange: 48...50, lowerRange: 50...52),
        CipaiRule(names: ["念奴娇", "百字令", "酹江月", "大江东去"], lineCount: 9, splitAfter: 4, upperRange: 48...50, lowerRange: 50...52),
        CipaiRule(names: ["浪淘沙", "浪淘沙令"], lineCount: 8, splitAfter: 4, upperRange: 26...28, lowerRange: 26...28),
        CipaiRule(names: ["醉落魄", "一斛珠"], lineCount: 8, splitAfter: 4, upperRange: 26...28, lowerRange: 29...31),
        CipaiRule(names: ["贺新郎", "金缕曲"], lineCount: 12, splitAfter: 6, upperRange: 55...59, lowerRange: 57...60),
        CipaiRule(names: ["江神子", "江城子"], lineCount: 10, splitAfter: 5, upperRange: 34...36, lowerRange: 34...36),
        CipaiRule(names: ["江神子", "江城子"], lineCount: 9, splitAfter: 5, upperRange: 34...36, lowerRange: 34...36),
        CipaiRule(names: ["满江红"], lineCount: 9, splitAfter: 4, upperRange: 46...48, lowerRange: 45...48),
        CipaiRule(names: ["鹊桥仙"], lineCount: 6, splitAfter: 3, upperRange: 27...29, lowerRange: 27...29),
        CipaiRule(names: ["采桑子", "丑奴儿"], lineCount: 8, splitAfter: 4, upperRange: 21...23, lowerRange: 21...23),
        CipaiRule(names: ["生查子"], lineCount: 8, splitAfter: 4, upperRange: 19...21, lowerRange: 19...21),

        // Prefix-sum verified rules (split only when a unique split index matches both upper & lower character counts)
        CipaiRule(names: ["水调歌头"], lineCount: nil, splitAfter: nil, upperRange: 47...49, lowerRange: 46...48),
        CipaiRule(names: ["青玉案"], lineCount: nil, splitAfter: nil, upperRange: 32...35, lowerRange: 33...36),
        CipaiRule(names: ["破阵子"], lineCount: nil, splitAfter: nil, upperRange: 30...32, lowerRange: 30...32),
        CipaiRule(names: ["苏幕遮"], lineCount: nil, splitAfter: nil, upperRange: 30...32, lowerRange: 30...32),
        CipaiRule(names: ["醉花阴"], lineCount: nil, splitAfter: nil, upperRange: 25...27, lowerRange: 25...27),
        CipaiRule(names: ["一剪梅"], lineCount: nil, splitAfter: nil, upperRange: 29...31, lowerRange: 29...31),
        CipaiRule(names: ["朝中措"], lineCount: nil, splitAfter: nil, upperRange: 23...25, lowerRange: 23...25),
        CipaiRule(names: ["行香子"], lineCount: nil, splitAfter: nil, upperRange: 32...34, lowerRange: 32...34),
        CipaiRule(names: ["相见欢", "乌夜啼"], lineCount: nil, splitAfter: nil, upperRange: 17...19, lowerRange: 17...19),
        CipaiRule(names: ["八声甘州"], lineCount: nil, splitAfter: nil, upperRange: 44...46, lowerRange: 50...53),
        CipaiRule(names: ["雨霖铃"], lineCount: nil, splitAfter: nil, upperRange: 49...51, lowerRange: 52...54),
        CipaiRule(names: ["声声慢"], lineCount: nil, splitAfter: nil, upperRange: 48...50, lowerRange: 47...49),
        CipaiRule(names: ["永遇乐"], lineCount: nil, splitAfter: nil, upperRange: 51...53, lowerRange: 50...52),
        CipaiRule(names: ["沁园春"], lineCount: nil, splitAfter: nil, upperRange: 56...58, lowerRange: 56...58),
        CipaiRule(names: ["扬州慢"], lineCount: nil, splitAfter: nil, upperRange: 49...51, lowerRange: 47...49),
    ]

    private static let punctuations = CharacterSet(charactersIn: "，。！？、；：（）《》“”‘’,.!?;:-·・")

    private static func strippedLength(_ line: String) -> Int {
        line.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !punctuations.contains($0)
        }.count
    }

    private static func candidateCipaiNames(from poem: NormalizedPoem) -> Set<String> {
        let title = poem.displayTitleParts(readingMode: "zh-first").mainTitle
        let rawParts = title.components(separatedBy: CharacterSet(charactersIn: "・/"))
        var result = Set<String>()
        for part in rawParts {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result.insert(trimmed)
            }
        }
        return result
    }

    static func splitIndex(for poem: NormalizedPoem) -> Int? {
        guard poem.isCi else { return nil }
        let normalized = poem.text.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.contains("\n\n") {
            return nil
        }

        let lines = normalized.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 4 else { return nil }

        let lens = lines.map(strippedLength)
        let totalChars = lens.reduce(0, +)
        guard totalChars >= 28 else { return nil }

        let cipaiCandidates = candidateCipaiNames(from: poem)

        // Never split genuine single-stanza tunes
        if !cipaiCandidates.isDisjoint(with: singleStanzaNames) && totalChars <= 42 {
            return nil
        }

        // Tier 1: Verified cipai rules
        for rule in verifiedRules where !cipaiCandidates.isDisjoint(with: rule.names) {
            if let expectedLines = rule.lineCount, let split = rule.splitAfter {
                guard lines.count == expectedLines, split > 0, split < lines.count else { continue }
                let upper = lens[0..<split].reduce(0, +)
                let lower = lens[split...].reduce(0, +)
                if rule.upperRange.contains(upper) && rule.lowerRange.contains(lower) {
                    return split
                }
            } else {
                var matchedIndices: [Int] = []
                for k in 1..<lines.count {
                    let upper = lens[0..<k].reduce(0, +)
                    let lower = lens[k...].reduce(0, +)
                    if rule.upperRange.contains(upper) && rule.lowerRange.contains(lower) {
                        matchedIndices.append(k)
                    }
                }
                if matchedIndices.count == 1 {
                    return matchedIndices[0]
                }
            }
        }

        // Tier 2: Exact symmetrical double-tune fallback (exact line-by-line length symmetry)
        let n = lines.count
        if n >= 4 && n % 2 == 0 && totalChars >= 40 {
            let half = n / 2
            if Array(lens[0..<half]) == Array(lens[half..<n]) {
                return half
            }
        }

        // Tier 3: Conservative fallback — leave unchanged
        return nil
    }

    static func formattedText(for poem: NormalizedPoem) -> String {
        guard let split = splitIndex(for: poem) else {
            return poem.text
        }
        let lines = poem.text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard split > 0, split < lines.count else { return poem.text }
        let upper = lines[0..<split].joined(separator: "\n")
        let lower = lines[split...].joined(separator: "\n")
        return "\(upper)\n\n\(lower)"
    }
}
