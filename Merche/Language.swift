import Foundation
import Observation
import os

enum Language: String, CaseIterable {
    case es, en, fr, pt, ca, de

    var name: String {
        switch self {
        case .es: "Español"
        case .en: "English"
        case .fr: "Français"
        case .pt: "Português"
        case .ca: "Català"
        case .de: "Deutsch"
        }
    }

    static func preferred(_ languages: [String]) -> Self {
        for identifier in languages {
            if let code = Locale.Language(identifier: identifier).languageCode?.identifier,
               let language = Self(rawValue: code) { return language }
        }
        return .es
    }

    var locale: Locale {
        switch self {
        case .es: Locale(identifier: "es_ES")
        case .en: Locale(identifier: "en_GB")
        case .fr: Locale(identifier: "fr_FR")
        case .pt: Locale(identifier: "pt_PT")
        case .ca: Locale(identifier: "ca_ES")
        case .de: Locale(identifier: "de_DE")
        }
    }

    private static let resources = Dictionary(uniqueKeysWithValues: allCases.compactMap { language -> (Self, Bundle)? in
        guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        return (language, bundle)
    })

    func text(_ key: String) -> String {
        Self.resources[self]?.localizedString(forKey: key, value: key, table: nil) ?? key
    }

    static var current: Self { LanguagePreferences.shared.active }
}

// Views observe language changes while telemetry and error handlers read the language
// on other queues. Switching languages preserves the windows and the session.
@Observable
final class LanguagePreferences {
    static let shared = LanguagePreferences()
    private let defaults: UserDefaults
    private let key: String
    private let language: OSAllocatedUnfairLock<Language>
    private(set) var system: Language
    var selection: Language? {
        didSet {
            defaults.set(selection?.rawValue, forKey: key)
            update()
        }
    }

    init(defaults: UserDefaults = .standard, key: String = "idioma", preferredLanguages: [String] = Locale.preferredLanguages) {
        let system = Language.preferred(preferredLanguages)
        let selection = defaults.string(forKey: key).flatMap(Language.init(rawValue:))
        self.defaults = defaults
        self.key = key
        self.system = system
        self.selection = selection
        language = OSAllocatedUnfairLock(initialState: selection ?? system)
    }

    var active: Language {
        access(keyPath: \.active)
        return language.withLock { $0 }
    }

    func updateSystemLanguage(_ preferredLanguages: [String] = Locale.preferredLanguages) {
        system = Language.preferred(preferredLanguages)
        update()
    }

    private func update() {
        let newValue = selection ?? system
        guard active != newValue else { return }
        withMutation(keyPath: \.active) { language.withLock { $0 = newValue } }
    }
}

func tr(_ key: String) -> String {
    Language.current.text(key)
}

// Treat arguments as data. Only the key determines the localized format string.
func tr(_ key: String, _ values: CustomStringConvertible...) -> String {
    String(format: tr(key), arguments: values.map(\.description))
}
