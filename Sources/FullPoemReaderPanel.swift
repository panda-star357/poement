import AppKit
import Foundation

final class FullPoemReaderPanel: NSPanel, NSWindowDelegate {
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let textView = ExcerptTextView()
    private let favButton = NSButton(title: localized("收藏"), target: nil, action: nil)
    private let copyButton = NSButton(title: localized("复制全文"), target: nil, action: nil)
    private let authorButton = NSButton(title: localized("查看同作者作品"), target: nil, action: nil)
    private let closeButton = NSButton(title: localized("关闭"), target: nil, action: nil)
    private let feedbackLabel = NSTextField(labelWithString: "")
    private var feedbackWork: DispatchWorkItem?
    private var copyFeedbackWork: DispatchWorkItem?

    private var currentPoem: NormalizedPoem?
    private var currentSettings: AppSettings = AppSettings()
    private var pendingExtract: (poem: NormalizedPoem, text: String, type: ExcerptTextType)?

    var onToggleFavorite: ((NormalizedPoem) -> Bool)?
    var onCopy: ((NormalizedPoem) -> Void)?
    var onViewAuthor: ((String, String) -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?
    var onExtractExcerpt: ((NormalizedPoem, String, ExcerptTextType) -> Result<PoemExcerpt, Error>)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        title = localized("片刻 · 诗 · 全文阅读")
        minSize = NSSize(width: 440, height: 380)
        isFloatingPanel = true
        hidesOnDeactivate = false
        delegate = self
        center()
        setupUI()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if flags == .command && chars == "w" {
                close()
                return true
            }
            if event.keyCode == 53 && flags.isEmpty { // Esc
                close()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func setupUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 640))
        contentView = root

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont(name: "STSongti-SC-Bold", size: 22) ?? NSFont.systemFont(ofSize: 22, weight: .semibold)
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.maximumNumberOfLines = 3
        root.addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = NSFont.systemFont(ofSize: 13)
        metaLabel.textColor = .secondaryLabelColor
        root.addSubview(metaLabel)

        let topRule = NSBox()
        topRule.translatesAutoresizingMaskIntoConstraints = false
        topRule.boxType = .separator
        root.addSubview(topRule)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        textView.configureReaderDocument(initialWidth: 480, insets: NSSize(width: 4, height: 12))
        textView.onPrepareExtract = { [weak self] text in self?.prepareExtract(text: text) ?? false }
        textView.onExtractSelection = { [weak self] in self?.performExtract() }
        scrollView.documentView = textView
        root.addSubview(scrollView)

        let bottomRule = NSBox()
        bottomRule.translatesAutoresizingMaskIntoConstraints = false
        bottomRule.boxType = .separator
        root.addSubview(bottomRule)

        let bar = NSStackView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.orientation = .horizontal
        bar.spacing = 10

        favButton.bezelStyle = .rounded
        favButton.imagePosition = .imageLeading
        favButton.target = self
        favButton.action = #selector(actionFav)

        copyButton.bezelStyle = .rounded
        copyButton.imagePosition = .imageLeading
        copyButton.target = self
        copyButton.action = #selector(actionCopy)

