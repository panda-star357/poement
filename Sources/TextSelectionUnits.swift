import Foundation
import NaturalLanguage

/// Word and sentence units for in-place selection on the desktop poem card.
///
/// Word units use the system natural-language word tokenizer (whole English
/// words, natural Chinese segmentation when available), supplemented by a small
/// deterministic classical-Chinese lexicon for words the system tokenizer
/// splits (for example 黄莺).  There is deliberately no 4-character cap.
/// Unsegmentable visible clusters fall back to one composed character without
/// splitting emoji / ZWJ sequences.
///
/// Sentence units are semantic poetic lines: hard line breaks (and sentence
/// punctuation within a horizontal line) define boundaries, never screen
/// soft-wraps.  Trailing punctuation belongs to the sentence; blank lines do
/// not become units.  Newlines between selected units are preserved by taking
/// the covering range.
enum PoementTextUnits {
    /// Deterministic supplement for common Chinese words the system tokenizer
    /// may split into single characters.  Entries are matched only across
    /// adjacent single-Han-character tokens; no arbitrary length limit.
    static let chineseWordSupplement: Set<String> = [
        "黄莺", "黄鹂", "白鹭", "翠柳", "红豆", "采撷", "浣女", "渔舟",
        "婵娟", "宫阙", "琼楼", "玉宇", "寒山寺", "枫桥", "渔火", "客船",
        "清晨", "离开", "故乡", "明月", "月光", "风雨", "相思", "多少", "千里"
    ]

    static func lineRanges(in text: NSString) -> [NSRange] {
        var out: [NSRange] = []
        let length = text.length
        var lineStart = 0
        var i = 0
        while i < length {
            let c = text.character(at: i)
            let isBreak = c == 10 || c == 13 || c == 0x2028 || c == 0x2029
            if isBreak {
                if i > lineStart { out.append(NSRange(location: lineStart, length: i - lineStart)) }
                if c == 13, i + 1 < length, text.character(at: i + 1) == 10 { i += 1 }
                lineStart = i + 1
            }
            i += 1
        }
        if lineStart < length { out.append(NSRange(location: lineStart, length: length - lineStart)) }
        return out
    }

    static func unit(containing index: Int, in units: [NSRange]) -> NSRange? {
        guard !units.isEmpty else { return nil }
        for u in units where index >= u.location && index < NSMaxRange(u) { return u }
        return nil
    }

    static func nearestUnit(to index: Int, in units: [NSRange]) -> NSRange? {
        guard !units.isEmpty else { return nil }
        if let exact = unit(containing: index, in: units) { return exact }
        var best: NSRange?
        var bestDistance = Int.max
        for u in units {
            let distance: Int
            if index < u.location {
                distance = u.location - index
            } else if index >= NSMaxRange(u) {
                distance = index - NSMaxRange(u) + 1
            } else {
                distance = 0
            }
            if distance < bestDistance {
                bestDistance = distance
                best = u
            }
        }
        return best
    }

    // MARK: - Word units

    static func wordUnits(in text: NSString) -> [NSRange] {
        guard text.length > 0 else { return [] }
        var all: [NSRange] = []
        for line in lineRanges(in: text) {
            let tokens = wordTokensOnLine(line, in: text)
            var filled: [NSRange] = []
            var cursor = line.location
            let lineEnd = NSMaxRange(line)
            for token in tokens {
                if token.location > cursor {
                    appendFallbackClusters(from: cursor, to: token.location, in: text, into: &filled)
                }
                if token.location >= cursor {
                    filled.append(token)
                    cursor = max(cursor, NSMaxRange(token))
                }
            }
            if cursor < lineEnd {
                appendFallbackClusters(from: cursor, to: lineEnd, in: text, into: &filled)
            }
            all.append(contentsOf: filled)
        }
        return all
    }

