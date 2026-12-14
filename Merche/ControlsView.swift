import SwiftUI

private struct CommandDraft: Identifiable {
    let id = UUID()
    let control: CommandDefinition
    let capability: CommandCapability
    let revision: UUID
    let scheduleData: CommandSchedule?
}

struct ControlsPanel: View {
    let v: Vehicle
    @ObservedObject var center: VehicleControls
    var account: String?
    var compact = false
    var data: Snapshot?
    @State private var draft: CommandDraft?

    private var visibleControls: [CommandDefinition] {
        let catalog = CommandDefinition.all.filter { control in
            guard let capability = center.availableCommands[control.id] else { return false }
            return CommandContract.contracts[control.id]?.supports(capability) == true
        }
        guard compact else { return catalog }
        let preferredControls = [
            "ZEV_PRECONDITIONING_START", "AUXHEAT_START", "BATTERY_MAX_SOC_CONFIGURE", "DOORS_LOCK", "SIGPOS_START",
        ]
        return preferredControls.compactMap { id in catalog.first { $0.id == id } }.prefix(3).map { $0 }
    }

    private func open(_ control: CommandDefinition, capability: CommandCapability) {
        guard center.vehicle == v.id, center.connected else { return }
        let revision = center.revision
        let uncertain = center.activity[v.id]?.uncertain == true
        if compact, !uncertain, control.id == "ZEV_PRECONDITIONING_START",
            let contract = CommandContract.contracts[control.id],
            (try? contract.content([["TYPE": "NOW"]], capability: capability)) != nil
        {
            Task {
                await center.send(control, capability: capability, rows: [["TYPE": "NOW"]], vehicle: v.id, revision: revision)
            }
        } else if !uncertain,
            ["AUXHEAT_START", "AUXHEAT_STOP", "HVBATTERY_START_CONDITIONING", "HVBATTERY_STOP_CONDITIONING", "SPEEDALERT_STOP"]
                .contains(control.id),
            capability.parameters?.isEmpty != false
        {
            Task { await center.send(control, capability: capability, rows: [[:]], vehicle: v.id, revision: revision) }
        } else {
            draft = .init(
                control: control, capability: capability, revision: revision,
                scheduleData: CommandSchedule(vehicle: v.id, data: data, capability: capability))
        }
    }

