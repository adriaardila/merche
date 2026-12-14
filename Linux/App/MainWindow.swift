#if os(Linux)
import CAdwaita
import Foundation

/// The Linux main window: vehicles in the sidebar, and a summary and the
/// received telemetry for the selected vehicle. It renders the shared
/// GarageStore, like Merche/MercheApp.swift does with SwiftUI on macOS.
/// Remote controls, maps and charts are macOS-only for now.
@MainActor
final class MainWindow {
    let window: Widget
    let store = GarageStore()
    let access = MercedesSignIn()

    private let toasts: Widget
    private let vehicleList: Widget
    private let sourceLabel: Widget
    private let title: Widget
    private let refreshButton: Widget
    private let switcher: Widget
    private let pages: Widget
    private let stack: Widget
    private let summary: Widget
    private let telemetry: Widget
    private let search: Widget
    private let empty: Widget

    private var observers: [ObservationToken] = []
    private var renderPending = false
    private var listedVehicles: [String] = []
    private var rowVehicles: [UnsafeMutableRawPointer: String] = [:]
    private var updatingSelection = false
    private var vehicleTasks: (key: String, tasks: [Task<Void, Never>])?

    init(application: UnsafeMutablePointer<AdwApplication>) {
        window = adw_application_window_new(cast(application))!
        gtk_window_set_title(cast(window), "Merche")
        gtk_window_set_default_size(cast(window), 1100, 760)

        // Sidebar: vehicles and the data source.
        vehicleList = gtk_list_box_new()!
        UI.style(vehicleList, ["navigation-sidebar"])
        sourceLabel = UI.label("", ["dim-label", "caption"])
        UI.margins(sourceLabel, 12)
        let sidebarScroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(cast(sidebarScroll), vehicleList)
        gtk_widget_set_vexpand(sidebarScroll, 1)
        let sidebarBox = UI.vbox()
        UI.append(sidebarBox, sidebarScroll, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL), sourceLabel)
        let sidebarHeader = adw_header_bar_new()!
        adw_header_bar_pack_end(cast(sidebarHeader), Self.menuButton())
        let sidebarView = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(cast(sidebarView), sidebarHeader)
        adw_toolbar_view_set_content(cast(sidebarView), sidebarBox)

        // Content: summary and telemetry pages, or an empty state.
        summary = UI.vbox(spacing: 18)
        telemetry = UI.vbox(spacing: 12)
        search = gtk_search_entry_new()!
        gtk_widget_set_hexpand(search, 1)
        stack = adw_view_stack_new()!
        adw_view_stack_add_titled_with_icon(cast(stack), Self.scrolling(summary), "resumen", tr("Resumen"), "view-grid-symbolic")
        let telemetryBox = UI.vbox(spacing: 0)
        let searchBar = UI.hbox()
        UI.margins(searchBar, 12)
        UI.append(searchBar, search)
        UI.append(telemetryBox, searchBar, Self.scrolling(telemetry))
        adw_view_stack_add_titled_with_icon(cast(stack), telemetryBox, "telemetria", tr("Telemetría"), "view-list-symbolic")
        switcher = adw_view_switcher_new()!
        adw_view_switcher_set_stack(cast(switcher), cast(stack))
        adw_view_switcher_set_policy(cast(switcher), ADW_VIEW_SWITCHER_POLICY_WIDE)

        empty = UI.vbox()
        gtk_widget_set_vexpand(empty, 1)
        pages = gtk_stack_new()!
        gtk_stack_add_named(cast(pages), stack, "vehiculo")
        gtk_stack_add_named(cast(pages), empty, "vacio")

        title = adw_window_title_new("Merche", "")!
        refreshButton = UI.iconButton("view-refresh-symbolic", tooltip: tr("Actualizar")) {}
        let contentHeader = adw_header_bar_new()!
        adw_header_bar_set_title_widget(cast(contentHeader), title)
        adw_header_bar_pack_start(cast(contentHeader), switcher)
        adw_header_bar_pack_end(cast(contentHeader), refreshButton)
        let contentView = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(cast(contentView), contentHeader)
        adw_toolbar_view_set_content(cast(contentView), pages)

        let split = adw_navigation_split_view_new()!
        adw_navigation_split_view_set_sidebar(cast(split), adw_navigation_page_new(sidebarView, "Merche"))
        adw_navigation_split_view_set_content(cast(split), adw_navigation_page_new(contentView, tr("Resumen")))
        toasts = adw_toast_overlay_new()!
        adw_toast_overlay_set_child(cast(toasts), split)
        adw_application_window_set_content(cast(window), toasts)

