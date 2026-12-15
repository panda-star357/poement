import AppKit
import CoreText
import Foundation

final class SealBadgeView: NSView {
    private let labelLayer = CATextLayer()
    private let borderLayer = CALayer()
    var character: String = "诗" {
        didSet {
            labelLayer.string = character
        }
    }
    var sealColor: NSColor = NSColor(srgbRed: 0.722, green: 0.231, blue: 0.165, alpha: 0.94) {
        didSet {
            layer?.backgroundColor = sealColor.cgColor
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

final class OutlinedTextView: NSView, NSMenuDelegate {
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

    // MARK: - In-place text selection (desktop poem body)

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
        let length = fillStorage.length
        let lo = min(max(0, min(selectionAnchor, selectionCurrent)), length)
        let hi = min(max(0, max(selectionAnchor, selectionCurrent)), length)
        return NSRange(location: lo, length: max(0, hi - lo))
    }

    var hasSelection: Bool { selectedRange.length > 0 }

    var selectedText: String {
        let range = selectedRange
        guard range.length > 0 else { return "" }
        return (fillStorage.string as NSString).substring(with: range)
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

    func selectionRects(for range: NSRange) -> [NSRect] {
        guard range.length > 0, fillStorage.length > 0, range.location >= 0, NSMaxRange(range) <= fillStorage.length else { return [] }
        fillLayout.ensureLayout(for: fillContainer)
        let glyphRange = fillLayout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphRange.length > 0 else { return [] }
        var rects: [NSRect] = []
        fillLayout.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, lineGlyphRange, _ in
            let intersection = NSIntersectionRange(lineGlyphRange, glyphRange)
            guard intersection.length > 0 else { return }
            let rect = self.fillLayout.boundingRect(forGlyphRange: intersection, in: self.fillContainer)
            if rect.width > 0.5 && rect.height > 0.5 {
                rects.append(rect)
            } else {
                // Selection covering only a line break: show a small caret-like box at the line end.
                let thin = NSRect(x: max(usedRect.minX, usedRect.maxX - 2), y: usedRect.minY, width: 4, height: max(4, usedRect.height))
                rects.append(thin)
            }
        }
        return rects
    }

    private func snappedBoundary(_ index: Int, in string: NSString, preferAfter: Bool) -> Int {
        if index <= 0 { return 0 }
        if index >= string.length { return string.length }
        let sequence = string.rangeOfComposedCharacterSequence(at: index)
        if index == sequence.location || index == NSMaxRange(sequence) { return index }
        return preferAfter ? NSMaxRange(sequence) : sequence.location
    }

    private func selectionHitIndex(at point: NSPoint, requireGlyphHit: Bool) -> Int? {
        guard fillStorage.length > 0 else { return nil }
        fillLayout.ensureLayout(for: fillContainer)
        let glyphCount = fillLayout.numberOfGlyphs
        guard glyphCount > 0 else { return nil }
        var fraction: CGFloat = 0
        let glyphIndex = fillLayout.glyphIndex(for: point, in: fillContainer, fractionOfDistanceThroughGlyph: &fraction)
        let clamped = max(0, min(glyphIndex, glyphCount - 1))
        if requireGlyphHit {
            var hit = false
            for gi in Set([clamped, max(0, clamped - 1), min(glyphCount - 1, clamped + 1)]) {
                let box = fillLayout.boundingRect(forGlyphRange: NSRange(location: gi, length: 1), in: fillContainer)
                if !box.isEmpty && box.insetBy(dx: -3, dy: -3).contains(point) {
                    hit = true
                    break
                }
            }
            if !hit {
                let lineRect = fillLayout.lineFragmentUsedRect(forGlyphAt: clamped, effectiveRange: nil)
                let tolerance = lineRect.insetBy(dx: -3, dy: -3)
                if tolerance.contains(point) && point.x >= lineRect.minX - 3 && point.x <= lineRect.maxX + 3 {
                    hit = true
                }
            }
            if !hit { return nil }
        }
        var candidate: Int
        if glyphIndex >= glyphCount {
            let last = fillLayout.characterRange(forGlyphRange: NSRange(location: glyphCount - 1, length: 1), actualGlyphRange: nil)
            candidate = NSMaxRange(last)
        } else {
            let range = fillLayout.characterRange(forGlyphRange: NSRange(location: clamped, length: 1), actualGlyphRange: nil)
            candidate = fraction > 0.5 ? NSMaxRange(range) : range.location
        }
        let nsString = fillStorage.string as NSString
        return snappedBoundary(candidate, in: nsString, preferAfter: fraction > 0.5)
    }

    /// Character index (composed-cluster start) of the glyph under `point`.
    /// Used by native double/triple-click word and sentence selection so the
    /// clicked glyph itself is resolved (not the insertion boundary used by
    /// character drags).
    private func selectionCharacterIndex(at point: NSPoint, requireGlyphHit: Bool) -> Int? {
        guard fillStorage.length > 0 else { return nil }
        fillLayout.ensureLayout(for: fillContainer)
        let glyphCount = fillLayout.numberOfGlyphs
        guard glyphCount > 0 else { return nil }
        var fraction: CGFloat = 0
        let glyphIndex = fillLayout.glyphIndex(for: point, in: fillContainer, fractionOfDistanceThroughGlyph: &fraction)
        let clamped = max(0, min(glyphIndex, glyphCount - 1))
        if requireGlyphHit {
            var hit = false
            for gi in Set([clamped, max(0, clamped - 1), min(glyphCount - 1, clamped + 1)]) {
                let box = fillLayout.boundingRect(forGlyphRange: NSRange(location: gi, length: 1), in: fillContainer)
                if !box.isEmpty && box.insetBy(dx: -3, dy: -3).contains(point) {
                    hit = true
                    break
                }
            }
            if !hit {
                let lineRect = fillLayout.lineFragmentUsedRect(forGlyphAt: clamped, effectiveRange: nil)
                let tolerance = lineRect.insetBy(dx: -3, dy: -3)
                if tolerance.contains(point) && point.x >= lineRect.minX - 3 && point.x <= lineRect.maxX + 3 {
                    hit = true
                }
            }
            if !hit { return nil }
        }
        let charRange = fillLayout.characterRange(forGlyphRange: NSRange(location: clamped, length: 1), actualGlyphRange: nil)
        guard charRange.length > 0 else { return nil }
        let nsString = fillStorage.string as NSString
        guard nsString.length > 0 else { return nil }
        let start = max(0, min(charRange.location, nsString.length - 1))
        return nsString.rangeOfComposedCharacterSequence(at: start).location
    }

    private func selectionBaselinePoint() -> NSPoint {
        guard let first = selectionRects(for: selectedRange).first else { return .zero }
        return NSPoint(x: first.minX + 2, y: first.minY + first.height * 0.8)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard allowsTextSelection else {
            return onFallbackMenu?(event) ?? super.menu(for: event)
        }
        let point = convert(event.locationInWindow, from: nil)
        if hasSelection, selectionRects(for: selectedRange).contains(where: { $0.insetBy(dx: -3, dy: -3).contains(point) }) {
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
            let nsString = fillStorage.string as NSString
            if clickCount == 2 {
                // Double-click: native word selection (Chinese natural
                // segmentation, whole English words, composed-character safe;
                // fallback to a single composed character).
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
                // Triple-click (and higher native click counts): select the
                // semantic poetic sentence; holding the third click and
                // dragging expands/retracts sentence by sentence.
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
                // No sentence on this glyph (blank line / empty content).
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
            guard let anchor = selectionUnitAnchor, !selectionDragUnits.isEmpty, fillStorage.length > 0 else { return }
            let length = fillStorage.length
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
    func testingSelectCharacters(from start: Int, to end: Int) {
        let length = fillStorage.length
        selectionAnchor = max(0, min(start, length))
        selectionCurrent = max(0, min(end, length))
        needsDisplay = true
    }

    func testingGlyphRect(forCharacterIndex index: Int) -> NSRect? {
        guard fillStorage.length > 0, index >= 0, index < fillStorage.length else { return nil }
        fillLayout.ensureLayout(for: fillContainer)
        let glyphRange = fillLayout.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        guard glyphRange.length > 0 else { return nil }
        let rect = fillLayout.boundingRect(forGlyphRange: glyphRange, in: fillContainer)
        return rect.isEmpty ? nil : rect
    }

    func testingGlyphCenter(forCharacterIndex index: Int) -> NSPoint? {
        guard let rect = testingGlyphRect(forCharacterIndex: index) else { return nil }
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    func testingSelectionRects() -> [NSRect] {
        selectionRects(for: selectedRange)
    }

    func testingHitIndex(at point: NSPoint, requireGlyphHit: Bool) -> Int? {
        selectionHitIndex(at: point, requireGlyphHit: requireGlyphHit)
    }
    #endif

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

        let previousString = fillStorage.string
        fillStorage.setAttributedString(attributedString)
        if previousString != attributedString.string {
            let hadSelection = selectionAnchor != 0 || selectionCurrent != 0 || isDraggingSelection
            selectionAnchor = 0
            selectionCurrent = 0
            isDraggingSelection = false
            resetSelectionDragState()
            if hadSelection { endSelectionInteractionIfNeeded() }
        }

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

        if hasSelection {
            let rects = selectionRects(for: selectedRange)
            if !rects.isEmpty {
                NSColor.controlAccentColor.withAlphaComponent(0.34).setFill()
                for rect in rects {
                    NSBezierPath(
                        roundedRect: rect.insetBy(dx: -1.5, dy: -1.5),
                        xRadius: 3,
                        yRadius: 3
                    ).fill()
                }
            }
        }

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
    private static let fontCacheLock = NSLock()
    private static var fontCache: [String: NSFont] = [:]
    private static let availablePostScriptNames: Set<String> = {
        Set((CTFontManagerCopyAvailablePostScriptNames() as? [String]) ?? [])
    }()

    private static func installedFont(named names: [String], size: CGFloat, fallback: () -> NSFont) -> NSFont {
        for name in names {
            if availablePostScriptNames.contains(name), let font = NSFont(name: name, size: size) {
                return font
            }
        }
        return fallback()
    }

    private static func cachedFont(key: String, resolve: () -> NSFont) -> NSFont {
        fontCacheLock.lock()
        if let hit = fontCache[key] {
            fontCacheLock.unlock()
            return hit
        }
        fontCacheLock.unlock()

        let resolved = resolve()
        fontCacheLock.lock()
        fontCache[key] = resolved
        fontCacheLock.unlock()
        return resolved
    }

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
        let sealBackgroundColor: NSColor
        let heartColor: NSColor

        init(
            primary: NSColor,
            secondary: NSColor,
            parallelEnglish: NSColor,
            edge: NSColor,
            divider: NSColor,
            useOutline: Bool,
            strokeWidth: CGFloat,
            shadowBlur: CGFloat,
            shadowAlpha: CGFloat,
            sealDropShadow: Bool,
            sealBackgroundColor: NSColor = NSColor(srgbRed: 0.722, green: 0.231, blue: 0.165, alpha: 0.94),
            heartColor: NSColor = PoementVisuals.heartLight
        ) {
            self.primary = primary
            self.secondary = secondary
            self.parallelEnglish = parallelEnglish
            self.edge = edge
            self.divider = divider
            self.useOutline = useOutline
            self.strokeWidth = strokeWidth
            self.shadowBlur = shadowBlur
            self.shadowAlpha = shadowAlpha
            self.sealDropShadow = sealDropShadow
            self.sealBackgroundColor = sealBackgroundColor
            self.heartColor = heartColor
        }
    }

    struct ExcerptResult {
        let attributed: NSAttributedString
        let isTruncated: Bool
        let totalLines: Int
    }

    static func palette(for settings: AppSettings, isSystemDark: Bool = false) -> Palette {
        switch settings.resolvedTheme(isSystemDark: isSystemDark) {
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
                sealDropShadow: true,
                heartColor: isLightText ? PoementVisuals.heartDark : PoementVisuals.heartLight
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
                sealDropShadow: false,
                heartColor: isLightText ? PoementVisuals.heartDark : PoementVisuals.heartLight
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
                sealDropShadow: false,
                heartColor: PoementVisuals.heartLight
            )
        case .moonWhite:
            let ink = NSColor(srgbRed: 53/255.0, green: 69/255.0, blue: 74/255.0, alpha: 1.0)       // #35454A
            let muted = NSColor(srgbRed: 108/255.0, green: 124/255.0, blue: 128/255.0, alpha: 1.0) // #6C7C80
            let eng = NSColor(srgbRed: 78/255.0, green: 94/255.0, blue: 99/255.0, alpha: 1.0)      // #4E5E63
            let seal = NSColor(srgbRed: 181/255.0, green: 69/255.0, blue: 54/255.0, alpha: 0.94)  // #B54536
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
                sealDropShadow: false,
                sealBackgroundColor: seal,
                heartColor: PoementVisuals.heartLight
            )
        case .celadon:
            let ink = NSColor(srgbRed: 52/255.0, green: 75/255.0, blue: 69/255.0, alpha: 1.0)       // #344B45
            let muted = NSColor(srgbRed: 99/255.0, green: 123/255.0, blue: 116/255.0, alpha: 1.0)  // #637B74
            let eng = NSColor(srgbRed: 72/255.0, green: 97/255.0, blue: 90/255.0, alpha: 1.0)      // #48615A
            let seal = NSColor(srgbRed: 174/255.0, green: 65/255.0, blue: 53/255.0, alpha: 0.94)  // #AE4135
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
                sealDropShadow: false,
                sealBackgroundColor: seal,
                heartColor: PoementVisuals.heartLight
            )
        case .nightInk:
            let ink = NSColor(srgbRed: 227/255.0, green: 223/255.0, blue: 213/255.0, alpha: 1.0)   // #E3DFD5
            let muted = NSColor(srgbRed: 166/255.0, green: 161/255.0, blue: 150/255.0, alpha: 1.0) // #A6A196
            let eng = NSColor(srgbRed: 201/255.0, green: 196/255.0, blue: 184/255.0, alpha: 1.0)   // #C9C4B8
            let seal = NSColor(srgbRed: 198/255.0, green: 107/255.0, blue: 87/255.0, alpha: 0.94)  // #C66B57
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
                sealDropShadow: false,
                sealBackgroundColor: seal,
                heartColor: PoementVisuals.heartDark
            )
        }
    }

    static func titleFont(style: FontStyle, size: CGFloat) -> NSFont {
        cachedFont(key: "title-\(style.rawValue)-\(Int(round(size * 10)))") {
            switch style {
            case .songti:
                return installedFont(
                    named: ["STSongti-SC-Bold", "STSongti-SC-Regular", "PingFangSC-Medium", "HiraginoSansGB-W6", "HiraginoSansGB-W3"],
                    size: size
                ) { NSFont.systemFont(ofSize: size, weight: .semibold) }
            case .kaiti:
                return installedFont(
                    named: ["STKaitiSC-Bold", "STKaitiSC-Regular", "STKaiti", "STSongti-SC-Bold", "PingFangSC-Medium", "HiraginoSansGB-W6"],
                    size: size
                ) { NSFont.systemFont(ofSize: size, weight: .semibold) }
            case .pingfang:
                return installedFont(
                    named: ["PingFangSC-Medium", "PingFangSC-Regular", "HiraginoSansGB-W6", "HiraginoSansGB-W3", "STSongti-SC-Bold"],
                    size: size
                ) { NSFont.systemFont(ofSize: size, weight: .medium) }
            }
        }
    }

    static func chineseBodyFont(style: FontStyle, size: CGFloat) -> NSFont {
        cachedFont(key: "body-\(style.rawValue)-\(Int(round(size * 10)))") {
            switch style {
            case .songti:
                return installedFont(
                    named: ["STSongti-SC-Regular", "STSong", "PingFangSC-Regular", "HiraginoSansGB-W3"],
                    size: size
                ) { NSFont.systemFont(ofSize: size) }
            case .kaiti:
                return installedFont(
                    named: ["STKaitiSC-Regular", "STKaiti", "STSongti-SC-Regular", "PingFangSC-Regular", "HiraginoSansGB-W3"],
                    size: size
                ) { NSFont.systemFont(ofSize: size) }
            case .pingfang:
                return installedFont(
                    named: ["PingFangSC-Regular", "HiraginoSansGB-W3", "STSongti-SC-Regular"],
                    size: size
                ) { NSFont.systemFont(ofSize: size) }
            }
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

    static func buildEyebrow(palette: Palette, subtitle: String? = nil, maxWidth: CGFloat? = nil) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 0
        para.lineBreakMode = .byTruncatingTail
        let base = NSMutableAttributedString(string: localized("片刻 · 诗"), attributes: [
            .font: font,
            .foregroundColor: palette.secondary,
            .kern: 3.2,
            .paragraphStyle: para
        ])
        guard let subtitle, !subtitle.isEmpty else { return base }
        let subtitleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: palette.secondary.withAlphaComponent(0.78),
            .kern: 0.6,
            .paragraphStyle: para
        ]
        let prefix = "  ·  "
        func makeFull(_ text: String) -> NSMutableAttributedString {
            let out = NSMutableAttributedString(attributedString: base)
            out.append(NSAttributedString(string: text, attributes: subtitleAttrs))
            return out
        }
        let full = makeFull(prefix + subtitle)
        guard let maxWidth, full.size().width > maxWidth else { return full }
        // Narrow cards: secondary pin/status hints must never be covered by the
        // top-right tools or collapse into a dangling bracket/ellipsis. Hide
        // the hint when there is no meaningful room; otherwise keep a graceful
        // tail-truncated label. Full pin timing remains available in the
        // paperclip tooltip.
        let remaining = maxWidth - base.size().width
        guard remaining >= 64 else { return base }
        let characters = Array(subtitle)
        var keep = characters.count
        while keep > 0 {
            let candidate = makeFull(prefix + String(characters.prefix(keep)) + "…")
            if candidate.size().width <= maxWidth {
                return candidate
            }
            keep -= 1
        }
        return base
    }

    enum VerseLayoutStyle {
        case classicalRegularCentered
        case classicalCiOrIrregular
        case classicalLeft
        case modernOrForeign
    }

    static func verseLayoutStyle(for poem: NormalizedPoem, centered: Bool) -> VerseLayoutStyle {
        if poem.group != .classical {
            return .modernOrForeign
        }
        if centered && poem.isRegularClassicalVerse {
            return .classicalRegularCentered
        }
        if poem.isCi || !poem.isRegularClassicalVerse {
            return .classicalCiOrIrregular
        }
        return .classicalLeft
    }

    static func buildHeader(poem: NormalizedPoem, isFavorite: Bool, settings: AppSettings, palette: Palette, centered: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let fMode = poem.effectiveForeignMode(settings: settings)
        let titleParts = poem.displayTitleParts(readingMode: settings.readingMode, foreignMode: fMode)
        let authorText = poem.localizedAuthor(readingMode: settings.readingMode, foreignMode: fMode)

        let titlePara = NSMutableParagraphStyle()
        titlePara.alignment = centered ? .center : .left
        titlePara.lineHeightMultiple = 1.42
        titlePara.paragraphSpacing = (titleParts.subtitle == nil) ? 6 : 3

        let tFont = settings.importedFont(size: CGFloat(settings.titleFontSize)) ?? titleFont(style: settings.fontStyle, size: CGFloat(settings.titleFontSize))
        out.append(NSAttributedString(string: titleParts.mainTitle + "\n", attributes: [
            .font: tFont,
            .foregroundColor: palette.primary,
            .kern: 2.0,
            .paragraphStyle: titlePara
        ]))

        if let subtitle = titleParts.subtitle {
            let subPara = NSMutableParagraphStyle()
            subPara.alignment = centered ? .center : .left
            subPara.lineHeightMultiple = 1.3
            subPara.paragraphSpacing = 5
            let subSize = CGFloat(max(12.5, settings.fontSize * 0.76))
            let subFont = settings.importedFont(size: subSize) ?? chineseBodyFont(style: settings.fontStyle, size: subSize)
            out.append(NSAttributedString(string: subtitle + "\n", attributes: [
                .font: subFont,
                .foregroundColor: palette.secondary.withAlphaComponent(0.90),
                .kern: 1.0,
                .paragraphStyle: subPara
            ]))
        }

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
            out.append(NSAttributedString(string: "  ♥", attributes: [
                .font: NSFont.systemFont(ofSize: authorSize * 0.92),
                .foregroundColor: palette.heartColor,
                .paragraphStyle: authorPara
            ]))
        }

        return out
    }

