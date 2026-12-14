#if os(Linux)
import CAdwaita
import Foundation

/// The Summary page, like Overview in Merche/Panel.swift.
@MainActor
final class OverviewPage {
    let widget: Widget
    weak var main: MainWindow?
    private let content = UI.vbox(spacing: 16)

    init() {
        widget = UI.page(content)
    }

    func vehicleChanged() {}

    func render(_ v: Vehicle) {
        guard let main else { return }
        let store = main.store
        UI.clear(content)
        let rows = SignalRow.create(typedReadings: store.data.statusByVehicle[v.id] ?? [:],
                                    vep: store.data.vepByVehicle?[v.id] ?? [:], selection: .presentKeys)
        let cards = VehicleCards(vehicle: v, fields: rows, consumption: store.data.consumptionByVehicle[v.id])

        if let photo = store.images[v.id]?[.topView], let picture = UI.picture(photo.original, height: 220) {
            UI.append(content, picture)
        }
        if let status = store.telemetryStatus { UI.append(content, UI.label(status, ["dim-label", "caption"])) }
        if let bar = ControlsPage.compactBar(main: main, vehicle: v) { UI.append(content, bar) }

        let measurements = cards.overviewMeasurements
        if !measurements.isEmpty {
            let row = UI.hbox(spacing: 12)
            gtk_box_set_homogeneous(cast(row), 1)
            for measurement in measurements {
                let card = UI.card()
                let top = UI.hbox(spacing: 6)
                let name = UI.label(measurement.signal.name, ["dim-label"])
                gtk_widget_set_hexpand(name, 1)
                UI.append(top, name, Assets.icon(measurement.signal.pictogram, size: 26, ["dim-label"]))
                UI.append(card, top)
                UI.append(card, UI.label(measurement.row.summary, ["merche-value"]))
                if let charge = VehicleCharge(battery: measurement.row, rows: cards.rows), !charge.detail.isEmpty {
                    UI.append(card, UI.label(charge.detail, charge.status == .error ? ["caption", "error"] : ["caption", "dim-label"]))
                }
                if let date = measurement.row.reading?.observedAt { UI.append(card, UI.label(formattedDate(date), ["caption", "dim-label"])) }
                UI.append(row, card)
            }
            UI.append(content, row)
        }

        if let consumption = cards.consumption {
            UI.append(content, Self.consumptionCard(consumption))
            if let timestamp = store.cachedConsumption {
                UI.append(content, UI.label(tr("Consumo guardado el ") + formattedDate(timestamp), ["caption", "dim-label"]))
            }
        } else if store.loadingConsumption.contains(v.id) {
            UI.append(content, UI.label(tr("Consultando consumo…"), ["dim-label"]))
        }
        if let error = store.consumptionErrors[v.id], !store.loadingConsumption.contains(v.id) {
            let row = UI.hbox(spacing: 12)
            let text = UI.label(tr("No se pudo actualizar el consumo") + "\n" + error, ["dim-label"], selectable: true)
            gtk_widget_set_hexpand(text, 1)
            UI.append(row, text, UI.button(tr("Reintentar")) {
                Task { await store.loadConsumption(v.id) }
            })
            UI.append(content, row)
        }

        if let location = store.data.location(for: v.id) {
            if let map = VehicleMapView.widget(vehicle: v, location: location, silhouette: store.images[v.id]?[.topView]?.mapSilhouette) {
                UI.append(content, map)
            } else {
                let group = adw_preferences_group_new()!
                adw_preferences_group_set_title(cast(group), tr("Ubicación"))
                // GTK sets the C locale from the environment, so format coordinates with a fixed decimal point.
                let posix = Locale(identifier: "en_US_POSIX")
                let row = UI.row(String(format: "%.5f, %.5f", locale: posix, location.latitude, location.longitude),
                                 location.observedAt.map(formattedDate))
                let open = UI.iconButton("mark-location-symbolic", tooltip: tr("Abrir en el mapa")) {
                    let url = "https://www.openstreetmap.org/?mlat=\(location.latitude)&mlon=\(location.longitude)#map=17/\(location.latitude)/\(location.longitude)"
                    let launcher = gtk_uri_launcher_new(url)!
                    gtk_uri_launcher_launch(launcher, nil, nil, nil, nil)
                    g_object_unref(launcher)
                }
                gtk_widget_set_valign(open, GTK_ALIGN_CENTER)
                UI.style(open, ["flat"])
                adw_action_row_add_suffix(cast(row), open)
                adw_preferences_group_add(cast(group), row)
                UI.append(content, group)
            }
        }

        for card in VehicleInventory(cards.rows).cards where card.group.withSchema {
            let group = adw_preferences_group_new()!
            adw_preferences_group_set_title(cast(group), tr(card.group.rawValue))
            for reading in card.readings {
                let title = [reading.position.map { tr($0.rawValue) }, reading.label].compactMap { $0 }.joined(separator: " · ")
                let row = UI.row(title, reading.text)
                if reading.warning != nil {
                    let icon = gtk_image_new_from_icon_name("dialog-warning-symbolic")!
                    UI.style(icon, ["warning"])
                    adw_action_row_add_suffix(cast(row), icon)
                }
                adw_preferences_group_add(cast(group), row)
            }
            UI.append(content, group)
        }
    }

    static func consumptionCard(_ consumption: Consumption) -> Widget {
        let card = UI.card(spacing: 16)
        func period(_ kind: String?) -> String {
            switch kind { case "SINCE_RESET": tr("Media desde el último reinicio"); case "LIFETIME": tr("Media histórica"); default: kind ?? tr("Media individual") }
        }
        for (name, branch) in [(tr("Consumo eléctrico"), consumption.electric), (tr("Consumo de combustible"), consumption.liquid)] {
            guard let branch else { continue }
            let row = UI.hbox(spacing: 24)
            let own = UI.vbox(spacing: 4)
            gtk_widget_set_hexpand(own, 1)
            UI.append(own, UI.label(name, ["heading"]))
            if let average = branch.individual?.avg {
                UI.append(own, UI.label(formattedNumber(average) + " " + branch.unitSymbol, ["merche-value"]))
                UI.append(own, UI.label(period(branch.individual?.consumptionType), ["caption", "dim-label"]))
            }
            UI.append(row, own)
            if let group = branch.group {
                let reference = UI.vbox(spacing: 4)
                gtk_widget_set_hexpand(reference, 1)
                UI.append(reference, UI.label(tr("Grupo de referencia"), ["heading"]))
                let values = [(tr("Mínimo"), group.min), (tr("Media"), group.avg), (tr("Máximo"), group.max)]
                    .compactMap { name, value in value.map { name + "  " + formattedNumber($0) + " " + branch.unitSymbol } }
                UI.append(reference, UI.label(values.joined(separator: "\n"), []))
                UI.append(row, reference)
            }
            UI.append(card, row)
        }
        return card
    }
}
#endif
