import AppKit
import Foundation

final class SealBadgeView: NSView {
    private let labelLayer = CATextLayer()
    private let borderLayer = CALayer()
    var character: String = "诗" {
        didSet {
            labelLayer.string = character
        }
    }
    var showsDropShadow: Bool = true {
        didSet {
            updateShadow()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        guard let root = layer else { return }
        root.backgroundColor = NSColor(srgbRed: 0.722, green: 0.231, blue: 0.165, alpha: 0.94).cgColor // #B83B2A
        root.cornerRadius = 3.5
        root.masksToBounds = false

        borderLayer.borderColor = NSColor(white: 1.0, alpha: 0.35).cgColor
        borderLayer.borderWidth = 0.5
        borderLayer.cornerRadius = 2.5
        root.addSublayer(borderLayer)

        let font = NSFont(name: "STSongti-SC-Bold", size: 10.5)
            ?? NSFont(name: "Songti SC", size: 10.5)
            ?? NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        labelLayer.font = font
        labelLayer.fontSize = 10.5
        labelLayer.foregroundColor = NSColor(white: 1.0, alpha: 0.96).cgColor
        labelLayer.alignmentMode = .center
        labelLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        labelLayer.string = character
        root.addSublayer(labelLayer)

        updateShadow()
    }

    private func updateShadow() {
        guard let root = layer else { return }
        if showsDropShadow {
            root.shadowColor = NSColor.black.cgColor
            root.shadowOpacity = 0.35
            root.shadowOffset = CGSize(width: 0, height: -0.5)
            root.shadowRadius = 2.0
        } else {
            root.shadowOpacity = 0
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.frame = bounds.insetBy(dx: 1.5, dy: 1.5)
        labelLayer.frame = CGRect(x: 0, y: (bounds.height - 13) * 0.5 - 0.5, width: bounds.width, height: 13)
        if let scale = window?.backingScaleFactor {
            labelLayer.contentsScale = scale
        }
        CATransaction.commit()
    }
}

final class HairlineDividerView: NSView {
    var lineColor: NSColor = .white {
        didSet { needsDisplay = true }
    }
    var isCentered: Bool = false {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = NSRect(x: 0, y: 0, width: bounds.width, height: 1.0)
        if isCentered {
            let gradient = NSGradient(colorsAndLocations:
                (lineColor.withAlphaComponent(0.0), 0.0),
                (lineColor.withAlphaComponent(0.45), 0.5),
                (lineColor.withAlphaComponent(0.0), 1.0)
            )
            gradient?.draw(in: rect, angle: 0)
        } else {
            let gradient = NSGradient(
                starting: lineColor.withAlphaComponent(0.45),
                ending: lineColor.withAlphaComponent(0.0)
            )
            gradient?.draw(in: rect, angle: 0)
        }
    }
}

final class OutlinedTextView: NSView {
    private let strokeStorage = NSTextStorage()
    private let strokeLayout = NSLayoutManager()
    private let strokeContainer = NSTextContainer(size: NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude))

    private let fillStorage = NSTextStorage()
    private let fillLayout = NSLayoutManager()
    private let fillContainer = NSTextContainer(size: NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude))

    private var edgeColor: NSColor = NSColor(srgbRed: 16/255.0, green: 22/255.0, blue: 28/255.0, alpha: 0.86)
    private var useOutline: Bool = true
    private var strokeWidth: CGFloat = 4.6
    private var shadowBlur: CGFloat = 3.5
    private var shadowAlpha: CGFloat = 0.52
    private var currentWidth: CGFloat = 320
    private(set) var contentHeight: CGFloat = 0

