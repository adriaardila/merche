import Foundation

// Each field path contains Protobuf tags. The service supplies availability and constraints.
struct CommandField: Identifiable {
    enum Kind {
        case integer, percentage, time, date, decimal, bool
        case options([String: Int])
        case multiple([String: Int])
        case identifier, scheduleNumber, hourOfDay, minute, roof, duration
    }
    let id: String
    private let nameKey: String
    var name: String { tr(nameKey) }
    let path: [Int]
    let kind: Kind
    var isRequired: Bool
    init(_ id: String, _ name: String, _ path: [Int], _ kind: Kind, isRequired: Bool = false) {
        self.id = id
        nameKey = name
        self.path = path
        self.kind = kind
        self.isRequired = isRequired
    }

    var dictionary: [String: Int]? {
        switch kind {
        case .bool: ["TRUE": 1, "FALSE": 0]
        case .options(let options), .multiple(let options): options
        default: nil
        }
    }

    func options(_ p: CommandParameter) -> [String] {
        switch kind {
        case .bool:
            switch p.allowedBools {
            case "ONLY_TRUE": return ["TRUE"]
            case "ONLY_FALSE": return ["FALSE"]
            case "TRUE_AND_FALSE": return ["FALSE", "TRUE"]
            default: return []
            }
        case .options(let options), .multiple(let options):
            return Set(p.allowedEnums ?? []).intersection(options.keys).sorted {
                options[$0, default: 0] < options[$1, default: 0]
            }
        default: return []
        }
    }

    func number(_ text: String, for parameter: CommandParameter) throws -> Double {
        if let dictionary {
            guard options(parameter).contains(text), let value = dictionary[text] else { throw CommandError.parameters }
            return Double(value)
        }
        let number: Double
        if case .time = kind {
            let parts = text.components(separatedBy: ":")
            guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
                (0...23).contains(h), (0...59).contains(m)
            else { throw CommandError.parameters }
            number = Double(h * 60 + m)
        } else {
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                throw CommandError.parameters
            }
            number = value
        }
        try validate(number, for: parameter)
        return number
    }

    func validate(_ number: Double, for parameter: CommandParameter) throws {
        guard parameter.minValue.map({ number >= $0 }) ?? true,
            parameter.maxValue.map({ number <= $0 }) ?? true
        else { throw CommandError.parameters }
        if let step = parameter.steps {
            guard step > 0 else { throw CommandError.parameters }
            let n = (number - (parameter.minValue ?? 0)) / step
            guard abs(n - n.rounded()) < 0.000001 else { throw CommandError.parameters }
        }
        switch kind {
        case .hourOfDay: guard (0...23).contains(number), number.rounded() == number else { throw CommandError.parameters }
        case .minute: guard (0...59).contains(number), number.rounded() == number else { throw CommandError.parameters }
        case .roof: guard (0...200).contains(number), number.rounded() == number else { throw CommandError.parameters }
        case .duration:
            guard (1...Double(Int32.max)).contains(number), number.rounded() == number else { throw CommandError.parameters }
        case .decimal, .scheduleNumber: break
        case .percentage: guard (0...100).contains(number), number.rounded() == number else { throw CommandError.parameters }
        case .date:
            guard number >= 0, number < 253_402_300_800, number.rounded() == number else { throw CommandError.parameters }
        default: guard number >= 0, number <= Double(Int32.max), number.rounded() == number else { throw CommandError.parameters }
        }
    }

    func encode(_ text: String, for parameter: CommandParameter, omitGroup: Bool = false) throws -> Data {
        guard let label = path.last else { throw CommandError.parameters }
        var itemValue: Data
        switch kind {
        case .identifier:
            guard !text.isEmpty, text.utf8.count <= 512,
                text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
            else { throw CommandError.parameters }
            itemValue = CommandProtobuf.block(label, Data(text.utf8))
        case .scheduleNumber:
            // Encode the 64-bit identifier directly to avoid losing precision in Double.
            guard let value = Int64(text), value >= 0 else { throw CommandError.parameters }
            _ = try number(text, for: parameter)
            itemValue = CommandProtobuf.integer(label, UInt64(value))
        case .multiple:
            let items = text.components(separatedBy: ",")
            guard Set(items).count == items.count else { throw CommandError.parameters }
            itemValue = Data()
            for item in items {
                itemValue += CommandProtobuf.integer(label, UInt64(try number(item, for: parameter)))
            }
        case .decimal:
            var bits = try number(text, for: parameter).bitPattern.littleEndian
            itemValue = CommandProtobuf.varint(UInt64(label * 8 + 1)) + withUnsafeBytes(of: &bits) { Data($0) }
        default:
            itemValue = CommandProtobuf.integer(label, UInt64(try number(text, for: parameter)))
        }
        for container in path.dropFirst(omitGroup ? 1 : 0).dropLast().reversed() {
            itemValue = CommandProtobuf.block(container, itemValue)
        }
        return itemValue
    }
}

