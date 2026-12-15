import AppKit
import CoreText
import Foundation

/// Pure Foundation + CoreText vertical classical poetry layout, decoupled from NSView so headless CI tests can verify geometry without a WindowServer session.
struct VerticalPoemLayout {
    /// Test-only override used by the visual comparison capture.  Production
    /// uses 0.4 × body size, capped at 8 pt, so every glyph remains inside the
    /// view for long titles and small cards.
    static var contentDownshiftOverride: CGFloat?

    enum ColumnRole: Equatable {
        case meta
        case body(Int)
        case title
    }

    struct ColumnDescriptor {
        let attributed: NSAttributedString
        let strokeAttributed: NSAttributedString?
        let rect: CGRect
        let role: ColumnRole
    }

    struct GlyphBox {
        let columnIndex: Int
        let lineIndex: Int
        let charIndex: Int   // UTF-16 offset in the joined bodyText (includes "\n" separators)
        let charLength: Int
        let rect: CGRect
    }

    let columns: [ColumnDescriptor]
    let bodyText: String
    let bodyGlyphBoxes: [GlyphBox]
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
            rect: CGRect(x: metaColX, y: metaY, width: metaColWidth, height: metaH),
            role: .meta
        ))
        xCursor += metaColWidth + bodyToMetaGap

        // Body columns right-to-left: line[last] at left, line[0] at right
        for idx in stride(from: bodyCols.count - 1, through: 0, by: -1) {
            let col = bodyCols[idx]
            built.append(ColumnDescriptor(
                attributed: col.fill,
                strokeAttributed: col.stroke,
                rect: CGRect(x: xCursor, y: contentTopY - col.h, width: bodyColWidth, height: col.h),
                role: .body(idx)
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
                rect: CGRect(x: xCursor, y: contentTopY - titleH, width: titleColWidth, height: titleH),
                role: .title
            ))
            xCursor += titleColWidth
        }
        xCursor += 4

        // Build a linear selection text (visible vertical lines joined by
        // meaningful newlines) and per-glyph boxes for body columns only.
        // Title, colophon/seal column and favorite heart never enter selection.
        let bodyText = lines.joined(separator: "\n")
        var lineStarts: [Int] = []
        var running = 0
        for (idx, line) in lines.enumerated() {
            lineStarts.append(running)
            running += (line as NSString).length
            if idx < lines.count - 1 { running += 1 }
        }
        var boxesByKey: [String: GlyphBox] = [:]
        var orderedKeys: [String] = []
        for (columnIndex, column) in built.enumerated() {
            guard case .body(let lineIndex) = column.role, lineIndex < lines.count else { continue }
            let line = lines[lineIndex]
            let nsLine = line as NSString
            let frameAttrs = [kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue] as CFDictionary
            let path = CGPath(rect: column.rect, transform: nil)
            let setter = CTFramesetterCreateWithAttributedString(column.attributed)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: column.attributed.length), path, frameAttrs)
            let ctLines = CTFrameGetLines(frame) as? [CTLine] ?? []
            var origins = [CGPoint](repeating: .zero, count: ctLines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            for (lineIdx, ctLine) in ctLines.enumerated() {
                let runs = CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? []
                for run in runs {
                    let count = CTRunGetGlyphCount(run)
                    guard count > 0 else { continue }
                    var glyphs = [CGGlyph](repeating: 0, count: count)
                    var positions = [CGPoint](repeating: .zero, count: count)
                    var indices = [CFIndex](repeating: 0, count: count)
                    CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                    CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                    CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
                    let runAttrs = CTRunGetAttributes(run) as NSDictionary
                    let runFont = runAttrs[kCTFontAttributeName] as! CTFont
                    for j in 0..<count {
                        let charIdx = Int(indices[j])
                        guard charIdx >= 0, charIdx < nsLine.length else { continue }
                        var glyph = glyphs[j]
                        var bounds = CGRect.zero
                        CTFontGetBoundingRectsForGlyphs(runFont, .horizontal, &glyph, &bounds, 1)
                        bounds = bounds.standardized
                        let sequence = nsLine.rangeOfComposedCharacterSequence(at: charIdx)
                        let absolute = lineStarts[lineIndex] + sequence.location
                        let rect = CGRect(
                            x: column.rect.minX + origins[lineIdx].x + positions[j].x + bounds.minX,
                            y: column.rect.minY + origins[lineIdx].y + positions[j].y + bounds.minY,
                            width: max(2, bounds.width),
                            height: max(2, bounds.height)
                        )
                        let key = "\(columnIndex)-\(lineIndex)-\(sequence.location)"
                        if let existing = boxesByKey[key] {
                            boxesByKey[key] = GlyphBox(
                                columnIndex: existing.columnIndex,
                                lineIndex: existing.lineIndex,
                                charIndex: existing.charIndex,
                                charLength: existing.charLength,
                                rect: existing.rect.union(rect)
                            )
                        } else {
                            boxesByKey[key] = GlyphBox(
                                columnIndex: columnIndex,
                                lineIndex: lineIndex,
                                charIndex: absolute,
                                charLength: sequence.length,
                                rect: rect
                            )
                            orderedKeys.append(key)
                        }
                    }
                }
            }
        }
        let bodyGlyphBoxes = orderedKeys.compactMap { boxesByKey[$0] }

        return VerticalPoemLayout(
            columns: built,
            bodyText: bodyText,
            bodyGlyphBoxes: bodyGlyphBoxes,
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
final class VerticalPoemView: NSView, NSMenuDelegate {
    private var currentLayout: VerticalPoemLayout?
    private var currentPalette: PoemAttributedBuilder.Palette?

    var contentSize: NSSize { currentLayout?.contentSize ?? .zero }
    var sealOriginInView: NSPoint { currentLayout?.sealOriginInView ?? .zero }
    var customAccessibilityLabel: String = ""
    private var accessibilityFullText: String = ""

    // MARK: - In-place text selection (vertical RTL columns, visible body only)

    var allowsTextSelection = false
    var allowsExcerptExtraction = true
    var onSelectionInteractionChanged: ((Bool) -> Void)?
    var onExtractSelection: ((String) -> Void)?
    var onFallbackMenu: ((NSEvent) -> NSMenu?)?
    private(set) var selectionAnchor: Int = 0
    private(set) var selectionCurrent: Int = 0
    private var isDraggingSelection = false
    private var selectionInteractionActive = false
    private var selectionMenuTracking = false
    private enum SelectionDragMode { case character, word, sentence }
    private var selectionDragMode: SelectionDragMode = .character
    private var selectionUnitAnchor: NSRange?
    private var selectionDragUnits: [NSRange] = []

    var selectedRange: NSRange {
        let length = ((currentLayout?.bodyText ?? "") as NSString).length
        let lo = min(max(0, min(selectionAnchor, selectionCurrent)), length)
        let hi = min(max(0, max(selectionAnchor, selectionCurrent)), length)
        return NSRange(location: lo, length: max(0, hi - lo))
    }

    var hasSelection: Bool { selectedRange.length > 0 }

    var selectedText: String {
        let range = selectedRange
        guard range.length > 0, let layout = currentLayout else { return "" }
        return (layout.bodyText as NSString).substring(with: range)
    }

    func clearSelection() {
        let changed = selectionAnchor != 0 || selectionCurrent != 0
        selectionAnchor = 0
        selectionCurrent = 0
        isDraggingSelection = false
        resetSelectionDragState()
        if changed { needsDisplay = true }
        endSelectionInteractionIfNeeded()
    }

    private func resetSelectionDragState() {
        selectionDragMode = .character
        selectionUnitAnchor = nil
        selectionDragUnits = []
    }

    private func beginSelectionInteraction() {
        guard !selectionInteractionActive else { return }
        selectionInteractionActive = true
        onSelectionInteractionChanged?(true)
    }

    private func endSelectionInteractionIfNeeded() {
        guard selectionInteractionActive, !isDraggingSelection, !selectionMenuTracking else { return }
        selectionInteractionActive = false
        onSelectionInteractionChanged?(false)
    }

    func selectionRects() -> [NSRect] {
        let range = selectedRange
        guard range.length > 0, let layout = currentLayout else { return [] }
        let end = NSMaxRange(range)
        return layout.bodyGlyphBoxes.compactMap { box in
            let boxEnd = box.charIndex + box.charLength
            return box.charIndex < end && boxEnd > range.location ? box.rect : nil
        }
    }

    /// Composed-cluster start index of the visible body glyph under `point`.
    private func selectionCharacterIndex(at point: NSPoint, requireGlyphHit: Bool) -> Int? {
        guard let layout = currentLayout, !layout.bodyGlyphBoxes.isEmpty else { return nil }
        let boxes = layout.bodyGlyphBoxes
        if requireGlyphHit {
            guard boxes.contains(where: { $0.rect.insetBy(dx: -3, dy: -3).contains(point) }) else { return nil }
        }
        var best: VerticalPoemLayout.GlyphBox?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for box in boxes {
            let dx = max(max(box.rect.minX - point.x, 0), point.x - box.rect.maxX)
            let dy = max(max(box.rect.minY - point.y, 0), point.y - box.rect.maxY)
            let distance = dx * dx + dy * dy
            let exact = box.rect.insetBy(dx: -3, dy: -3).contains(point)
            let score = exact ? distance - 1_000_000 : distance
            if score < bestDistance {
                bestDistance = score
                best = box
            }
        }
        return best?.charIndex
    }

    private func selectionBaselinePoint() -> NSPoint {
        guard let first = selectionRects().first else { return .zero }
        return NSPoint(x: first.midX, y: first.midY)
    }

    private func selectionHitIndex(at point: NSPoint, requireGlyphHit: Bool) -> Int? {
        guard let layout = currentLayout, !layout.bodyGlyphBoxes.isEmpty else { return nil }
        let boxes = layout.bodyGlyphBoxes
        if requireGlyphHit {
            let hit = boxes.contains { $0.rect.insetBy(dx: -3, dy: -3).contains(point) }
            if !hit { return nil }
        }
        var best: VerticalPoemLayout.GlyphBox?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for box in boxes {
            let dx = max(max(box.rect.minX - point.x, 0), point.x - box.rect.maxX)
            let dy = max(max(box.rect.minY - point.y, 0), point.y - box.rect.maxY)
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                best = box
            }
        }
        guard let box = best else { return nil }
        // AppKit non-flipped coordinates: vertical text runs top -> bottom
        // (decreasing y).  Above the midpoint inserts before, below after.
        let insertAfter: Bool
        if point.y > box.rect.maxY {
            insertAfter = false
        } else if point.y < box.rect.minY {
            insertAfter = true
        } else {
            insertAfter = point.y < box.rect.midY
        }
        return insertAfter ? box.charIndex + box.charLength : box.charIndex
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard allowsTextSelection else {
            return onFallbackMenu?(event) ?? super.menu(for: event)
        }
        let point = convert(event.locationInWindow, from: nil)
        if hasSelection, selectionRects().contains(where: { $0.insetBy(dx: -3, dy: -3).contains(point) }) {
            selectionMenuTracking = true
            beginSelectionInteraction()
            return PoementTextSelection.makeMenu(
                target: self,
                allowExtract: allowsExcerptExtraction && !selectedText.isEmpty,
                extractAction: #selector(extractSelectionMenuAction(_:)),
                copyAction: #selector(copySelectionMenuAction(_:)),
                lookupAction: #selector(lookupSelectionMenuAction(_:)),
                delegate: self
            )
        }
        if hasSelection { clearSelection() }
        return onFallbackMenu?(event) ?? super.menu(for: event)
    }

    func menuDidClose(_ menu: NSMenu) {
        selectionMenuTracking = false
        endSelectionInteractionIfNeeded()
    }

    @objc private func extractSelectionMenuAction(_ sender: Any?) {
        guard allowsExcerptExtraction else { return }
        let text = selectedText
        guard !text.isEmpty else { return }
        onExtractSelection?(text)
    }

    @objc private func copySelectionMenuAction(_ sender: Any?) {
        let text = selectedText
        guard !text.isEmpty else { return }
        PoementTextSelection.copyToPasteboard(text)
    }

    @objc private func lookupSelectionMenuAction(_ sender: Any?) {
        let text = selectedText
        guard !text.isEmpty else { return }
        PoementTextSelection.lookup(text, in: self, baselinePoint: selectionBaselinePoint())
    }

    // When this view is selectable, AppKit must not start a background
    // window drag before the view sees mouse-down; otherwise an unlocked
    // desktop card would move instead of selecting text.  A drag that starts
    // on blank body area forwards to performWindowDrag explicitly below when
    // the window is unlocked (isMovableByWindowBackground).
    override var mouseDownCanMoveWindow: Bool {
        allowsTextSelection ? false : super.mouseDownCanMoveWindow
    }

    override func mouseDown(with event: NSEvent) {
        guard allowsTextSelection else {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let clickCount = max(1, event.clickCount)
        if clickCount >= 2, let charIndex = selectionCharacterIndex(at: point, requireGlyphHit: true) {
            guard let layout = currentLayout else { return }
            let nsString = layout.bodyText as NSString
            if clickCount == 2 {
                let units = PoementTextUnits.wordUnits(in: nsString)
                if let unit = PoementTextUnits.unit(containing: charIndex, in: units) {
                    selectionDragMode = .word
                    selectionDragUnits = units
                    selectionUnitAnchor = unit
                    selectionAnchor = unit.location
                    selectionCurrent = NSMaxRange(unit)
                } else {
                    let fallback = nsString.rangeOfComposedCharacterSequence(at: charIndex)
                    selectionDragMode = .word
                    selectionDragUnits = [fallback]
                    selectionUnitAnchor = fallback
                    selectionAnchor = fallback.location
                    selectionCurrent = NSMaxRange(fallback)
                }
                isDraggingSelection = true
                beginSelectionInteraction()
                needsDisplay = true
                return
            } else {
                let units = PoementTextUnits.sentenceUnits(in: nsString)
                if let unit = PoementTextUnits.unit(containing: charIndex, in: units) {
                    selectionDragMode = .sentence
                    selectionDragUnits = units
                    selectionUnitAnchor = unit
                    selectionAnchor = unit.location
                    selectionCurrent = NSMaxRange(unit)
                    isDraggingSelection = true
                    beginSelectionInteraction()
                    needsDisplay = true
                    return
                }
                if hasSelection { clearSelection() }
                resetSelectionDragState()
                return
            }
        }
        guard let index = selectionHitIndex(at: point, requireGlyphHit: true) else {
            if hasSelection { clearSelection() }
            resetSelectionDragState()
            if let window, window.isMovableByWindowBackground {
                window.performDrag(with: event)
            } else {
                super.mouseDown(with: event)
            }
            return
        }
        resetSelectionDragState()
        selectionAnchor = index
        selectionCurrent = index
        isDraggingSelection = true
        beginSelectionInteraction()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingSelection else {
            super.mouseDragged(with: event)
            return
        }
        _ = autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        switch selectionDragMode {
        case .character:
            if let index = selectionHitIndex(at: point, requireGlyphHit: false), index != selectionCurrent {
                selectionCurrent = index
                needsDisplay = true
            }
        case .word, .sentence:
            guard let anchor = selectionUnitAnchor, !selectionDragUnits.isEmpty,
                  let layout = currentLayout else { return }
            let length = ((layout.bodyText) as NSString).length
            guard length > 0 else { return }
            let targetIndex: Int
            if let ci = selectionCharacterIndex(at: point, requireGlyphHit: false) {
                targetIndex = ci
            } else if let boundary = selectionHitIndex(at: point, requireGlyphHit: false) {
                targetIndex = max(0, min(boundary >= length ? length - 1 : boundary, length - 1))
            } else {
                return
            }
            guard let target = PoementTextUnits.nearestUnit(to: targetIndex, in: selectionDragUnits) else { return }
            let start = min(anchor.location, target.location)
            let end = max(NSMaxRange(anchor), NSMaxRange(target))
            if selectionAnchor != start || selectionCurrent != end {
                selectionAnchor = start
                selectionCurrent = end
                needsDisplay = true
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingSelection {
            isDraggingSelection = false
            resetSelectionDragState()
            endSelectionInteractionIfNeeded()
            needsDisplay = true
        } else {
            super.mouseUp(with: event)
        }
    }

    #if POEMENT_SELF_TESTS
    var testingBodyGlyphBoxes: [VerticalPoemLayout.GlyphBox] { currentLayout?.bodyGlyphBoxes ?? [] }
    var testingTextColumnRects: [NSRect] { (currentLayout?.columns ?? []).map(\.rect) }
    /// Glyph ink boxes for non-body columns (title and colophon) so UI tests
    /// can prove top-right controls do not cover title/meta glyphs.
    var testingNonBodyGlyphRects: [NSRect] {
        guard let layout = currentLayout else { return [] }
        let frameAttrs = [kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue] as CFDictionary
        var rects: [NSRect] = []
        for col in layout.columns {
            guard case .body = col.role else {
                let path = CGPath(rect: col.rect, transform: nil)
                let setter = CTFramesetterCreateWithAttributedString(col.attributed)
                let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: col.attributed.length), path, frameAttrs)
                let ctLines = CTFrameGetLines(frame) as? [CTLine] ?? []
                var origins = [CGPoint](repeating: .zero, count: ctLines.count)
                CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
                for (lineIdx, ctLine) in ctLines.enumerated() {
                    for run in (CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? []) {
                        let count = CTRunGetGlyphCount(run)
                        guard count > 0 else { continue }
                        var glyphs = [CGGlyph](repeating: 0, count: count)
                        var positions = [CGPoint](repeating: .zero, count: count)
                        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                        let runAttrs = CTRunGetAttributes(run) as NSDictionary
                        guard let runFontAny = runAttrs[kCTFontAttributeName as String] else { continue }
                        let runFont = runFontAny as! CTFont
                        for j in 0..<count {
                            var glyph = glyphs[j]
                            var bounds = CGRect.zero
                            CTFontGetBoundingRectsForGlyphs(runFont, .horizontal, &glyph, &bounds, 1)
                            bounds = bounds.standardized
                            let rect = CGRect(
                                x: col.rect.minX + origins[lineIdx].x + positions[j].x + bounds.minX,
                                y: col.rect.minY + origins[lineIdx].y + positions[j].y + bounds.minY,
                                width: max(2, bounds.width),
                                height: max(2, bounds.height)
                            )
                            rects.append(rect)
                        }
                    }
                }
                continue
            }
        }
        return rects
    }
    var testingBodyText: String { currentLayout?.bodyText ?? "" }
    func testingGlyphCenter(forCharacterIndex index: Int) -> NSPoint? {
        guard let box = currentLayout?.bodyGlyphBoxes.first(where: { index >= $0.charIndex && index < $0.charIndex + $0.charLength }) else { return nil }
        return NSPoint(x: box.rect.midX, y: box.rect.midY)
    }
    func testingSelectCharacters(from start: Int, to end: Int) {
        let length = ((currentLayout?.bodyText ?? "") as NSString).length
        selectionAnchor = max(0, min(start, length))
        selectionCurrent = max(0, min(end, length))
        needsDisplay = true
    }
    #endif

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
        let previousBody = currentLayout?.bodyText
        currentLayout = built
        currentPalette = palette
        customAccessibilityLabel = built.accessibilityLabel
        accessibilityFullText = built.accessibilityFullText
        if previousBody != nil && previousBody != built.bodyText {
            let hadSelection = selectionAnchor != 0 || selectionCurrent != 0 || isDraggingSelection
            selectionAnchor = 0
            selectionCurrent = 0
            isDraggingSelection = false
            resetSelectionDragState()
            if hadSelection { endSelectionInteractionIfNeeded() }
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let palette = currentPalette,
              let layout = currentLayout else { return }
        let frameAttrs = [kCTFrameProgressionAttributeName as String: CTFrameProgression.rightToLeft.rawValue] as CFDictionary

        if hasSelection {
            let rects = selectionRects()
            if !rects.isEmpty {
                NSColor.controlAccentColor.withAlphaComponent(0.34).setFill()
                for rect in rects {
                    NSBezierPath(
                        roundedRect: rect.insetBy(dx: -1.5, dy: -1.5),
                        xRadius: 3.5,
                        yRadius: 3.5
                    ).fill()
                }
            }
        }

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
                .foregroundColor: palette.heartColor,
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
