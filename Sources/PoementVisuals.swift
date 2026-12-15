import AppKit

/// Small shared visual helpers for native symbols and measured heart colors.
enum PoementVisuals {
    /// Measured reference colors: light appearance #B83B2A, dark appearance #C66B57.
    static let heartLight = NSColor(srgbRed: 184.0 / 255.0, green: 59.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0)
    static let heartDark = NSColor(srgbRed: 198.0 / 255.0, green: 107.0 / 255.0, blue: 87.0 / 255.0, alpha: 1.0)

    /// Dynamic color that follows the effective appearance of the view it is
    /// applied to (including the forced-dark hover capsule).
    static let heartDynamic = NSColor(name: nil) { appearance in
        heartColor(for: appearance)
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func heartColor(for appearance: NSAppearance) -> NSColor {
        isDark(appearance) ? heartDark : heartLight
    }

    static func heartColor(for view: NSView) -> NSColor {
        heartColor(for: view.effectiveAppearance)
    }

    /// Returns the first available SF Symbol, falling back safely when a newer
    /// symbol is unavailable on the running macOS version.
    static func symbol(
        _ names: [String],
        accessibilityDescription: String,
        pointSize: CGFloat = 12.5,
        weight: NSFont.Weight = .medium
    ) -> NSImage? {
        for name in names {
            guard let base = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription) else { continue }
            let configured = base.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            ) ?? base
            configured.isTemplate = true
            return configured
        }
        return nil
    }

    static func applySymbol(
        to button: NSButton,
        names: [String],
        title: String,
        accessibilityDescription: String,
        pointSize: CGFloat = 12.5,
        weight: NSFont.Weight = .medium,
        tint: NSColor?
    ) {
        button.image = symbol(names, accessibilityDescription: accessibilityDescription, pointSize: pointSize, weight: weight)
        button.imagePosition = button.image == nil ? .noImage : .imageLeading
        button.title = title
        if let tint {
            button.contentTintColor = tint
        } else {
            button.contentTintColor = nil
        }
        button.setAccessibilityLabel(accessibilityDescription)
        button.toolTip = accessibilityDescription
    }

    static func warningSymbol(accessibilityDescription: String) -> NSImage? {
        symbol(["exclamationmark.triangle"], accessibilityDescription: accessibilityDescription, pointSize: 13, weight: .regular)
    }
}