enum CommandError: LocalizedError {
    case parameters, unavailable, channel, pin, repeatedField, schedule
    var errorDescription: String? {
        switch self {
        case .pin: tr("Introduce el PIN de Mercedes me de cuatro cifras.")
        case .repeatedField: tr("Cada entrada debe tener un identificador distinto.")
        case .schedule: tr("Indica los días y las horas de inicio y fin para activar el horario.")
        case .parameters: tr("Revisa los valores admitidos por este vehículo.")
        case .unavailable: tr("El mando o sus condiciones han cambiado. Pulsa Actualizar para volver a consultar los mandos.")
        case .channel: tr("El canal del vehículo está desconectado. Pulsa Actualizar para volver a conectarlo.")
        }
    }
}

struct CommandContract {
    let field: Int
    let entries: [CommandField]
    // Use one form entry for each item in this repeated message.
    let group: Int?
    let requiresPIN: Bool
    init(_ field: Int, _ entries: [CommandField] = [], group: Int? = nil, pin: Bool = false) {
        self.requiresPIN = pin
        self.field = field
        self.entries = entries
        self.group = group
    }
    static let schedulePrefix = "CLOCK_TIMER_CONFIGURE_ENTRY_"
    static let contracts: [String: Self] = {
        typealias C = CommandField
        let climateType = C(
            "TYPE", "Tipo de climatización", [2], .options(["NOW": 3, "IMMEDIATE": 1, "DEPARTURE": 2, "DEPARTURE_WEEKLY": 4]),
            isRequired: true)
        let days = ["MONDAY": 0, "TUESDAY": 1, "WEDNESDAY": 2, "THURSDAY": 3, "FRIDAY": 4, "SATURDAY": 5, "SUNDAY": 6]
        let doors: CommandField.Kind = .multiple([
            "FRONT_LEFT": 1, "FRONT_RIGHT": 2, "REAR_LEFT": 3, "REAR_RIGHT": 4, "TRUNK": 5,
            "FUEL_FLAP": 6, "CHARGE_FLAP": 7, "CHARGE_COUPLER": 8,
        ])
        let schedule = Self.schedulePrefix
        let campaign = C("CAMPAIGN_ID", "Identificador de campaña", [1], .identifier, isRequired: true)
        let zones = [
            "FRONT_LEFT": 1, "FRONT_RIGHT": 2, "FRONT_CENTER": 3, "REAR_LEFT": 4, "REAR_RIGHT": 5, "REAR_CENTER": 6,
            "REAR_2_LEFT": 7, "REAR_2_RIGHT": 8, "REAR_2_CENTER": 9,
        ]
        let program = C(
            "CHARGE_PROGRAM", "Programa", [1],
            .options(["DEFAULT_CHARGEPROGRAM": 0, "HOME_CHARGEPROGRAM": 2, "WORK_CHARGEPROGRAM": 3]), isRequired: true)
        return [
            "AUXHEAT_START": Self(2), "AUXHEAT_STOP": Self(3),
            "AUXHEAT_CONFIGURE": Self(
                4,
                [
                    C(
                        "TIME_SELECTION", "Horario activo", [1],
                        .options(["NO_SELECTION": 0, "TIME_1": 1, "TIME_2": 2, "TIME_3": 3]), isRequired: true),
                    C("PARAM_TIME_1", "Primer horario", [2], .time, isRequired: true),
                    C("PARAM_TIME_2", "Segundo horario", [3], .time, isRequired: true),
                    C("PARAM_TIME_3", "Tercer horario", [4], .time, isRequired: true),
                ]),
            "DOORS_LOCK": Self(5, [C("DOORS", "Selecciona al menos un elemento", [1], doors)]),
            "DOORS_UNLOCK": Self(6, [C("DOORS", "Selecciona al menos un elemento", [2], doors)], pin: true),
            "SUNROOF_OPEN": Self(9, pin: true), "SUNROOF_CLOSE": Self(10), "SUNROOF_LIFT": Self(11, pin: true),
            "WINDOWS_OPEN": Self(12, pin: true), "WINDOWS_CLOSE": Self(13),
            "THEFTALARM_DESELECT_DAMAGEDETECTION": Self(14), "THEFTALARM_DESELECT_INTERIOR": Self(15),
            "THEFTALARM_DESELECT_TOW": Self(16), "THEFTALARM_SELECT_DAMAGEDETECTION": Self(17),
            "THEFTALARM_SELECT_INTERIOR": Self(18),
            "ENGINE_START": Self(19, pin: true), "ENGINE_STOP": Self(20),
            "ZEV_PRECONDITIONING_START": Self(21, [climateType, C("DEPARTURE_TIME", "Hora de salida", [1], .time)]),
            "ZEV_PRECONDITIONING_STOP": Self(22, [climateType]),
            "ZEV_PRECONDITION_CONFIGURE": Self(
                25,
                [
                    C(
                        "DEPARTURE_TIME_MODE", "Programación", [1],
                        .options(["DISABLED": 0, "SINGLE_DEPARTURE": 1, "WEEKLY_DEPARTURE": 2]), isRequired: true),
                    C("DEPARTURE_TIME", "Hora de salida", [3], .time),
                ]),
            "ZEV_PRECONDITION_CONFIGURE_SEATS": Self(
                26,
                [
                    C("FRONT_LEFT_SEAT", "Delantero izquierdo", [5, 1], .bool),
                    C("FRONT_RIGHT_SEAT", "Delantero derecho", [6, 1], .bool),
                    C("REAR_LEFT_SEAT", "Trasero izquierdo", [7, 1], .bool),
                    C("REAR_RIGHT_SEAT", "Trasero derecho", [8, 1], .bool),
                ]),
            "BATTERY_CHARGE_PROGRAM_CONFIGURE": Self(
                27, [C("CHARGE_PROGRAM", "Programa", [1], .options(["DEFAULT": 0, "INSTANT": 1]), isRequired: true)]),
            "BATTERY_MAX_SOC_CONFIGURE": Self(28, [C("MAX_SOC", "Límite de carga", [1], .percentage, isRequired: true)]),
            "TEMPERATURE_CONFIGURE": Self(
                32,
                [
                    C("TEMPERATURE_POINTS_ZONE", "Zona", [1], .options(zones), isRequired: true),
                    C("TEMPERATURE_POINTS_TEMPERATURE", "Temperatura", [3], .decimal, isRequired: true),
                ], group: 1),
            "WEEK_PROFILE_CONFIGURE": Self(
                33,
                [
                    C("WEEKLY_SET_HU_DAY", "Día", [1], .options(days), isRequired: true),
                    C("WEEKLY_SET_HU_TIME", "Hora de salida", [2], .time, isRequired: true),
                ], group: 1),
            "CHARGE_PROGRAM_CONFIGURE": Self(
                34,
                [
                    program, C("MAX_SOC", "Límite de carga", [2, 1], .percentage),
                    C("AUTO_UNLOCK", "Desbloqueo del conector", [3, 1], .bool),
                    C("LOCATION_BASED_CHARGING", "Carga según ubicación", [4, 1], .bool),
                    C("ECO_CHARGING", "Carga ECO", [7, 1], .bool),
                ]),
            "SIGPOS_START": Self(
                35,
                [
                    C(
                        "SIGPOS_TYPE", "Cómo señalizar", [5],
                        .options(["LIGHT_ONLY": 0, "HORN_ONLY": 1, "LIGHT_AND_HORN": 2]), isRequired: true),
                    C("HORN_REPEAT", "Repeticiones del claxon", [1], .integer),
                    C("HORN_TYPE", "Claxon", [2], .options(["HORN_OFF": 0, "HORN_LOW_VOLUME": 1, "HORN_HIGH_VOLUME": 2])),
                    C("LIGHT_TYPE", "Luces", [3], .options(["LIGHT_OFF": 0, "DIPPED_HEAD_LIGHT": 1, "WARNING_LIGHT": 2])),
                    C("SIGPOS_DURATION", "Duración de la señal", [4], .integer),
                ]),
            "SPEEDALERT_START": Self(
                23,
                [
                    C("THRESHOLD", "Velocidad (km/h)", [1], .integer, isRequired: true),
                    C("ALERT_END_TIME", "Fin del aviso", [2], .date, isRequired: true),
                ]),
            "SPEEDALERT_STOP": Self(24),
            "THEFTALARM_SELECT_TOW": Self(37),
            "THEFTALARM_START": Self(
                38, [C("ALARM_DURATION_IN_SECONDS", "Duración de la alarma", [1], .duration, isRequired: true)]),
            "THEFTALARM_STOP": Self(39),
            "WEEK_PROFILE_CONFIGURE_V2": Self(
                41,
                [
                    C("IDENTIFIER", "Número del perfil", [1, 1], .integer, isRequired: true),
                    C("HOUR", "Hora de salida", [2, 1], .hourOfDay, isRequired: true),
                    C("MINUTE", "Minuto de salida", [3, 1], .minute, isRequired: true),
                    C("TIME_PROFILE_DAYS", "Días de salida", [4], .multiple(days), isRequired: true),
                    C("ACTIVE", "Perfil activo", [5, 1], .bool),
                    C("APPLICATION_IDENTIFIER", "Número de aplicación", [6], .integer),
                    // Block 7 in each profile groups all three ActionList options.
                    C("ACTION_LIST_CHARGING", "Cargar", [7, 1, 1], .bool),
                    C("ACTION_LIST_PRECOND", "Preclimatizar", [7, 2, 1], .bool),
                    C("ACTION_LIST_BATTERY_PRECOND", "Acondicionar batería", [7, 3, 1], .bool),
                    C(
                        "SCHEDULE_TYPE", "Repetición", [8],
                        .options([
                            "NO_SELECTION": 0, "RECURRING": 1, "NON_RECURRING": 2, "NON_RECURRING_AUTO_DELETE": 3,
                        ])),
                    C("USER_PROFILE", "Identificador del perfil de usuario", [9], .identifier),
                ], group: 1),
            "WINDOWS_VENTILATE": Self(43, pin: true),
            "WINDOWS_MOVE": Self(
                44,
                [
                    C("WINDOW_FRONT_LEFT", "Ventanilla delantera izquierda", [2, 1], .percentage),
                    C("WINDOW_FRONT_RIGHT", "Ventanilla delantera derecha", [3, 1], .percentage),
                    C("WINDOW_REAR_BLIND", "Cortinilla de la luneta", [4, 1], .percentage),
                    C("WINDOW_REAR_LEFT", "Ventanilla trasera izquierda", [5, 1], .percentage),
                    C("WINDOW_REAR_LEFT_BLIND", "Cortinilla trasera izquierda", [6, 1], .percentage),
                    C("WINDOW_REAR_RIGHT", "Ventanilla trasera derecha", [7, 1], .percentage),
                    C("WINDOW_REAR_RIGHT_BLIND", "Cortinilla trasera derecha", [8, 1], .percentage),
                ], pin: true),
            "SUNROOF_MOVE": Self(
                47,
                [
                    C("SUNROOF", "Posición del techo", [2, 1], .roof),
                    C("SUNROOF_BLIND_FRONT", "Cortinilla delantera", [3, 1], .percentage),
                    C("SUNROOF_BLIND_REAR", "Cortinilla trasera", [4, 1], .percentage),
                ], pin: true),
            "CHARGE_COUPLER_STOP": Self(60, pin: true),
            "SUNROOF_BLIND_MOVE": Self(
                62,
                [
                    C("SUNROOF_BLIND_FRONT", "Cortinilla delantera", [1, 1], .percentage),
                    C("SUNROOF_BLIND_REAR", "Cortinilla trasera", [2, 1], .percentage),
                ]),
            "WINDOWS_BLIND_MOVE": Self(
                63,
                [
                    C("WINDOW_REAR_BLIND", "Luneta trasera", [1, 1], .percentage),
                    C("WINDOW_REAR_LEFT_BLIND", "Trasera izquierda", [2, 1], .percentage),
                    C("WINDOW_REAR_RIGHT_BLIND", "Trasera derecha", [3, 1], .percentage),
                ]),
            "CHILDPRESENCEDETECTION_DEACTIVATEALARM": Self(65, pin: true),
            "INTERIOR_MONITORING_TAKE_PICTURE": Self(66), "EXTERIOR_MONITORING_TAKE_PICTURE": Self(67),
            "REMOTE_UPDATE_START": Self(
                68,
                [
                    C("PKG_ID", "Identificador de paquete", [1], .identifier, isRequired: true),
                    C("RELEASE_PKG_ID", "Identificador del paquete de versión", [2], .identifier),
                ]),
            "THEFTALARM_SELECT_PICTURE_TAKING": Self(69), "THEFTALARM_DESELECT_PICTURE_TAKING": Self(70),
            "CHARGING_CLOCK_TIMER_CONFIGURE": Self(
                71,
                [
                    C(schedule + "TIMER_ID", "Número del horario", [6], .scheduleNumber, isRequired: true),
                    C(
                        schedule + "ACTION", "Acción", [1], .options(["DELETE": 0, "DEACTIVATE": 1, "ACTIVATE": 2]),
                        isRequired: true),
                    C(schedule + "START_TIME_HOUR", "Hora de inicio", [4], .hourOfDay),
                    C(schedule + "START_TIME_MIN", "Minuto de inicio", [5], .minute),
                    C(schedule + "END_TIME_HOUR", "Hora de fin", [2], .hourOfDay),
                    C(schedule + "END_TIME_MIN", "Minuto de fin", [3], .minute),
                    C(schedule + "DAYS", "Días de carga", [7], .multiple(days)),
                ], group: 1),
            "CHARGING_CONFIGURE": Self(
                72,
                [
                    C("ACTION", "Acción", [1], .options(["START": 1, "PAUSE": 2, "RESUME": 3, "STOP": 4])),
                    C("MAX_SOC", "Carga máxima", [5, 1], .percentage),
                    C("MIN_SOC", "Carga mínima", [6, 1], .percentage),
                    C("TARGET_SOC", "Objetivo de carga", [9, 1], .percentage),
                ]),
            "CHILDPRESENCEDETECTION_TAKEPICTURE": Self(73),
            "STAGEMODE_START": Self(74), "STAGEMODE_STOP": Self(75),
            "HVBATTERY_START_CONDITIONING": Self(76), "HVBATTERY_STOP_CONDITIONING": Self(77),
            "REMOTE_SEAT_BALLET_CONFIGURE": Self(
                78,
                [
                    C(
                        "PRESET_POSITION", "Disposición", [1],
                        .options([
                            "BAGGAGE_MODE": 7, "STANDARD_MODE": 39, "EXECUTIVE_MODE": 45, "PEOPLE_AND_BAGGAGE_MODE": 47,
                        ]), isRequired: true)
                ]),
            "REMOTE_UPDATE_DOWNLOAD": Self(79, [campaign]), "REMOTE_UPDATE_INSTALLATION": Self(80, [campaign]),
        ]
    }()

