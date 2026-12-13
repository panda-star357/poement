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

    override func draw(_ dirtyRect: NSRect) {
        let gradient = NSGradient(
            starting: lineColor.withAlphaComponent(0.45),
            ending: lineColor.withAlphaComponent(0.0)
        )
        gradient?.draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: 1.0), angle: 0)
    }
}

final class OutlinedTextView: NSView {
    private let strokeStorage = NSTextStorage()
    private let strokeLayout = NSLayoutManager()
    private let strokeContainer = NSTextContainer(size: NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude))

    private let fillStorage = NSTextStorage()
    private let fillLayout = NSLayoutManager()
    private let fillContainer = NSTextContainer(size: NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude))

    private var edgeColor: NSColor = NSColor(srgbRed: 16/255.0, green: 22/255.0, blue: 28/255.0, alpha: 0.88)
    private var useOutline: Bool = true
    private var currentWidth: CGFloat = 320
    private(set) var contentHeight: CGFloat = 0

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

    func update(attributedString: NSAttributedString, width: CGFloat, edgeColor: NSColor, useOutline: Bool) {
        self.currentWidth = max(40, width)
        self.edgeColor = edgeColor
        self.useOutline = useOutline

        fillContainer.containerSize = NSSize(width: currentWidth, height: CGFloat.greatestFiniteMagnitude)
        strokeContainer.containerSize = NSSize(width: currentWidth, height: CGFloat.greatestFiniteMagnitude)

        fillStorage.setAttributedString(attributedString)

        if useOutline {
            let strokeAttr = NSMutableAttributedString(attributedString: attributedString)
            let fullRange = NSRange(location: 0, length: strokeAttr.length)
            strokeAttr.addAttributes([
                .strokeWidth: 4.8,
                .strokeColor: edgeColor,
                .foregroundColor: NSColor.clear
            ], range: fullRange)
            strokeStorage.setAttributedString(strokeAttr)
        } else {
            strokeStorage.setAttributedString(NSAttributedString(string: ""))
        }

        fillLayout.ensureLayout(for: fillContainer)
        if useOutline {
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

        if useOutline {
            let strokeRange = strokeLayout.glyphRange(for: strokeContainer)
            if strokeRange.length > 0 {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowOffset = NSSize(width: 0, height: -1.0)
                shadow.shadowBlurRadius = 3.5
                shadow.shadowColor = edgeColor.withAlphaComponent(0.55)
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
        let sealDropShadow: Bool
    }

    static func palette(for settings: AppSettings) -> Palette {
        switch settings.visualTheme {
        case .transparent, .frostedGlass:
            let primary = settings.textColor
            let isLightText = primary.luminance > 140
            let edge = isLightText
                ? NSColor(srgbRed: 16/255.0, green: 22/255.0, blue: 28/255.0, alpha: 0.88)
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.88)
            return Palette(
                primary: primary,
                secondary: primary.withAlphaComponent(0.86),
                parallelEnglish: primary.withAlphaComponent(0.90),
                edge: edge,
                divider: primary,
                useOutline: true,
                sealDropShadow: settings.visualTheme == .transparent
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

    static func buildEyebrow(palette: Palette) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 0
        return NSAttributedString(string: localized("片刻 · 诗"), attributes: [
            .font: font,
            .foregroundColor: palette.secondary,
            .kern: 3.2,
            .paragraphStyle: para
        ])
    }

    static func buildHeader(poem: NormalizedPoem, isFavorite: Bool, settings: AppSettings, palette: Palette) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let titleText = poem.localizedTitle(readingMode: settings.readingMode)
        let authorText = poem.localizedAuthor(readingMode: settings.readingMode)

        let titlePara = NSMutableParagraphStyle()
        titlePara.lineHeightMultiple = 1.42
        titlePara.paragraphSpacing = 6

        let tFont = titleFont(style: settings.fontStyle, size: CGFloat(settings.titleFontSize))
        out.append(NSAttributedString(string: titleText + "\n", attributes: [
            .font: tFont,
            .foregroundColor: palette.primary,
            .kern: 2.0,
            .paragraphStyle: titlePara
        ]))

        let authorPara = NSMutableParagraphStyle()
        authorPara.lineHeightMultiple = 1.25

        let authorSize = CGFloat(max(11.5, settings.fontSize * 0.72))
        let aFont = chineseBodyFont(style: settings.fontStyle, size: authorSize)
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

    static func buildBody(poem: NormalizedPoem, settings: AppSettings, palette: Palette) -> NSAttributedString {
        let fontSize = CGFloat(settings.fontSize)
        let zhFont = chineseBodyFont(style: settings.fontStyle, size: fontSize)
        let enFont = englishFont(style: settings.fontStyle, size: fontSize)

        if let pairs = poem.effectiveParallelPairs(readingMode: settings.readingMode, showTranslation: settings.showTranslation) {
            return buildParallelBody(pairs: pairs, zhFont: zhFont, enFont: enFont, fontSize: fontSize, palette: palette)
        }

        let out = NSMutableAttributedString()
        if settings.readingMode != "original" && settings.showTranslation && poem.language != "zh" && !poem.translation.isEmpty {
            appendVerseBlock(poem.translation, font: zhFont, color: palette.primary, fontSize: fontSize, topGap: 0, to: out)
            if poem.language == "en" {
                appendVerseBlock(poem.text, font: enFont, color: palette.parallelEnglish, fontSize: fontSize, topGap: 22, to: out)
            }
            return out
        }

        let primaryFont = (poem.language == "en") ? enFont : zhFont
        appendVerseBlock(poem.text, font: primaryFont, color: palette.primary, fontSize: fontSize, topGap: 0, to: out)
        if settings.showTranslation && !poem.translation.isEmpty {
            appendVerseBlock(poem.translation, font: zhFont, color: palette.secondary, fontSize: fontSize, topGap: 22, to: out)
        }
        return out
    }

    static func buildEmptyOrWarning(_ message: String, settings: AppSettings, palette: Palette) -> NSAttributedString {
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

    private static func appendVerseBlock(_ text: String, font: NSFont, color: NSColor, fontSize: CGFloat, topGap: CGFloat, to target: NSMutableAttributedString) {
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

        for (index, entry) in nonEmptyEntries.enumerated() {
            let para = NSMutableParagraphStyle()
            para.firstLineHeadIndent = 0
            para.headIndent = fontSize
            para.lineSpacing = fontSize * 0.45
            if index == 0 {
                para.paragraphSpacingBefore = topGap
            } else {
                para.paragraphSpacingBefore = entry.isStanzaStart ? fontSize * 1.25 : fontSize * 0.42
            }
            let suffix = (index == nonEmptyEntries.count - 1 && topGap == 0) ? "" : (index == nonEmptyEntries.count - 1 ? "" : "\n")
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