    @ViewBuilder private func button(_ control: CommandDefinition) -> some View {
        if let capability = center.availableCommands[control.id] {
            let commandButton = Button { open(control, capability: capability) } label: {
                HStack(spacing: 7) {
                    control.pictogram(side: 20).accessibilityHidden(true)
                    Text(control.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: compact ? nil : .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            .disabled(!center.connected || center.activity[v.id]?.pending == true)
            if compact && !center.connected {
                commandButton.help(tr("Pulsa Actualizar para conectar el canal del vehículo."))
            } else {
                commandButton
            }
        }
    }

    private func reading(_ group: String) -> SignalRow? {
        let keys: [String]
        switch group {
        case "Carga y batería": keys = ["max_soc", "chargingactive", "soc"]
        case "Acceso y aperturas": keys = ["doorlockstatusvehicle"]
        case "Climatización": keys = ["precond_state", "precond_active"]
        case "Protección y cámaras": keys = ["theft_alarm_active"]
        case "Motor y equipamiento": keys = ["engine_state"]
        default: return nil
        }
        for key in keys {
            let typed = SignalRow(
                key: key, kind: Schema.catalog[key], branch: "Tipada", value: data?.statusByVehicle[v.id]?[key])
            let vep = SignalRow(
                key: key, kind: "VehicleAttributeStatus", branch: "VEP", value: data?.vepByVehicle?[v.id]?[key])
            let receivedItems = [typed, vep].filter { $0.received && $0.reading?.observedAt != nil }
            if let last = receivedItems.max(by: {
                ($0.reading?.observedAt ?? .distantPast) < ($1.reading?.observedAt ?? .distantPast)
            }) {
                return last
            }
        }
        return nil
    }

    var body: some View {
        Group {
            if compact {
                if !visibleControls.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack { ForEach(visibleControls) { button($0) } }
                        VStack(alignment: .leading) { ForEach(visibleControls) { button($0) } }
                    }
                }
                if let a = center.activity[v.id] { CommandActivity(activity: a, compact: true) }
            } else {
                ScrollablePanel {
                    VStack(alignment: .leading, spacing: 16) {
                        if let a = center.activity[v.id] {
                            Card { CommandActivity(activity: a, compact: false) }
                        }
                        if center.isLoading {
                            ProgressView().accessibilityLabel("Consultando disponibilidad")
                                .centerEmptyState()
                        } else if let failure = center.failure {
                            EmptyState(tr("Disponibilidad desconocida"), description: failure)
                        } else if visibleControls.isEmpty && center.queried {
                            EmptyState(tr("Sin mandos disponibles"))
                        } else if !visibleControls.isEmpty {
                            if !center.connected {
                                Label("Canal desconectado. Pulsa Actualizar para volver a conectar.", systemImage: "wifi.slash")
                                    .foregroundStyle(.secondary)
                            }
                            let groups = visibleControls.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
                            ForEach(groups, id: \.self) { group in
                                Card {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(tr(group)).font(.headline)
                                        if let row = reading(group), let time = row.reading?.observedAt {
                                            Text(row.title + " · " + row.summary + " · " + formattedDate(time))
                                                .font(.callout).foregroundStyle(.secondary)
                                        }
                                        LazyVGrid(
                                            columns: [GridItem(.adaptive(minimum: 210), alignment: .leading)],
                                            alignment: .leading, spacing: 8
                                        ) {
                                            ForEach(visibleControls.filter { $0.group == group }) { button($0) }
                                        }
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                }
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .sheet(item: $draft) { b in
            if center.vehicle == v.id, center.revision == b.revision, center.connected,
                center.availableCommands[b.control.id] == b.capability, let contract = CommandContract.contracts[b.control.id]
            {
                CommandForm(
                    v: v, account: account, control: b.control, contract: contract, capability: b.capability,
                    uncertain: center.activity[v.id]?.uncertain == true,
                    scheduleData: b.scheduleData,
                    fetchUpdates: {
                        try await center.updates(vehicle: v.id, revision: b.revision, control: b.control.id)
                    }
                ) { rows, pin in
                    draft = nil
                    Task {
                        await center.send(
                            b.control, capability: b.capability, rows: rows, vehicle: v.id,
                            revision: b.revision, pin: pin)
                    }
                }
            }
        }
        .onChange(of: center.availableCommands) { _, newValues in
            if let b = draft, newValues[b.control.id] != b.capability { draft = nil }
        }
        .onChange(of: center.connected) { _, connected in if !connected { draft = nil } }
        .onChange(of: center.revision) { _, _ in draft = nil }
    }
}

private struct CommandFormRow: Identifiable {
    let id = UUID()
    var values: [String: String] = [:]
}

struct CommandForm: View {
    let v: Vehicle
    let account: String?
    let control: CommandDefinition
    let contract: CommandContract
    let capability: CommandCapability
    let uncertain: Bool
    var scheduleData: CommandSchedule?
    let fetchUpdates: () async throws -> [VehicleUpdates.Option]
    let send: ([[String: String]], String?) -> Void
    @Environment(\.dismiss) private var close
    @State private var rows = [CommandFormRow()]
    @State private var pin = ""
    @FocusState private var editingPIN: Bool
    @State private var confirmsProfile = false
    @State private var options: [VehicleUpdates.Option]?
    @State private var updatesError: String?

    private var fullProfile: Bool { control.id == "WEEK_PROFILE_CONFIGURE_V2" }
    private var isUpdate: Bool { control.id.hasPrefix("REMOTE_UPDATE_") }
    private var adjustsPositions: Bool {
        ["WINDOWS_MOVE", "SUNROOF_MOVE", "WINDOWS_BLIND_MOVE", "SUNROOF_BLIND_MOVE"].contains(control.id)
    }
    private var waiting: Bool { isUpdate && options == nil && updatesError == nil }
    private var data: [[String: String]] { rows.map(\.values) }

    private var inputError: String? {
        do {
            _ = try contract.encodedParameters(data, capability: capability)
            return nil
        } catch { return error.localizedDescription }
    }

    private var ready: Bool {
        !waiting && options?.isEmpty != true && (!fullProfile || confirmsProfile)
            && contract.supportsPIN(contract.requiresPIN ? pin : nil) && inputError == nil
    }

    @ViewBuilder private var warning: some View {
        if uncertain {
            Text("La orden anterior sigue sin confirmación. Comprueba el estado del vehículo antes de enviar otra.")
        }
        switch control.id {
        case "WEEK_PROFILE_CONFIGURE":
            Text("Incluye todas las salidas semanales que quieras conservar.")
        case "DOORS_LOCK", "DOORS_UNLOCK":
            if capability.parameters?.isEmpty != false {
                Text("La orden se aplicará a todas las puertas.")
            }
            if capability.capabilityInformation?.contains("DOUBLE_DOOR_LOCK") == true {
                Text("Este vehículo dispone de doble bloqueo.")
            }
        case _ where adjustsPositions && (capability.parameters?.count ?? 0) > 1:
            Text("Elige al menos una posición.")
        case "ENGINE_START":
            Text("Antes de arrancar, comprueba que el vehículo está estacionado al aire libre y que el entorno está despejado.")
        case "CHILDPRESENCEDETECTION_DEACTIVATEALARM":
            Text("Comprueba el habitáculo antes de desactivar el aviso de presencia infantil.")
        case "INTERIOR_MONITORING_TAKE_PICTURE", "EXTERIOR_MONITORING_TAKE_PICTURE", "CHILDPRESENCEDETECTION_TAKEPICTURE":
            Text("La foto no se descarga en este Mac.")
        case "REMOTE_UPDATE_INSTALLATION", "REMOTE_UPDATE_START":
            if !waiting && options?.isEmpty != true {
                Text("Comprueba la actualización seleccionada y las indicaciones del vehículo antes de continuar.")
            }
        default: EmptyView()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label { Text(control.title).font(.title2.bold()) } icon: {
                control.pictogram(side: 25)
            }
            Text([v.name, v.licensePlate ?? v.id, account].compactMap { $0 }.joined(separator: " · ")).font(.headline)
            warning.fixedSize(horizontal: false, vertical: true)
            if waiting {
                ProgressView("Consultando actualizaciones…").controlSize(.small)
            } else if options?.isEmpty == true {
                Text("Sin actualizaciones pendientes para esta acción.")
            } else {
                if let updatesError {
                    Text(tr("No se pudo consultar la lista. %@ Introduce el identificador de Mercedes me.", updatesError))
                        .fixedSize(horizontal: false, vertical: true)
                }
                let fields = contract.offered(capability)
                if !fields.isEmpty {
                    form(fields)
                    if let inputError, data.contains(where: { !$0.isEmpty }) {
                        Text(inputError).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if fullProfile {
                Toggle("Sustituir el perfil semanal completo por estas entradas", isOn: $confirmsProfile)
            }
            if contract.requiresPIN {
                Divider()
                HStack {
                    Label("PIN de Mercedes me", systemImage: "lock")
                    Spacer()
                    SecureField("4 cifras", text: $pin).focused($editingPIN)
                        .accessibilityLabel("PIN de Mercedes me").privacySensitive().frame(width: 112)
                }
                if !pin.isEmpty, !contract.supportsPIN(pin), !editingPIN || pin.count >= 4 {
                    Text("El PIN debe tener cuatro cifras.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancelar") {
                    pin = ""
                    close()
                }.keyboardShortcut(.cancelAction)
                Button(control.title) {
                    guard ready else { return }
                    let value = contract.requiresPIN ? pin : nil
                    pin = ""
                    send(data, value)
                }.buttonStyle(.borderedProminent).disabled(!ready)
            }
        }
        .padding(24).frame(width: 490)
        .onChange(of: data) { _, _ in if fullProfile { confirmsProfile = false } }
        .onDisappear { pin = "" }
        .task {
            guard isUpdate else { return }
            do { options = try await fetchUpdates() } catch {
                if !Task.isCancelled { updatesError = error.localizedDescription }
            }
        }
    }

    private func form(_ fields: [(CommandField, CommandParameter)]) -> some View {
        let pairs = CompositeCommandTime.pairs(fields)
        let groupedMinutes = Set(pairs.values.map(\.minute))
        let visibleItems = fields.filter { !groupedMinutes.contains($0.0.id) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let scheduleData, data == [[:]] {
                    if fullProfile {
                        Button(tr("Copiar perfiles recibidos (%@)", scheduleData.entries.count)) {
                            rows = scheduleData.entries.map { CommandFormRow(values: $0) }
                        }
                    } else {
                        Menu(tr("Editar un horario recibido")) {
                            ForEach(scheduleData.entries.indices, id: \.self) { index in
                                let values = scheduleData.entries[index]
                                let prefix = CommandContract.schedulePrefix
                                let id = values[prefix + "TIMER_ID"] ?? ""
                                let status = values[prefix + "ACTION"] == "ACTIVATE" ? tr("Activo") : tr("Desactivado")
                                Button(tr("Horario %@ · %@", id, status)) { rows = [CommandFormRow(values: values)] }
                            }
                        }
                    }
                    if let time = scheduleData.readingDate {
                        Text(tr("Lectura del vehículo · ") + formattedDate(time)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach($rows) { $row in
                    let prefix = CommandContract.schedulePrefix
                    let action = row.values[prefix + "ACTION"]
                    ForEach(visibleItems, id: \.0.id) { field, p in
                        if !field.id.hasPrefix(prefix) || field.isRequired || action == "ACTIVATE" {
                            let text = Binding<String>(
                                get: { row.values[field.id] ?? "" },
                                set: { value in
                                    if field.id == prefix + "ACTION", value != "ACTIVATE" {
                                        row.values = row.values.filter { $0.key == prefix + "TIMER_ID" }
                                    }
                                    row.values[field.id] = value.isEmpty ? nil : value
                                })
                            if let options, ["PKG_ID", "CAMPAIGN_ID"].contains(field.id) {
                                Picker("Actualización", selection: text) {
                                    Text("Elegir…").tag("")
                                    ForEach(options) { item in
                                        Text(item.title.map { $0 + " · " + item.id } ?? item.id).tag(item.id)
                                    }
                                }
                            } else if let pair = pairs[field.id] {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(field.name).font(.headline)
                                    CommandTimePicker(name: field.name, options: pair.options, empty: tr("Elegir…"),
                                        text: Binding(
                                            get: { pair.read(row.values) },
                                            set: { pair.write($0, in: &row.values) }))
                                }
                            } else if case .roof = field.kind {
                                CommandAdjustmentPicker(field: field, parameter: p, optional: true, text: text)
                            } else if field.usesNumericAdjustment {
                                CommandAdjustmentPicker(field: field, parameter: p,
                                    optional: fields.count > 1 && !field.isRequired, text: text)
                            } else {
                                let requiresTime = field.id == "DEPARTURE_TIME" && CommandContract.requiresDepartureTime(row.values)
                                let optional = fields.count > 1 && !field.isRequired && !field.id.hasPrefix(prefix)
                                    && field.dictionary == nil && !requiresTime
                                CommandFormField(field: field, parameter: p, text: text, optional: optional)
                            }
                        }
                    }
                    if rows.count > 1 {
                        let id = row.id
                        Button("Quitar entrada") { rows.removeAll { $0.id == id } }
                        Divider()
                    }
                }
                if contract.group != nil, rows.count < 64 {
                    Button("Añadir entrada") { rows.append(.init()) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 300)
    }
}

private struct CommandFormField: View {
    let field: CommandField
    let parameter: CommandParameter
    @Binding var text: String
    let optional: Bool

    // Menus already offer an unchanged option. Only free text needs this hint.
    private var indicatesOptional: Bool {
        guard optional else { return false }
        switch field.kind {
        case .identifier: return true
        case .integer: return NumericCommandOptions(field: field, parameter: parameter).values.isEmpty
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.name + (indicatesOptional ? tr(" (opcional)") : ""))
                .font(.headline)
            if case .multiple = field.kind {
                let options = field.options(parameter)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), alignment: .leading)], alignment: .leading) {
                    ForEach(options, id: \.self) { option in
                        Toggle(
                            Self.label(option),
                            isOn: Binding(
                                get: { text.components(separatedBy: ",").contains(option) },
                                set: { chosen in
                                    var set = Set(text.components(separatedBy: ","))
                                    if chosen { set.insert(option) } else { set.remove(option) }
                                    text = options.filter(set.contains).joined(separator: ",")
                                }))
                    }
                }
            } else if field.id == "SCHEDULE_TYPE" {
                Picker(field.name, selection: $text) {
                    Text("Sin cambiar").tag("")
                    ForEach(field.options(parameter), id: \.self) { option in
                        Text(Self.label(option)).tag(option)
                    }
                }.pickerStyle(.segmented).controlSize(.small).labelsHidden()
            } else if field.dictionary != nil {
                Picker(field.name, selection: $text) {
                    Text(field.isRequired ? tr("Elegir…") : tr("Sin cambiar")).tag("")
                    ForEach(field.options(parameter), id: \.self) { option in
                        switch option {
                        case "LIGHT_ONLY": Label(Self.label(option), image: .lightsControl).tag(option)
                        case "HORN_ONLY": Label(Self.label(option), image: .hornControl).tag(option)
                        case "LIGHT_AND_HORN": Label(Self.label(option), image: .carLocation).tag(option)
                        default: Text(Self.label(option)).tag(option)
                        }
                    }
                }.pickerStyle(.menu).labelsHidden()
            } else if case .date = field.kind {
                AlertEndTimePicker(field: field, parameter: parameter, text: $text)
            } else if case .time = field.kind {
                CommandTimePicker(
                    name: field.name, options: .init(field: field, parameter: parameter),
                    empty: optional ? tr("Sin cambiar") : tr("Elegir…"), text: $text)
            } else if case .identifier = field.kind {
                TextField(text: $text) { EmptyView() }
                    .accessibilityLabel(field.name).autocorrectionDisabled()
            } else {
                CommandNumberPicker(
                    field: field, parameter: parameter,
                    empty: optional ? tr("Sin cambiar") : tr("Elegir…"), text: $text)
            }
        }
    }
    private static func label(_ value: String) -> String {
        let names = [
            "TRUE": "Sí", "FALSE": "No", "NOW": "Ahora", "IMMEDIATE": "Inmediata", "DEPARTURE": "A la salida",
            "DEPARTURE_WEEKLY": "Según el perfil semanal", "DISABLED": "Desactivada", "SINGLE_DEPARTURE": "Salida única",
            "WEEKLY_DEPARTURE": "Salidas semanales", "START": "Iniciar", "STOP": "Detener", "PAUSE": "Pausar",
            "RESUME": "Reanudar",
            "DEFAULT": "Predeterminado", "INSTANT": "Inmediato", "DEFAULT_CHARGEPROGRAM": "Predeterminado",
            "HOME_CHARGEPROGRAM": "En casa", "WORK_CHARGEPROGRAM": "En el trabajo", "MONDAY": "Lunes", "TUESDAY": "Martes",
            "WEDNESDAY": "Miércoles", "THURSDAY": "Jueves", "FRIDAY": "Viernes", "SATURDAY": "Sábado", "SUNDAY": "Domingo",
            "FRONT_LEFT": "Delantera izquierda", "FRONT_RIGHT": "Delantera derecha", "FRONT_CENTER": "Delantera central",
            "REAR_LEFT": "Trasera izquierda", "REAR_RIGHT": "Trasera derecha", "REAR_CENTER": "Trasera central",
            "REAR_2_LEFT": "Tercera fila izquierda", "REAR_2_RIGHT": "Tercera fila derecha",
            "REAR_2_CENTER": "Tercera fila central",
            "LIGHT_ONLY": "Sólo luces", "HORN_ONLY": "Sólo claxon", "LIGHT_AND_HORN": "Luces y claxon",
            "LIGHT_OFF": "Apagadas", "DIPPED_HEAD_LIGHT": "Luces de cruce", "WARNING_LIGHT": "Intermitentes de emergencia",
            "HORN_OFF": "Apagado", "HORN_LOW_VOLUME": "Volumen bajo", "HORN_HIGH_VOLUME": "Volumen alto",
            "NO_SELECTION": "Sin horario", "TIME_1": "Primer horario", "TIME_2": "Segundo horario", "TIME_3": "Tercer horario",
            "TRUNK": "Maletero", "FUEL_FLAP": "Tapa de combustible", "CHARGE_FLAP": "Tapa de carga",
            "CHARGE_COUPLER": "Conector de carga",
            "STANDARD_MODE": "Normal", "BAGGAGE_MODE": "Equipaje", "EXECUTIVE_MODE": "Ejecutivo",
            "PEOPLE_AND_BAGGAGE_MODE": "Pasajeros y equipaje",
            "ACTIVATE": "Activar", "DEACTIVATE": "Desactivar", "DELETE": "Eliminar",
            "RECURRING": "Semanal", "NON_RECURRING": "Una vez", "NON_RECURRING_AUTO_DELETE": "Una vez y eliminar",
        ]
        return names[value].map(tr) ?? value
    }
}
