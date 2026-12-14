import Foundation

// Departure and heating times use minutes since midnight.
// The step spans the whole day, so the available minutes can vary by hour.
struct CommandTimes {
    let minutes: [Int: [Int]]
    var hours: [Int] { minutes.keys.sorted() }

    init(field: CommandField, parameter: CommandParameter) {
        var validMinutes: [Int: [Int]] = [:]
        for minute in 0..<1440 where (try? field.validate(Double(minute), for: parameter)) != nil {
            validMinutes[minute / 60, default: []].append(minute % 60)
        }
        minutes = validMinutes
    }

    init(hours: [Int], minutes: [Int]) {
        self.minutes = minutes.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: hours.map { ($0, minutes) })
    }

    func selection(hour: Int, minute: Int?) -> String {
        guard let options = minutes[hour], let firstValue = options.first else { return "" }
        let chosen = minute.flatMap { options.contains($0) ? $0 : nil } ?? firstValue
        return String(format: "%02d:%02d", hour, chosen)
    }

    func adjacentTime(to text: String, forward: Bool) -> String? {
        guard let hour = Int(text.prefix(2)), let minute = Int(text.suffix(2)), let options = minutes[hour] else {
            return nil
        }
        let next = forward ? options.first { $0 > minute } : options.last { $0 < minute }
        if let next { return selection(hour: hour, minute: next) }
        let adjacentHour = forward ? hours.first { $0 > hour } : hours.last { $0 < hour }
        guard let adjacentHour else { return nil }
        return selection(hour: adjacentHour, minute: forward ? nil : minutes[adjacentHour]?.last)
    }
}

// Profiles and charging schedules store hours and minutes in separate fields.
struct CompositeCommandTime {
    let hour: String
    let minute: String
    let options: CommandTimes

    static func pairs(_ fields: [(CommandField, CommandParameter)]) -> [String: Self] {
        let prefix = CommandContract.schedulePrefix
        let keyValuePairs = [
            ("HOUR", "MINUTE"), (prefix + "START_TIME_HOUR", prefix + "START_TIME_MIN"),
            (prefix + "END_TIME_HOUR", prefix + "END_TIME_MIN"),
        ]
        func values(_ id: String) -> [Int]? {
            guard let (field, p) = fields.first(where: { $0.0.id == id }) else { return nil }
            return NumericCommandOptions(field: field, parameter: p).values.compactMap(Int.init)
        }
        var result = [String: Self]()
        for (h, m) in keyValuePairs {
            guard let hours = values(h), let minutes = values(m) else { continue }
            result[h] = Self(hour: h, minute: m, options: CommandTimes(hours: hours, minutes: minutes))
        }
        return result
    }

    func read(_ row: [String: String]) -> String {
        guard let h = row[hour].flatMap(Int.init), let m = row[minute].flatMap(Int.init) else { return "" }
        return String(format: "%02d:%02d", h, m)
    }

    func write(_ text: String, in row: inout [String: String]) {
        row[hour] = Int(text.prefix(2)).map(String.init)
        row[minute] = Int(text.suffix(2)).map(String.init)
    }
}

extension CommandField {
    var usesNumericAdjustment: Bool {
        if case .percentage = kind { return true }
        return CommandQuantity(self) != nil
    }
}

enum CommandQuantity {
    case temperature, repetitions, duration

    init?(_ field: CommandField) {
        switch field.id {
        case "TEMPERATURE_POINTS_TEMPERATURE": self = .temperature
        case "HORN_REPEAT": self = .repetitions
        case "SIGPOS_DURATION", "ALARM_DURATION_IN_SECONDS": self = .duration
        default: return nil
        }
    }

    func label(_ value: String, brief: Bool = false) -> String {
        switch self {
        case .temperature: return value.replacingOccurrences(of: ".", with: Language.current.locale.decimalSeparator ?? ".") + " °C"
        case .repetitions: return brief ? value : value + (value == "1" ? tr(" vez") : tr(" veces"))
        case .duration:
            guard let seconds = Int(value), seconds >= 60 else { return value + " s" }
            let remainder = seconds % 60
            if brief && remainder != 0 { return value + " s" }
            return "\(seconds / 60) min" + (remainder == 0 ? "" : " \(remainder) s")
        }
    }

    func shortcuts(_ values: [String]) -> [String] {
        let common = self == .repetitions ? ["1", "2", "3", "5", "10"] : ["5", "10", "30", "60", "300"]
        let validMinutes = common.filter(values.contains)
        if values.count > 5, validMinutes.count >= 3 { return validMinutes }
        let count = values.contains { label($0, brief: true).count > 6 } ? 3 : 5
        guard values.count > count else { return values }
        return (0..<count).map { values[$0 * (values.count - 1) / (count - 1)] }
    }
}

struct NumericCommandOptions {
    let values: [String]
    let allowsOther: Bool
    private let field: CommandField
    private let parameter: CommandParameter