    static func buildMinimalFooter(poem: NormalizedPoem, isFavorite: Bool, settings: AppSettings, palette: Palette, centered: Bool) -> NSAttributedString {
        let fMode = poem.effectiveForeignMode(settings: settings)
        let titleParts = poem.displayTitleParts(readingMode: settings.readingMode, foreignMode: fMode)
        let authorText = poem.localizedAuthor(readingMode: settings.readingMode, foreignMode: fMode)

        let para = NSMutableParagraphStyle()
        para.alignment = centered ? .center : .right
        para.lineHeightMultiple = 1.2

        let sigSize = CGFloat(max(12.0, settings.fontSize * 0.68))
        let sigFont = settings.importedFont(size: sigSize) ?? chineseBodyFont(style: settings.fontStyle, size: sigSize)
        let sigText = "\(authorText) · \(titleParts.mainTitle)"
        let out = NSMutableAttributedString(string: sigText, attributes: [
            .font: sigFont,
            .foregroundColor: palette.secondary.withAlphaComponent(0.92),
            .kern: 1.0,
            .paragraphStyle: para
        ])
        if isFavorite {
            out.append(NSAttributedString(string: "  ♥", attributes: [
                .font: NSFont.systemFont(ofSize: sigSize * 0.92),
                .foregroundColor: palette.heartColor,
                .paragraphStyle: para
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
            appendVerseBlock(poem.translation, font: zhFont, color: palette.primary, secondaryColor: palette.secondary, fontSize: fontSize, topGap: 0, layoutStyle: .modernOrForeign, to: out)
            if fMode == .bilingual && poem.language == "en" {
                appendVerseBlock(poem.text, font: enFont, color: palette.parallelEnglish, secondaryColor: palette.secondary, fontSize: fontSize, topGap: 22, layoutStyle: .modernOrForeign, to: out)
            }
            return out
        }

        let primaryFont = (poem.language == "en") ? enFont : zhFont
        let layoutStyle = verseLayoutStyle(for: poem, centered: centered)
        let effectiveText = poem.displayBodyText()
        let out = NSMutableAttributedString()
        appendVerseBlock(effectiveText, font: primaryFont, color: palette.primary, secondaryColor: palette.secondary, fontSize: fontSize, topGap: 0, layoutStyle: layoutStyle, to: out)
        return out
    }

    /// Revisit-excerpt quote: the saved text is the visual center and is
    /// rendered verbatim.  No trimming, punctuation changes, quote decoration
    /// or line reflow other than natural wrapping is applied.
    static func buildRevisitExcerptQuote(
        text: String,
        language: String,
        settings: AppSettings,
        palette: Palette,
        centered: Bool
    ) -> NSAttributedString {
        let quoteSize = CGFloat(settings.fontSize) + 2.0
        let font: NSFont
        if language == "en" {
            font = settings.importedFont(size: quoteSize) ?? englishFont(style: settings.fontStyle, size: quoteSize)
        } else {
            font = settings.importedFont(size: quoteSize) ?? chineseBodyFont(style: settings.fontStyle, size: quoteSize)
        }
        let para = NSMutableParagraphStyle()
        para.alignment = centered ? .center : .left
        para.lineSpacing = quoteSize * 0.42
        para.paragraphSpacing = 0
        para.firstLineHeadIndent = 0
        para.headIndent = 0
        let lines = text.components(separatedBy: "\n")
        let out = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            let content = index == lines.count - 1 ? line : line + "\n"
            out.append(NSAttributedString(string: content, attributes: [
                .font: font,
                .foregroundColor: palette.primary,
                .paragraphStyle: para
            ]))
        }
        return out
    }

    /// Revisit-excerpt attribution: title and author step back to a restrained
    /// source line, followed by translator and excerpt season metadata.
    static func buildRevisitExcerptSource(
        poem: NormalizedPoem,
        settings: AppSettings,
        palette: Palette,
        centered: Bool
    ) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let sourcePara = NSMutableParagraphStyle()
        sourcePara.alignment = centered ? .center : .left
        sourcePara.lineHeightMultiple = 1.25
        sourcePara.paragraphSpacing = 3
        let sourceSize = CGFloat(max(12.0, settings.fontSize * 0.72))
        let sourceFont = settings.importedFont(size: sourceSize) ?? chineseBodyFont(style: settings.fontStyle, size: sourceSize)
        let attribution = localized("《%@》 · %@", poem.title, poem.author)
        out.append(NSAttributedString(string: attribution, attributes: [
            .font: sourceFont,
            .foregroundColor: palette.secondary,
            .paragraphStyle: sourcePara
        ]))
        let metaText = poem.era.trimmingCharacters(in: .whitespacesAndNewlines)
        if !metaText.isEmpty {
            let metaPara = NSMutableParagraphStyle()
            metaPara.alignment = centered ? .center : .left
            metaPara.lineHeightMultiple = 1.2
            let metaSize = CGFloat(max(10.5, settings.fontSize * 0.64))
            let metaFont = settings.importedFont(size: metaSize) ?? chineseBodyFont(style: settings.fontStyle, size: metaSize)
            out.append(NSAttributedString(string: "\n" + metaText, attributes: [
                .font: metaFont,
                .foregroundColor: palette.secondary.withAlphaComponent(0.78),
                .paragraphStyle: metaPara
            ]))
        }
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
            displayText = poem.displayBodyText()
            displayFont = (poem.language == "en") ? enFont : zhFont
        }

        let linesCount = displayText.components(separatedBy: CharacterSet.newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .count
        let layoutStyle: VerseLayoutStyle = (poem.language == "zh" && poem.group == .classical)
            ? verseLayoutStyle(for: poem, centered: centered)
            : .modernOrForeign
        let excerptText = pickFittingTextExcerpt(rawText: displayText, font: displayFont, color: palette.primary, secondaryColor: palette.secondary, fontSize: fontSize, layoutStyle: layoutStyle, width: width, maxHeight: maxHeight)
        let out = NSMutableAttributedString()
        appendVerseBlock(excerptText, font: displayFont, color: palette.primary, secondaryColor: palette.secondary, fontSize: fontSize, topGap: 0, layoutStyle: layoutStyle, to: out)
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
        secondaryColor: NSColor,
        fontSize: CGFloat,
        layoutStyle: VerseLayoutStyle,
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
                appendVerseBlock(candidate, font: font, color: color, secondaryColor: secondaryColor, fontSize: fontSize, topGap: 0, layoutStyle: layoutStyle, to: attr)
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
            appendVerseBlock(candidate, font: font, color: color, secondaryColor: secondaryColor, fontSize: fontSize, topGap: 0, layoutStyle: layoutStyle, to: attr)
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
        secondaryColor: NSColor,
        fontSize: CGFloat,
        topGap: CGFloat,
        layoutStyle: VerseLayoutStyle,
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

        let lineSpacing: CGFloat
        let stanzaGap: CGFloat
        let normalGap: CGFloat
        switch layoutStyle {
        case .classicalRegularCentered:
            lineSpacing = fontSize * 0.26
            normalGap = fontSize * 0.14
            stanzaGap = fontSize * 0.90
        case .classicalCiOrIrregular:
            lineSpacing = fontSize * 0.30
            normalGap = fontSize * 0.18
            stanzaGap = fontSize * 0.95
        case .classicalLeft:
            lineSpacing = fontSize * 0.28
            normalGap = fontSize * 0.16
            stanzaGap = fontSize * 0.90
        case .modernOrForeign:
            lineSpacing = fontSize * 0.34
            normalGap = fontSize * 0.16
            stanzaGap = fontSize * 1.05
        }

        let trailingPuncts = CharacterSet(charactersIn: "，。！？；：、")
        let openingPuncts = CharacterSet(charactersIn: "“‘（《「『")
        let noteSize = max(12.5, fontSize * 0.72)
        let noteFont = NSFont(descriptor: font.fontDescriptor, size: noteSize) ?? NSFont.systemFont(ofSize: noteSize)
        let noteColor = secondaryColor.withAlphaComponent(0.84)
        var inNoteSection = false

        for (index, entry) in nonEmptyEntries.enumerated() {
            var isNoteStart = false
            if !inNoteSection && NormalizedPoem.isEditorialNoteMarker(entry.line) {
                inNoteSection = true
                isNoteStart = true
            }

            let para = NSMutableParagraphStyle()
            let lineFont: NSFont
            let lineColor: NSColor

            if inNoteSection {
                para.alignment = .left
                para.firstLineHeadIndent = 0
                para.headIndent = 0
                para.lineSpacing = noteSize * 0.32
                if index == 0 {
                    para.paragraphSpacingBefore = topGap
                } else {
                    para.paragraphSpacingBefore = isNoteStart ? fontSize * 1.05 : noteSize * 0.42
                }
                lineFont = noteFont
                lineColor = noteColor
            } else {
                switch layoutStyle {
                case .classicalRegularCentered:
                    para.alignment = .center
                    let hasTrailingPunct = entry.line.unicodeScalars.last.map { trailingPuncts.contains($0) } ?? false
                    let hasOpeningPunct = entry.line.unicodeScalars.first.map { openingPuncts.contains($0) } ?? false
                    // Shift line slightly right so the Hanzi block visually centers despite trailing CJK punctuation.
                    let opticalShift = (hasTrailingPunct && !hasOpeningPunct) ? fontSize * 0.65 : 0
                    para.firstLineHeadIndent = opticalShift
                    para.headIndent = opticalShift
                case .classicalCiOrIrregular, .classicalLeft, .modernOrForeign:
                    para.alignment = .left
                    para.firstLineHeadIndent = 0
                    para.headIndent = 0
                }
                para.lineSpacing = lineSpacing
                if index == 0 {
                    para.paragraphSpacingBefore = topGap
                } else {
                    para.paragraphSpacingBefore = entry.isStanzaStart ? stanzaGap : normalGap
                }
                lineFont = font
                lineColor = color
            }

            let suffix = (index == nonEmptyEntries.count - 1) ? "" : "\n"
            if index == 0 && target.length > 0 {
                target.append(NSAttributedString(string: "\n"))
            }
            target.append(NSAttributedString(string: entry.line + suffix, attributes: [
                .font: lineFont,
                .foregroundColor: lineColor,
                .paragraphStyle: para
            ]))
        }
    }
}
