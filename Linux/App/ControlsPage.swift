#if os(Linux)
import CAdwaita
import Foundation

/// The Controls page, like ControlsPanel and CommandForm in Merche/ControlsView.swift.
/// TODO: port the macOS controls. This placeholder shows nothing yet.
@MainActor
final class ControlsPage {
    let widget: Widget
    weak var main: MainWindow?
    private let content = UI.vbox(spacing: 16)

    init() {
        widget = UI.page(content)
    }

    /// Called when the selected vehicle or the connection changes.
    func vehicleChanged() {}

    /// Renders the page for the selected vehicle. Called on every store or controls change while visible.
    func render(_ vehicle: Vehicle) {
        UI.clear(content)
    }

    /// The compact row of quick actions that the Summary page shows, like
    /// `ControlsPanel(compact: true)` on macOS, or nil when there are none.
    static func compactBar(main: MainWindow, vehicle: Vehicle) -> Widget? { nil }
}
#endif
