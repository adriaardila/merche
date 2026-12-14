import Foundation

enum MeasurementUnit {
    // Normalize equivalent spellings only. Preserve the original scale.
    private static let symbols: [String: String] = [
        "percent": "%", "percentage": "%", "porcentaje": "%",
        "kilometers": "km", "kilometres": "km", "miles": "mi",
        "kilowatts": "kW", "kilowatt": "kW", "watts": "W", "watt": "W",
        "kilowatt_hours": "kWh", "liters": "l", "litres": "l",
        "celsius": "°C", "fahrenheit": "°F", "kelvin": "K",
        "bar": "bar", "kpa": "kPa", "psi": "psi",
        "km_per_hour": "km/h", "km_h": "km/h", "m_per_hour": "mph",
        "kwh_per_100km": "kWh/100 km", "kwh/100km": "kWh/100 km", "kwh/100 km": "kWh/100 km",
        "kwh_per_100mi": "kWh/100 mi", "kwh/100mi": "kWh/100 mi", "kwh/100 mi": "kWh/100 mi",
        "km_per_kwh": "km/kWh", "km/kwh": "km/kWh", "m_per_kwh": "mi/kWh", "mi/kwh": "mi/kWh",
        "liter_per_100km": "l/100 km", "l/100km": "l/100 km", "l/100 km": "l/100 km",
        "km_per_liter": "km/l", "km/l": "km/l", "mpg_uk": "mpg (imp.)", "mpg_us": "mpg (EE. UU.)", "mpge": "MPGe",
        "kg_per_100km": "kg/100 km", "kg/100km": "kg/100 km", "kg/100 km": "kg/100 km",
        "km_per_kg": "km/kg", "m_per_kg": "mi/kg",
        "t12h": "formato 12 h", "t24h": "formato 24 h"
    ]

    static func symbol(_ unitSymbol: String?) -> String? {
        guard let text = unitSymbol?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let key = text.lowercased()
        if key.hasPrefix("unspecified_") || key == "unspecified" || key == "unrecognized" { return nil }
        return symbols[key] ?? text
    }

    // History series keys retain the original unit.
    static func label(_ unitSymbol: String) -> String {
        switch unitSymbol {
        case "formato 12 h", "formato 24 h", "mpg (EE. UU.)": return tr(unitSymbol)
        default:
            if unitSymbol.hasPrefix("Unidad "), let index = Int(unitSymbol.dropFirst(7)) { return tr("Unidad %@", index) }
            return unitSymbol
        }
    }

    private static let vepTypes: [String: String] = {
        let fields = Schema.types["VehicleAttributeStatus"]?.fields?.values.filter { $0.key.hasSuffix("_unit") } ?? []
        return Dictionary(uniqueKeysWithValues: fields.map { (SignalNames.normalize($0.key), $0.type) })
    }()

    static func received(in fields: [String: JSONValue], key: String?) -> String? {
        func resolve(_ value: JSONValue, kind: @autoclosure () -> String?) -> String? {
            if let text = value.text { return symbol(text) }
            guard let index = value.integer else { return nil }
            if let kind = kind(), let name = Schema.types[kind]?.values?[Int(index)] { return symbol(name) }
            return "Unidad \(index)"
        }
        if let unitSymbol = fields["unit"] {
            let explicit = resolve(unitSymbol, kind: key.flatMap { Schema.catalog[$0] }
                .flatMap { Schema.types[$0]?.fields?.values.first { $0.key == "unit" }?.type })
            if let explicit { return explicit }
        }
        let units = fields.compactMap { name, value -> String? in
            guard name.hasSuffix("_unit") || name.hasSuffix("Unit") else { return nil }
            return resolve(value, kind: vepTypes[SignalNames.normalize(name)])
        }
        let distinct = Set(units)
        return distinct.count == 1 ? distinct.first : nil
    }
}
