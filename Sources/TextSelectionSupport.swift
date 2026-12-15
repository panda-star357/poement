import AppKit

/// Shared menu/actions for in-place desktop text selection.  Uses only public
/// AppKit APIs and the system dictionary (`showDefinition`).
enum PoementTextSelection {
    static func makeMenu(
        target: AnyObject,
        allowExtract: Bool,
        extractAction: Selector?,
        copyAction: Selector,
        lookupAction: Selector,
        delegate: NSMenuDelegate?
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if allowExtract, let extractAction {
            let extract = NSMenuItem(title: localized("摘录选文"), action: extractAction, keyEquivalent: "")
            extract.target = target
            extract.isEnabled = true
            menu.addItem(extract)
        }
        let copy = NSMenuItem(title: localized("复制"), action: copyAction, keyEquivalent: "")
        copy.target = target
        copy.isEnabled = true
        menu.addItem(copy)
        let lookup = NSMenuItem(title: localized("查询"), action: lookupAction, keyEquivalent: "")
        lookup.target = target
        lookup.isEnabled = true
        menu.addItem(lookup)
        menu.delegate = delegate
        return menu
    }

    static func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    /// Invokes the system Look Up definition panel for the selected text using
    /// the public NSView definition API (same mechanism as NSTextView).
    static func lookup(_ text: String, in view: NSView, baselinePoint: NSPoint) {
        guard !text.isEmpty else { return }
        let attr = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14)
        ])
        view.showDefinition(for: attr, at: baselinePoint)
    }
}
