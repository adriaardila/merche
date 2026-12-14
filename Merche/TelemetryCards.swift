import Foundation

enum VehicleGroup: String, CaseIterable, Identifiable {
    case tires = "Neumáticos"
    case openings = "Ventanillas y portones"
    case doors = "Puertas y cierre"
    case roof = "Techo y capota"
    case cabin = "Climatización del habitáculo"
    case fuel = "Depósito de combustible"
    case adBlue = "AdBlue"
    case oil = "Aceite del motor"
    case maintenance = "Próxima revisión"

    var id: Self { self }
    var withSchema: Bool { [.tires, .openings, .doors, .roof, .cabin].contains(self) }
}

enum VehiclePosition: String, CaseIterable {
    case hood = "Capó"
    case frontLeft = "Delantera izquierda", frontRight = "Delantera derecha", frontCenter = "Centro delantero"
    case roof = "Techo"
    case rearLeft = "Trasera izquierda", rearRight = "Trasera derecha", rearCenter = "Centro trasero"
    case tailgate = "Portón del maletero"

    static let sides: [(key: String, position: Self)] = [("frontleft", .frontLeft), ("frontright", .frontRight),
                                                         ("rearleft", .rearLeft), ("rearright", .rearRight)]

    var sideView: Bool { Self.sides.contains { $0.position == self } }

    func anchorPoint(in group: VehicleGroup, photo: VehiclePhoto?) -> CGPoint {
        if group == .tires, let side = Self.sides.first(where: { $0.position == self }),
           let wheel = photo?.topViewLayers["tire_" + side.key]?.frameRect, wheel.width < 0.5, wheel.height < 0.5 {
            return CGPoint(x: wheel.midX, y: wheel.midY)
        }
        // Coordinates refer to the cropped vehicle body with its front facing up.
        switch self {
        case .hood: return CGPoint(x: 0.49, y: 0.14)
        case .roof: return CGPoint(x: 0.50, y: 0.50)
        case .tailgate: return CGPoint(x: 0.52, y: 0.91)
        case .frontCenter: return CGPoint(x: 0.5, y: 0.38)
        case .rearCenter: return CGPoint(x: 0.5, y: 0.72)
        default:
            let front = self == .frontLeft || self == .frontRight
            let x: CGFloat = group == .cabin ? 0.32 : (group == .tires ? 0.05 : 0.13)
            let y: CGFloat = group == .tires ? (front ? 0.22 : 0.79) : (front ? 0.40 : 0.66)
            return CGPoint(x: self == .frontLeft || self == .rearLeft ? x : 1 - x, y: y)
        }
    }

    static let byTemperatureZone: [String: Self] = [
        "FRONT_LEFT": .frontLeft, "FRONT_RIGHT": .frontRight, "FRONT_CENTER": .frontCenter,
        "REAR_LEFT": .rearLeft, "REAR_RIGHT": .rearRight, "REAR_CENTER": .rearCenter
    ]
}

struct CardItem {
    let group: VehicleGroup
    let position: VehiclePosition?
    let label: String?
    let primary: Bool