    init(field: CommandField, parameter p: CommandParameter) {
        self.field = field
        parameter = p
        let candidates: [String]?
        switch field.kind {
        case .percentage: candidates = (0...100).map(String.init)
        case .roof: candidates = (0...200).map(String.init)
        case .hourOfDay: candidates = (0...23).map(String.init)
        case .minute: candidates = (0...59).map(String.init)
        case .integer, .duration, .scheduleNumber: candidates = Self.integers(p)
        case .decimal: candidates = Self.decimals(p)
        default: candidates = nil
        }
        allowsOther = candidates == nil
        let suggested = candidates ?? Self.suggestions(field, p)
        values = suggested.filter { (try? field.number($0, for: p)) != nil }
    }

    func adjacentNumber(to text: String, forward: Bool) -> String? {
        guard !text.isEmpty else {
            guard forward else { return nil }
            return values.first(where: { $0 != "0" }) ?? values.first
        }
        if !allowsOther {
            guard let current = values.firstIndex(of: text) else { return nil }
            let index = current + (forward ? 1 : -1)
            return values.indices.contains(index) ? values[index] : nil
        }
        // Shortcuts leave large and unbounded ranges available for manual entry.
        let temperature = CommandQuantity(field) == .temperature
        let increment = parameter.steps ?? (temperature ? 0.5 : 1)
        guard let current = Decimal(string: text), let step = Decimal(string: String(increment)), step > 0 else { return nil }
        var candidate = current
        // A fractional step can skip several positions on an integer scale.
        let attempts = temperature || increment.rounded() == increment ? 1 : Self.maxOptions
        for _ in 0..<attempts {
            candidate += forward ? step : -step
            guard candidate != current else { return nil }
            if (try? field.number(candidate.description, for: parameter)) != nil { return candidate.description }
        }
        return nil
    }

    func temperatureScale(selection: String) -> [String] {
        guard allowsOther, !selection.isEmpty, !values.contains(selection),
            let current = try? field.number(selection, for: parameter) else { return values }
        var scale = values
        let index = values.firstIndex { (Double($0) ?? 0) > current } ?? scale.endIndex
        scale.insert(selection, at: index)
        return scale
    }

    // Bound the menu size before building it, even when the server sends very large limits.
    private static let maxOptions = 301

    private static func integers(_ p: CommandParameter) -> [String]? {
        // Beyond 2^53, Double cannot distinguish consecutive identifiers.
        guard let limit = p.maxValue, limit < 9_007_199_254_740_992 else { return nil }
        let minimum = p.minValue ?? 0
        let step = p.steps ?? 1
        guard let start = Int64(exactly: max(0, minimum.rounded(.up))),
            let end = Int64(exactly: limit.rounded(.down)), start <= end
        else { return nil }
        // For a fractional origin or step, let the validator filter the integers in the range.
        let gap = minimum >= 0 && minimum.rounded() == minimum ? Int64(exactly: step) ?? 1 : 1
        guard gap > 0 else { return nil }
        let steps = (end - start) / gap
        guard steps < maxOptions else { return nil }
        return (0...steps).map { String(start + $0 * gap) }
    }

    private static func decimals(_ p: CommandParameter) -> [String]? {
        guard let minimum = p.minValue, let maximum = p.maxValue,
            let start = Decimal(string: String(minimum)), let end = Decimal(string: String(maximum))
        else { return nil }
        if start == end { return [start.description] }
        guard let step = Decimal(string: String(p.steps ?? 0.5)), step > 0 else { return nil }
        var result: [String] = []
        var value = start
        while value <= end {
            guard result.count < maxOptions else { return nil }
            result.append(value.description)
            value += step
        }
        if p.steps == nil && result.last != end.description { result.append(end.description) }
        return result
    }

    // Allow free input when a discrete menu would be impractical.
    private static func suggestions(_ field: CommandField, _ p: CommandParameter) -> [String] {
        let common: [Double]
        switch field.id {
        case "HORN_REPEAT": common = (1...10).map(Double.init)
        case "SIGPOS_DURATION", "ALARM_DURATION_IN_SECONDS": common = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300]
        case "THRESHOLD": common = Array(stride(from: 10.0, through: 200, by: 10))
        case "TEMPERATURE_POINTS_TEMPERATURE": common = (32...60).map { Double($0) / 2 }
        default: return []
        }
        var bounds = [p.minValue, p.maxValue].compactMap { $0 }
        // An unusual step can rule out every shortcut even without an upper bound.
        if let step = p.steps, step > 0, CommandQuantity(field) != nil,
            !(common + bounds).contains(where: { (try? field.validate($0, for: p)) != nil }) {
            let source = p.minValue ?? 0
            for i in 0..<maxOptions {
                let value = source + Double(i) * step
                if (try? field.validate(value, for: p)) != nil { bounds.append(value) }
                if bounds.count >= 6 { break }
            }
        }
        return Set(common + bounds).sorted().compactMap { value in
            if let integer = Int64(exactly: value) { return String(integer) }
            if case .decimal = field.kind { return String(value) }
            return nil
        }
    }
}