    private static func wordTokensOnLine(_ line: NSRange, in text: NSString) -> [NSRange] {
        let lineString = text.substring(with: line)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = lineString
        var raw: [NSRange] = []
        tokenizer.enumerateTokens(in: lineString.startIndex..<lineString.endIndex) { range, _ in
            var r = NSRange(range, in: lineString)
            guard r.length > 0 else { return true }
            r.location += line.location
            r = trimWhitespace(r, in: text)
            guard r.length > 0 else { return true }
            r = snapToComposedCharacters(r, in: text, limit: line)
            guard r.length > 0, r.location >= line.location, NSMaxRange(r) <= NSMaxRange(line) else { return true }
            raw.append(r)
            return true
        }
        raw.sort { $0.location < $1.location }
        // Remove overlaps/duplicates while keeping first/longest deterministic.
        var tokens: [NSRange] = []
        for r in raw {
            if let last = tokens.last, r.location < NSMaxRange(last) {
                if NSMaxRange(r) > NSMaxRange(last), r.location <= last.location {
                    tokens[tokens.count - 1] = NSRange(location: last.location, length: NSMaxRange(r) - last.location)
                }
                continue
            }
            tokens.append(r)
        }
        // Merge Latin hyphenated compounds such as "Flower-gathering".
        var latinMerged: [NSRange] = []
        for r in tokens {
            if let last = latinMerged.last, canMergeLatin(last, r, in: text) {
                latinMerged[latinMerged.count - 1] = NSRange(location: last.location, length: NSMaxRange(r) - last.location)
            } else {
                latinMerged.append(r)
            }
        }
        // Merge adjacent single-Han-character tokens via the supplement lexicon.
        var hanMerged: [NSRange] = []
        var i = 0
        while i < latinMerged.count {
            let r = latinMerged[i]
            if isSingleHanToken(r, in: text) {
                var runEnd = i + 1
                var end = NSMaxRange(r)
                while runEnd < latinMerged.count,
                      latinMerged[runEnd].location == end,
                      isSingleHanToken(latinMerged[runEnd], in: text) {
                    end = NSMaxRange(latinMerged[runEnd])
                    runEnd += 1
                }
                var chosen = i
                var k = runEnd - 1
                while k > i {
                    let candidate = text.substring(with: NSRange(location: r.location, length: NSMaxRange(latinMerged[k]) - r.location))
                    if chineseWordSupplement.contains(candidate) {
                        chosen = k
                        break
                    }
                    k -= 1
                }
                if chosen > i {
                    hanMerged.append(NSRange(location: r.location, length: NSMaxRange(latinMerged[chosen]) - r.location))
                    i = chosen + 1
                } else {
                    hanMerged.append(r)
                    i += 1
                }
            } else {
                hanMerged.append(r)
                i += 1
            }
        }
        return hanMerged
    }

    private static func canMergeLatin(_ left: NSRange, _ right: NSRange, in text: NSString) -> Bool {
        guard NSMaxRange(left) < right.location else { return false }
        let gap = NSRange(location: NSMaxRange(left), length: right.location - NSMaxRange(left))
        let gapString = text.substring(with: gap)
        guard gapString == "-" || gapString == "‐" || gapString == "‑" else { return false }
        let leftLast = text.character(at: NSMaxRange(left) - 1)
        let rightFirst = text.character(at: right.location)
        return isLatinLetter(leftLast) && isLatinLetter(rightFirst)
    }

