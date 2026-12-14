import AppKit
import CoreText
import Foundation

/// Pure Foundation + CoreText vertical classical poetry layout, decoupled from NSView so headless CI tests can verify geometry without a WindowServer session.
struct VerticalPoemLayout {
    /// Test-only override used by the visual comparison capture.  Production
    /// uses 0.4 × body size, capped at 8 pt, so every glyph remains inside the
    /// view for long titles and small cards.
    static var contentDownshiftOverride: CGFloat?

    struct ColumnDescriptor {
        let attributed: NSAttributedString
        let strokeAttributed: NSAttributedString?
        let rect: CGRect
    }

    let columns: [ColumnDescriptor]
    let contentSize: NSSize
    let sealOriginInView: NSPoint
    let favoriteHeartRect: CGRect?
    let favoriteHeartFontSize: CGFloat
    let accessibilityLabel: String
    let accessibilityFullText: String

    private static let verticalStripChars = CharacterSet(charactersIn: "，。！？、；：（）《》“”‘’「」『』[]【】〔〕,.!?;:·・")

    private static func stripVerticalPunctuation(_ line: String) -> String {
        let scalars = line.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !verticalStripChars.contains($0)
        }
        let cleaned = String(String.UnicodeScalarView(scalars))
        return cleaned.isEmpty ? line : cleaned
    }

    private static func compactVerticalTitle(_ raw: String) -> String {
        let parts = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return parts.joined(separator: "·")
    }

    static func build(
        poem: NormalizedPoem,
        isFavorite: Bool,
        settings: AppSettings,
        palette: PoemAttributedBuilder.Palette,
        minimalMode: Bool
    ) -> VerticalPoemLayout {
        let titleParts = poem.displayTitleParts(readingMode: settings.readingMode)
        let titleText = compactVerticalTitle(titleParts.mainTitle)
        let authorText = poem.localizedAuthor(readingMode: settings.readingMode)
        let metaBase = poem.era.isEmpty ? authorText : "\(poem.era)·\(authorText)"
        let metaText = minimalMode ? "\(authorText)·\(titleText)" : metaBase

        let rawLines = poem.displayBodyText().replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let lines = rawLines.map { stripVerticalPunctuation($0) }

        let bodySize = CGFloat(settings.fontSize)
        let titleSize = CGFloat(settings.titleFontSize)
        let metaSize = CGFloat(max(12.0, settings.fontSize * 0.72))

        let bodyFont = settings.importedFont(size: bodySize) ?? PoemAttributedBuilder.chineseBodyFont(style: settings.fontStyle, size: bodySize)
        let titleFont = settings.importedFont(size: titleSize) ?? PoemAttributedBuilder.titleFont(style: settings.fontStyle, size: titleSize)
        let metaFont = settings.importedFont(size: metaSize) ?? PoemAttributedBuilder.chineseBodyFont(style: settings.fontStyle, size: metaSize)

        let maxBodyChars = max(lines.map(\.count).max() ?? 7, 5)
        let titleToBodyGap = ceil(bodySize * 0.58)
        let bodyToMetaGap = ceil(bodySize * 0.52)

        func verticalAttributed(_ text: String, font: NSFont, color: NSColor, strokeWidth: CGFloat? = nil, strokeColor: NSColor? = nil) -> NSAttributedString {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                NSAttributedString.Key(kCTVerticalFormsAttributeName as String): true
            ]
            if let strokeWidth, let strokeColor {
                attrs[.strokeWidth] = strokeWidth
                attrs[.strokeColor] = strokeColor
            }
            return NSAttributedString(string: text, attributes: attrs)
        }

        func measureVerticalMetrics(_ attr: NSAttributedString, fontSize: CGFloat) -> (height: CGFloat, thickness: CGFloat) {
            let line = CTLineCreateWithAttributedString(attr)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let height = max(ceil(advance) + fontSize * 0.50, ceil(CGFloat(attr.length) * fontSize * 1.15))
            let thickness = ceil(ascent + descent + leading)
            return (height, thickness)
        }

        let titleAttr = verticalAttributed(titleText, font: titleFont, color: palette.primary)
        let titleStroke = palette.useOutline ? verticalAttributed(titleText, font: titleFont, color: .clear, strokeWidth: palette.strokeWidth, strokeColor: palette.edge) : nil
        let titleMetrics = measureVerticalMetrics(titleAttr, fontSize: titleSize)
        let titleH = titleMetrics.height

        let bodyCols: [(fill: NSAttributedString, stroke: NSAttributedString?, h: CGFloat, thickness: CGFloat)] = lines.map { line in
            let fill = verticalAttributed(line, font: bodyFont, color: palette.primary)
            let stroke = palette.useOutline ? verticalAttributed(line, font: bodyFont, color: .clear, strokeWidth: palette.strokeWidth, strokeColor: palette.edge) : nil
            let metrics = measureVerticalMetrics(fill, fontSize: bodySize)
            return (fill, stroke, metrics.height, metrics.thickness)
        }
        let maxBodyH = bodyCols.map(\.h).max() ?? ceil(CGFloat(maxBodyChars) * bodySize * 1.16)

        // Keep vertical colophon strictly single-font so CoreText never drops glyphs when favorite heart is shown.
        let metaAttr = verticalAttributed(metaText, font: metaFont, color: palette.secondary)
        let metaStroke = palette.useOutline ? verticalAttributed(metaText, font: metaFont, color: .clear, strokeWidth: palette.strokeWidth, strokeColor: palette.edge) : nil
        let metaMetrics = measureVerticalMetrics(metaAttr, fontSize: metaSize)
        let metaH = metaMetrics.height

        let titleColWidth = max(ceil(titleSize * 1.42), titleMetrics.thickness + 2)
        let maxBodyThickness = bodyCols.map(\.thickness).max() ?? 0
        let bodyColWidth = max(ceil(bodySize * 1.35), maxBodyThickness + 2)
        let metaColWidth = max(ceil(metaSize * 1.45), metaMetrics.thickness + 2)
        let extraBodyW = max(0, bodyColWidth - ceil(bodySize * 1.35))
        let bodyGap = max(2.0, ceil(bodySize * 0.16) - floor(extraBodyW * 0.5))

        let sealBlockH: CGFloat = isFavorite ? 38.0 : 24.0
        let totalHeight = max(maxBodyH, titleH, metaH + sealBlockH + 8) + 16
        let topY = totalHeight - 8
        let requestedDownshift = contentDownshiftOverride ?? (bodySize * 0.40)
        // The existing 8 pt bottom margin is the safe frame margin for the
        // tallest column.  Test overrides may go further for visual comparison,
        // but production never pushes a column frame outside the view.
        let allowedDownshift: CGFloat = contentDownshiftOverride == nil ? 8.0 : 12.0
        let contentDownshift = min(allowedDownshift, max(0.0, requestedDownshift))
        let contentTopY = topY - contentDownshift

        // Horizontal positions from left to right:
        // [meta/seal col (leftmost)] --gap-- [line N-1 ... line 0 (right)] --gap-- [title col (rightmost, unless minimal)]
        var xCursor: CGFloat = 4
        var built: [ColumnDescriptor] = []

        // Leftmost seal + independent favorite heart + single-font signature column
        let metaColX = xCursor
        let sealOffsetY: CGFloat = 4
        let badgeX = metaColX + max(0, (metaColWidth - 17) * 0.5)
        let sealOrigin = NSPoint(x: badgeX, y: sealOffsetY)
        let heartRect: CGRect? = isFavorite ? CGRect(x: badgeX, y: sealOffsetY + 20, width: 17, height: 14) : nil
        let heartFontSize = max(10.5, min(12.5, metaSize * 0.85))
        let metaBottomY = isFavorite ? (sealOffsetY + 36) : (sealOffsetY + 23)
        let metaY = min(topY - metaH, metaBottomY + max(0, (topY - metaBottomY - metaH) * 0.12))
        built.append(ColumnDescriptor(
            attributed: metaAttr,
            strokeAttributed: metaStroke,
            rect: CGRect(x: metaColX, y: metaY, width: metaColWidth, height: metaH)
        ))
        xCursor += metaColWidth + bodyToMetaGap

        // Body columns right-to-left: line[last] at left, line[0] at right
        for idx in stride(from: bodyCols.count - 1, through: 0, by: -1) {
            let col = bodyCols[idx]
            built.append(ColumnDescriptor(
                attributed: col.fill,
                strokeAttributed: col.stroke,
                rect: CGRect(x: xCursor, y: contentTopY - col.h, width: bodyColWidth, height: col.h)
            ))
            xCursor += bodyColWidth
            if idx > 0 {
                xCursor += bodyGap
            }
        }

        if !minimalMode {
            xCursor += titleToBodyGap
            built.append(ColumnDescriptor(
                attributed: titleAttr,
                strokeAttributed: titleStroke,
                rect: CGRect(x: xCursor, y: contentTopY - titleH, width: titleColWidth, height: titleH)
            ))
            xCursor += titleColWidth
        }
        xCursor += 4

        return VerticalPoemLayout(
            columns: built,
            contentSize: NSSize(width: ceil(xCursor), height: ceil(totalHeight)),
            sealOriginInView: sealOrigin,
            favoriteHeartRect: heartRect,
            favoriteHeartFontSize: heartFontSize,
            accessibilityLabel: "\(titleText)，\(authorText)",
            accessibilityFullText: "\(titleText)\n\(metaText)\n" + lines.joined(separator: "\n")
        )
    }

    func verifyAllColumnsVisible() -> Bool {
        guard !columns.isEmpty else { return false }
        let frameAttrs = [kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue] as CFDictionary
        for col in columns {
            let path = CGPath(rect: col.rect, transform: nil)
            let setter = CTFramesetterCreateWithAttributedString(col.attributed)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: col.attributed.length), path, frameAttrs)
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length != col.attributed.length {
                return false
            }
        }
        return true
    }
}

