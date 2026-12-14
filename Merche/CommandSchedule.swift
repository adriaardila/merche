import Foundation

// Edit a copy in the sheet so new readings cannot change the draft.
struct CommandSchedule {
    let entries: [[String: String]]
    let readingDate: Date?

    init?(vehicle: String, data: Snapshot?, capability: CommandCapability) {
        guard let name = capability.commandName, let contract = CommandContract.contracts[name] else { return nil }
        let weekly = name == "WEEK_PROFILE_CONFIGURE_V2"
        guard weekly || name == "CHARGING_CLOCK_TIMER_CONFIGURE" else { return nil }
        let key = weekly ? "weekly_profile" : "charging_timer"
        let typed = data?.statusByVehicle[vehicle]?[key]
        let vep = data?.vepByVehicle?[vehicle]?.first { SignalNames.normalize($0.key) == SignalNames.normalize(key) }?
            .value
        let readings = [typed, vep].compactMap { $0 }
        guard
            let current = readings.max(by: {
                (Reading($0).observedAt ?? .distantPast) < (Reading($1).observedAt ?? .distantPast)
            }), Reading(current).status == "VALUE_SET", let fields = current.object
        else { return nil }
        readingDate = Reading(current).observedAt
        let rows: [[String: String]]
        if weekly {
            let profile = (fields["value"] ?? fields["weekly_profile_value"])?.object
            guard case .array(let array) = profile?["time_profiles"],
                profile?["current_number_of_time_profiles"]?.integer.map({ $0 == array.count }) ?? true
            else { return nil }
            rows = array.compactMap(Self.departure)
            // The vehicle replaces the whole set. Only offer complete copies.
            guard rows.count == array.count else { return nil }
        } else {
            guard case .array(let array) = fields["value"] ?? fields["charging_timer"]?.object?["entries"] else { return nil }
            rows = array.compactMap(Self.schedule)
        }
        guard (try? contract.encodedParameters(rows, capability: capability)) != nil else { return nil }
        entries = rows
    }

    private static func days(_ value: JSONValue?) -> String? {
        guard case .array(let array) = value else { return nil }
        let names = [
            "Mo": "MONDAY", "Tu": "TUESDAY", "We": "WEDNESDAY", "Th": "THURSDAY", "Fr": "FRIDAY", "Sa": "SATURDAY",
            "Su": "SUNDAY",
        ]
        let values = array.compactMap(\.text)
        guard values.count == array.count else { return nil }
        return values.map { names[$0] ?? $0 }.joined(separator: ",")
    }

    private static func departure(_ value: JSONValue) -> [String: String]? {
        guard let c = value.object, c["is_learned_time"] != .bool(true),
            !c.keys.contains(where: { $0.hasPrefix("campo_") })
        else { return nil }
        func unwrap(_ value: JSONValue?) -> JSONValue? { value?.object?["value"] ?? value }
        func option(_ value: JSONValue?) -> String? {
            guard case .bool(let active) = unwrap(value) else { return nil }
            return active ? "TRUE" : "FALSE"
        }
        var row = [String: String]()
        row["IDENTIFIER"] = (c["id"] ?? c["identifier"])?.integer.map(String.init)
        row["HOUR"] = unwrap(c["hour"])?.integer.map(String.init)
        row["MINUTE"] = unwrap(c["minute"])?.integer.map(String.init)
        row["TIME_PROFILE_DAYS"] = days(c["days"])
        row["ACTIVE"] = option(c["active"])
        row["APPLICATION_IDENTIFIER"] = c["application_identifier"]?.integer.map(String.init)
        row["SCHEDULE_TYPE"] = c["schedule_type"]?.text?.replacingOccurrences(of: "WEEKLY_PROFILE_SCHEDULE_TYPE_", with: "")
        if case .array(let actions) = c["action_list"] {
            guard actions.count <= 1 else { return nil }
            if let action = actions.first?.object {
                guard Set(action.keys).isSubset(of: ["charging", "precond", "battery_precond"]) else { return nil }
                for (key, value) in action {
                    guard let option = option(value) else { return nil }
                    row["ACTION_LIST_" + key.uppercased()] = option
                }
            }
        }
        return row
    }

    private static func schedule(_ value: JSONValue) -> [String: String]? {
        let prefix = CommandContract.schedulePrefix
        guard let c = value.object, let id = c["timer_id"]?.integer else { return nil }
        var row = [prefix + "TIMER_ID": String(id)]
        switch c["action"]?.text {
        case "ACTIVE", "CHARGING_TIMER_ACTION_ACTIVE":
            row[prefix + "ACTION"] = "ACTIVATE"
            row[prefix + "DAYS"] = days(c["days"])
            for name in ["start_time_hour", "start_time_min", "end_time_hour", "end_time_min"] {
                row[prefix + name.uppercased()] = c[name]?.integer.map(String.init)
            }
        case "DEACTIVATED", "CHARGING_TIMER_ACTION_DEACTIVATED":
            row[prefix + "ACTION"] = "DEACTIVATE"
        default: return nil
        }
        return row
    }
}