    private static func isSingleHanToken(_ range: NSRange, in text: NSString) -> Bool {
        guard range.length > 0 else { return false }
        let s = text.substring(with: range)
        let scalars = s.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first else { return false }
        return isHan(scalar)
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
            return true
        default:
            return false
        }
    }

    private static func isLatinLetter(_ c: unichar) -> Bool {
        guard let scalar = UnicodeScalar(c) else { return false }
        if isHan(scalar) { return false }
        let v = scalar.value
        if (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) { return true }
        if v >= 0xC0 && v <= 0x24F { return CharacterSet.letters.contains(scalar) }
        return false
    }

    private static func appendFallbackClusters(from start: Int, to end: Int, in text: NSString, into out: inout [NSRange]) {
        var i = start
        while i < end {
            let cluster = text.rangeOfComposedCharacterSequence(at: i)
            let cStart = max(start, cluster.location)
            let cEnd = min(end, NSMaxRange(cluster))
            if cStart < cEnd {
                let r = NSRange(location: cStart, length: cEnd - cStart)
                if !isAllWhitespace(r, in: text) { out.append(r) }
                i = cEnd
            } else {
                i += 1
            }
        }
    }

    private static func snapToComposedCharacters(_ range: NSRange, in text: NSString, limit: NSRange) -> NSRange {
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= text.length else { return range }
        var r = text.rangeOfComposedCharacterSequences(for: range)
        if r.location < limit.location {
            r = NSRange(location: limit.location, length: max(0, NSMaxRange(r) - limit.location))
        }
        if NSMaxRange(r) > NSMaxRange(limit) {
            r = NSRange(location: r.location, length: max(0, NSMaxRange(limit) - r.location))
        }
        return r
    }

    // MARK: - Sentence units

    static func sentenceUnits(in text: NSString) -> [NSRange] {
        guard text.length > 0 else { return [] }
        var units: [NSRange] = []
        for rawLine in lineRanges(in: text) {
            let line = trimWhitespace(rawLine, in: text)
            guard line.length > 0 else { continue }
            let lineEnd = NSMaxRange(line)
            var sentenceStart = line.location
            var i = line.location
            while i < lineEnd {
                if isSentenceTerminator(text.character(at: i)) {
                    var j = i
                    // Absorb repeated terminal punctuation (……, !?, ..., etc.).
                    while j + 1 < lineEnd, isSentenceTerminator(text.character(at: j + 1)) { j += 1 }
                    // Absorb closing quotes/brackets directly after punctuation.
                    while j + 1 < lineEnd, isClosingPunctuation(text.character(at: j + 1)) { j += 1 }
                    let candidate = trimWhitespace(NSRange(location: sentenceStart, length: j - sentenceStart + 1), in: text)
                    if candidate.length > 0 { units.append(candidate) }
                    sentenceStart = j + 1
                    while sentenceStart < lineEnd, isWhitespace(text.character(at: sentenceStart)) { sentenceStart += 1 }
                    i = max(j + 1, sentenceStart)
                } else {
                    i += 1
                }
            }
            if sentenceStart < lineEnd {
                let candidate = trimWhitespace(NSRange(location: sentenceStart, length: lineEnd - sentenceStart), in: text)
                if candidate.length > 0 { units.append(candidate) }
            }
        }
        return units
    }

    private static func isSentenceTerminator(_ c: unichar) -> Bool {
        switch c {
        case 0x3002, // 。
             0xFF01, // ！
             0xFF1F, // ？
             0xFF61, // ｡
             0x2E,   // .
             0x21,   // !
             0x3F,   // ?
             0x2026: // …
            return true
        default:
            return false
        }
    }

    private static func isClosingPunctuation(_ c: unichar) -> Bool {
        switch c {
        case 0x201D, // ”
             0x2019, // ’
             0x300D, // 」
             0x300F, // 』
             0xFF09, // ）
             0x3011, // 】
             0x300B, // 》
             0x3009, // 〉
             0x3015, // 〕
             0x22,   // "
             0x27,   // '
             0x29,   // )
             0x5D:   // ]
            return true
        default:
            return false
        }
    }

    // MARK: - Character helpers

    private static func isWhitespace(_ c: unichar) -> Bool {
        if c == 32 || c == 9 || c == 0x00A0 || c == 0x3000 { return true }
        guard let scalar = UnicodeScalar(c) else { return false }
        return CharacterSet.whitespaces.contains(scalar)
    }

    private static func isAllWhitespace(_ range: NSRange, in text: NSString) -> Bool {
        guard range.length > 0 else { return true }
        for i in range.location..<NSMaxRange(range) {
            if !isWhitespace(text.character(at: i)) { return false }
        }
        return true
    }

    private static func trimWhitespace(_ range: NSRange, in text: NSString) -> NSRange {
        var start = range.location
        var end = NSMaxRange(range)
        while start < end && isWhitespace(text.character(at: start)) { start += 1 }
        while end > start && isWhitespace(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }
}
