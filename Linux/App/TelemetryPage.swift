#if os(Linux)
import CAdwaita
import Foundation

/// The Telemetry page, like SignalExplorer and TelemetryPanel on macOS.
@MainActor
final class TelemetryPage {
    let widget: Widget
    weak var main: MainWindow?
    private let content = UI.vbox(spacing: 12)
    private let search: Widget

    init() {
        search = gtk_search_entry_new()!
        gtk_widget_set_hexpand(search, 1)
        let box = UI.vbox()
        let bar = UI.hbox()
        UI.margins(bar, 12)
        UI.append(bar, search)
        UI.append(box, bar, UI.page(content))
        widget = box
        on(search, "search-changed") { [weak self] in
            guard let self, let vehicle = self.main?.store.vehicle else { return }
            self.render(vehicle)
        }
    }

    func vehicleChanged() {}

    func render(_ v: Vehicle) {
        guard let store = main?.store else { return }
        UI.clear(content)
        let query = String(cString: gtk_editable_get_text(cast(search))).trimmingCharacters(in: .whitespaces).lowercased()
        let rows = SignalRow.create(typedReadings: store.data.statusByVehicle[v.id] ?? [:],
                                    vep: store.data.vepByVehicle?[v.id] ?? [:], selection: .receivedItems)
            .filter { row in
                query.isEmpty || [row.titleWithBranch, row.key, row.kind ?? "", row.branch].contains { $0.lowercased().contains(query) }
            }
        let group = adw_preferences_group_new()!
        adw_preferences_group_set_title(cast(group), tr("Señales recibidas"))
        adw_preferences_group_set_description(cast(group), tr("%@ lecturas", rows.count))
        for row in rows.prefix(500) {
            let item = UI.row(row.titleWithBranch, row.summary)
            adw_action_row_add_suffix(cast(item), UI.label(row.key, ["dim-label", "caption", "monospace"], wrap: false))
            adw_preferences_group_add(cast(group), item)
        }
        UI.append(content, group)
        if let history = HistoryPanel.widget(main: main!, vehicle: v) { UI.append(content, history) }
    }
}
#endif