        connectSignals()
        observers = [store.objectWillChange.observe { [weak self] in MainActor.assumeIsolated { self?.scheduleRender() } },
                     access.objectWillChange.observe { [weak self] in MainActor.assumeIsolated { self?.scheduleRender() } }]
        render()
    }

    func start(importing file: URL?) {
        gtk_window_present(cast(window))
        if let file {
            importSnapshot(file)
        } else {
            access.restore(in: store)
        }
    }

    /// Selects a vehicle by plate or identifier, and a page by name.
    func show(vehicle: String?, page: String?) {
        if let vehicle, let match = store.garage.vehicles.first(where: { $0.licensePlate == vehicle || $0.identifiers.contains(vehicle) }) {
            store.selected = match.id
        }
        if let page { adw_view_stack_set_visible_child_name(cast(stack), page) }
    }

    // MARK: - Actions

    func refresh() { Task { await store.refresh() } }

    func chooseSnapshot() {
        let dialog = gtk_file_dialog_new()!
        gtk_file_dialog_set_title(dialog, tr("Importar instantánea"))
        let filter = gtk_file_filter_new()!
        gtk_file_filter_set_name(filter, "JSON")
        gtk_file_filter_add_suffix(filter, "json")
        gtk_file_dialog_set_default_filter(dialog, filter)
        g_object_unref(filter)
        let callback = Unmanaged.passRetained(FileCallback { [weak self] path in self?.importSnapshot(URL(filePath: path)) }).toOpaque()
        gtk_file_dialog_open(dialog, cast(window), nil, { source, result, data in
            let callback = Unmanaged<FileCallback>.fromOpaque(data!).takeRetainedValue()
            var error: UnsafeMutablePointer<GError>?
            if let file = gtk_file_dialog_open_finish(OpaquePointer(source), result, &error) {
                defer { g_object_unref(file) }
                if let path = g_file_get_path(file) {
                    defer { g_free(path) }
                    let text = String(cString: path)
                    MainActor.assumeIsolated { callback.action(text) }
                }
            }
            if let error { g_error_free(error) }
            g_object_unref(source)
        }, callback)
    }

    func importSnapshot(_ url: URL) {
        do {
            try store.importSnapshot(url)
        } catch {
            toast(error.localizedDescription)
        }
    }

    func closeFile() { access.closeFile(in: store) }

    /// Asks before signing out of the selected vehicle's account, as macOS does.
    func signOut() {
        guard let account = store.selectedAccount ?? store.accounts.first else {
            return toast(tr("Gestionar cuentas"))
        }
        let dialog = adw_alert_dialog_new(tr("¿Cerrar sesión en «%@»?", account.name),
                                          tr("Se eliminarán el acceso guardado y la instantánea de esta cuenta. El histórico seguirá en este equipo."))!
        adw_alert_dialog_add_response(cast(dialog), "cancel", tr("Cancelar"))
        adw_alert_dialog_add_response(cast(dialog), "sign-out", tr("Cerrar sesión"))
        adw_alert_dialog_set_response_appearance(cast(dialog), "sign-out", ADW_RESPONSE_DESTRUCTIVE)
        adw_alert_dialog_set_close_response(cast(dialog), "cancel")
        let id = account.id
        on(dialog, "response") { [weak self] response in
            guard let self, let response, String(cString: response.assumingMemoryBound(to: CChar.self)) == "sign-out" else { return }
            self.access.signOut(in: self.store, account: id)
        }
        adw_dialog_present(cast(dialog), window)
    }

    func signIn() {
        MercedesBrowser.present = { [weak self] request in
            try await SignInWindow.present(request, parent: self?.window)
        }
        access.signIn(in: store)
    }

    func showAbout() {
        let about = adw_about_dialog_new()!
        adw_about_dialog_set_application_name(cast(about), "Merche")
        adw_about_dialog_set_version(cast(about), Bundle.resources.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0")
        adw_about_dialog_set_developer_name(cast(about), "Luis Medel")
        adw_about_dialog_set_comments(cast(about), tr("Cliente no oficial de Mercedes me. No está afiliado a Mercedes-Benz."))
        adw_about_dialog_set_license_type(cast(about), GTK_LICENSE_GPL_3_0_ONLY)
        adw_about_dialog_set_website(cast(about), "https://github.com/luismedel/merche")
        adw_dialog_present(cast(about), window)
    }

    func shutdown() {
        vehicleTasks?.tasks.forEach { $0.cancel() }
        SnapshotStore.waitForWrites()
        store.telemetryHistory.waitForWrites()
    }

    private func toast(_ text: String) {
        adw_toast_overlay_add_toast(cast(toasts), adw_toast_new(text))
    }

    private func connectSignals() {
        on(refreshButton, "clicked") { [weak self] in self?.refresh() }
        on(vehicleList, "row-selected") { [weak self] row in
            guard let self, !self.updatingSelection, let row, let id = self.rowVehicles[row] else { return }
            self.store.selected = id
        }
        on(search, "search-changed") { [weak self] in self?.renderTelemetry() }
        on(stack, "notify::visible-child-name") { [weak self] _ in self?.render() }
    }

    private static func menuButton() -> Widget {
        let menu = g_menu_new()!
        let file = g_menu_new()!
        g_menu_append(file, tr("Importar instantánea…"), "app.import")
        g_menu_append(file, tr("Cerrar archivo"), "app.close-file")
        let account = g_menu_new()!
        g_menu_append(account, tr("Entrar con Mercedes me"), "app.sign-in")
        g_menu_append(account, tr("Cerrar sesión…"), "app.sign-out")
        let app = g_menu_new()!
        g_menu_append(app, tr("Acerca de Merche"), "app.about")
        for section in [file, account, app] {
            g_menu_append_section(menu, nil, cast(section))
            g_object_unref(section)
        }
        let button = gtk_menu_button_new()!
        gtk_menu_button_set_icon_name(cast(button), "open-menu-symbolic")
        gtk_menu_button_set_menu_model(cast(button), cast(menu))
        g_object_unref(menu)
        return button
    }

    private static func scrolling(_ content: Widget) -> Widget {
        let clamp = adw_clamp_new()!
        adw_clamp_set_maximum_size(cast(clamp), 960)
        UI.margins(content, 24)
        adw_clamp_set_child(cast(clamp), content)
        let scroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(cast(scroll), clamp)
        gtk_widget_set_vexpand(scroll, 1)
        return scroll
    }

    // MARK: - Rendering

    /// objectWillChange fires before the change, so render once the loop is idle.
    private func scheduleRender() {
        guard !renderPending else { return }
        renderPending = true
        onIdle { [weak self] in
            self?.renderPending = false
            self?.render()
        }
    }

    private func render() {
        if let warning = store.warning {
            toast(warning)
            store.warning = nil
        }
        renderSidebar()
        startVehicleTasks()
        gtk_widget_set_sensitive(refreshButton, store.source == .service && !store.isConnecting ? 1 : 0)
        gtk_widget_set_visible(refreshButton, store.source == .service ? 1 : 0)

        guard let vehicle = store.vehicle else {
            adw_window_title_set_title(cast(title), "Merche")
            adw_window_title_set_subtitle(cast(title), access.phase ?? "")
            gtk_widget_set_visible(switcher, 0)
            renderEmptyState()
            gtk_stack_set_visible_child_name(cast(pages), "vacio")
            return
        }
        adw_window_title_set_title(cast(title), vehicle.model.description)
        adw_window_title_set_subtitle(cast(title), vehicle.licensePlate ?? tr("Matrícula no disponible"))
        gtk_widget_set_visible(switcher, 1)
        gtk_stack_set_visible_child_name(cast(pages), "vehiculo")
        // Live telemetry changes the store often, so rebuild only the page on screen.
        if visiblePage == "telemetria" { renderTelemetry() } else { renderSummary(vehicle) }
    }

    private var visiblePage: String? {
        adw_view_stack_get_visible_child_name(cast(stack)).map { String(cString: $0) }
    }

    private func renderSidebar() {
        let vehicles = store.garage.vehicles
        let listing = vehicles.map { [$0.id, $0.licensePlate ?? $0.name, store.account(for: $0.id)?.name ?? ""].joined(separator: "|") }
        updatingSelection = true
        defer { updatingSelection = false }
        if listing != listedVehicles {
            listedVehicles = listing
            gtk_list_box_remove_all(cast(vehicleList))
            rowVehicles = [:]
            for vehicle in vehicles {
                let box = UI.vbox(spacing: 3)
                UI.margins(box, 6)
                UI.append(box, UI.label(vehicle.licensePlate ?? vehicle.name, ["heading"], wrap: false))
                if let account = store.account(for: vehicle.id), store.accounts.count > 1 {
                    UI.append(box, UI.label(account.name, ["dim-label", "caption"], wrap: false))
                }
                let row = gtk_list_box_row_new()!
                gtk_list_box_row_set_child(cast(row), box)
                gtk_list_box_append(cast(vehicleList), row)
                rowVehicles[UnsafeMutableRawPointer(row)] = vehicle.id
            }
        }
        let selectedRow = rowVehicles.first { $0.value == store.selected }?.key
        gtk_list_box_select_row(cast(vehicleList), selectedRow.flatMap(cast))

        let text: String
        switch store.source {
        case .file(let name): text = tr("Archivo de solo lectura") + "\n" + name
        case .service:
            let count = store.accounts.count
            text = "Mercedes me · " + (store.accounts.contains { $0.failure != nil } ? tr("Revisar conexión")
                                       : count == 1 ? tr("1 cuenta") : tr("%@ cuentas", count))
        case .empty: text = ""
        }
        gtk_label_set_text(cast(sourceLabel), text)
        gtk_widget_set_visible(sourceLabel, text.isEmpty ? 0 : 1)
    }

    /// Loads consumption, status and the top view for the selected vehicle,
    /// restarting when the vehicle or the connection changes.
    private func startVehicleTasks() {
        let key = store.vehicle.map { store.session.uuidString + $0.id }
        guard key != vehicleTasks?.key else { return }
        vehicleTasks?.tasks.forEach { $0.cancel() }
        vehicleTasks = nil
        guard let key, let id = store.vehicle?.id else { return }
        let garage = store
        vehicleTasks = (key, [
            Task { await garage.loadConsumption(id) },
            Task { await garage.monitorStatus(id) },
            Task { await garage.loadImage(.topView, for: id) },
        ])
    }

    private func renderEmptyState() {
        UI.clear(empty)
        let page = adw_status_page_new()!
        gtk_widget_set_vexpand(page, 1)
        let buttons = UI.vbox(spacing: 12)
        gtk_widget_set_halign(buttons, GTK_ALIGN_CENTER)
        if store.source == .empty {
            adw_status_page_set_title(cast(page), "Merche")
            if let phase = access.phase {
                adw_status_page_set_description(cast(page), phase)
                UI.append(buttons, UI.button(tr("Cancelar"), ["pill"]) { [weak self] in self?.access.cancel() })
            } else {
                adw_status_page_set_description(cast(page), tr("Cliente no oficial de Mercedes me. No está afiliado a Mercedes-Benz."))
                if access.canRestore {
                    UI.append(buttons, UI.button(tr("Reintentar conexión"), ["pill", "suggested-action"]) { [weak self] in
                        guard let self else { return }
                        self.access.restore(in: self.store)
                    })
                } else {
                    UI.append(buttons, UI.button(tr("Entrar con Mercedes me"), ["pill", "suggested-action"]) { [weak self] in self?.signIn() })
                }
                UI.append(buttons, UI.button(tr("Importar instantánea…"), ["pill"]) { [weak self] in self?.chooseSnapshot() })
            }
        } else if !store.garage.vehicles.isEmpty {
            adw_status_page_set_title(cast(page), tr("Selecciona un vehículo"))
        } else {
            adw_status_page_set_title(cast(page), store.source == .service ? tr("Sin vehículos disponibles") : tr("El archivo no contiene vehículos"))
        }
        adw_status_page_set_child(cast(page), buttons)
        UI.append(empty, page)
    }

    private func renderSummary(_ v: Vehicle) {
        UI.clear(summary)
        let rows = SignalRow.create(typedReadings: store.data.statusByVehicle[v.id] ?? [:],
                                    vep: store.data.vepByVehicle?[v.id] ?? [:], selection: .presentKeys)
        let cards = VehicleCards(vehicle: v, fields: rows, consumption: store.data.consumptionByVehicle[v.id])

        // Header: model, plate, account and specification.
        let model = v.model
        let header = UI.vbox(spacing: 6)
        UI.append(header, UI.label(model.description, ["title-1"], selectable: true))
        var plate = [v.licensePlate ?? tr("Matrícula no disponible")]
        if store.accounts(for: v.id).count > 1, let account = store.account(for: v.id) { plate.append(account.name) }
        if let code = model.code { plate.append(tr("Código de modelo %@", code)) }
        UI.append(header, UI.label(plate.joined(separator: " · "), ["dim-label"], selectable: true))
        let details = [(tr("Acabado"), model.trimLevel), (tr("Color"), model.color), (tr("Tapicería"), model.upholstery)]
            .compactMap { name, value in value.map { name + "  " + $0 } }
        if !details.isEmpty { UI.append(header, UI.label(details.joined(separator: "    "), [], selectable: true)) }
        UI.append(summary, header)

        if let photo = store.images[v.id]?[.topView], let picture = UI.picture(photo.original, height: 220) {
            UI.append(summary, picture)
        }
        if let status = store.telemetryStatus { UI.append(summary, UI.label(status, ["dim-label", "caption"])) }

        let measurements = cards.overviewMeasurements
        if !measurements.isEmpty {
            let row = UI.hbox(spacing: 12)
            gtk_box_set_homogeneous(cast(row), 1)
            for measurement in measurements {
                let card = UI.vbox(spacing: 6, ["card", "merche-card"])
                UI.append(card, UI.label(measurement.signal.name, ["dim-label"]))
                UI.append(card, UI.label(measurement.row.summary, ["merche-value"]))
                if let charge = VehicleCharge(battery: measurement.row, rows: cards.rows), !charge.detail.isEmpty {
                    UI.append(card, UI.label(charge.detail, charge.status == .error ? ["caption", "error"] : ["caption", "dim-label"]))
                }
                if let date = measurement.row.reading?.observedAt { UI.append(card, UI.label(formattedDate(date), ["caption", "dim-label"])) }
                UI.append(row, card)
            }
            UI.append(summary, row)
        }

        if let consumption = cards.consumption {
            UI.append(summary, Self.consumptionCard(consumption))
            if let timestamp = store.cachedConsumption {
                UI.append(summary, UI.label(tr("Consumo guardado el ") + formattedDate(timestamp), ["caption", "dim-label"]))
            }
        } else if store.loadingConsumption.contains(v.id) {
            UI.append(summary, UI.label(tr("Consultando consumo…"), ["dim-label"]))
        }
        if let error = store.consumptionErrors[v.id], !store.loadingConsumption.contains(v.id) {
            let row = UI.hbox(spacing: 12)
            let text = UI.label(tr("No se pudo actualizar el consumo") + "\n" + error, ["dim-label"], selectable: true)
            gtk_widget_set_hexpand(text, 1)
            UI.append(row, text, UI.button(tr("Reintentar")) { [weak self] in
                guard let self else { return }
                Task { await self.store.loadConsumption(v.id) }
            })
            UI.append(summary, row)
        }

        if let location = store.data.location(for: v.id) {
            let group = adw_preferences_group_new()!
            adw_preferences_group_set_title(cast(group), tr("Ubicación"))
            // GTK sets the C locale from the environment, so format coordinates with a fixed decimal point.
            let posix = Locale(identifier: "en_US_POSIX")
            let row = Self.row(String(format: "%.5f, %.5f", locale: posix, location.latitude, location.longitude),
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
            UI.append(summary, group)
        }

        for card in VehicleInventory(cards.rows).cards {
            let group = adw_preferences_group_new()!
            adw_preferences_group_set_title(cast(group), tr(card.group.rawValue))
            for reading in card.readings {
                let title = [reading.position.map { tr($0.rawValue) }, reading.label].compactMap { $0 }.joined(separator: " · ")
                let row = Self.row(title, reading.text)
                if reading.warning != nil {
                    let icon = gtk_image_new_from_icon_name("dialog-warning-symbolic")!
                    UI.style(icon, ["warning"])
                    adw_action_row_add_suffix(cast(row), icon)
                }
                adw_preferences_group_add(cast(group), row)
            }
            UI.append(summary, group)
        }
    }

    private static func consumptionCard(_ consumption: Consumption) -> Widget {
        let card = UI.vbox(spacing: 16, ["card", "merche-card"])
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

    private func renderTelemetry() {
        UI.clear(telemetry)
        guard let v = store.vehicle else { return }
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
            let item = Self.row(row.titleWithBranch, row.summary)
            adw_action_row_add_suffix(cast(item), UI.label(row.key, ["dim-label", "caption", "monospace"], wrap: false))
            adw_preferences_group_add(cast(group), item)
        }
        UI.append(telemetry, group)
    }

    /// A list row with plain-text title and subtitle.
    private static func row(_ title: String, _ subtitle: String?) -> Widget {
        let row = adw_action_row_new()!
        adw_preferences_row_set_use_markup(cast(row), 0)
        adw_preferences_row_set_title(cast(row), title)
        if let subtitle { adw_action_row_set_subtitle(cast(row), subtitle) }
        adw_action_row_set_subtitle_selectable(cast(row), 1)
        return row
    }
}

private final class FileCallback {
    let action: @MainActor (String) -> Void
    init(_ action: @escaping @MainActor (String) -> Void) { self.action = action }
}
#endif
