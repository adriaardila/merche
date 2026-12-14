import Foundation

enum DurationUnit: String {
    case milliseconds = "ms", seconds = "s", minutes = "m", hours = "h"
    case days = "d", weeks = "semanas", months = "meses", years = "años"

    // Fallback units for readings that omit the unit.
    private static let implicitKeys: [String: Self] = [
        "driventimestart": .minutes, "driventimereset": .minutes,
        "driventimezestart": .minutes, "driventimezereset": .minutes,
        "auxheatruntime": .minutes, "precondduration": .minutes, "serviceintervaldays": .days,
        "hvbatteryprecondduration": .minutes, "turnoffengineprewarningtime": .minutes,
        "durationafterruntime": .minutes
    ]

    static func resolve(key: String?, unitSymbol: String?) -> Self? {
        let name = key.map(SignalNames.normalize) ?? ""
        guard let unitSymbol, !unitSymbol.isEmpty else { return implicitKeys[name] }
        let result: Self
        switch unitSymbol.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ms", "millisecond", "milliseconds", "milisegundo", "milisegundos": result = .milliseconds
        case "s", "sec", "secs", "second", "seconds", "seg", "segundo", "segundos": result = .seconds
        case "min", "mins", "minute", "minutes", "minuto", "minutos": result = .minutes
        case "h", "hr", "hrs", "hour", "hours", "hora", "horas": result = .hours
        case "d", "day", "days", "día", "días", "dia", "dias": result = .days
        case "week", "weeks", "semana", "semanas": result = .weeks
        case "month", "months", "mes", "meses": result = .months
        case "year", "years", "año", "años": result = .years
        default: return nil
        }
        guard TelemetryTime(key: name) == nil,
              !name.contains("timestamp"), !name.contains("sinceepoch"), !name.contains("sincemidnight") else { return nil }
        return result
    }

    // VEP may send a single string such as "90 min" with no unit field.
    static func breakDown(_ text: String, key: String?) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let unitStart = trimmed.firstIndex(where: \.isLetter), unitStart != trimmed.startIndex,
              let unitSymbol = resolve(key: key, unitSymbol: String(trimmed[unitStart...])),
              let value = number(String(trimmed[..<unitStart])) else { return nil }
        return unitSymbol.text(value)
    }

    static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    private var secondsPerUnit: Double {
        switch self {
        case .milliseconds: 0.001
        case .seconds: 1
        case .minutes: 60
        case .hours: 3_600
        case .days: 86_400
        case .weeks: 7 * 86_400
        case .months: 30 * 86_400
        case .years: 365 * 86_400
        }
    }

    func text(_ value: Double) -> String? {
        // The service already expresses months in calendar units.
        // Use 365-day years and 30-day months for intervals without a start date.
        let magnitude = abs(value)
        let total: Double
        if self == .months {
            let years = (magnitude / 12).rounded(.down)
            total = years * Self.years.secondsPerUnit
                + magnitude.truncatingRemainder(dividingBy: 12) * secondsPerUnit
        } else {
            total = magnitude * secondsPerUnit
        }
        guard var remainder = UInt64(exactly: total.rounded()) else { return nil }
        if remainder == 0 { return "0 s" }
        var parts: [String] = []
        for unitSymbol in [Self.years, .months, .weeks, .days, .hours, .minutes, .seconds] {
            let divisor = UInt64(unitSymbol.secondsPerUnit)
            let count = remainder / divisor
            remainder %= divisor
            if count > 0 || !parts.isEmpty {
                let label: String
                switch (unitSymbol, count) {
                case (.years, 1): label = "año"
                case (.months, 1): label = "mes"
                case (.weeks, 1): label = "semana"
                default: label = unitSymbol.rawValue
                }
                parts.append("\(count) \(tr(label))")
            }
        }
        return (value < 0 ? "−" : "") + parts.joined(separator: ", ")
    }
}