    var customAccessibilityLabel: String = ""

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: currentWidth, height: contentHeight)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        strokeContainer.lineFragmentPadding = 0
        strokeLayout.addTextContainer(strokeContainer)
        strokeStorage.addLayoutManager(strokeLayout)

        fillContainer.lineFragmentPadding = 0
        fillLayout.addTextContainer(fillContainer)
        fillStorage.addLayoutManager(fillLayout)
    }

    override func isAccessibilityElement() -> Bool {
        !fillStorage.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .staticText
    }

    override func accessibilityLabel() -> String? {
        customAccessibilityLabel.isEmpty ? nil : customAccessibilityLabel
    }

    override func accessibilityValue() -> Any? {
        fillStorage.string
    }

    func update(
        attributedString: NSAttributedString,
        width: CGFloat,
        palette: PoemAttributedBuilder.Palette
    ) {
        self.currentWidth = max(40, width)
        self.edgeColor = palette.edge
        self.useOutline = palette.useOutline
        self.strokeWidth = palette.strokeWidth
        self.shadowBlur = palette.shadowBlur
        self.shadowAlpha = palette.shadowAlpha

        fillContainer.containerSize = NSSize(width: currentWidth, height: CGFloat.greatestFiniteMagnitude)
        strokeContainer.containerSize = NSSize(width: currentWidth, height: CGFloat.greatestFiniteMagnitude)

        fillStorage.setAttributedString(attributedString)

        if useOutline && strokeWidth > 0 {
            let strokeAttr = NSMutableAttributedString(attributedString: attributedString)
            let fullRange = NSRange(location: 0, length: strokeAttr.length)
            strokeAttr.addAttributes([
                .strokeWidth: strokeWidth,
                .strokeColor: edgeColor,
                .foregroundColor: NSColor.clear
            ], range: fullRange)
            strokeStorage.setAttributedString(strokeAttr)
        } else {
            strokeStorage.setAttributedString(NSAttributedString(string: ""))
        }

        fillLayout.ensureLayout(for: fillContainer)
        if useOutline && strokeWidth > 0 {
            strokeLayout.ensureLayout(for: strokeContainer)
        }

        let used = fillLayout.usedRect(for: fillContainer)
        contentHeight = ceil(used.height) + 2
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fillRange = fillLayout.glyphRange(for: fillContainer)
        guard fillRange.length > 0 else { return }

        if useOutline && strokeWidth > 0 {
            let strokeRange = strokeLayout.glyphRange(for: strokeContainer)
            if strokeRange.length > 0 {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowOffset = NSSize(width: 0, height: -1.0)
                shadow.shadowBlurRadius = shadowBlur
                shadow.shadowColor = edgeColor.withAlphaComponent(shadowAlpha)
                shadow.set()
                strokeLayout.drawGlyphs(forGlyphRange: strokeRange, at: .zero)
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        fillLayout.drawGlyphs(forGlyphRange: fillRange, at: .zero)
    }
}

enum PoemAttributedBuilder {
    struct Palette {
        let primary: NSColor
        let secondary: NSColor
        let parallelEnglish: NSColor
        let edge: NSColor
        let divider: NSColor
        let useOutline: Bool
        let strokeWidth: CGFloat
        let shadowBlur: CGFloat
        let shadowAlpha: CGFloat
        let sealDropShadow: Bool
    }

    struct ExcerptResult {
        let attributed: NSAttributedString
        let isTruncated: Bool
        let totalLines: Int
    }

    static func palette(for settings: AppSettings) -> Palette {
        switch settings.visualTheme {
        case .transparent:
            let primary = settings.textColor
            let isLightText = primary.luminance > 140
            let edge = isLightText
                ? NSColor(srgbRed: 16/255.0, green: 22/255.0, blue: 28/255.0, alpha: 0.86)
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.86)
            return Palette(
                primary: primary,
                secondary: primary.withAlphaComponent(0.86),
                parallelEnglish: primary.withAlphaComponent(0.88),
                edge: edge,
                divider: primary,
                useOutline: true,
                strokeWidth: 4.6,
                shadowBlur: 3.5,
                shadowAlpha: 0.52,
                sealDropShadow: true
            )
        case .frostedGlass:
            let primary = settings.textColor
            let isLightText = primary.luminance > 140
            let edge = isLightText
                ? NSColor(srgbRed: 14/255.0, green: 18/255.0, blue: 24/255.0, alpha: 0.38)
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.38)
            return Palette(
                primary: primary,
                secondary: primary.withAlphaComponent(0.84),
                parallelEnglish: primary.withAlphaComponent(0.82),
                edge: edge,
                divider: primary,
                useOutline: true,
                strokeWidth: 1.6,
                shadowBlur: 2.4,
                shadowAlpha: 0.34,
                sealDropShadow: false
            )
        case .warmPaper:
            let ink = NSColor(srgbRed: 38/255.0, green: 35/255.0, blue: 31/255.0, alpha: 1.0)       // #26231F
            let muted = NSColor(srgbRed: 110/255.0, green: 103/255.0, blue: 94/255.0, alpha: 1.0)  // #6E675E
            let eng = NSColor(srgbRed: 74/255.0, green: 69/255.0, blue: 62/255.0, alpha: 1.0)      // #4A453E
            return Palette(
                primary: ink,
                secondary: muted,
                parallelEnglish: eng,
                edge: .clear,
                divider: muted,
                useOutline: false,
                strokeWidth: 0,
                shadowBlur: 0,
                shadowAlpha: 0,
                sealDropShadow: false
            )
        }
    }

    static func titleFont(style: FontStyle, size: CGFloat) -> NSFont {
        switch style {
        case .songti:
            return NSFont(name: "STSongti-SC-Bold", size: size)
                ?? NSFont(name: "Songti SC", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: .semibold)
        case .kaiti:
            return NSFont(name: "STKaitiSC-Bold", size: size)
                ?? NSFont(name: "Kaiti SC", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: .semibold)
        case .pingfang:
            return NSFont(name: "PingFangSC-Medium", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: .medium)
        }
    }

    static func chineseBodyFont(style: FontStyle, size: CGFloat) -> NSFont {
        switch style {
        case .songti:
            return NSFont(name: "STSongti-SC-Regular", size: size)
                ?? NSFont(name: "STSong", size: size)
                ?? NSFont(name: "Songti SC", size: size)
                ?? NSFont.systemFont(ofSize: size)
        case .kaiti:
            return NSFont(name: "STKaitiSC-Regular", size: size)
                ?? NSFont(name: "STKaiti", size: size)
                ?? NSFont(name: "Kaiti SC", size: size)
                ?? NSFont.systemFont(ofSize: size)
        case .pingfang:
            return NSFont(name: "PingFangSC-Regular", size: size)
                ?? NSFont.systemFont(ofSize: size)
        }
    }

    static func englishFont(style: FontStyle, size: CGFloat) -> NSFont {
        switch style {
        case .kaiti:
            return NSFont(name: "Baskerville", size: size)
                ?? NSFont(name: "Georgia", size: size)
                ?? NSFont.systemFont(ofSize: size)
        case .songti, .pingfang:
            return NSFont(name: "Georgia", size: size)
                ?? NSFont(name: "Times New Roman", size: size)
                ?? NSFont.systemFont(ofSize: size)
        }
    }

    static func buildEyebrow(palette: Palette, subtitle: String? = nil) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 0
        let out = NSMutableAttributedString(string: localized("片刻 · 诗"), attributes: [
            .font: font,
            .foregroundColor: palette.secondary,
            .kern: 3.2,
            .paragraphStyle: para
        ])
        if let subtitle, !subtitle.isEmpty {
            out.append(NSAttributedString(string: "  ·  \(subtitle)", attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                .foregroundColor: palette.secondary.withAlphaComponent(0.78),
                .kern: 0.6,
                .paragraphStyle: para
            ]))
        }
        return out
    }

    static func buildHeader(poem: NormalizedPoem, isFavorite: Bool, settings: AppSettings, palette: Palette, centered: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let fMode = poem.effectiveForeignMode(settings: settings)
        let titleText = poem.localizedTitle(readingMode: settings.readingMode, foreignMode: fMode)
        let authorText = poem.localizedAuthor(readingMode: settings.readingMode, foreignMode: fMode)

        let titlePara = NSMutableParagraphStyle()
        titlePara.alignment = centered ? .center : .left
        titlePara.lineHeightMultiple = 1.42
        titlePara.paragraphSpacing = 6

        let tFont = settings.importedFont(size: CGFloat(settings.titleFontSize)) ?? titleFont(style: settings.fontStyle, size: CGFloat(settings.titleFontSize))
        out.append(NSAttributedString(string: titleText + "\n", attributes: [
            .font: tFont,
            .foregroundColor: palette.primary,
            .kern: 2.0,
            .paragraphStyle: titlePara
        ]))

        let authorPara = NSMutableParagraphStyle()
        authorPara.alignment = centered ? .center : .left
        authorPara.lineHeightMultiple = 1.25

        let authorSize = CGFloat(max(11.5, settings.fontSize * 0.72))
        let aFont = settings.importedFont(size: authorSize) ?? chineseBodyFont(style: settings.fontStyle, size: authorSize)
        let meta = poem.era.isEmpty ? authorText : "\(authorText) · \(poem.era)"
        out.append(NSAttributedString(string: meta, attributes: [
            .font: aFont,
            .foregroundColor: palette.secondary,
            .kern: 1.1,
            .paragraphStyle: authorPara
        ]))

        if isFavorite {
            let heartColor = NSColor(srgbRed: 0.851, green: 0.290, blue: 0.220, alpha: 0.95)
            out.append(NSAttributedString(string: "  ♥", attributes: [
                .font: NSFont.systemFont(ofSize: authorSize * 0.92),
                .foregroundColor: heartColor,
                .paragraphStyle: authorPara
            ]))
        }

        return out
    }

    static func buildBody(poem: NormalizedPoem, settings: AppSettings, palette: Palette, centered: Bool) -> NSAttributedString {
        let fontSize = CGFloat(settings.fontSize)
        let zhFont = settings.importedFont(size: fontSize) ?? chineseBodyFont(style: settings.fontStyle, size: fontSize)
        let enFont = settings.importedFont(size: fontSize) ?? englishFont(style: settings.fontStyle, size: fontSize)
        let fMode = poem.effectiveForeignMode(settings: settings)

        if let pairs = poem.effectiveParallelPairs(readingMode: settings.readingMode, showTranslation: settings.showTranslation, foreignMode: fMode) {
            return buildParallelBody(pairs: pairs, zhFont: zhFont, enFont: enFont, fontSize: fontSize, palette: palette)
        }

        if poem.language != "zh", settings.readingMode != "original", settings.showTranslation, fMode != .originalOnly, !poem.translation.isEmpty {
            let out = NSMutableAttributedString()
            appendVerseBlock(poem.translation, font: zhFont, color: palette.primary, fontSize: fontSize, topGap: 0, centered: false, compactClassical: false, to: out)
            if fMode == .bilingual && poem.language == "en" {
                appendVerseBlock(poem.text, font: enFont, color: palette.parallelEnglish, fontSize: fontSize, topGap: 22, centered: false, compactClassical: false, to: out)
            }
            return out
        }

        let primaryFont = (poem.language == "en") ? enFont : zhFont
        let out = NSMutableAttributedString()
        appendVerseBlock(poem.text, font: primaryFont, color: palette.primary, fontSize: fontSize, topGap: 0, centered: centered, compactClassical: (poem.group == .classical), to: out)
        return out
    }

    static func buildExcerptBody(
        poem: NormalizedPoem,
        settings: AppSettings,
        palette: Palette,
        centered: Bool,
        width: CGFloat,
        maxHeight: CGFloat
    ) -> ExcerptResult {
        let fullAttr = buildBody(poem: poem, settings: settings, palette: palette, centered: centered)
        let totalLines = poem.nonEmptyLineCount
        if measureHeight(fullAttr, width: width) <= maxHeight {
            return ExcerptResult(attributed: fullAttr, isTruncated: false, totalLines: totalLines)
        }

        let fontSize = CGFloat(settings.fontSize)
        let zhFont = settings.importedFont(size: fontSize) ?? chineseBodyFont(style: settings.fontStyle, size: fontSize)
        let enFont = settings.importedFont(size: fontSize) ?? englishFont(style: settings.fontStyle, size: fontSize)
        let fMode = poem.effectiveForeignMode(settings: settings)

        if let pairs = poem.effectiveParallelPairs(readingMode: settings.readingMode, showTranslation: settings.showTranslation, foreignMode: fMode) {
            let excerptPairs = pickFittingParallelPairs(pairs: pairs, zhFont: zhFont, enFont: enFont, fontSize: fontSize, palette: palette, width: width, maxHeight: maxHeight)
            let attr = buildParallelBody(pairs: excerptPairs, zhFont: zhFont, enFont: enFont, fontSize: fontSize, palette: palette)
            return ExcerptResult(attributed: attr, isTruncated: excerptPairs.count < pairs.count, totalLines: pairs.count)
        }

        let displayText: String
        let displayFont: NSFont
        if poem.language != "zh", settings.readingMode != "original", settings.showTranslation, fMode != .originalOnly, !poem.translation.isEmpty {
            displayText = poem.translation
            displayFont = zhFont
        } else {
            displayText = poem.text
            displayFont = (poem.language == "en") ? enFont : zhFont
        }

        let linesCount = displayText.components(separatedBy: CharacterSet.newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
        let compactClassical = (poem.group == .classical) && (poem.language == "zh")
        let excerptText = pickFittingTextExcerpt(rawText: displayText, font: displayFont, color: palette.primary, fontSize: fontSize, centered: centered, compactClassical: compactClassical, width: width, maxHeight: maxHeight)
        let out = NSMutableAttributedString()
        appendVerseBlock(excerptText, font: displayFont, color: palette.primary, fontSize: fontSize, topGap: 0, centered: centered, compactClassical: compactClassical, to: out)
        return ExcerptResult(attributed: out, isTruncated: true, totalLines: max(totalLines, linesCount))
    }

    private static func pickFittingParallelPairs(
        pairs: [ParallelLine],
        zhFont: NSFont,
        enFont: NSFont,
        fontSize: CGFloat,
        palette: Palette,
        width: CGFloat,
        maxHeight: CGFloat
    ) -> [ParallelLine] {
        // Group into stanzas
        var stanzaEnds: [Int] = []
        for i in 1..<pairs.count where pairs[i].isStanzaStart {
            stanzaEnds.append(i)
        }
        stanzaEnds.append(pairs.count)

        var bestStanzaCount = 0
        for endIdx in stanzaEnds.dropLast() {
            let candidate = Array(pairs.prefix(endIdx))
            let attr = buildParallelBody(pairs: candidate, zhFont: zhFont, enFont: enFont, fontSize: fontSize, palette: palette)
            if measureHeight(attr, width: width) <= maxHeight {
                bestStanzaCount = endIdx
            } else {
                break
            }
        }
        if bestStanzaCount >= 2 {
            return Array(pairs.prefix(bestStanzaCount))
        }

        // Fall back to line-pair boundary (at least 2 pairs)
        var bestCount = min(2, pairs.count)
        for count in stride(from: pairs.count - 1, through: 2, by: -1) {
            let candidate = Array(pairs.prefix(count))
            let attr = buildParallelBody(pairs: candidate, zhFont: zhFont, enFont: enFont, fontSize: fontSize, palette: palette)
            if measureHeight(attr, width: width) <= maxHeight {
                bestCount = count
                break
            }
        }
        return Array(pairs.prefix(bestCount))
    }

    private static func pickFittingTextExcerpt(
        rawText: String,
        font: NSFont,
        color: NSColor,
        fontSize: CGFloat,
        centered: Bool,
        compactClassical: Bool,
        width: CGFloat,
        maxHeight: CGFloat
    ) -> String {
        let stanzas = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if stanzas.count >= 2 {
            var fittingStanzas: [String] = []
            for stanza in stanzas.dropLast() {
                let candidate = (fittingStanzas + [stanza]).joined(separator: "\n\n")
                let attr = NSMutableAttributedString()
                appendVerseBlock(candidate, font: font, color: color, fontSize: fontSize, topGap: 0, centered: centered, compactClassical: compactClassical, to: attr)
                if measureHeight(attr, width: width) <= maxHeight {
                    fittingStanzas.append(stanza)
                } else {
                    break
                }
            }
            if !fittingStanzas.isEmpty {
                return fittingStanzas.joined(separator: "\n\n")
            }
        }

        // Single stanza or very long first stanza: fit lines up to maxHeight, preferring sentence endings
        let lines = rawText.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 3 else { return rawText }

        var maxFitting = 3
        for count in 3..<lines.count {
            let candidate = lines.prefix(count).joined(separator: "\n")
            let attr = NSMutableAttributedString()
            appendVerseBlock(candidate, font: font, color: color, fontSize: fontSize, topGap: 0, centered: centered, compactClassical: compactClassical, to: attr)
            if measureHeight(attr, width: width) <= maxHeight {
                maxFitting = count
            } else {
                break
            }
        }

        let minWindow = max(3, maxFitting - 2)
        for idx in stride(from: maxFitting, through: minWindow, by: -1) {
            if let last = lines[idx - 1].last, "。！？；.!?;".contains(last) {
                return lines.prefix(idx).joined(separator: "\n")
            }
        }
        return lines.prefix(maxFitting).joined(separator: "\n")
    }

    static func measureHeight(_ attributedString: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: attributedString)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(40, width), height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height) + 2
    }

    static func buildEmptyOrWarning(_ message: String, palette: Palette) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.6
        return NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: palette.secondary,
            .paragraphStyle: para
        ])
    }

    private static func buildParallelBody(pairs: [ParallelLine], zhFont: NSFont, enFont: NSFont, fontSize: CGFloat, palette: Palette) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (index, pair) in pairs.enumerated() {
            let zhPara = NSMutableParagraphStyle()
            zhPara.lineSpacing = fontSize * 0.35
            zhPara.paragraphSpacing = 4
            if index > 0 {
                zhPara.paragraphSpacingBefore = pair.isStanzaStart ? 28 : 16
            }
            out.append(NSAttributedString(string: pair.zh + "\n", attributes: [
                .font: zhFont,
                .foregroundColor: palette.primary,
                .paragraphStyle: zhPara
            ]))

            let enPara = NSMutableParagraphStyle()
            enPara.lineSpacing = fontSize * 0.42
            let enSuffix = (index == pairs.count - 1) ? "" : "\n"
            out.append(NSAttributedString(string: pair.en + enSuffix, attributes: [
                .font: enFont,
                .foregroundColor: palette.parallelEnglish,
                .paragraphStyle: enPara
            ]))
        }
        return out
    }

    private static func appendVerseBlock(
        _ text: String,
        font: NSFont,
        color: NSColor,
        fontSize: CGFloat,
        topGap: CGFloat,
        centered: Bool,
        compactClassical: Bool,
        to target: NSMutableAttributedString
    ) {
        let rawLines = text.components(separatedBy: CharacterSet.newlines)
        var nonEmptyEntries: [(line: String, isStanzaStart: Bool)] = []
        var sawBlank = false
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !nonEmptyEntries.isEmpty {
                    sawBlank = true
                }
            } else {
                nonEmptyEntries.append((trimmed, sawBlank))
                sawBlank = false
            }
        }

        let lineSpacing = compactClassical ? fontSize * 0.32 : fontSize * 0.45
        let stanzaGap = compactClassical ? fontSize * 0.95 : fontSize * 1.25
        let normalGap = compactClassical ? fontSize * 0.28 : fontSize * 0.42

        for (index, entry) in nonEmptyEntries.enumerated() {
            let para = NSMutableParagraphStyle()
            para.alignment = centered ? .center : .left
            para.firstLineHeadIndent = 0
            para.headIndent = centered ? 0 : fontSize
            para.lineSpacing = lineSpacing
            if index == 0 {
                para.paragraphSpacingBefore = topGap
            } else {
                para.paragraphSpacingBefore = entry.isStanzaStart ? stanzaGap : normalGap
            }
            let suffix = (index == nonEmptyEntries.count - 1) ? "" : "\n"
            if index == 0 && target.length > 0 {
                target.append(NSAttributedString(string: "\n"))
            }
            target.append(NSAttributedString(string: entry.line + suffix, attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: para
            ]))
        }
    }
}
