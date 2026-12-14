#if os(Linux)
import CAdwaita
import Foundation

/// Local telemetry history, like Merche/HistoryView.swift: the chart in the Telemetry
/// page and File → Local telemetry history (TelemetryArchive).
@MainActor
enum HistoryPanel {
    /// The chosen period, signal and last loaded data per connection and vehicle, so
    /// the Telemetry page can rebuild the panel without resetting it.
    private static var states: [String: HistoryState] = [:]

    /// The history panel for the Telemetry page. Like macOS, it shows only for a
    /// Mercedes me connection with received readings.
    static func widget(main: MainWindow, vehicle: Vehicle) -> Widget? {
        let store = main.store
        guard store.source == .service else { return nil }
        let rows = SignalRow.create(typedReadings: store.data.statusByVehicle[vehicle.id] ?? [:],
                                    vep: store.data.vepByVehicle?[vehicle.id] ?? [:], selection: .presentKeys)
        let cards = VehicleCards(vehicle: vehicle, fields: rows, consumption: store.data.consumptionByVehicle[vehicle.id])
        guard !cards.rows.isEmpty else { return nil }
        let key = store.session.uuidString + "|" + vehicle.id
        let state = states[key] ?? HistoryState()
        if states[key] == nil {
            // Forget panels from earlier connections to this vehicle.
            states = states.filter { !$0.key.hasSuffix("|" + vehicle.id) }
            states[key] = state
        }
        return HistoryController(store: store, vehicle: vehicle.id, state: state, initialKey: cards.initialHistoryKey,
                                 receivedSignals: Set(cards.rows.map(\.id)), showTitle: true).widget
    }

    /// Opens the local telemetry history window, which works offline.
    static func presentArchive(main: MainWindow) {
        // The window keeps the archive alive once it's presented.
        let archive = TelemetryArchiveWindow(main: main)
        archive.present()
    }
}

/// File → Local telemetry history, like TelemetryArchive on macOS.
@MainActor
private final class TelemetryArchiveWindow {
    private let window: Widget
    private let content = UI.vbox(spacing: 16)
    private let store: GarageStore
    private let initialVehicle: String?

    init(main: MainWindow) {
        store = main.store
        initialVehicle = main.store.selected
        window = adw_window_new()!
        gtk_window_set_title(cast(window), tr("Histórico local de telemetría"))
        gtk_window_set_default_size(cast(window), 760, 580)
        gtk_widget_set_size_request(window, 620, 450)
        gtk_window_set_modal(cast(window), 1)
        gtk_window_set_transient_for(cast(window), cast(main.window))
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(cast(toolbar), adw_header_bar_new())
        UI.margins(content, 22)
        gtk_widget_set_vexpand(content, 1)
        adw_toolbar_view_set_content(cast(toolbar), content)
        adw_window_set_content(cast(window), toolbar)
        // The window keeps this object alive until it closes.
        let holder = Unmanaged.passRetained(self).toOpaque()
        g_object_set_data_full(UnsafeMutablePointer<GObject>(OpaquePointer(window)), "merche-archive", holder) { data in
            Unmanaged<TelemetryArchiveWindow>.fromOpaque(data!).release()
        }
    }

    func present() {
        let spinner = gtk_spinner_new()!
        gtk_spinner_start(cast(spinner))
        gtk_widget_set_vexpand(spinner, 1)
        UI.append(content, spinner)
        gtk_window_present(cast(window))
        Task { [weak self] in
            guard let self else { return }
            do {
                self.show(try await self.store.telemetryHistory.vehicles())
            } catch {
                self.message(error.localizedDescription, nil)
            }
        }
    }

    private func message(_ title: String, _ description: String?) {
        UI.clear(content)
        let page = adw_status_page_new()!
        gtk_widget_set_vexpand(page, 1)
        adw_status_page_set_title(cast(page), title)
        if let description { adw_status_page_set_description(cast(page), description) }
        UI.append(content, page)
    }

    private func show(_ vehicles: [HistoryVehicle]) {
        guard !vehicles.isEmpty else {
            return message(tr("Sin telemetría guardada"), tr("El histórico se crea al recibir lecturas de Mercedes me."))
        }
        UI.clear(content)
        let names = vehicles.map { $0.name == $0.id ? $0.id : $0.name + " · " + $0.id }
        var strings = names.map { UnsafePointer(strdup($0)) } + [nil]
        let picker = gtk_drop_down_new_from_strings(&strings)!
        strings.forEach { free(UnsafeMutableRawPointer(mutating: $0)) }
        let initial = vehicles.firstIndex { $0.id == initialVehicle } ?? 0
        gtk_drop_down_set_selected(cast(picker), guint(initial))
        gtk_widget_set_hexpand(picker, 1)
        let row = UI.hbox(spacing: 8)
        UI.append(row, UI.label(tr("Vehículo"), [], wrap: false), picker)
        let holder = UI.vbox()
        UI.append(content, row, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL), UI.page(holder, maxWidth: 900, margin: 2))
        let store = store
        func choose(_ index: Int) {
            UI.clear(holder)
            UI.append(holder, HistoryController(store: store, vehicle: vehicles[index].id, state: HistoryState(), initialKey: nil,
                                                receivedSignals: nil, showTitle: false).widget)
        }
        on(picker, "notify::selected") { _ in
            let index = Int(gtk_drop_down_get_selected(cast(picker)))
            if vehicles.indices.contains(index) { choose(index) }
        }
        choose(initial)
    }
}
#endif
