#if os(Linux)
import CAdwaita
import Foundation

/// Settings, like Merche/SettingsView.swift: General (theme, accent, language,
/// show account in the sidebar), Accounts (with account details) and Advanced
/// (request identifiers and debug mode).
/// TODO: port the macOS settings.
@MainActor
enum SettingsWindow {
    /// Opens the settings window on `tab`: "general", "accounts" or "advanced".
    static func present(main: MainWindow, tab: String) {
        main.toast(tr("Ajustes…"))
    }

    /// Applies the saved theme and accent at startup.
    static func applyAppearance() {}
}

/// The network requests log shown in debug mode, like RequestHistory on macOS.
/// TODO: port RequestHistory.
@MainActor
enum NetworkLog {
    static func present(main: MainWindow) {}
}
#endif
