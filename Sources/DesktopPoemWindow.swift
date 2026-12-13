import AppKit
import QuartzCore

final class ScrollViewportContainer: NSView {
    var scrollFadeActive: Bool = false {
        didSet { updateFadeMask() }
    }

    override func layout() {
        super.layout()
        updateFadeMask()
    }

    private func updateFadeMask() {
        wantsLayer = true
        guard scrollFadeActive, bounds.height > 40 else {
            layer?.mask = nil
            return
        }
        let mask = (layer?.mask as? CAGradientLayer) ?? CAGradientLayer()
        mask.frame = bounds
        let feather = min(0.08, 16.0 / max(1.0, Double(bounds.height)))
        mask.colors = [
            NSColor.clear.cgColor,
            NSColor.white.cgColor,
            NSColor.white.cgColor,
            NSColor.clear.cgColor
        ]
        mask.locations = [
            0.0,
            NSNumber(value: feather),
            NSNumber(value: 1.0 - feather),
            1.0
        ]
        mask.startPoint = CGPoint(x: 0.5, y: 0.0)
        mask.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer?.mask = mask
    }
}

final class DesktopPoemWindow: NSWindow, NSWindowDelegate {
    private let rootContainer = NSView()
    private let glassBackground = NSVisualEffectView()
    private let paperBackground = NSView()
    private let dragOverlay = NSView()
    private let dragLabel = NSTextField(labelWithString: localized("拖动调整位置（右键或菜单锁定）"))

    private let contentStack = NSView()
    private let sealBadge = SealBadgeView(frame: NSRect(x: 0, y: 0, width: 17, height: 17))
    private let eyebrowView = OutlinedTextView()
    private let headerView = OutlinedTextView()
    private let dividerView = HairlineDividerView()
    private let scrollContainer = ScrollViewportContainer()
    private let scrollView = NSScrollView()
    private let bodyView = OutlinedTextView()

    private let hoverCapsule = NSVisualEffectView()
    private let prevButton = NSButton()
    private let nextButton = NSButton()
    private let favButton = NSButton()
    private let copyButton = NSButton()
    private var hoverTrackingArea: NSTrackingArea?

    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onToggleFavorite: (() -> Void)?
    var onCopy: (() -> Void)?
    var onMovedOffsets: ((Double, Double) -> Void)?

