import Foundation

/// Only interface text is localized. Library metadata and poem text stay intact.
func localized(_ key: String, _ arguments: String...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !arguments.isEmpty else { return format }
    return String(format: format, arguments: arguments)
}
