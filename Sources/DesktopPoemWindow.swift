import AppKit
import QuartzCore

final class PoemCardRootView: NSView {
    var onMenuForEvent: ((NSEvent) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenuForEvent?(event)
    }
}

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
    private let rootContainer = PoemCardRootView()
    private let glassBackground = NSVisualEffectView()
    private let glassScrimLayer = CALayer()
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
    private let expandButton = NSButton()
    private let minimalFooterView = OutlinedTextView()
    private let verticalView = VerticalPoemView()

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
    var onOpenFullReader: (() -> Void)?
    var onOffsetsSettled: ((Double, Double) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onUserScrolled: (() -> Void)?
    var contextMenuProvider: ((NormalizedPoem?) -> NSMenu?)?

    private var currentSettings: AppSettings = AppSettings()
    private var currentPoemKey: String?
    private var currentPoem: NormalizedPoem?
    private var currentIsFavorite: Bool = false
    private var currentCanGoPrevious: Bool = false
    private var currentWarnings: [String] = []
    private var currentPinNote: String? = nil

    private var isUnlocked: Bool = false
    private var isProgrammaticScroll: Bool = false
    private var dragSaveWork: DispatchWorkItem?
    private var pendingOffsets: (Double, Double)?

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

    deinit {
        NotificationCenter.default.removeObserver(self)
        dragSaveWork?.cancel()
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
        rootContainer.onMenuForEvent = { [weak self] _ in
            guard let self else { return nil }
            return self.contextMenuProvider?(self.currentPoem)
        }
        contentView = rootContainer

        glassBackground.material = .hudWindow
        glassBackground.blendingMode = .behindWindow
        glassBackground.state = .active
        glassBackground.wantsLayer = true
        glassBackground.layer?.cornerRadius = 18
        glassBackground.layer?.masksToBounds = true
        glassBackground.layer?.borderWidth = 0.5
        glassBackground.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        glassScrimLayer.backgroundColor = NSColor(srgbRed: 18/255.0, green: 22/255.0, blue: 28/255.0, alpha: 0.24).cgColor
        glassBackground.layer?.addSublayer(glassScrimLayer)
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
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScrollBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        scrollContainer.addSubview(scrollView)
        contentStack.addSubview(scrollContainer)

        expandButton.isBordered = false
        expandButton.bezelStyle = .inline
        expandButton.target = self
        expandButton.action = #selector(handleExpandFullReader)
        expandButton.isHidden = true
        contentStack.addSubview(expandButton)

        minimalFooterView.isHidden = true
        contentStack.addSubview(minimalFooterView)

        verticalView.isHidden = true
        contentStack.addSubview(verticalView)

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
    @objc private func handleFav() {
        guard currentPoem?.isExcerptDisplay != true else { return }
        onToggleFavorite?()
    }
    @objc private func handleExpandFullReader() { onOpenFullReader?() }

    @objc private func handleCopy() {
        onCopy?()
        let okImage = NSImage(systemSymbolName: "checkmark", accessibilityDescription: localized("已复制"))?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        copyButton.image = okImage
        copyButton.contentTintColor = NSColor.systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            let isExcerpt = self.currentPoem?.isExcerptDisplay == true
            let desc = isExcerpt ? localized("复制摘录") : localized("复制全文")
            self.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: desc)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
            self.copyButton.toolTip = desc
            self.updateCapsuleTint(isFavorite: self.currentIsFavorite)
        }
    }

    @objc private func handleScrollBoundsDidChange(_ note: Notification) {
        guard !isProgrammaticScroll else { return }
        onUserScrolled?()
    }

    func setUnlocked(_ unlocked: Bool) {
        isUnlocked = unlocked
        isMovableByWindowBackground = unlocked
        dragOverlay.isHidden = !unlocked
        dragLabel.isHidden = !unlocked
        if unlocked {
            dragLabel.sizeToFit()
            dragLabel.frame = NSRect(x: 12, y: rootContainer.bounds.height - 22, width: dragLabel.bounds.width + 8, height: 16)
            hoverCapsule.alphaValue = 0
        } else {
            dragSaveWork?.cancel()
            dragSaveWork = nil
            if let (r, t) = pendingOffsets {
                pendingOffsets = nil
                onOffsetsSettled?(r, t)
            }
        }
    }

    func repositionForScreenChange() {
        render(
            poem: currentPoem,
            isFavorite: currentIsFavorite,
            canGoPrevious: currentCanGoPrevious,
            warnings: currentWarnings,
            settings: currentSettings,
            isNewPoem: false,
            pinNote: currentPinNote
        )
    }

    var isExpandButtonVisible: Bool {
        !expandButton.isHidden
    }

    var isVerticalLayoutActive: Bool {
        !verticalView.isHidden
    }

    var testingVerticalViewFrame: NSRect? {
        verticalView.isHidden ? nil : verticalView.frame
    }

    var testingVerticalContentSize: NSSize {
        verticalView.contentSize
    }

    var testingVerticalView: NSView? {
        verticalView.isHidden ? nil : verticalView
    }

    var testingContentStack: NSView {
        contentStack
    }

    var isMinimalLayoutActive: Bool {
        currentSettings.minimalMode
    }

    var currentScrollY: CGFloat {
        scrollView.contentView.bounds.origin.y
    }

    func scrollBodyForTesting(y: CGFloat) {
        isProgrammaticScroll = true
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        isProgrammaticScroll = false
    }

    func render(
        poem: NormalizedPoem?,
        isFavorite: Bool,
        canGoPrevious: Bool,
        warnings: [String],
        settings: AppSettings,
        isNewPoem: Bool = true,
        pinNote: String? = nil
    ) {
        let shouldCrossFade = isNewPoem
            && currentPoemKey != nil
            && poem?.key != currentPoemKey
            && settings.enableFadeTransition
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let savedScrollOrigin = scrollView.contentView.bounds.origin
        let isSamePoem = (poem?.key == currentPoemKey)
        let isExcerptDisplay = poem?.isExcerptDisplay == true

        currentPoemKey = poem?.key
        currentPoem = poem
        currentIsFavorite = isFavorite
        currentCanGoPrevious = canGoPrevious
        currentWarnings = warnings
        currentSettings = settings
        currentPinNote = pinNote

        let isSystemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let activeTheme = settings.resolvedTheme(isSystemDark: isSystemDark)
        let palette = PoemAttributedBuilder.palette(for: settings, isSystemDark: isSystemDark)
        let padding: CGFloat = (activeTheme == .transparent) ? 16 : 24
        let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxColumnWidth = max(200, screenFrame.width - 32 - padding * 2)

        glassBackground.isHidden = (activeTheme != .frostedGlass)
        let solidThemes: [VisualTheme] = [.warmPaper, .moonWhite, .celadon, .nightInk]
        paperBackground.isHidden = !solidThemes.contains(activeTheme)
        if solidThemes.contains(activeTheme) {
            let bgColor: NSColor
            let borderColor: NSColor
            switch activeTheme {
            case .warmPaper:
                bgColor = NSColor(srgbRed: 247/255.0, green: 243/255.0, blue: 233/255.0, alpha: 0.92)
                borderColor = NSColor(srgbRed: 216/255.0, green: 207/255.0, blue: 190/255.0, alpha: 0.78)
            case .moonWhite:
                bgColor = NSColor(srgbRed: 238/255.0, green: 242/255.0, blue: 242/255.0, alpha: 0.93)
                borderColor = NSColor(srgbRed: 210/255.0, green: 220/255.0, blue: 220/255.0, alpha: 0.85)
            case .celadon:
                bgColor = NSColor(srgbRed: 220/255.0, green: 232/255.0, blue: 227/255.0, alpha: 0.93)
                borderColor = NSColor(srgbRed: 191/255.0, green: 211/255.0, blue: 203/255.0, alpha: 0.85)
            case .nightInk:
                bgColor = NSColor(srgbRed: 34/255.0, green: 38/255.0, blue: 39/255.0, alpha: 0.93)
                borderColor = NSColor(srgbRed: 56/255.0, green: 62/255.0, blue: 64/255.0, alpha: 0.88)
            default:
                bgColor = .clear
                borderColor = .clear
            }
            paperBackground.layer?.backgroundColor = bgColor.cgColor
            paperBackground.layer?.borderColor = borderColor.cgColor
        }
        hasShadow = (activeTheme != .transparent)

        sealBadge.isHidden = (poem == nil)
        sealBadge.character = poem?.sealCharacter ?? "诗"
        sealBadge.sealColor = palette.sealBackgroundColor
        sealBadge.showsDropShadow = palette.sealDropShadow

        // Mode A: Native CoreText Traditional Vertical Layout (only when eligible & fits comfortably on screen)
        if let poem, poem.shouldUseVerticalLayout(settings: settings) {
            verticalView.update(poem: poem, isFavorite: isFavorite, settings: settings, palette: palette, minimalMode: settings.minimalMode)
            let vSize = verticalView.contentSize
            let maxVertW = min(580.0, screenFrame.width * 0.52)
            let maxVertH = screenFrame.height * 0.72
            if vSize.width + padding * 2 <= maxVertW && vSize.height + padding * 2 <= maxVertH {
                eyebrowView.customAccessibilityLabel = localized("片刻 · 诗")
                eyebrowView.update(
                    attributedString: PoemAttributedBuilder.buildEyebrow(palette: palette, subtitle: pinNote),
                    width: max(120, vSize.width),
                    palette: palette
                )
                let showEyebrow = !settings.minimalMode
                let eyebrowRowH = showEyebrow ? max(17, eyebrowView.contentHeight) : 0
                let eyebrowGap: CGFloat = showEyebrow ? 12 : 0
                let contentW = max(vSize.width, showEyebrow ? 150 : 0)
                let windowWidth = contentW + padding * 2
                let totalHeight = padding + eyebrowRowH + eyebrowGap + vSize.height + padding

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
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                glassScrimLayer.frame = bounds
                CATransaction.commit()
                paperBackground.frame = bounds
                dragOverlay.frame = bounds
                contentStack.frame = bounds

                if isUnlocked {
                    dragLabel.sizeToFit()
                    dragLabel.frame = NSRect(x: 12, y: totalHeight - 22, width: dragLabel.bounds.width + 8, height: 16)
                }

                eyebrowView.isHidden = !showEyebrow
                headerView.isHidden = true
                dividerView.isHidden = true
                scrollContainer.isHidden = true
                scrollContainer.scrollFadeActive = false
                expandButton.isHidden = true
                minimalFooterView.isHidden = true
                verticalView.isHidden = false

                if showEyebrow {
                    eyebrowView.frame = NSRect(x: padding, y: totalHeight - padding - eyebrowRowH, width: contentW, height: eyebrowRowH)
                }
                let vertX = padding + (contentW - vSize.width) * 0.5
                verticalView.frame = NSRect(x: vertX, y: padding, width: vSize.width, height: vSize.height)
                sealBadge.frame = NSRect(
                    x: vertX + verticalView.sealOriginInView.x,
                    y: padding + verticalView.sealOriginInView.y,
                    width: 17,
                    height: 17
                )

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
                        ctx.duration = 0.35
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        contentStack.animator().alphaValue = 1.0
                    }
                } else {
                    contentStack.alphaValue = 1.0
                }
                updateExcerptControls(isExcerpt: isExcerptDisplay)
                if !settings.showHoverControls {
                    hoverCapsule.alphaValue = 0
                }
                return
            }
        }

        // Mode B (Minimal Horizontal) / Mode C (Standard Horizontal)
        verticalView.isHidden = true
        scrollContainer.isHidden = false

        let rawColumnWidth: CGFloat
        if let poem {
            rawColumnWidth = poem.displayWidth(baseWidth: settings.width, fontSize: settings.fontSize, titleFontSize: settings.titleFontSize, autoWidth: settings.autoWidth)
        } else {
            rawColumnWidth = CGFloat(settings.width)
        }
        let columnWidth = min(maxColumnWidth, rawColumnWidth)
        let windowWidth = columnWidth + padding * 2

        let isClassicalCentered = poem?.shouldCenterBody(settings: settings) ?? false
        let isMinimalHorizontal = (poem != nil) && settings.minimalMode

        eyebrowView.isHidden = isMinimalHorizontal
        headerView.isHidden = isMinimalHorizontal || (poem == nil)
        dividerView.isHidden = isMinimalHorizontal || (poem == nil)
        minimalFooterView.isHidden = !isMinimalHorizontal

        eyebrowView.customAccessibilityLabel = localized("片刻 · 诗")
        eyebrowView.update(
            attributedString: PoemAttributedBuilder.buildEyebrow(palette: palette, subtitle: pinNote),
            width: columnWidth - 26,
            palette: palette
        )

        var isTruncatedExcerpt = false
        var totalPoemLines = 0
        var scrollableBodyAttr: NSAttributedString? = nil

        if let poem {
            let fMode = poem.effectiveForeignMode(settings: settings)
            let locTitle = poem.localizedTitle(readingMode: settings.readingMode, foreignMode: fMode)
            let locAuthor = poem.localizedAuthor(readingMode: settings.readingMode, foreignMode: fMode)

            headerView.customAccessibilityLabel = localized("标题与作者")
            let headerAttr = PoemAttributedBuilder.buildHeader(
                poem: poem,
                isFavorite: isFavorite,
                settings: settings,
                palette: palette,
                centered: isClassicalCentered
            )
            headerView.update(attributedString: headerAttr, width: columnWidth, palette: palette)

            bodyView.customAccessibilityLabel = "\(locTitle)，\(locAuthor)"
            if settings.longPoemMode == .excerpt && !isExcerptDisplay {
                let excerptLimit = min(340.0, floor(screenFrame.height * 0.40))
                let res = PoemAttributedBuilder.buildExcerptBody(
                    poem: poem,
                    settings: settings,
                    palette: palette,
                    centered: isClassicalCentered,
                    width: columnWidth,
                    maxHeight: excerptLimit
                )
                isTruncatedExcerpt = res.isTruncated
                totalPoemLines = res.totalLines
                bodyView.update(attributedString: res.attributed, width: columnWidth, palette: palette)
            } else {
                let bodyAttr = PoemAttributedBuilder.buildBody(
                    poem: poem,
                    settings: settings,
                    palette: palette,
                    centered: isClassicalCentered
                )
                scrollableBodyAttr = bodyAttr
                bodyView.update(attributedString: bodyAttr, width: columnWidth, palette: palette)
            }
        } else {
            let msg = warnings.isEmpty
                ? localized("当前范围内没有可轮播的诗歌，可在诗库浏览器的「管理」中恢复。")
                : warnings.joined(separator: "\n")
            headerView.customAccessibilityLabel = ""
            headerView.update(attributedString: NSAttributedString(string: ""), width: columnWidth, palette: palette)
            bodyView.customAccessibilityLabel = localized("提示")
            bodyView.update(
                attributedString: PoemAttributedBuilder.buildEmptyOrWarning(msg, palette: palette),
                width: columnWidth,
                palette: palette
            )
        }

        dividerView.lineColor = palette.divider
        dividerView.isCentered = isClassicalCentered
        dividerView.isHidden = isMinimalHorizontal || (poem == nil)

        if isMinimalHorizontal, let poem {
            minimalFooterView.customAccessibilityLabel = localized("标题与作者")
            minimalFooterView.update(
                attributedString: PoemAttributedBuilder.buildMinimalFooter(
                    poem: poem,
                    isFavorite: isFavorite,
                    settings: settings,
                    palette: palette,
                    centered: isClassicalCentered
                ),
                width: max(80, columnWidth - 24),
                palette: palette
            )
        }

        if isTruncatedExcerpt {
            expandButton.isHidden = false
            let para = NSMutableParagraphStyle()
            para.alignment = isClassicalCentered ? .center : .left
            let titleAttr = NSAttributedString(
                string: localized("全诗 %@ 行 · 展开 ›", String(describing: totalPoemLines)),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: palette.secondary.withAlphaComponent(0.78),
                    .paragraphStyle: para
                ]
            )
            expandButton.attributedTitle = titleAttr
        } else {
            expandButton.isHidden = true
        }
        if isExcerptDisplay {
            expandButton.isHidden = true
        }

        let eyebrowRowH = isMinimalHorizontal ? 0 : max(17, eyebrowView.contentHeight)
        let headerH = (isMinimalHorizontal || poem == nil) ? 0 : headerView.contentHeight
        let dividerH: CGFloat = (isMinimalHorizontal || poem == nil) ? 0 : 1
        let maxBodyHeight = max(140, floor(screenFrame.height * 0.60))
        var actualBodyHeight = bodyView.contentHeight
        let scrollable = (settings.longPoemMode == .scroll || isExcerptDisplay) && (actualBodyHeight > maxBodyHeight)
        let bodyRenderWidth = scrollable ? max(160, columnWidth - 14) : columnWidth
        if scrollable, let scrollableBodyAttr {
            bodyView.update(attributedString: scrollableBodyAttr, width: bodyRenderWidth, palette: palette)
            actualBodyHeight = bodyView.contentHeight
        }
        let viewportHeight = (settings.longPoemMode == .excerpt && !isExcerptDisplay)
            ? actualBodyHeight
            : min(actualBodyHeight, maxBodyHeight)
        let expandRowH: CGFloat = isTruncatedExcerpt ? 24 : 0
        let gapToExpand: CGFloat = isTruncatedExcerpt ? 8 : 0

        let gapEyebrowToHeader: CGFloat = isMinimalHorizontal ? 0 : (poem == nil ? 12 : 16)
        let gapHeaderToDivider: CGFloat = (isMinimalHorizontal || poem == nil) ? 0 : 10
        let gapDividerToBody: CGFloat = (isMinimalHorizontal || poem == nil) ? 0 : 14
        let footerRowH: CGFloat = isMinimalHorizontal ? max(17, minimalFooterView.contentHeight) : 0
        let gapToFooter: CGFloat = isMinimalHorizontal ? 14 : 0

        let totalHeight = padding
            + eyebrowRowH
            + gapEyebrowToHeader
            + headerH
            + gapHeaderToDivider
            + dividerH
            + gapDividerToBody
            + viewportHeight
            + gapToExpand
            + expandRowH
            + gapToFooter
            + footerRowH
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassScrimLayer.frame = bounds
        CATransaction.commit()
        paperBackground.frame = bounds
        dragOverlay.frame = bounds
        contentStack.frame = bounds

        if isUnlocked {
            dragLabel.sizeToFit()
            dragLabel.frame = NSRect(x: 12, y: totalHeight - 22, width: dragLabel.bounds.width + 8, height: 16)
        }

        var cursorY = totalHeight - padding - eyebrowRowH
        if !isMinimalHorizontal {
            if poem != nil {
                sealBadge.frame = NSRect(x: padding, y: cursorY + (eyebrowRowH - 17) * 0.5, width: 17, height: 17)
                eyebrowView.frame = NSRect(x: padding + 24, y: cursorY + (eyebrowRowH - eyebrowView.contentHeight) * 0.5, width: columnWidth - 24, height: eyebrowView.contentHeight)
            } else {
                eyebrowView.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: eyebrowView.contentHeight)
            }
        }

        cursorY -= gapEyebrowToHeader
        if poem != nil && !isMinimalHorizontal {
            cursorY -= headerH
            headerView.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: headerH)
            cursorY -= gapHeaderToDivider
            cursorY -= dividerH
            let divW: CGFloat = isClassicalCentered ? min(96, columnWidth * 0.45) : 44
            let divX: CGFloat = isClassicalCentered ? padding + (columnWidth - divW) * 0.5 : padding
            dividerView.frame = NSRect(x: divX, y: cursorY, width: divW, height: 1)
            cursorY -= gapDividerToBody
        }

        cursorY -= viewportHeight
        scrollContainer.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: viewportHeight)
        scrollView.frame = scrollContainer.bounds
        scrollView.hasVerticalScroller = scrollable
        bodyView.frame = NSRect(x: 0, y: 0, width: bodyRenderWidth, height: actualBodyHeight)

        isProgrammaticScroll = true
        if !isNewPoem && isSamePoem && scrollable {
            let maxY = max(0, actualBodyHeight - viewportHeight)
            let restoredY = min(savedScrollOrigin.y, maxY)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: restoredY))
        } else {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
        isProgrammaticScroll = false

        scrollContainer.scrollFadeActive = scrollable

        if isTruncatedExcerpt {
            cursorY -= gapToExpand
            cursorY -= expandRowH
            expandButton.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: expandRowH)
        }

        if isMinimalHorizontal {
            cursorY -= gapToFooter
            cursorY -= footerRowH
            let footerW = columnWidth - 24
            if isClassicalCentered {
                minimalFooterView.frame = NSRect(x: padding + 12, y: cursorY + (footerRowH - minimalFooterView.contentHeight) * 0.5, width: footerW, height: minimalFooterView.contentHeight)
                sealBadge.frame = NSRect(x: padding + columnWidth - 17, y: cursorY + (footerRowH - 17) * 0.5, width: 17, height: 17)
            } else {
                minimalFooterView.frame = NSRect(x: padding, y: cursorY + (footerRowH - minimalFooterView.contentHeight) * 0.5, width: footerW, height: minimalFooterView.contentHeight)
                sealBadge.frame = NSRect(x: padding + columnWidth - 17, y: cursorY + (footerRowH - 17) * 0.5, width: 17, height: 17)
            }
        }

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
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                contentStack.animator().alphaValue = 1.0
            }
        } else {
            contentStack.alphaValue = 1.0
        }

        updateExcerptControls(isExcerpt: isExcerptDisplay)
        if !settings.showHoverControls {
            hoverCapsule.alphaValue = 0
        }
    }

    private func updateExcerptControls(isExcerpt: Bool) {
        favButton.isEnabled = !isExcerpt
        favButton.alphaValue = isExcerpt ? 0.32 : 1.0
        favButton.toolTip = isExcerpt ? localized("旧摘不支持整首收藏") : localized("收藏 / 取消收藏")
        copyButton.toolTip = isExcerpt ? localized("复制摘录") : localized("复制全文")
        if isExcerpt {
            expandButton.isHidden = true
        }
    }

    private func updateCapsuleTint(isFavorite: Bool? = nil) {
        let fav = isFavorite ?? currentIsFavorite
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
        onHoverChanged?(true)
        guard currentSettings.showHoverControls, !isUnlocked else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            hoverCapsule.animator().alphaValue = 1.0
        }
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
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
        pendingOffsets = (newRight, newTop)
        dragSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let offsets = self.pendingOffsets else { return }
            self.pendingOffsets = nil
            self.onOffsetsSettled?(offsets.0, offsets.1)
        }
        dragSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}
