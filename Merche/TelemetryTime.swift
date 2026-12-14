import Foundation

enum TelemetryTime: Equatable {
    case timestamp, unixSeconds, unixMilliseconds, vehicleClock
    case minutesOfDay, secondsOfDay, hourAndMinute

    init?(key: String?, kind: String? = nil) {
        let name = key.map(SignalNames.normalize) ?? ""
        let attribute = EnumValues.field(name, of: "VehicleStatusUpdate")
        switch kind ?? "" {
        case "Timestamp": self = .unixSeconds
        case "NextDepartureTimeValue", "NextDepartureTimeObjectAttribute$NextDepartureTime": self = .hourAndMinute
        default:
            if name == "vtime" || name == "evrangeassistdriveontime" {
                // These counters already include the vehicle's local time.
                self = .vehicleClock
            } else if attribute == "Int64ClockHourAttribute" || name == "endofchargetimerelative" || name == "minutessincemidnight" {
                self = .minutesOfDay
            } else if name == "secondssincemidnight" {
                self = .secondsOfDay
            } else if attribute == "NextDepartureTimeObjectAttribute" {
                self = .hourAndMinute
            } else if ["timestampinms", "timestampms", "timestampmilliseconds", "millisecondssinceepoch"].contains(where: name.hasSuffix) {
                self = .unixMilliseconds
            } else if attribute == "TimestampAttribute" || attribute == "TimestampClockHourAttribute"
                        || ["remotestartendtime", "tirepressmeastimestamp"].contains(name)
                        || ["timestampins", "timestampseconds", "secondssinceepoch"].contains(where: name.hasSuffix) {
                self = .unixSeconds
            } else if name.hasSuffix("timestamp") || name == "observedat" {
                self = .timestamp
            } else { return nil }
        }
    }

    private static func clock(_ h: Int, _ m: Int, _ s: Int) -> String? {
        guard (0..<24).contains(h), (0..<60).contains(m), (0..<60).contains(s) else { return nil }
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private static func formattedTime(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let am = trimmed.hasSuffix("AM"), pm = trimmed.hasSuffix("PM")
        let time = am || pm ? String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespaces) : trimmed
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              parts.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy(\.isNumber) }),
              var h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        if am || pm {
            guard (1...12).contains(h) else { return nil }
            h = h % 12 + (pm ? 12 : 0)
        }
        return clock(h, m, parts.count == 3 ? Int(parts[2]) ?? -1 : 0)
    }

    private static func localTime(_ date: Date, zone: TimeZone) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        guard let h = c.hour, let m = c.minute, let s = c.second else { return nil }
        return clock(h, m, s)
    }

    static func isoTime(_ value: JSONValue, zone: TimeZone = .autoupdatingCurrent) -> String? {
        guard let text = value.text, text.contains("T"), text.contains(":"),
              let date = text.wholeMatch(of: Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")))?.output else { return nil }
        return localTime(date, zone: zone)
    }

    func text(_ value: JSONValue, unitSymbol: String? = nil, kind: String? = nil, zone: TimeZone = .autoupdatingCurrent) -> String? {
        if let fields = value.object {
            if self == .hourAndMinute {
                let timeType = kind == "NextDepartureTimeValue" || kind == "NextDepartureTimeObjectAttribute$NextDepartureTime"
                guard fields["hour"] != nil || fields["minute"] != nil || (fields.isEmpty && timeType) else { return nil }
                func component(_ key: String) -> Int {
                    guard let v = fields[key] else { return 0 }
                    return v.integer.flatMap(Int.init(exactly:)) ?? v.text.flatMap(Int.init) ?? -1
                }
                return Self.clock(component("hour"), component("minute"), 0)
            }
            guard self != .minutesOfDay, self != .secondsOfDay,
                  fields["seconds"] != nil || fields["nanos"] != nil || (fields.isEmpty && kind == "Timestamp") else { return nil }
            let seconds = fields["seconds"] ?? .int(0)
            let nanos = fields["nanos"] ?? .int(0)
            guard let n = nanos.integer, (0..<1_000_000_000).contains(n),
                  let s = seconds.integer ?? seconds.text.flatMap(Int64.init) else { return nil }
            // The card displays whole seconds only.
            return TelemetryTime.unixSeconds.text(.int(s), zone: zone)
        }
        if let text = value.text, text.contains(":") {
            return Self.formattedTime(text) ?? Self.isoTime(value, zone: zone)
        }
        guard let n = value.number ?? value.text.flatMap(DurationUnit.number), n.isFinite else { return nil }
        let scale = unitSymbol?.lowercased()
        switch self {
        case .minutesOfDay, .secondsOfDay:
            let seconds = self == .secondsOfDay || ["s", "sec", "seconds", "segundos"].contains(scale) ? n : n * 60
            guard (0..<86_400).contains(seconds) else { return nil }
            let s = Int(seconds)
            return Self.clock(s / 3600, s / 60 % 60, s % 60)
        case .hourAndMinute: return nil
        default:
            let ms: Bool
            switch scale {
            case "ms", "milliseconds", "milisegundos": ms = true
            case "s", "sec", "seconds", "segundos": ms = false
            default: ms = self == .unixMilliseconds || (self == .timestamp && abs(n) >= 100_000_000_000)
            }
            let seconds = ms ? n / 1000 : n
            guard (-62_135_596_800..<253_402_300_800).contains(seconds) else { return nil }
            let date = Date(timeIntervalSince1970: seconds.rounded(.down))
            return Self.localTime(date, zone: self == .vehicleClock ? .gmt : zone)
        }
    }
}

extension SignalRow {
    var timeText: String? {
        guard let payload else { return nil }
        let time = TelemetryTime(key: key, kind: payload.kind)
        guard time != nil || payload.value.text?.contains("T") == true,
              let reading, reading.status == nil || reading.status == "VALUE_SET", received else { return nil }
        if branch == "VEP", let fields = value?.object, fields["unsupported_value"] != nil || fields["unsupportedValue"] != nil { return nil }
        guard let time else { return TelemetryTime.isoTime(payload.value) }
        return time.text(payload.value, unitSymbol: reading.unit, kind: payload.kind)
            ?? reading.displayValue.flatMap { time.text(.string($0), unitSymbol: reading.unit) }
    }
}