    private static let byKey: [String: Self] = {
        var table: [String: Self] = [:]
        func add(_ group: VehicleGroup, _ keys: [String], _ position: VehiclePosition? = nil, _ label: String? = nil, primary: Bool = false) {
            for key in keys { table[key] = Self(group: group, position: position, label: label, primary: primary) }
        }
        for (side, position) in VehiclePosition.sides {
            add(.tires, ["tirepressure" + side], position, "Presión", primary: true)
            add(.tires, ["tiremarker" + side], position, "Marcador")
            add(.openings, ["windowstatus" + side], position, "Ventanilla", primary: true)
            add(.doors, ["doorstatus" + side], position, "Puerta", primary: true)
            add(.doors, ["doorlockstatus" + side], position, "Bloqueo")
            add(.cabin, ["precondseat" + side], position, "Asiento")
        }
        for (side, position) in VehiclePosition.sides.suffix(2) {
            add(.tires, ["tirepressureinner" + side], position, "Presión interior")
            add(.tires, ["tiremarkerinner" + side], position, "Marcador interior")
            add(.openings, ["windowstatus" + side + "blind"], position, "Cortinilla")
        }
        add(.tires, ["tirepressmeastimestamp", "tirepressuremeasurementtimestamp"], nil, "Última medición")
        add(.tires, ["tiresensoravailable"], nil, "Sensores")
        add(.tires, ["tirewarninglevelprw"], nil, "Nivel de aviso")
        add(.tires, ["tirewarninglamp"], nil, "Testigo de presión")
        add(.tires, ["tirewarningsprw"], nil, "Pérdida de presión")
        add(.tires, ["tirewarningsrdk"], nil, "Control de presión")
        add(.openings, ["enginehoodstatus"], .hood, "Apertura", primary: true)
        add(.openings, ["decklidstatus"], .tailgate, "Apertura", primary: true)
        add(.openings, ["doorlockstatusdecklid"], .tailgate, "Bloqueo")
        add(.openings, ["windowstatusoverall", "flipwindowstatus", "windowstatusrearblind"])
        add(.doors, ["doorstatusoverall", "doorlockstatusvehicle", "doorstatusgas", "doorlockstatusgas"])
        add(.roof, ["sunroofstatus"], .roof, "Techo solar")
        add(.roof, ["rooftopstatus"], .roof, "Capota")
        add(.roof, ["sunroofstatusfrontblind"], .frontCenter, "Cortinilla delantera")
        add(.roof, ["sunroofstatusrearblind"], .rearCenter, "Cortinilla trasera")
        add(.roof, ["sunroofevent", "sunroofeventactive"])
        add(.cabin, ["temperaturepoints", "precondactive", "precondstate", "precondoperatingmode", "preconderror"])
        add(.fuel, ["tanklevelpercent", "rangeliquid"])
        add(.adBlue, ["tankleveladblue", "rangeadblue"])
        add(.oil, ["oillevel", "oilwarninglevel"])
        add(.maintenance, ["serviceintervaldays", "serviceintervaldistance"])
        add(.doors, ["chargeflapacstatus", "chargeflapdcstatus", "chargeflaps", "chargingflaperrordetails"])
        return table
    }()

    static func find(_ row: SignalRow) -> Self? { byKey[row.normalizedKey] }
}

struct CardReading: Identifiable {
    let row: SignalRow
    let position: VehiclePosition?
    let label: String
    var zoneIndex: Int?
    var temperature: String?
    var id: String { zoneIndex.map { row.id + "#\($0)" } ?? row.id }
    var activity: String?
    var text: String {
        guard let temperature else { return row.summary }
        return [temperature, activity].compactMap { $0 }.joined(separator: " · ")
    }
    var primary = false

    var warning: DisplayState.Tone? {
        if let tone = row.displayState?.tone, tone == .warning || tone == .alert { return tone }
        guard let reading = row.reading, reading.status == nil || reading.status == "VALUE_SET" else { return nil }
        if row.normalizedKey == "sunroofeventactive", row.content == .bool(true) { return .warning }
        // Highlight only explicit vehicle codes. Avoid inferring warnings from measurements.
        guard let itemValue = row.enumValue else { return nil }
        switch EnumValues.code(itemValue.value, kind: itemValue.kind) {
        case "SOFT_WARNING", "LOW_PRESSURE", "DEFLATION", "WARNING", "GO_TO_WORKSHOP",
             "ONE_TO_THREE_SENSORS_MISSING", "ALL_SENSORS_MISSING", "SYSTEM_ERROR", "AUTOLOCATE_ERROR",
             "COMBI_LAMP_CONSTANT_LIGHT", "COMBI_LAMP_BLINKING_THEN_CONSTANT_LIGHT": return .warning
        case "PRECONDITIONING_NOT_POSSIBLE_BATTERY_LOW_FUEL_LOW", "PLAY_PROTECTION_ACTIVE_PRECOND_AVAILABLE_AFTER_ENGINE_RESTART",
             "PRECONDITIONING_NOT_POSSIBLE_CHARGING_NOT_FINISHED", "PRECONDITIONING_NOT_AVAILABLE_INTERNAL_ERROR",
             "ENERGY_BUDGET_LOW_LIMITED_PRECOND_AVAILABLE", "PRECONDITIONING_ABORTED_OPEN_WINDOWS_DOORS",
             "RAIN_DETECTED", "RAIN_MONITORING_ABORTED", "CHARGE_FLAP_OPENING_DEFECT", "CHARGE_FLAP_IS_BLOCKED",
             "PLAY_PROTECTION_OF_CHARGE_FLAP_IS_ACTIVE", "NO_FLAP_OPENING_DUE_TO_DRIVING_POSITION_IS_NOT_IN_P_PARKING",
             "SENSING_FLAP_PRESSED_DETECTION_DEFECT", "CLOSING_OF_AUTOMATED_FLAP_DEFECT": return .warning
        default: return nil
        }
    }
}