/// Renders eligible 5-char and 7-char classical Chinese poems using CoreText native vertical layout
/// (right-to-left columns, top-to-bottom glyphs, vertical punctuation forms, and optional dual-pass outline).
final class VerticalPoemView: NSView {
    private var currentLayout: VerticalPoemLayout?
    private var currentPalette: PoemAttributedBuilder.Palette?
    private let favoriteHeartColor: NSColor = NSColor(srgbRed: 0.851, green: 0.290, blue: 0.220, alpha: 0.95)

    var contentSize: NSSize { currentLayout?.contentSize ?? .zero }
    var sealOriginInView: NSPoint { currentLayout?.sealOriginInView ?? .zero }
    var customAccessibilityLabel: String = ""
    private var accessibilityFullText: String = ""

    override var isFlipped: Bool { false }

    override var intrinsicContentSize: NSSize {
        contentSize
    }

    override func isAccessibilityElement() -> Bool {
        !accessibilityFullText.isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .staticText
    }

    override func accessibilityLabel() -> String? {
        customAccessibilityLabel.isEmpty ? nil : customAccessibilityLabel
    }

    override func accessibilityValue() -> Any? {
        accessibilityFullText
    }

    func update(
        poem: NormalizedPoem,
        isFavorite: Bool,
        settings: AppSettings,
        palette: PoemAttributedBuilder.Palette,
        minimalMode: Bool
    ) {
        let built = VerticalPoemLayout.build(
            poem: poem,
            isFavorite: isFavorite,
            settings: settings,
            palette: palette,
            minimalMode: minimalMode
        )
        currentLayout = built
        currentPalette = palette
        customAccessibilityLabel = built.accessibilityLabel
        accessibilityFullText = built.accessibilityFullText
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let palette = currentPalette,
              let layout = currentLayout else { return }
        let frameAttrs = [kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue] as CFDictionary

        for col in layout.columns {
            let path = CGPath(rect: col.rect, transform: nil)
            if palette.useOutline, let strokeAttr = col.strokeAttributed {
                context.saveGState()
                if palette.shadowAlpha > 0 {
                    context.setShadow(
                        offset: CGSize(width: 0, height: -0.5),
                        blur: palette.shadowBlur,
                        color: NSColor.black.withAlphaComponent(palette.shadowAlpha).cgColor
                    )
                }
                let setter = CTFramesetterCreateWithAttributedString(strokeAttr)
                let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: strokeAttr.length), path, frameAttrs)
                CTFrameDraw(frame, context)
                context.restoreGState()
            }

            context.saveGState()
            let setter = CTFramesetterCreateWithAttributedString(col.attributed)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: col.attributed.length), path, frameAttrs)
            CTFrameDraw(frame, context)
            context.restoreGState()
        }

        if let heartRect = layout.favoriteHeartRect {
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: layout.favoriteHeartFontSize),
                .foregroundColor: favoriteHeartColor,
                .paragraphStyle: para
            ]
            if palette.useOutline && palette.shadowAlpha > 0 {
                let shadow = NSShadow()
                shadow.shadowOffset = NSSize(width: 0, height: -0.5)
                shadow.shadowBlurRadius = palette.shadowBlur
                shadow.shadowColor = NSColor.black.withAlphaComponent(palette.shadowAlpha)
                attrs[.shadow] = shadow
            }
            NSAttributedString(string: "♥", attributes: attrs).draw(in: heartRect)
        }
    }

    func verifyAllColumnsVisible() -> Bool {
        currentLayout?.verifyAllColumnsVisible() ?? false
    }
}
