#if os(Linux)
import CAdwaita
import Foundation

/// Local telemetry history, like Merche/HistoryView.swift: the chart in the Telemetry
/// page and File → Local telemetry history.
/// TODO: port HistoryView and TelemetryArchive.
@MainActor
enum HistoryPanel {
    /// The history panel for the Telemetry page, or nil when it shouldn't show.
    static func widget(main: MainWindow, vehicle: Vehicle) -> Widget? { nil }

    /// Opens the local telemetry history window.
    static func presentArchive(main: MainWindow) {}
}
#endif