        authorButton.bezelStyle = .rounded
        authorButton.target = self
        authorButton.action = #selector(actionAuthor)

        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.target = self
        closeButton.action = #selector(actionClose)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        feedbackLabel.translatesAutoresizingMaskIntoConstraints = false
        feedbackLabel.font = NSFont.systemFont(ofSize: 11.5)
        feedbackLabel.textColor = .secondaryLabelColor
        feedbackLabel.lineBreakMode = .byTruncatingTail
        feedbackLabel.isHidden = true
        feedbackLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        bar.addArrangedSubview(favButton)
        bar.addArrangedSubview(copyButton)
        bar.addArrangedSubview(authorButton)
        bar.addArrangedSubview(spacer)
        bar.addArrangedSubview(feedbackLabel)
        bar.addArrangedSubview(closeButton)
        root.addSubview(bar)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 26),
            titleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -26),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            topRule.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 14),
            topRule.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            topRule.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            scrollView.topAnchor.constraint(equalTo: topRule.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            scrollView.bottomAnchor.constraint(equalTo: bottomRule.topAnchor, constant: -10),

            bottomRule.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            bottomRule.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            bottomRule.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -12),

            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])
    }

    func refreshTypography(_ settings: AppSettings, favorite: (NormalizedPoem) -> Bool) {
        guard isVisible, let poem = currentPoem else { return }
        showPoem(poem, isFavorite: favorite(poem), settings: settings, activateApp: false, preserveScrollOrigin: true)
    }

    func showPoem(_ poem: NormalizedPoem, isFavorite: Bool, settings: AppSettings, activateApp: Bool = true, preserveScrollOrigin: Bool = false) {
        let savedScrollOrigin = scrollView.contentView.bounds.origin
        currentPoem = poem
        currentSettings = settings

        let fMode = poem.effectiveForeignMode(settings: settings)
        let locTitle = poem.localizedTitle(readingMode: settings.readingMode, foreignMode: fMode)
        let titleParts = poem.displayTitleParts(readingMode: settings.readingMode, foreignMode: fMode)
        let locAuthor = poem.localizedAuthor(readingMode: settings.readingMode, foreignMode: fMode)

        title = localized("片刻 · 诗 — 《%@》", String(describing: locTitle))
        titleLabel.font = settings.importedFont(size: 22) ?? PoemAttributedBuilder.titleFont(style: settings.fontStyle, size: 22)
        titleLabel.stringValue = titleParts.mainTitle
        var metaParts: [String] = []
        if let sub = titleParts.subtitle {
            metaParts.append(sub)
        }
        metaParts.append(locAuthor)
        if !poem.era.isEmpty {
            metaParts.append(poem.era)
        }
        metaParts.append(poem.group.displayName)
        metaLabel.stringValue = metaParts.joined(separator: " · ")

        let centered = poem.shouldCenterBody(settings: settings)
        let readerPalette = PoemAttributedBuilder.Palette(
            primary: .labelColor,
            secondary: .secondaryLabelColor,
            parallelEnglish: .secondaryLabelColor,
            edge: .clear,
            divider: .separatorColor,
            useOutline: false,
            strokeWidth: 0,
            shadowBlur: 0,
            shadowAlpha: 0,
            sealDropShadow: false
        )
        var readerSettings = settings
        readerSettings.fontSize = max(17.0, settings.fontSize)
        let attr = PoemAttributedBuilder.buildBody(
            poem: poem,
            settings: readerSettings,
            palette: readerPalette,
            centered: centered
        )

        copyFeedbackWork?.cancel()
        updateFavoriteButton(isFavorite: isFavorite)
        setCopyButton(copied: false)
        authorButton.title = localized("同作者作品（%@）", String(describing: poem.author))

        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        makeKeyAndOrderFront(nil)
        contentView?.layoutSubtreeIfNeeded()
        // Size the document view explicitly for the current appearance/scroll
        // style before showing text.  This is required on SDK 15-linked builds
        // running on macOS 27, where a zero-width document view never expands.
        let documentHeight = textView.setReaderText(attr, in: scrollView, scroll: preserveScrollOrigin ? .preserveOriginClamped : .top)
        if preserveScrollOrigin {
            let maxY = max(0, documentHeight - scrollView.contentSize.height)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, savedScrollOrigin.y), maxY)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        onVisibilityChanged?(true)
    }

    func windowDidResize(_ notification: Notification) {
        guard currentPoem != nil else { return }
        textView.layoutReaderDocument(in: scrollView, scroll: .preserveOriginClamped)
    }

    #if POEMENT_SELF_TESTS
    func triggerViewAuthorForTesting() {
        actionAuthor()
    }

    var testingTextView: ExcerptTextView { textView }
    var testingScrollView: NSScrollView { scrollView }
    var testingFavButton: NSButton { favButton }
    var testingCopyButton: NSButton { copyButton }
    #endif

    @discardableResult
    private func prepareExtract(text: String) -> Bool {
        guard let poem = currentPoem else { return false }
        let normalized = ExcerptTextNormalizer.normalizeLineEndings(text)
        guard !ExcerptTextNormalizer.isBlank(normalized) else { return false }
        pendingExtract = (poem, normalized, ExcerptTextClassifier.classify(selection: normalized, poem: poem))
        return true
    }

    private func performExtract() {
        guard let pending = pendingExtract else { return }
        pendingExtract = nil
        guard let onExtractExcerpt else { return }
        switch onExtractExcerpt(pending.poem, pending.text, pending.type) {
        case .success:
            showFeedback(localized("已摘录"))
        case .failure(let error):
            if let storeError = error as? ExcerptStoreError, case .duplicate = storeError {
                showFeedback(localized("已在私人诗摘中"))
            } else {
                showFeedback(localized("摘录失败：%@", String(describing: error.localizedDescription)))
            }
        }
    }

    private func showFeedback(_ text: String) {
        feedbackWork?.cancel()
        feedbackLabel.stringValue = text
        feedbackLabel.isHidden = false
        let work = DispatchWorkItem { [weak self] in
            self?.feedbackLabel.isHidden = true
        }
        feedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    private func updateFavoriteButton(isFavorite: Bool) {
        let title = isFavorite ? localized("已收藏") : localized("收藏")
        let actionDesc = isFavorite ? localized("取消收藏") : localized("收藏")
        PoementVisuals.applySymbol(
            to: favButton,
            names: isFavorite ? ["heart.fill"] : ["heart"],
            title: title,
            accessibilityDescription: actionDesc,
            pointSize: 12.5,
            weight: .semibold,
            tint: isFavorite ? PoementVisuals.heartDynamic : NSColor.secondaryLabelColor
        )
    }

    private func setCopyButton(copied: Bool) {
        let title = copied ? localized("已复制") : localized("复制全文")
        PoementVisuals.applySymbol(
            to: copyButton,
            names: copied ? ["checkmark"] : ["doc.on.doc", "doc.on.clipboard"],
            title: title,
            accessibilityDescription: title,
            pointSize: 12,
            weight: copied ? .semibold : .medium,
            tint: copied ? NSColor.systemGreen : nil
        )
    }

    @objc private func actionFav() {
        guard let poem = currentPoem, let onToggleFavorite else { return }
        let newFav = onToggleFavorite(poem)
        updateFavoriteButton(isFavorite: newFav)
    }

    @objc private func actionCopy() {
        guard let poem = currentPoem else { return }
        onCopy?(poem)
        copyFeedbackWork?.cancel()
        setCopyButton(copied: true)
        let work = DispatchWorkItem { [weak self] in
            self?.setCopyButton(copied: false)
        }
        copyFeedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    @objc private func actionAuthor() {
        guard let poem = currentPoem else { return }
        onViewAuthor?(poem.author, poem.key)
        close()
    }

    @objc private func actionClose() {
        close()
    }

    func windowWillClose(_ notification: Notification) {
        onVisibilityChanged?(false)
    }
}
