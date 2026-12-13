import AppKit

/// A small floating HUD shown while the app asks GitHub for the latest release.
/// It never activates the app or steals focus from the current desktop.
final class UpdateProgressPanel: NSPanel {
    private let spinner = NSProgressIndicator()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    init() {
        let size = NSSize(width: 300, height: 78)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        isMovable = false

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 18
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]
        contentView = effect

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: 24, y: 29, width: 18, height: 18)
        effect.addSubview(spinner)

        titleLabel.stringValue = localized("正在检查更新…")
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: 56, y: 42, width: 224, height: 18)
        effect.addSubview(titleLabel)

        subtitleLabel.stringValue = "GitHub · \(UpdateChecker.repository)"
        subtitleLabel.font = NSFont.systemFont(ofSize: 10.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.frame = NSRect(x: 56, y: 23, width: 224, height: 15)
        effect.addSubview(subtitleLabel)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present() {
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            setFrameOrigin(NSPoint(
                x: visible.midX - frame.width / 2,
                y: visible.midY - frame.height / 2 + 90
            ))
        }
        orderFrontRegardless()
        spinner.startAnimation(nil)
    }

    func dismiss() {
        spinner.stopAnimation(nil)
        orderOut(nil)
    }
}