    private var currentSettings: AppSettings = AppSettings()
    private var currentPoemKey: String?
    private var isUnlocked: Bool = false
    private var isMouseInside: Bool = false

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 800, y: 400, width: 352, height: 320),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setupWindow()
        setupViews()
    }

    private func setupWindow() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        level = NSWindow.Level(rawValue: desktopLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        delegate = self
    }

    private func setupViews() {
        rootContainer.wantsLayer = true
        contentView = rootContainer

        glassBackground.material = .hudWindow
        glassBackground.blendingMode = .behindWindow
        glassBackground.state = .active
        glassBackground.wantsLayer = true
        glassBackground.layer?.cornerRadius = 18
        glassBackground.layer?.masksToBounds = true
        glassBackground.layer?.borderWidth = 0.5
        glassBackground.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        glassBackground.isHidden = true
        rootContainer.addSubview(glassBackground)

        paperBackground.wantsLayer = true
        paperBackground.layer?.backgroundColor = NSColor(srgbRed: 247/255.0, green: 243/255.0, blue: 233/255.0, alpha: 0.92).cgColor
        paperBackground.layer?.cornerRadius = 16
        paperBackground.layer?.borderWidth = 0.5
        paperBackground.layer?.borderColor = NSColor(srgbRed: 216/255.0, green: 207/255.0, blue: 190/255.0, alpha: 0.78).cgColor
        paperBackground.isHidden = true
        rootContainer.addSubview(paperBackground)

        dragOverlay.wantsLayer = true
        dragOverlay.layer?.cornerRadius = 16
        dragOverlay.layer?.borderWidth = 1.5
        dragOverlay.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.85).cgColor
        dragOverlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
        dragOverlay.isHidden = true
        rootContainer.addSubview(dragOverlay)

        dragLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        dragLabel.textColor = .white
        dragLabel.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.85)
        dragLabel.isBezeled = false
        dragLabel.drawsBackground = true
        dragLabel.isHidden = true
        dragOverlay.addSubview(dragLabel)

        contentStack.wantsLayer = true
        rootContainer.addSubview(contentStack)

        contentStack.addSubview(sealBadge)
        contentStack.addSubview(eyebrowView)
        contentStack.addSubview(headerView)
        contentStack.addSubview(dividerView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = bodyView
        scrollContainer.addSubview(scrollView)
        contentStack.addSubview(scrollContainer)

        setupHoverCapsule()
    }

    private func setupHoverCapsule() {
        hoverCapsule.material = .hudWindow
        hoverCapsule.blendingMode = .withinWindow
        hoverCapsule.state = .active
        hoverCapsule.wantsLayer = true
        hoverCapsule.layer?.cornerRadius = 14
        hoverCapsule.layer?.masksToBounds = true
        hoverCapsule.layer?.borderWidth = 0.5
        hoverCapsule.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        hoverCapsule.alphaValue = 0

        let buttons: [(NSButton, String, String, Selector)] = [
            (prevButton, "chevron.left", localized("上一首"), #selector(handlePrev)),
            (nextButton, "chevron.right", localized("下一首"), #selector(handleNext)),
            (favButton, "heart", localized("收藏 / 取消收藏"), #selector(handleFav)),
            (copyButton, "doc.on.doc", localized("复制全文"), #selector(handleCopy))
        ]

        var x: CGFloat = 6
        for (btn, symbol, tip, action) in buttons {
            btn.frame = NSRect(x: x, y: 2, width: 24, height: 24)
            btn.bezelStyle = .regularSquare
            btn.isBordered = false
            btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
            btn.contentTintColor = NSColor.white.withAlphaComponent(0.92)
            btn.toolTip = tip
            btn.target = self
            btn.action = action
            hoverCapsule.addSubview(btn)
            x += 26
        }
        hoverCapsule.frame = NSRect(x: 0, y: 0, width: x + 4, height: 28)
        rootContainer.addSubview(hoverCapsule)
    }

    @objc private func handlePrev() { onPrevious?() }
    @objc private func handleNext() { onNext?() }
    @objc private func handleFav() { onToggleFavorite?() }
    @objc private func handleCopy() {
        onCopy?()
        let okImage = NSImage(systemSymbolName: "checkmark", accessibilityDescription: localized("已复制"))?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        copyButton.image = okImage
        copyButton.contentTintColor = NSColor.systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: localized("复制全文"))?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
            self.updateCapsuleTint()
        }
    }

    func setUnlocked(_ unlocked: Bool) {
        isUnlocked = unlocked
        isMovableByWindowBackground = unlocked
        dragOverlay.isHidden = !unlocked
        dragLabel.isHidden = !unlocked
        if unlocked {
            dragLabel.sizeToFit()
            dragLabel.frame = NSRect(x: 12, y: rootContainer.bounds.height - 22, width: dragLabel.bounds.width + 8, height: 16)
        }
    }

    func render(poem: NormalizedPoem?, isFavorite: Bool, canGoPrevious: Bool, warnings: [String], settings: AppSettings) {
        let shouldCrossFade = (currentPoemKey != nil && poem?.key != currentPoemKey)
        currentPoemKey = poem?.key
        currentSettings = settings

        let palette = PoemAttributedBuilder.palette(for: settings)
        let padding: CGFloat = (settings.visualTheme == .transparent) ? 16 : 24
        let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxColumnWidth = max(200, screenFrame.width - 32 - padding * 2)

        let rawColumnWidth: CGFloat
        if let poem {
            rawColumnWidth = poem.displayWidth(baseWidth: settings.width, fontSize: settings.fontSize, autoWidth: settings.autoWidth)
        } else {
            rawColumnWidth = CGFloat(settings.width)
        }
        let columnWidth = min(maxColumnWidth, rawColumnWidth)
        let windowWidth = columnWidth + padding * 2

        // Theme background visibility
        glassBackground.isHidden = (settings.visualTheme != .frostedGlass)
        paperBackground.isHidden = (settings.visualTheme != .warmPaper)
        hasShadow = (settings.visualTheme != .transparent)

        // Seal & Eyebrow
        sealBadge.isHidden = (poem == nil)
        sealBadge.character = poem?.sealCharacter ?? "诗"
        sealBadge.showsDropShadow = palette.sealDropShadow
        eyebrowView.update(
            attributedString: PoemAttributedBuilder.buildEyebrow(palette: palette),
            width: columnWidth - 26,
            edgeColor: palette.edge,
            useOutline: palette.useOutline
        )

        // Header & Body
        if let poem {
            let headerAttr = PoemAttributedBuilder.buildHeader(poem: poem, isFavorite: isFavorite, settings: settings, palette: palette)
            headerView.update(attributedString: headerAttr, width: columnWidth, edgeColor: palette.edge, useOutline: palette.useOutline)

            let bodyAttr = PoemAttributedBuilder.buildBody(poem: poem, settings: settings, palette: palette)
            bodyView.update(attributedString: bodyAttr, width: columnWidth, edgeColor: palette.edge, useOutline: palette.useOutline)
        } else {
            let msg = warnings.isEmpty ? localized("当前范围没有匹配的诗歌，请检查诗库范围设置或添加私人诗歌。") : warnings.joined(separator: "\n")
            headerView.update(attributedString: NSAttributedString(string: ""), width: columnWidth, edgeColor: palette.edge, useOutline: palette.useOutline)
            bodyView.update(
                attributedString: PoemAttributedBuilder.buildEmptyOrWarning(msg, settings: settings, palette: palette),
                width: columnWidth,
                edgeColor: palette.edge,
                useOutline: palette.useOutline
            )
        }

        dividerView.lineColor = palette.divider
        dividerView.isHidden = (poem == nil)

        // Compute vertical layout (flipped coordinates inside contentStack? Let's place using standard AppKit bottom-up coordinates cleanly)
        let eyebrowRowH = max(17, eyebrowView.contentHeight)
        let headerH = poem == nil ? 0 : headerView.contentHeight
        let dividerH: CGFloat = poem == nil ? 0 : 1
        let maxBodyHeight = max(140, floor(screenFrame.height * 0.60))
        let actualBodyHeight = bodyView.contentHeight
        let scrollable = actualBodyHeight > maxBodyHeight
        let viewportHeight = min(actualBodyHeight, maxBodyHeight)

        let gapEyebrowToHeader: CGFloat = poem == nil ? 12 : 16
        let gapHeaderToDivider: CGFloat = poem == nil ? 0 : 10
        let gapDividerToBody: CGFloat = poem == nil ? 0 : 14

        let totalHeight = padding
            + eyebrowRowH
            + gapEyebrowToHeader
            + headerH
            + gapHeaderToDivider
            + dividerH
            + gapDividerToBody
            + viewportHeight
            + padding

        let clampedRight = min(CGFloat(settings.right), max(0, screenFrame.width - windowWidth - 16))
        let originX = max(screenFrame.minX + 16, screenFrame.maxX - clampedRight - windowWidth)
        let minTop = max(0, CGFloat(settings.top))
        let maxTop = max(0, screenFrame.height - totalHeight - 16)
        let effectiveTop = min(minTop, maxTop)
        let originY = screenFrame.maxY - effectiveTop - totalHeight

        setFrame(NSRect(x: originX, y: originY, width: windowWidth, height: totalHeight), display: false)
        let bounds = NSRect(x: 0, y: 0, width: windowWidth, height: totalHeight)
        rootContainer.frame = bounds
        glassBackground.frame = bounds
        paperBackground.frame = bounds
        dragOverlay.frame = bounds
        contentStack.frame = bounds

        if isUnlocked {
            dragLabel.sizeToFit()
            dragLabel.frame = NSRect(x: 12, y: totalHeight - 22, width: dragLabel.bounds.width + 8, height: 16)
        }

        var cursorY = totalHeight - padding - eyebrowRowH
        if poem != nil {
            sealBadge.frame = NSRect(x: padding, y: cursorY + (eyebrowRowH - 17) * 0.5, width: 17, height: 17)
            eyebrowView.frame = NSRect(x: padding + 24, y: cursorY + (eyebrowRowH - eyebrowView.contentHeight) * 0.5, width: columnWidth - 24, height: eyebrowView.contentHeight)
        } else {
            eyebrowView.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: eyebrowView.contentHeight)
        }

        cursorY -= gapEyebrowToHeader
        if poem != nil {
            cursorY -= headerH
            headerView.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: headerH)
            cursorY -= gapHeaderToDivider
            cursorY -= dividerH
            dividerView.frame = NSRect(x: padding, y: cursorY, width: 44, height: 1)
            cursorY -= gapDividerToBody
        }

        cursorY -= viewportHeight
        scrollContainer.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: viewportHeight)
        scrollView.frame = scrollContainer.bounds
        bodyView.frame = NSRect(x: 0, y: 0, width: columnWidth, height: actualBodyHeight)
        bodyView.scroll(NSPoint(x: 0, y: 0))
        scrollContainer.scrollFadeActive = scrollable

        hoverCapsule.frame = NSRect(
            x: windowWidth - hoverCapsule.bounds.width - max(10, padding - 4),
            y: totalHeight - padding - 24,
            width: hoverCapsule.bounds.width,
            height: 28
        )

        prevButton.isEnabled = canGoPrevious
        prevButton.alphaValue = canGoPrevious ? 1.0 : 0.35
        favButton.image = NSImage(
            systemSymbolName: isFavorite ? "heart.fill" : "heart",
            accessibilityDescription: localized("收藏")
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        updateCapsuleTint(isFavorite: isFavorite)
        refreshTrackingArea()

        if shouldCrossFade {
            contentStack.alphaValue = 0.0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                contentStack.animator().alphaValue = 1.0
            }
        } else {
            contentStack.alphaValue = 1.0
        }

        if !settings.showHoverControls {
            hoverCapsule.alphaValue = 0
        }
    }

    private func updateCapsuleTint(isFavorite: Bool? = nil) {
        let fav = isFavorite ?? false
        let iconTint = NSColor.white.withAlphaComponent(0.92)
        prevButton.contentTintColor = iconTint
        nextButton.contentTintColor = iconTint
        copyButton.contentTintColor = iconTint
        favButton.contentTintColor = fav
            ? NSColor(srgbRed: 0.851, green: 0.290, blue: 0.220, alpha: 1.0)
            : iconTint
    }

    private func refreshTrackingArea() {
        if let existing = hoverTrackingArea {
            rootContainer.removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: rootContainer.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        rootContainer.addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isMouseInside = true
        guard currentSettings.showHoverControls, !isUnlocked else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            hoverCapsule.animator().alphaValue = 1.0
        }
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            hoverCapsule.animator().alphaValue = 0.0
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard isUnlocked else { return }
        let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newRight = max(0, Double(screenFrame.maxX - frame.maxX))
        let newTop = max(0, Double(screenFrame.maxY - frame.maxY))
        onMovedOffsets?(newRight, newTop)
    }
}
