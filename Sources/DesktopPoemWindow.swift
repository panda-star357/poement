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

private final class PassthroughToastLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
    private let excerptSourceView = OutlinedTextView()
    private let verticalView = VerticalPoemView()

    private let hoverCapsule = NSVisualEffectView()
    private let prevButton = NSButton()
    private let nextButton = NSButton()
    private let favButton = NSButton()
    private let copyButton = NSButton()
    private let pinCapsule = NSVisualEffectView()
    private let pinButton = NSButton()
    private let pinControlSize: CGFloat = 24
    private let topToolGap: CGFloat = 6
    private let toastLabel = PassthroughToastLabel(labelWithString: "")
    private var toastWork: DispatchWorkItem?
    private var hoverTrackingArea: NSTrackingArea?

    var onPrevious: (() -> Void)?
    var onNext: (() -> Void)?
    var onToggleFavorite: (() -> Void)?
    var onCopy: (() -> Void)?
    var onOpenFullReader: (() -> Void)?
    var onExtractExcerpt: ((NormalizedPoem, String, ExcerptTextType) -> Result<PoemExcerpt, Error>)?
    var onSelectionInteractionChanged: ((Bool) -> Void)?
    var onOffsetsSettled: ((Double, Double) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onUserScrolled: (() -> Void)?
    var contextMenuProvider: ((NormalizedPoem?) -> NSMenu?)?
    /// Pin state is owned by RotationEngine; these callbacks read/toggle it so
    /// the card never keeps a second source of truth.
    var pinStateProvider: (() -> Bool)?
    var onTogglePin: (() -> Void)?

    private var currentSettings: AppSettings = AppSettings()
    private var currentPoemKey: String?
    private var currentPoem: NormalizedPoem?
    private var currentIsFavorite: Bool = false
    private var currentCanGoPrevious: Bool = false
    private var currentWarnings: [String] = []
    private var currentPinNote: String? = nil

    private var isUnlocked: Bool = false
    private var isHoveringCard: Bool = false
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
        toastWork?.cancel()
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
            self.clearTextSelection()
            return self.contextMenuProvider?(self.currentPoem)
        }
        contentView = rootContainer

        glassBackground.material = .hudWindow
        glassBackground.blendingMode = .behindWindow
        glassBackground.state = .active
        glassBackground.wantsLayer = true
        glassBackground.layer?.cornerRadius = 18
        glassBackground.layer?.cornerCurve = .continuous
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
        paperBackground.layer?.cornerCurve = .continuous
        paperBackground.layer?.borderWidth = 0.5
        paperBackground.layer?.borderColor = NSColor(srgbRed: 216/255.0, green: 207/255.0, blue: 190/255.0, alpha: 0.78).cgColor
        paperBackground.isHidden = true
        rootContainer.addSubview(paperBackground)

        dragOverlay.wantsLayer = true
        dragOverlay.layer?.cornerRadius = 16
        dragOverlay.layer?.cornerCurve = .continuous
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

        excerptSourceView.isHidden = true
        contentStack.addSubview(excerptSourceView)

        verticalView.isHidden = true
        contentStack.addSubview(verticalView)

        setupHoverCapsule()
        setupPinControl()

        // In-place text selection on the poem body only (title, seal,
        // decoration, metadata and source attribution stay non-selectable).
        bodyView.allowsTextSelection = true
        bodyView.onSelectionInteractionChanged = { [weak self] active in
            self?.onSelectionInteractionChanged?(active)
        }
        bodyView.onFallbackMenu = { [weak self] _ in
            guard let self else { return nil }
            return self.contextMenuProvider?(self.currentPoem)
        }
        bodyView.onExtractSelection = { [weak self] text in
            self?.extractExcerptFromSelection(text)
        }
        verticalView.allowsTextSelection = true
        verticalView.onSelectionInteractionChanged = { [weak self] active in
            self?.onSelectionInteractionChanged?(active)
        }
        verticalView.onFallbackMenu = { [weak self] _ in
            guard let self else { return nil }
            return self.contextMenuProvider?(self.currentPoem)
        }
        verticalView.onExtractSelection = { [weak self] text in
            self?.extractExcerptFromSelection(text)
        }

        toastLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.drawsBackground = true
        toastLabel.backgroundColor = NSColor.black.withAlphaComponent(0.72)
        toastLabel.isBezeled = false
        toastLabel.isEditable = false
        toastLabel.isSelectable = false
        toastLabel.isHidden = true
        toastLabel.wantsLayer = true
        toastLabel.layer?.cornerRadius = 6
        toastLabel.layer?.masksToBounds = true
        rootContainer.addSubview(toastLabel)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppResignActive(_:)),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    private func clearTextSelection() {
        bodyView.clearSelection()
        verticalView.clearSelection()
    }

    @objc private func handleAppResignActive(_ note: Notification) {
        clearTextSelection()
    }

    private func showToast(_ text: String) {
        toastWork?.cancel()
        toastLabel.stringValue = text
        toastLabel.isHidden = false
        layoutToast()
        let work = DispatchWorkItem { [weak self] in
            self?.toastLabel.isHidden = true
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func layoutToast() {
        guard !toastLabel.isHidden else { return }
        toastLabel.sizeToFit()
        let width = min(max(80, toastLabel.bounds.width + 16), max(80, rootContainer.bounds.width - 24))
        let height: CGFloat = 20
        let x = (rootContainer.bounds.width - width) * 0.5
        toastLabel.frame = NSRect(x: x, y: 8, width: width, height: height)
    }

    private func extractExcerptFromSelection(_ text: String) {
        guard let poem = currentPoem, !poem.isExcerptDisplay, let onExtractExcerpt else { return }
        let type = ExcerptTextClassifier.classify(selection: text, poem: poem)
        switch onExtractExcerpt(poem, text, type) {
        case .success:
            showToast(localized("已摘录"))
        case .failure(let error):
            if let storeError = error as? ExcerptStoreError, case .duplicate = storeError {
                showToast(localized("已在私人诗摘中"))
            } else {
                showToast(localized("摘录失败：%@", String(describing: error.localizedDescription)))
            }
        }
    }

    private func setupHoverCapsule() {
        // Keep the HUD capsule dark in both system appearances so the light
        // icon set always has strong contrast even on light desktop cards.
        hoverCapsule.appearance = NSAppearance(named: .darkAqua)
        hoverCapsule.material = .hudWindow
        hoverCapsule.blendingMode = .withinWindow
        hoverCapsule.state = .active
        hoverCapsule.wantsLayer = true
        hoverCapsule.layer?.cornerRadius = 14
        hoverCapsule.layer?.cornerCurve = .continuous
        hoverCapsule.layer?.masksToBounds = true
        hoverCapsule.layer?.borderWidth = 0.5
        hoverCapsule.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        hoverCapsule.alphaValue = 0

        let buttons: [(NSButton, [String], String, Selector)] = [
            (prevButton, ["chevron.left"], localized("上一首"), #selector(handlePrev)),
            (nextButton, ["chevron.right"], localized("下一首"), #selector(handleNext)),
            (favButton, ["heart"], localized("收藏 / 取消收藏"), #selector(handleFav)),
            (copyButton, ["doc.on.doc", "doc.on.clipboard"], localized("复制全文"), #selector(handleCopy))
        ]

        var x: CGFloat = 6
        for (btn, symbols, tip, action) in buttons {
            btn.frame = NSRect(x: x, y: 2, width: 24, height: 24)
            btn.bezelStyle = .regularSquare
            btn.isBordered = false
            btn.image = PoementVisuals.symbol(symbols, accessibilityDescription: tip, pointSize: 12, weight: .medium)
            btn.contentTintColor = NSColor.white.withAlphaComponent(0.92)
            btn.toolTip = tip
            btn.setAccessibilityLabel(tip)
            btn.target = self
            btn.action = action
            hoverCapsule.addSubview(btn)
            x += 26
        }
        hoverCapsule.frame = NSRect(x: 0, y: 0, width: x + 4, height: 28)
        rootContainer.addSubview(hoverCapsule)
    }

    private func setupPinControl() {
        // Compact pinned paperclip: subtle always-visible corner control for
        // an active pin, using the same forced-dark HUD contrast as hover tools.
        pinCapsule.appearance = NSAppearance(named: .darkAqua)
        pinCapsule.material = .hudWindow
        pinCapsule.blendingMode = .withinWindow
        pinCapsule.state = .active
        pinCapsule.wantsLayer = true
        pinCapsule.layer?.cornerRadius = pinControlSize * 0.5
        pinCapsule.layer?.cornerCurve = .continuous
        pinCapsule.layer?.masksToBounds = true
        pinCapsule.layer?.borderWidth = 0.5
        pinCapsule.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        pinCapsule.alphaValue = 0
        pinCapsule.isHidden = true

        pinButton.bezelStyle = .regularSquare
        pinButton.isBordered = false
        pinButton.imagePosition = .imageOnly
        pinButton.image = PoementVisuals.symbol(["paperclip"], accessibilityDescription: localized("固定当前诗（直到手动解除）"), pointSize: 12, weight: .medium)
        pinButton.contentTintColor = NSColor.white.withAlphaComponent(0.92)
        pinButton.toolTip = localized("固定当前诗（直到手动解除）")
        pinButton.setAccessibilityLabel(localized("固定当前诗（直到手动解除）"))
        pinButton.target = self
        pinButton.action = #selector(handlePin)
        pinButton.isHidden = true
        pinCapsule.addSubview(pinButton)
        rootContainer.addSubview(pinCapsule)
    }

    @objc private func handlePin() {
        guard canPinDisplayedPoem, let onTogglePin else { return }
        onTogglePin()
        layoutHoverTools(animated: false)
    }

    private var canPinDisplayedPoem: Bool {
        guard let poem = currentPoem, !poem.isExcerptDisplay else { return false }
        return true
    }

    private var isDisplayedPoemPinned: Bool {
        guard canPinDisplayedPoem, let provider = pinStateProvider else { return false }
        return provider()
    }

    /// Left edge of the top-right tool row (hover capsule + optional paperclip)
    /// for this card width. Also used to reserve text space for the eyebrow so
    /// the secondary pin hint never runs underneath the tools.
    /// Window moves/resizes (for example manual next to a much taller/shorter
    /// poem) can carry the card away from a stationary cursor without AppKit
    /// delivering mouseExited. Drop stale hover state when the pointer is no
    /// longer inside the card frame.
    private func syncHoverWithPointerLocation() {
        if isHoveringCard, !frame.contains(NSEvent.mouseLocation) {
            isHoveringCard = false
        }
    }

    private func topRightToolLeftEdge(windowWidth: CGFloat, padding: CGFloat, hoverControlsEnabled: Bool, pinEligible: Bool) -> CGFloat {
        let rightMargin = max(10, padding - 4)
        let hoverWidth = hoverControlsEnabled ? (hoverCapsule.bounds.width > 0 ? hoverCapsule.bounds.width : 114) : 0
        let pinWidth = pinEligible ? pinControlSize : 0
        let gap = (hoverWidth > 0 && pinWidth > 0) ? topToolGap : 0
        return windowWidth - rightMargin - pinWidth - gap - hoverWidth
    }

    /// Lays out the top-right hover tools and the always-visible compact pin.
    /// The paperclip shares the hover row's vertical center and right edge; its
    /// frame is identical while pinned (compact) and while hovering so the
    /// pointer can approach and click it without the target jumping. It never
    /// changes the card frame.
    private func layoutHoverTools(animated: Bool = false) {
        let bounds = rootContainer.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let isSystemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let activeTheme = currentSettings.resolvedTheme(isSystemDark: isSystemDark)
        let padding: CGFloat = (activeTheme == .transparent) ? 16 : 24
        let rightMargin = max(10, padding - 4)
        let hoverCapsuleSize = hoverCapsule.bounds.size.width > 0 ? hoverCapsule.bounds.size : NSSize(width: 114, height: 28)
        // Standard cards keep the existing hover-row height; minimal cards have
        // no eyebrow/header band, so lift the row slightly to keep clear of the
        // first body glyphs while preserving a reasonable top margin.
        let toolTopGap: CGFloat = currentSettings.minimalMode ? 12 : (padding - 4)
        let capsuleY = bounds.height - toolTopGap - 28
        let eligible = canPinDisplayedPoem && pinStateProvider != nil
        let pinned = eligible && isDisplayedPoemPinned
        let showFullHover = currentSettings.showHoverControls && !isUnlocked && isHoveringCard
        let pinSize = pinControlSize
        let pinX = bounds.width - rightMargin - pinSize
        let pinY = capsuleY + (28 - pinSize) * 0.5
        let showPin = eligible && (pinned || showFullHover)

        pinCapsule.frame = NSRect(x: pinX, y: pinY, width: pinSize, height: pinSize)
        pinCapsule.layer?.cornerRadius = pinSize * 0.5
        pinButton.frame = NSRect(x: 0, y: 0, width: pinSize, height: pinSize)
        pinCapsule.isHidden = !showPin
        pinButton.isHidden = !showPin
        let pinAlpha: CGFloat = (pinned && !showFullHover) ? 0.72 : 1.0
        if !showPin {
            pinCapsule.alphaValue = 0
        } else if !animated {
            pinCapsule.alphaValue = pinAlpha
        }
        pinButton.contentTintColor = NSColor.white.withAlphaComponent(pinned && !showFullHover ? 0.82 : 0.92)
        let pinLabel = pinned ? localized("解除固定") : localized("固定当前诗（直到手动解除）")
        let pinTip: String
        if pinned, let status = currentPinNote, !status.isEmpty {
            pinTip = "\(pinLabel) · \(status)"
        } else {
            pinTip = pinLabel
        }
        pinButton.toolTip = pinTip
        pinButton.setAccessibilityLabel(pinLabel)

        let hoverRightEdge = showPin ? (pinX - topToolGap) : (bounds.width - rightMargin)
        hoverCapsule.frame = NSRect(
            x: hoverRightEdge - hoverCapsuleSize.width,
            y: capsuleY,
            width: hoverCapsuleSize.width,
            height: 28
        )
        let otherButtons: [NSButton] = [prevButton, nextButton, favButton, copyButton]
        for button in otherButtons { button.isHidden = !showFullHover }
        hoverCapsule.isHidden = !showFullHover
        let hoverAlpha: CGFloat = showFullHover ? 1.0 : 0.0
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                hoverCapsule.animator().alphaValue = hoverAlpha
                if showPin { pinCapsule.animator().alphaValue = pinAlpha }
            }
        } else {
            hoverCapsule.alphaValue = hoverAlpha
        }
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
        let okDesc = localized("已复制")
        copyButton.image = PoementVisuals.symbol(["checkmark"], accessibilityDescription: okDesc, pointSize: 12, weight: .semibold)
        copyButton.contentTintColor = NSColor.systemGreen
        copyButton.toolTip = okDesc
        copyButton.setAccessibilityLabel(okDesc)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            let isExcerpt = self.currentPoem?.isExcerptDisplay == true
            let desc = isExcerpt ? localized("复制摘录") : localized("复制全文")
            self.copyButton.image = PoementVisuals.symbol(["doc.on.doc", "doc.on.clipboard"], accessibilityDescription: desc, pointSize: 12, weight: .medium)
            self.copyButton.toolTip = desc
            self.copyButton.setAccessibilityLabel(desc)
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
        } else {
            dragSaveWork?.cancel()
            dragSaveWork = nil
            if let (r, t) = pendingOffsets {
                pendingOffsets = nil
                onOffsetsSettled?(r, t)
            }
        }
        syncHoverWithPointerLocation()
        layoutHoverTools(animated: false)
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

    #if POEMENT_SELF_TESTS
    var testingBodyOutlinedView: OutlinedTextView { bodyView }
    var testingVerticalPoemView: VerticalPoemView { verticalView }
    var testingToastText: String { toastLabel.isHidden ? "" : toastLabel.stringValue }
    var testingBodyScrollView: NSScrollView { scrollView }
    var testingHoverCapsule: NSVisualEffectView { hoverCapsule }
    var testingFavButton: NSButton { favButton }
    var testingCopyButton: NSButton { copyButton }
    var testingExcerptSourceView: OutlinedTextView { excerptSourceView }
    var testingHeaderView: OutlinedTextView { headerView }
    var testingBodyView: OutlinedTextView { bodyView }
    var testingDividerView: HairlineDividerView { dividerView }
    var testingIsScrollableBody: Bool { scrollContainer.scrollFadeActive }
    var testingGlassBackground: NSVisualEffectView { glassBackground }
    var testingPaperBackground: NSView { paperBackground }
    var testingDragOverlay: NSView { dragOverlay }
    var testingSealBadgeFrame: NSRect { sealBadge.frame }
    var testingRootContainerBounds: NSRect { rootContainer.bounds }
    var testingScrollContainerFrame: NSRect { scrollContainer.frame }
    var testingEyebrowView: OutlinedTextView { eyebrowView }
    func testingShowHoverCapsule(_ visible: Bool) {
        isHoveringCard = visible
        layoutHoverTools(animated: false)
    }
    var testingPinCapsule: NSVisualEffectView { pinCapsule }
    var testingPinButton: NSButton { pinButton }
    var testingPinCapsuleFrame: NSRect { pinCapsule.frame }
    var testingPinButtonHidden: Bool { pinCapsule.isHidden || pinButton.isHidden }
    var testingPinAccessibilityLabel: String? { pinButton.accessibilityLabel() }
    var testingHoverCapsuleFrame: NSRect { hoverCapsule.frame }
    var testingHoverButtons: [NSButton] { [prevButton, nextButton, favButton, copyButton] }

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
    #endif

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
        if currentPoemKey != nil && currentPoemKey != poem?.key {
            clearTextSelection()
        }
        bodyView.allowsExcerptExtraction = !isExcerptDisplay
        verticalView.allowsExcerptExtraction = !isExcerptDisplay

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
                let showEyebrow = !settings.minimalMode
                let contentW = max(vSize.width, showEyebrow ? 150 : 0)
                let windowWidth = contentW + padding * 2
                let eyebrowMaxWidth: CGFloat? = canPinDisplayedPoem
                    ? max(40, topRightToolLeftEdge(windowWidth: windowWidth, padding: padding, hoverControlsEnabled: settings.showHoverControls, pinEligible: true) - padding - 8)
                    : nil
                let eyebrowUpdateWidth = eyebrowMaxWidth.map { max(40, min(max(120, vSize.width), $0)) } ?? max(120, vSize.width)
                eyebrowView.customAccessibilityLabel = localized("片刻 · 诗")
                eyebrowView.update(
                    attributedString: PoemAttributedBuilder.buildEyebrow(palette: palette, subtitle: showEyebrow ? pinNote : nil, maxWidth: eyebrowMaxWidth),
                    width: eyebrowUpdateWidth,
                    palette: palette
                )
                let eyebrowRowH = showEyebrow ? max(17, eyebrowView.contentHeight) : 0
                let eyebrowGap: CGFloat = showEyebrow ? 12 : 0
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
                    let eyebrowFrameWidth = eyebrowMaxWidth.map { min(contentW, max(40, $0)) } ?? contentW
                    eyebrowView.frame = NSRect(x: padding, y: totalHeight - padding - eyebrowRowH, width: eyebrowFrameWidth, height: eyebrowRowH)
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
                updateHoverFavoriteImage(isFavorite: isFavorite)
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
                syncHoverWithPointerLocation()
                layoutHoverTools(animated: false)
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
        let isMinimalHorizontal = (poem != nil) && settings.minimalMode && !isExcerptDisplay

        eyebrowView.isHidden = isMinimalHorizontal
        headerView.isHidden = isMinimalHorizontal || (poem == nil) || isExcerptDisplay
        dividerView.isHidden = isMinimalHorizontal || (poem == nil)
        minimalFooterView.isHidden = !isMinimalHorizontal

        let eyebrowX: CGFloat = (poem != nil && !isMinimalHorizontal) ? padding + 24 : padding
        let eyebrowMaxWidth: CGFloat? = canPinDisplayedPoem
            ? max(40, topRightToolLeftEdge(windowWidth: windowWidth, padding: padding, hoverControlsEnabled: settings.showHoverControls, pinEligible: true) - eyebrowX - 8)
            : nil
        let eyebrowUpdateWidth = eyebrowMaxWidth.map { max(40, min(columnWidth - 26, $0)) } ?? (columnWidth - 26)
        eyebrowView.customAccessibilityLabel = localized("片刻 · 诗")
        eyebrowView.update(
            attributedString: PoemAttributedBuilder.buildEyebrow(palette: palette, subtitle: isMinimalHorizontal ? nil : pinNote, maxWidth: eyebrowMaxWidth),
            width: eyebrowUpdateWidth,
            palette: palette
        )

        var isTruncatedExcerpt = false
        var totalPoemLines = 0
        var scrollableBodyAttr: NSAttributedString? = nil

        if let poem {
            let fMode = poem.effectiveForeignMode(settings: settings)
            let locTitle = poem.localizedTitle(readingMode: settings.readingMode, foreignMode: fMode)
            let locAuthor = poem.localizedAuthor(readingMode: settings.readingMode, foreignMode: fMode)

            if isExcerptDisplay {
                headerView.customAccessibilityLabel = ""
                headerView.update(attributedString: NSAttributedString(string: ""), width: columnWidth, palette: palette)
            } else {
                headerView.customAccessibilityLabel = localized("标题与作者")
                let headerAttr = PoemAttributedBuilder.buildHeader(
                    poem: poem,
                    isFavorite: isFavorite,
                    settings: settings,
                    palette: palette,
                    centered: isClassicalCentered
                )
                headerView.update(attributedString: headerAttr, width: columnWidth, palette: palette)
            }

            bodyView.customAccessibilityLabel = isExcerptDisplay ? localized("旧摘正文") : "\(locTitle)，\(locAuthor)"
            if isExcerptDisplay {
                // Revisit excerpt: the quote is the visual center; the poem's
                // title and author move to a restrained source attribution.
                let quoteAttr = PoemAttributedBuilder.buildRevisitExcerptQuote(
                    text: poem.text,
                    language: poem.language,
                    settings: settings,
                    palette: palette,
                    centered: isClassicalCentered
                )
                scrollableBodyAttr = quoteAttr
                bodyView.update(attributedString: quoteAttr, width: columnWidth, palette: palette)
            } else if settings.longPoemMode == .excerpt {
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

        var excerptSourceHeight: CGFloat = 0
        if isExcerptDisplay, let poem {
            let sourceAttr = PoemAttributedBuilder.buildRevisitExcerptSource(
                poem: poem,
                settings: settings,
                palette: palette,
                centered: isClassicalCentered
            )
            excerptSourceView.customAccessibilityLabel = localized("旧摘出处")
            excerptSourceView.update(attributedString: sourceAttr, width: columnWidth, palette: palette)
            excerptSourceView.isHidden = false
            excerptSourceHeight = max(1, excerptSourceView.contentHeight)
        } else {
            excerptSourceView.isHidden = true
            excerptSourceView.update(attributedString: NSAttributedString(string: ""), width: columnWidth, palette: palette)
        }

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
        let headerH = (isMinimalHorizontal || poem == nil || isExcerptDisplay) ? 0 : headerView.contentHeight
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

        let gapEyebrowToHeader: CGFloat = isMinimalHorizontal ? 0 : (poem == nil ? 12 : (isExcerptDisplay ? 14 : 16))
        let gapHeaderToDivider: CGFloat = (isMinimalHorizontal || poem == nil || isExcerptDisplay) ? 0 : 10
        let gapDividerToBody: CGFloat = (isMinimalHorizontal || poem == nil || isExcerptDisplay) ? 0 : 14
        let gapBodyToSourceDivider: CGFloat = isExcerptDisplay ? 16 : 0
        let gapSourceDividerToSource: CGFloat = isExcerptDisplay ? 10 : 0
        let excerptSourceRowH: CGFloat = isExcerptDisplay ? excerptSourceHeight : 0
        let footerRowH: CGFloat = isMinimalHorizontal ? max(17, minimalFooterView.contentHeight) : 0
        let gapToFooter: CGFloat = isMinimalHorizontal ? 14 : 0

        let totalHeight = padding
            + eyebrowRowH
            + gapEyebrowToHeader
            + headerH
            + gapHeaderToDivider
            + (isExcerptDisplay ? 0 : dividerH)
            + gapDividerToBody
            + viewportHeight
            + gapBodyToSourceDivider
            + (isExcerptDisplay ? dividerH : 0)
            + gapSourceDividerToSource
            + excerptSourceRowH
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
                let eyebrowFrameWidth = eyebrowMaxWidth.map { min(columnWidth - 24, max(40, $0)) } ?? (columnWidth - 24)
                eyebrowView.frame = NSRect(x: padding + 24, y: cursorY + (eyebrowRowH - eyebrowView.contentHeight) * 0.5, width: eyebrowFrameWidth, height: eyebrowView.contentHeight)
            } else {
                eyebrowView.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: eyebrowView.contentHeight)
            }
        }

        cursorY -= gapEyebrowToHeader
        if poem != nil && !isMinimalHorizontal && !isExcerptDisplay {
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
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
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

        if isExcerptDisplay {
            cursorY -= gapBodyToSourceDivider
            cursorY -= dividerH
            let divW: CGFloat = isClassicalCentered ? min(96, columnWidth * 0.45) : 44
            let divX: CGFloat = isClassicalCentered ? padding + (columnWidth - divW) * 0.5 : padding
            dividerView.frame = NSRect(x: divX, y: cursorY, width: divW, height: 1)
            cursorY -= gapSourceDividerToSource
            cursorY -= excerptSourceRowH
            excerptSourceView.frame = NSRect(x: padding, y: cursorY, width: columnWidth, height: excerptSourceRowH)
        }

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
        updateHoverFavoriteImage(isFavorite: isFavorite)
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
        layoutToast()
        syncHoverWithPointerLocation()
        layoutHoverTools(animated: false)
    }

    /// Left clicks anywhere outside the poem body clear the old selection
    /// before normal hit-testing (buttons, capsule, background drag).
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let content = contentView {
            let point = content.convert(event.locationInWindow, from: nil)
            let hit = content.hitTest(point)
            if hit !== bodyView && hit !== verticalView {
                clearTextSelection()
            }
        }
        super.sendEvent(event)
    }

    private func updateHoverFavoriteImage(isFavorite: Bool) {
        let desc = isFavorite ? localized("取消收藏") : localized("收藏")
        favButton.image = PoementVisuals.symbol(
            isFavorite ? ["heart.fill"] : ["heart"],
            accessibilityDescription: desc,
            pointSize: 12,
            weight: .medium
        )
    }

    private func updateExcerptControls(isExcerpt: Bool) {
        favButton.isEnabled = !isExcerpt
        favButton.alphaValue = isExcerpt ? 0.32 : 1.0
        let favTip = isExcerpt ? localized("旧摘不支持整首收藏") : (currentIsFavorite ? localized("取消收藏") : localized("收藏"))
        favButton.toolTip = favTip
        favButton.setAccessibilityLabel(favTip)
        let copyDesc = isExcerpt ? localized("复制摘录") : localized("复制全文")
        if copyButton.toolTip != localized("已复制") {
            copyButton.toolTip = copyDesc
            copyButton.setAccessibilityLabel(copyDesc)
        }
        if isExcerpt {
            expandButton.isHidden = true
        }
    }

    private func updateCapsuleTint(isFavorite: Bool? = nil) {
        let fav = isFavorite ?? currentIsFavorite
        let iconTint = NSColor.white.withAlphaComponent(0.92)
        prevButton.contentTintColor = iconTint
        nextButton.contentTintColor = iconTint
        // Filled heart uses the measured dark-appearance reference color
        // (#C66B57) in the forced-dark HUD capsule.
        copyButton.contentTintColor = iconTint
        favButton.contentTintColor = fav
            ? PoementVisuals.heartColor(for: hoverCapsule.effectiveAppearance)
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
        isHoveringCard = true
        layoutHoverTools(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        isHoveringCard = false
        layoutHoverTools(animated: true)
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
