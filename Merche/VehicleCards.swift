import Foundation

// Select readings for vehicle views. The catalog and history retain the original data.
struct VehicleCards {
    let rows: [SignalRow]
    let consumption: Consumption?
    private let measurements: [Signal: SignalRow]

    init(vehicle: Vehicle, fields: [SignalRow], consumption: Consumption?) {
        let availableRows = fields.filter(\.availableForCard)
        var electricity = consumption?.electric?.withData
        var fuel = consumption?.liquid?.withData
        let powertrain = Powertrain(vehicle: vehicle, rows: availableRows, electricity: electricity, fuel: fuel)
        rows = availableRows.filter { powertrain.supports($0.normalizedKey) }
        if powertrain == .combustion { electricity = nil }
        if powertrain == .electric { fuel = nil }
        self.consumption = electricity == nil && fuel == nil ? nil : Consumption(electric: electricity, liquid: fuel)

        // Prefer a numeric reading with a unit or valid status. Break ties in favor of the typed reading.
        var selectedValues = [Signal: SignalRow]()
        for row in rows {
            guard let signal = Signal(rawValue: row.normalizedKey), row.hasMeasurement else { continue }
            if let prior = selectedValues[signal], prior.measurementPriority >= row.measurementPriority { continue }
            selectedValues[signal] = row
        }
        measurements = selectedValues
    }

    var overviewMeasurements: [(signal: Signal, row: SignalRow)] {
        let priorities: [[Signal]] = [[.odometer], [.electricRange, .fuelRange], [.battery, .fuel]]
        return priorities.compactMap { options in
            for signal in options {
                if let row = measurements[signal] { return (signal, row) }
            }
            return nil
        }
    }

    var initialHistoryKey: String? {
        let order: [Signal] = [.battery, .fuel, .electricRange, .fuelRange, .odometer]
        return order.lazy.compactMap { measurements[$0]?.key }.first
    }
}

private extension Consumption.Branch {
    var withData: Self? {
        let reference = group.flatMap { $0.min == nil && $0.avg == nil && $0.max == nil ? nil : $0 }
        guard individual?.avg != nil || reference != nil else { return nil }
        return Self(unit: unit, individual: individual, group: reference)
    }
}

private extension SignalRow {
    static let noData: Set<String> = [
        "NOT_AVAILABLE", "VALUE_NOT_AVAILABLE", "VALUE_NOT_SET", "NOT_SET", "NOT_DEFINED",
        "NOT_SUPPORTED", "UNSUPPORTED", "NOT_APPLICABLE", "INVALID", "UNKNOWN", "UNRECOGNIZED",
        "NOT AVAILABLE", "NOT SUPPORTED", "NOT APPLICABLE", "UNAVAILABLE", "NO DATA",
        "HV_BATTERY_PRECOND_AVAILABILITY_NOT_AVAILABLE", "CHARGE_INLETS_LOCK_STATE_NOT_AVAILABLE", "LOCK_STATE_NOT_AVAILABLE",
        "NO COMPATIBLE", "NO APLICA", "SIN DATOS", "N/A", "N/D", "—", "-"
    ]

    var availableForCard: Bool {
        guard received, let reading, reading.status == nil || reading.status == "VALUE_SET",
              let content else { return false }
        let fields = value?.object
        if fields?["unsupported_value"] != nil || fields?["unsupportedValue"] != nil { return false }
        let displayed = reading.displayValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = enumValue.flatMap { EnumValues.code($0.value, kind: $0.kind) }
        // Some real warnings, such as WARNING_ACTIVE_ECALL_NOT_AVAILABLE, describe an issue.
        if code?.hasSuffix("_UNKNOWN") == true { return false }
        for text in [code, content.trimmedText, displayed].compactMap({ $0 }) {
            if Self.noData.contains(text.uppercased()) { return false }
        }
        if let displayed, !displayed.isEmpty { return true }
        return content.hasContent
    }

    var hasMeasurement: Bool {
        content?.number != nil || content?.trimmedText != nil ||
            reading?.displayValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    var measurementPriority: (Int, Int) {
        (reading?.magnitude != nil ? 1 : 0, branch == "Tipada" ? 1 : 0)
    }
}

private extension JSONValue {
    var hasContent: Bool {
        switch self {
        case .null: return false
        case .string: return trimmedText != nil
        case .array(let array): return array.contains(where: \.hasContent)
        case .map(let data): return data.values.contains(where: \.hasContent)
        default: return true
        }
    }
}

private enum Powertrain {
    case combustion, electric, hybrid, unknown

