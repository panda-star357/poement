import Foundation

enum InterfaceLanguageOption: String, CaseIterable {
    case system = "system"
    case simplifiedChinese = "zh-Hans"
    case english = "en"
}

/// Interface language selection stored in Poement's own application domain.
/// The app never touches the global system language or another app's domain.
enum InterfaceLanguage {
    private static let appleLanguagesKey = "AppleLanguages"

    #if POEMENT_SELF_TESTS
    private static var testingStatePath: String? {
        ProcessInfo.processInfo.environment["POEMENT_TEST_LANGUAGE_STATE"]
    }

    private static var testingSystemLanguages: [String]? {
        guard let raw = ProcessInfo.processInfo.environment["POEMENT_TEST_SYSTEM_LANGUAGES"],
              !raw.isEmpty else { return nil }
        return raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    #endif

    /// Existing macOS per-app language overrides live in the app's own
    /// `AppleLanguages` preference.  New installs have no such override.
    static func appDomainAppleLanguages() -> [String]? {
        #if POEMENT_SELF_TESTS
        if let path = testingStatePath {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let languages = object[appleLanguagesKey] as? [String] else { return nil }
            return languages
        }
        #endif
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let domain = UserDefaults.standard.persistentDomain(forName: bundleID) ?? [:]
        return domain[appleLanguagesKey] as? [String]
    }

    static func setAppDomainAppleLanguages(_ languages: [String]?) {
        #if POEMENT_SELF_TESTS
        if let path = testingStatePath {
            var object: [String: Any] = [:]
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                object = existing
            }
            if let languages {
                object[appleLanguagesKey] = languages
            } else {
                object.removeValue(forKey: appleLanguagesKey)
            }
            if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
            }
            return
        }
        #endif
        let defaults = UserDefaults.standard
        if let languages {
            defaults.set(languages, forKey: appleLanguagesKey)
        } else {
            defaults.removeObject(forKey: appleLanguagesKey)
        }
    }

    /// System language means the global/argument preference, never an old
    /// per-app override left in Poement's domain.
    static func systemAppleLanguages() -> [String] {
        #if POEMENT_SELF_TESTS
        if let testingSystemLanguages { return testingSystemLanguages }
        #endif
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let languages = arguments[appleLanguagesKey] as? [String], !languages.isEmpty {
            return languages
        }
        if let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain),
           let languages = global[appleLanguagesKey] as? [String], !languages.isEmpty {
            return languages
        }
        return Locale.preferredLanguages
    }

    static var selection: InterfaceLanguageOption {
        if let languages = appDomainAppleLanguages(), !languages.isEmpty {
            guard let code = matchedSupportedCode(for: languages) else { return .english }
            return code == "zh-Hans" ? .simplifiedChinese : .english
        }
        return .system
    }

    /// Walks the user's preference list in order and returns the first
    /// supported language, accepting regional variants such as `zh-Hans-US`,
    /// `zh_CN`, `en-GB`, or `en-US`.  Unsupported leading languages (for
    /// example `fr` before `zh-Hans` and `en`) are skipped.
    static func matchedSupportedCode(for languages: [String]) -> String? {
        for raw in languages {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_", with: "-")
                .lowercased()
            if tag == "zh" || tag.hasPrefix("zh-") { return "zh-Hans" }
            if tag == "en" || tag.hasPrefix("en-") { return "en" }
        }
        return nil
    }

    static func supportedCode(for languages: [String]) -> String {
        matchedSupportedCode(for: languages) ?? "en"
    }

    static var preferredLanguageCode: String {
        switch selection {
        case .simplifiedChinese: return "zh-Hans"
        case .english: return "en"
        case .system: return supportedCode(for: systemAppleLanguages())
        }
    }

    /// Fixed for the lifetime of the process; a language change takes effect
    /// on the next launch.
    static let activeLanguageCode: String = preferredLanguageCode

    static var isChinese: Bool { activeLanguageCode == "zh-Hans" }

    private static let activeBundle: Bundle? = {
        guard let path = Bundle.main.path(forResource: activeLanguageCode, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        return bundle
    }()

    static func localizedString(forKey key: String) -> String {
        if let activeBundle {
            return activeBundle.localizedString(forKey: key, value: key, table: nil)
        }
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }

    /// Returns true when the effective language for the next launch differs
    /// from the language currently loaded in this process.
    @discardableResult
    static func setSelection(_ option: InterfaceLanguageOption) -> Bool {
        let before = preferredLanguageCode
        switch option {
        case .system:
            setAppDomainAppleLanguages(nil)
        case .simplifiedChinese:
            setAppDomainAppleLanguages(["zh-Hans"])
        case .english:
            setAppDomainAppleLanguages(["en"])
        }
        let after = preferredLanguageCode
        return before != after
    }
}