    // Duration and identifiers belong in the message even when the HTTP response
    // omits them from the vehicle settings.
    private func parameters(_ capability: CommandCapability) -> [CommandParameter] {
        let published = capability.parameters ?? []
        if published.isEmpty && [38, 68, 79, 80].contains(field) {
            return entries.map {
                CommandParameter(
                    parameterName: $0.id, allowedEnums: nil, allowedBools: nil,
                    minValue: nil, maxValue: nil, steps: nil)
            }
        }
        if field == 41 {
            return published.filter {
                $0.parameterName != "WEEKLY_PROFILE" || $0.allowedEnums != nil || $0.allowedBools != nil
                    || $0.minValue != nil || $0.maxValue != nil || $0.steps != nil
            }
        }
        return published
    }

    func offered(_ capability: CommandCapability) -> [(CommandField, CommandParameter)] {
        let published = parameters(capability)
        return entries.compactMap { entry in
            guard let p = published.first(where: { $0.parameterName == entry.id }),
                p.steps.map({ $0 > 0 }) ?? true,
                (p.minValue ?? -.greatestFiniteMagnitude) <= (p.maxValue ?? .greatestFiniteMagnitude),
                entry.dictionary == nil || !entry.options(p).isEmpty
            else { return nil }
            var control = entry
            if entry.id == "DOORS" { control.isRequired = true }
            return (control, p)
        }
    }

