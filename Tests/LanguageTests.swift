import SwiftUI
import XCTest
@testable import Merche

final class LanguageTests: XCTestCase {
    func testSystemLanguageAndPersistentPreference() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LanguagePreferences(defaults: defaults, key: suite, preferredLanguages: ["it-IT", "pt-BR", "es"])
        XCTAssertNil(preferences.selection)
        XCTAssertEqual(preferences.active, .pt)
        preferences.selection = .ca
        preferences.updateSystemLanguage(["de-AT"])
        XCTAssertEqual(preferences.active, .ca)
        let restartResult = LanguagePreferences(defaults: defaults, key: suite, preferredLanguages: ["en-US"])
        XCTAssertEqual(restartResult.active, .ca)
        restartResult.selection = nil
        XCTAssertNil(defaults.string(forKey: suite))
        XCTAssertEqual(restartResult.active, .en)
        restartResult.updateSystemLanguage(["fr_CA"])
        XCTAssertEqual(restartResult.active, .fr)
        XCTAssertEqual(Language.preferred(["ca-ES"]), .ca)
        XCTAssertEqual(Language.preferred(["de-CH"]), .de)
        XCTAssertEqual(Language.preferred(["ja-JP"]), .es)
        XCTAssertEqual(Language.preferred([]), .es)
    }

    @MainActor
    func testLanguagePickerWithFlags() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LanguagePreferences(defaults: defaults, key: suite, preferredLanguages: ["fr-CA"])
        let panel = NSHostingView(rootView: LanguagePicker(preferences: preferences).frame(width: 350, height: 80))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 350, height: 80),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = panel
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        panel.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSPopUpButton? {
            if let selector = view as? NSPopUpButton { return selector }
            return view.subviews.lazy.compactMap(find).first
        }
        let selector = try XCTUnwrap(find(panel))
        let options = selector.itemArray.filter { !$0.isSeparatorItem }
        XCTAssertEqual(options.count, 7)
        XCTAssertTrue(selector.title.contains("Français"), selector.title)
        for option in options { XCTAssertNotNil(option.image, option.title) }
        XCTAssertEqual(options.dropFirst().map(\.title), Language.allCases.map(\.name))
        selector.selectItem(withTitle: "Català")
        XCTAssertTrue(selector.sendAction(selector.action, to: selector.target))
        XCTAssertEqual(preferences.active, .ca)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(selector.title, "Català")
        selector.selectItem(at: 0)
        XCTAssertTrue(selector.sendAction(selector.action, to: selector.target))
        XCTAssertNil(preferences.selection)
        XCTAssertEqual(preferences.active, .fr)
    }

    func testLocalizationCoverageAndArguments() throws {
        func table(_ language: Language) throws -> [String: String] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "Localizable", withExtension: "strings",
                                                    subdirectory: nil, localization: language.rawValue))
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, language.rawValue + ".lproj")
            return try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: url))
        }
        let base = try table(.es)
        for resource in ["TelemetryNames", "TelemetryValues"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: resource, withExtension: "json"))
            let labels = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
            XCTAssertTrue(Set(labels.values).isSubset(of: base.keys))
        }
        for language in Language.allCases {
            let messages = try table(language)
            XCTAssertEqual(Set(messages.keys), Set(base.keys))
            for (key, value) in messages {
                XCTAssertFalse(value.isEmpty, key)
                XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
                XCTAssertEqual(language.text(key), value)
            }
        }
        XCTAssertEqual(Language.en.text("Mandos"), "Controls")
        XCTAssertEqual(Language.fr.text("Idioma"), "Langue")
        XCTAssertEqual(Language.pt.text("Vehículos"), "Veículos")
        XCTAssertEqual(Language.ca.text("Cuentas"), "Comptes")
        XCTAssertEqual(Language.de.text("Resumen"), "Übersicht")
        XCTAssertEqual(tr("Código %@", "A%1$@"), "Código A%1$@")
    }
}