    init(vehicle: Vehicle, rows: [SignalRow], electricity: Consumption.Branch?, fuel: Consumption.Branch?) {
        let fields = vehicle.fields
        for kind in ["electricVehicleType", "engineType", "powertrainType"].compactMap({ fields[$0]?.trimmedText }) {
            switch SignalNames.normalize(kind) {
            case "plugin", "pluginhybrid", "hybrid", "phev", "hev", "mhev": self = .hybrid
            case "battery", "electric", "bev", "batteryelectric": self = .electric
            case "ice", "combustion", "internalcombustion": self = .combustion
            default: continue
            }
            return
        }

        // The garage can omit the powertrain. An inactive charging flag alone cannot
        // identify an electric car, and a hybrid can have a fuel tank.
        var types = [fields["engineType"], fields["fuelType"]].compactMap { $0?.trimmedText?.uppercased() }
        if case .array(let array) = fields["fuelTypes"] { types += array.compactMap { $0.trimmedText?.uppercased() } }
        let usesElectricity = types.contains("ELECTRIC") || electricity != nil || rows.contains { $0.indicatesElectricDrive }
        let combustion = types.contains { ["DIESEL", "GASOLINE", "PETROL", "NATURAL_GAS"].contains($0) }
            || fuel != nil || rows.contains { $0.indicatesFuel }
        switch (usesElectricity, combustion) {
        case (true, false): self = .electric
        case (false, true): self = .combustion
        case (true, true): self = .hybrid
        case (false, false): self = .unknown
        }
    }

    // Classify only known signals. A starter battery, hood and climate control
    // may also be present on vehicles with other powertrains.
    func supports(_ key: String) -> Bool {
        switch self {
        case .combustion: return !Self.electricReadings.contains(key)
        case .electric: return !Self.fuelReadings.contains(key)
        case .hybrid, .unknown: return true
        }
    }

    private static let electricReadings: Set<String> = {
        let prefixes = ["charge", "charging", "smartcharging", "hvbattery", "evrangeassist", "soh",
                        "soc", "minsoc", "maxsoc", "rangeelectric", "electricconsumption", "electricratio",
                        "distanceelectrical", "distanceze", "driventimeze", "endofcharge"]
        let known = Schema.catalog.keys.map(SignalNames.normalize)
        return Set(known.filter { key in prefixes.contains { key.hasPrefix($0) } }).union([
            "targetsoc", "departuretimesoc", "selectedchargeprogram", "dcchargingprofile", "evsepairingstate",
            "bidirectionalchargingactive", "gainedrangesincestartofcharging", "electricalrangeskipindication",
            "hybridwarnings", "chargingplugtype", "chargingpowerrestrictions", "chargingpredictionsoc"
        ])
    }()

    private static let fuelReadings: Set<String> = [
        "tanklevelpercent", "rangeliquid", "liquidrangeskipindication", "liquidconsumptionreset", "liquidconsumptionstart",
        "doorstatusgas", "doorlockstatusgas", "tankleveladblue", "rangeadblue", "filterparticleloading",
        "oillevel", "oilwarninglevel", "assystoilquantity", "assystoilwarning", "gastanklevel", "gastanklevelpercent",
        "gastankrange", "gasconsumptionreset", "gasconsumptionstart", "distancegasreset", "distancegasstart"
    ]
}

private extension SignalRow {
    var indicatesFuel: Bool {
        switch normalizedKey {
        case "tanklevelpercent", "rangeliquid", "gastankrange", "gastanklevel", "gastanklevelpercent": return hasMeasurement
        case "liquidconsumptionreset", "liquidconsumptionstart": return (content?.number ?? 0) > 0
        default: return false
        }
    }

    var indicatesElectricDrive: Bool {
        switch normalizedKey {
        case "soc", "rangeelectric", "rangeelectricwltp": return hasMeasurement
        case "chargingactive": return content == .bool(true)
        case "chargingpower", "electricconsumptionreset", "electricconsumptionstart",
             "distanceelectricalstart", "distanceelectricalreset": return (content?.number ?? 0) > 0
        case "chargingstatus":
            guard let itemValue = enumValue, let code = EnumValues.code(itemValue.value, kind: itemValue.kind) else { return false }
            return code != "NO_CHARGING" && code != "CHARGE_CABLE_UNPLUGGED"
        default: return false
        }
    }
}
