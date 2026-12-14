import Foundation

struct ZoneTemperature {
    let zoneCode: String?
    let name: String
    let temperature: String
    let activity: String?

    private static let zoneType = "TemperaturePointsArrayAttribute$TemperaturePoint$Zone"
    private static let zoneCodes = Dictionary(uniqueKeysWithValues:
        (Schema.types[zoneType]?.values ?? [:]).values.map { (SignalNames.normalize($0), $0) })

    init?(point: JSONValue, index: Int, typed: Bool, commonUnit: String?) {
        guard let fields = point.object,
              fields["temperature"] != nil || fields["zone"] != nil || fields["active"] != nil
                || fields["temperature_display_value"] != nil || fields["temperatureDisplayValue"] != nil else { return nil }
        // In the typed branch, Protobuf may omit the zone with index zero.
        let zone = fields["zone"] ?? (typed ? .int(0) : nil)
        let code = zone?.text.flatMap { Self.zoneCodes[SignalNames.normalize($0)] }.map(JSONValue.string)
        zoneCode = (code ?? zone).flatMap { EnumValues.code($0, kind: Self.zoneType) }
        name = (code ?? zone).flatMap { EnumValues.label($0, kind: Self.zoneType) }
            ?? zone?.text.flatMap { $0.isEmpty ? nil : $0 } ?? tr("Zona %@", index + 1)

        let itemValue = fields["temperature"] ?? .null
        let reading = Reading(itemValue)
        if let status = reading.status, status != "VALUE_SET" {
            temperature = reading.text
        } else {
            let localUnit = itemValue.object?["unit"].flatMap {
                MeasurementUnit.symbol(EnumValues.code($0, kind: "TemperatureUnit") ?? $0.text)
            }
            let unitSymbol = localUnit ?? commonUnit
            let zoneText = (fields["temperature_display_value"] ?? fields["temperatureDisplayValue"])?.text
            temperature = Self.format(reading.value ?? itemValue.number, unitSymbol: unitSymbol,
                                      displayed: reading.displayValue ?? zoneText ?? itemValue.text)
        }

        let isActive = fields["active"]
        switch isActive?.object?["value"] ?? isActive {
        case .bool(let value): activity = value ? tr("Activa") : tr("Inactiva")
        case .map(let fields) where fields.isEmpty: activity = tr("Inactiva") // BoolValue with its default value.
        default: activity = nil
        }
    }

    private static func format(_ value: Double?, unitSymbol: String?, displayed: String?) -> String {
        var magnitude = value
        if let text = displayed?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard let n = Double(text.replacingOccurrences(of: ",", with: ".")), n.isFinite else { return text }
            magnitude = n
        }
        guard let magnitude else { return tr("Sin lectura") }
        return [formattedNumber(magnitude), unitSymbol].compactMap { $0 }.joined(separator: " ")
    }

    var accessibilityText: String {
        [name, temperature, activity].compactMap { $0 }.joined(separator: ", ")
    }
}

extension SignalRow {
    var zoneTemperatures: [ZoneTemperature] {
        guard normalizedKey == "temperaturepoints", received, let content else { return [] }
        let reading = self.reading
        guard reading?.status == nil || reading?.status == "VALUE_SET" else { return [] }
        let array = content.object?["temperature_points"] ?? content.object?["temperaturePoints"] ?? content
        guard case let .array(points) = array else { return [] }
        return points.enumerated().compactMap { index, point in
            ZoneTemperature(point: point, index: index, typed: branch == "Tipada", commonUnit: reading?.unit)
        }
    }
}