struct TelemetryCard: Identifiable {
    let group: VehicleGroup
    let readings: [CardReading]
    let layers: [String]
    var id: VehicleGroup { group }
    var hasWarning: Bool { readings.contains { $0.warning != nil } }
}

// Each layer depicts one state. If the branches disagree, label and show both readings.
private struct BodyLayers {
    let byKey: [String: [SignalRow]]

    private func status(_ key: String, _ options: [String: String]) -> String? {
        guard let rows = byKey[key] else { return nil }
        var states = Set<String>()
        for row in rows {
            guard let reading = row.reading, reading.status == nil || reading.status == "VALUE_SET",
                  row.value?.object?["unsupported_value"] == nil, row.value?.object?["unsupportedValue"] == nil else { return nil }
            let code = row.enumValue.flatMap { EnumValues.code($0.value, kind: $0.kind) }
                ?? row.content?.text ?? reading.displayValue
            guard let code, let status = options[code.uppercased()] else { return nil }
            states.insert(status)
        }
        return states.count == 1 ? states.first : nil
    }

    func names(for group: VehicleGroup) -> [String] {
        let opening = ["OPEN": "open", "COMPLETELY_OPENED": "open", "COMPLETELY_OPEN": "open",
                       "CLOSED": "closed", "COMPLETELY_CLOSED": "closed", "AIRING_POSITION": "ventilate"]
        let lockStates = ["UNLOCKED": "unlock", "LOCKED": "locked"]
        var layers: [String] = []
        switch group {
        case .doors, .openings:
            for (side, _) in VehiclePosition.sides {
                let door = status("doorstatus" + side, opening)
                if group == .doors {
                    if door == "open" { layers.append("door_" + side + "_open") }
                    else if door == "closed", status("doorlockstatus" + side, lockStates) == "unlock" {
                        layers.append("door_" + side + "_unlock")
                    }
                } else if let window = status("windowstatus" + side, opening), window != "closed",
                          door == "open" || door == "closed" {
                    if door == "open" { layers.append("door_" + side + "_open") }
                    layers.append("window_" + side + "_" + window + (door == "open" ? "dooropened" : "doorclosed"))
                }
            }
            if group == .openings {
                if status("enginehoodstatus", opening) == "open" { layers.append("cowl") }
                if status("flipwindowstatus", opening) == "open" { layers.append("bigflipwindow_open") }
                let tailgate = status("decklidstatus", opening)
                if tailgate == "open" { layers.append("trunk_open") }
                else if tailgate == "closed", status("doorlockstatusdecklid", lockStates) == "unlock" { layers.append("trunk_unlock") }
            }
        case .roof:
            if let roof = status("sunroofstatus", ["OPEN": "open", "COMPLETE_OPEN": "open", "COMPLETELY_OPEN": "open",
                                                  "COMPLETELY_OPENED": "open", "LIFTING_OPEN": "ventilate"]) {
                layers.append("sunroof_" + roof)
            }
            if status("rooftopstatus", ["OPEN_AND_LOCKED": "open"]) == "open" { layers.append("rooftop_open") }
        default: break
        }
        return layers
    }
}

struct VehicleInventory {
    let cards: [TelemetryCard]
    let individualValues: [SignalRow]

    init(_ rows: [SignalRow]) {
        let byGroup = Dictionary(grouping: rows) { row in
            CardItem.find(row).flatMap { row.received ? $0.group : nil }
        }
        let carBody = BodyLayers(byKey: Dictionary(grouping: rows.filter { $0.bodyPart != nil && $0.received }, by: \.normalizedKey))
        var groupedItems = Set<String>()
        cards = VehicleGroup.allCases.compactMap { group in
            guard let members = byGroup[group], group.withSchema || members.count >= 2 else { return nil }
            let readings = members.flatMap { row -> [CardReading] in
                guard let item = CardItem.find(row) else { return [] }
                groupedItems.insert(row.id)
                let zones = row.zoneTemperatures
                if !zones.isEmpty {
                    return zones.enumerated().map { index, zone in
                        let position = zone.zoneCode.flatMap { VehiclePosition.byTemperatureZone[$0] }
                        return CardReading(row: row, position: position, label: position == nil ? zone.name : tr("Temperatura"),
                                           zoneIndex: index, temperature: zone.temperature, activity: zone.activity, primary: true)
                    }
                }
                return [CardReading(row: row, position: item.position, label: item.label.map(tr) ?? row.title, primary: item.primary)]
            }
            return TelemetryCard(group: group, readings: readings, layers: carBody.names(for: group))
        }
        individualValues = rows.filter { !groupedItems.contains($0.id) }
    }
}