    func supports(_ capability: CommandCapability) -> Bool {
        guard let name = capability.commandName, Self.contracts[name]?.field == field,
            capability.isAvailable == true, capability.additionalInformation?.isEmpty != false
        else { return false }
        for condition in capability.capabilityInformation ?? [] {
            switch condition {
            case "DOUBLE_DOOR_LOCK" where [5, 6].contains(field): break
            case "TWO_CONTROLLABLE_WINDOWS" where name.hasPrefix("WINDOWS_"): break
            case "EACH_SEAT_INDIVIDUAL" where field == 26: break
            default: return false
            }
        }
        let published = parameters(capability)
        let usable = Set(offered(capability).map { $0.0.id })
        guard usable.count == published.count, entries.filter(\.isRequired).allSatisfy({ usable.contains($0.id) })
        else { return false }
        if published.isEmpty { return entries.isEmpty || field == 5 || field == 6 }
        return true
    }

    func supportsPIN(_ pin: String?) -> Bool {
        guard requiresPIN else { return pin == nil }
        guard let pin else { return false }
        return pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func requiresDepartureTime(_ row: [String: String]) -> Bool {
        row["TYPE"] == "DEPARTURE" || row["DEPARTURE_TIME_MODE"] == "SINGLE_DEPARTURE"
    }

    func encodedParameters(_ rows: [[String: String]], capability: CommandCapability) throws -> Data {
        guard supports(capability), !rows.isEmpty, rows.count <= 64,
            group != nil || rows.count == 1
        else { throw CommandError.unavailable }
        let offered = offered(capability)
        var bodyData = Data()
        var ids = Set<Int64>()
        for row in rows {
            let values = row.filter { !$0.value.isEmpty }
            guard Set(values.keys).isSubset(of: offered.map { $0.0.id }) else { throw CommandError.parameters }
            if !offered.isEmpty && values.isEmpty { throw CommandError.parameters }
            if Self.requiresDepartureTime(row) {
                guard values["DEPARTURE_TIME"] != nil else { throw CommandError.parameters }
            }
            if field == 71 {
                let prefix = Self.schedulePrefix
                if values[prefix + "ACTION"] == "ACTIVATE" {
                    let keys = ["START_TIME_HOUR", "START_TIME_MIN", "END_TIME_HOUR", "END_TIME_MIN", "DAYS"]
                    guard keys.allSatisfy({ values[prefix + $0] != nil }) else { throw CommandError.schedule }
                } else if values.count > 2 {
                    throw CommandError.parameters
                }
            }
            var interior = Data()
            var actions = Data()
            for (entry, p) in offered {
                guard let text = values[entry.id] else {
                    if entry.isRequired { throw CommandError.parameters }
                    continue
                }
                if entry.id == "IDENTIFIER" || entry.id == Self.schedulePrefix + "TIMER_ID" {
                    guard let id = Int64(text) else { throw CommandError.parameters }
                    guard ids.insert(id).inserted else { throw CommandError.repeatedField }
                }
                if field == 41, entry.path.first == 7 {
                    actions += try entry.encode(text, for: p, omitGroup: true)
                } else {
                    interior += try entry.encode(text, for: p)
                }
            }
            if !actions.isEmpty { interior += CommandProtobuf.block(7, actions) }
            bodyData += group.map { CommandProtobuf.block($0, interior) } ?? interior
        }
        return bodyData
    }

    func content(_ rows: [[String: String]], capability: CommandCapability, pin: String? = nil) throws -> Data {
        guard supportsPIN(pin) else { throw CommandError.pin }
        let data = try encodedParameters(rows, capability: capability)
        guard let pin else { return data }
        return CommandProtobuf.block(1, Data(pin.utf8)) + data
    }

    func message(vehicle: String, request: UUID, rows: [[String: String]], capability: CommandCapability, pin: String? = nil)
        throws -> Data
    {
        let bodyData = try content(rows, capability: capability, pin: pin)
        let command =
            CommandProtobuf.block(1, Data(vehicle.utf8)) + CommandProtobuf.block(7, Data(request.uuidString.utf8))
            + CommandProtobuf.block(field, bodyData)
        return CommandProtobuf.block(3, command) + CommandProtobuf.block(5, Data(request.uuidString.utf8))
    }
}

enum CommandProtobuf {
    static func varint(_ n: UInt64) -> Data {
        var value = n
        var data = Data()
        while value >= 128 {
            data.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        data.append(UInt8(value))
        return data
    }
    static func integer(_ label: Int, _ n: UInt64) -> Data {
        varint(UInt64(label * 8)) + varint(n)
    }
    static func block(_ label: Int, _ data: Data) -> Data {
        varint(UInt64(label * 8 + 2)) + varint(UInt64(data.count)) + data
    }
}
