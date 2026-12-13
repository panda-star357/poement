import AppKit
import Foundation

final class AddPoemPanel: NSPanel {
    private let titleField = NSTextField()
    private let authorField = NSTextField()
    private let eraField = NSTextField()
    private let bodyScroll = NSScrollView()
    private let bodyTextView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "")

    var onSave: ((_ title: String, _ author: String, _ era: String, _ text: String) -> Result<Void, Error>)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        title = localized("添加私人诗歌")
        isFloatingPanel = true
        hidesOnDeactivate = false
        center()
        setupUI()
    }

    private func setupUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 420))
        contentView = root

        func addLabel(_ text: String, frame: NSRect) {
            let lbl = NSTextField(labelWithString: text)
            lbl.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            lbl.frame = frame
            root.addSubview(lbl)
        }

        addLabel(localized("诗名 *"), frame: NSRect(x: 24, y: 378, width: 80, height: 16))
        titleField.frame = NSRect(x: 24, y: 350, width: 392, height: 24)
        titleField.placeholderString = localized("例如：面朝大海，春暖花开")
        root.addSubview(titleField)

        addLabel(localized("作者 *"), frame: NSRect(x: 24, y: 320, width: 180, height: 16))
        authorField.frame = NSRect(x: 24, y: 292, width: 220, height: 24)
        authorField.placeholderString = localized("例如：海子")
        root.addSubview(authorField)

        addLabel(localized("年代（可选）"), frame: NSRect(x: 258, y: 320, width: 158, height: 16))
        eraField.frame = NSRect(x: 258, y: 292, width: 158, height: 24)
        eraField.placeholderString = localized("默认：当代")
        root.addSubview(eraField)

        addLabel(localized("正文 *（支持空行分节）"), frame: NSRect(x: 24, y: 262, width: 392, height: 16))
        bodyScroll.frame = NSRect(x: 24, y: 66, width: 392, height: 190)
        bodyScroll.borderType = .bezelBorder
        bodyScroll.hasVerticalScroller = true
        bodyTextView.frame = NSRect(x: 0, y: 0, width: 376, height: 190)
        bodyTextView.isRichText = false
        bodyTextView.font = NSFont(name: "STSongti-SC-Regular", size: 14) ?? NSFont.systemFont(ofSize: 14)
        bodyTextView.isVerticallyResizable = true
        bodyTextView.isHorizontallyResizable = false
        bodyTextView.textContainer?.widthTracksTextView = true
        bodyScroll.documentView = bodyTextView
        root.addSubview(bodyScroll)

        statusLabel.frame = NSRect(x: 24, y: 22, width: 210, height: 20)
        statusLabel.font = NSFont.systemFont(ofSize: 11.5)
        statusLabel.textColor = .systemRed
        root.addSubview(statusLabel)

        let cancelBtn = NSButton(title: localized("取消"), target: self, action: #selector(cancelPanelAction))
        cancelBtn.frame = NSRect(x: 244, y: 18, width: 72, height: 30)
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"
        root.addSubview(cancelBtn)

        let saveBtn = NSButton(title: localized("保存到私人诗库"), target: self, action: #selector(savePoemAction))
        saveBtn.frame = NSRect(x: 322, y: 18, width: 96, height: 30)
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        root.addSubview(saveBtn)
    }

    func present() {
        statusLabel.stringValue = ""
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(titleField)
    }

    @objc private func cancelPanelAction() {
        close()
    }

    @objc private func savePoemAction() {
        let t = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = authorField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = eraField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = bodyTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !t.isEmpty, !a.isEmpty, !body.isEmpty else {
            statusLabel.stringValue = localized("请填写诗名、作者与正文。")
            return
        }
        guard let onSave else { return }
        switch onSave(t, a, e, body) {
        case .success:
            titleField.stringValue = ""
            authorField.stringValue = ""
            eraField.stringValue = ""
            bodyTextView.string = ""
            statusLabel.stringValue = ""
            close()
        case .failure(let err):
            statusLabel.stringValue = err.localizedDescription
        }
    }
}
