import AppKit
import CoreText
import CryptoKit

/// Fonts are registered only for this process. Settings store a PostScript name, never a source path.
final class ImportedFonts {
    static let shared = ImportedFonts(directory: LibraryStore.stateDir.appendingPathComponent("Fonts", isDirectory: true))
    static let extensions = ["ttf", "otf", "ttc", "otc"]
    let directory: URL
    private(set) var names = Set<String>()
    private let fm = FileManager.default

    init(directory: URL) {
        self.directory = directory
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        for url in urls.sorted(by: { $0.path < $1.path }) where Self.extensions.contains(url.pathExtension.lowercased()) {
            _ = try? activate(url)
        }
    }

    enum FontError: LocalizedError {
        case invalid
        var errorDescription: String? { localized("无法读取字体，请选择有效的 TTF、OTF、TTC 或 OTC 文件。") }
    }

    private func activate(_ url: URL) throws -> [String] {
        guard let faces = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !faces.isEmpty else { throw FontError.invalid }
        let candidates = faces.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
        // A font already available to macOS (or a repeated import) need not be registered twice.
        if candidates.contains(where: { NSFont(name: $0, size: 18) == nil }) {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                if let error { throw error.takeRetainedValue() }
                throw FontError.invalid
            }
        }
        let valid = candidates.filter { NSFont(name: $0, size: 18) != nil }
        guard !valid.isEmpty else { throw FontError.invalid }
        names.formUnion(valid)
        return valid
    }

    func add(_ source: URL) throws -> String {
        let ext = source.pathExtension.lowercased()
        guard Self.extensions.contains(ext), try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { throw FontError.invalid }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(digest).appendingPathExtension(ext)
        let exists = fm.fileExists(atPath: url.path)
        if !exists { try data.write(to: url, options: .atomic) }
        do {
            let faces = try activate(url)
            return faces.first { $0.lowercased().hasSuffix("regular") } ?? faces[0]
        } catch {
            if !exists { try? fm.removeItem(at: url) }
            throw error
        }
    }
}

extension AppSettings {
    var activeFontName: String? {
        guard let name = importedFontName, ImportedFonts.shared.names.contains(name) else { return nil }
        return name
    }

    func importedFont(size: CGFloat) -> NSFont? {
        activeFontName.flatMap { NSFont(name: $0, size: size) }
    }
}
