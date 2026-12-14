import Foundation

// Read the Protobuf subset used by the dashboard. Use the wire type to advance
// past unknown fields, including those inside a known message.
private struct Field {
    let number: Int
    var integer: UInt64?
    var bytes: Data?
    var fixed32: UInt32?
    var real: Double?
    var string: String? { bytes.flatMap { String(data: $0, encoding: .utf8) } }
}

private struct Protobuf {
    let data: Data
    var position: Data.Index
    init(_ data: Data) { self.data = data; position = data.startIndex }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        for offset in stride(from: 0, through: 63, by: 7) {
            guard position < data.endIndex else { throw AppError.formatError }
            let byte = data[position]
            position += 1
            if offset == 63 && byte > 1 { throw AppError.formatError }
            result |= UInt64(byte & 0x7f) << offset
            if byte < 128 { return result }
        }
        throw AppError.formatError
    }

    mutating func block(_ n: UInt64) throws -> Data {
        guard n <= UInt64(data.endIndex - position) else { throw AppError.formatError }
        let end = position + Int(n)
        defer { position = end }
        return data[position..<end]
    }

    static func fields(_ data: Data) throws -> [Field] {
        var r = Self(data)
        var output: [Field] = []
        while r.position < data.endIndex {
            let key = try r.varint()
            guard key >> 3 > 0, key >> 3 <= 0x1fffffff, output.count < 65536 else { throw AppError.formatError }
            var field = Field(number: Int(key >> 3))
            switch key & 7 {
            case 0: field.integer = try r.varint()
            case 1:
                let bits = try r.block(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << ($1.offset * 8) }
                field.real = Double(bitPattern: bits)
            case 2:
                let n = try r.varint()
                field.bytes = try r.block(n)
            case 5: field.fixed32 = try r.block(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) }
            default: throw AppError.formatError
            }
            output.append(field)
        }
        return output
    }
}

private extension Array where Element == Field {
    func field(_ n: Int) -> Field? { last { $0.number == n } }
}

private enum Message {
    static func read(_ bytes: Data, kind: String) throws -> [String: JSONValue] {
        let definitions = Schema.types[kind]?.fields ?? [:]
        var output: [String: JSONValue] = [:]
        for c in try Protobuf.fields(bytes) {
            guard let def = definitions[c.number] else {
                let key = "campo_\(c.number)"
                if case let .array(previousValues) = output[key] { output[key] = .array(previousValues + [rawField(c)]) }
                else if let previousValue = output[key] { output[key] = .array([previousValue, rawField(c)]) }
                else { output[key] = rawField(c) }
                continue
            }
            if def.type.hasPrefix("List<") {
                let t = String(def.type.dropFirst(5).dropLast())
                var newValues: [JSONValue] = []
                if let packed = c.bytes, t == "Long" || t == "Integer" || Schema.types[t]?.values != nil {
                    var r = Protobuf(packed)
                    while r.position < packed.endIndex {
                        newValues.append(try value(Field(number: c.number, integer: r.varint()), kind: t))
                    }
                } else { newValues.append(try value(c, kind: t)) }
                if case let .array(previousValues) = output[def.key] { newValues = previousValues + newValues }
                output[def.key] = .array(newValues)
            } else if def.type.hasPrefix("Map<String,"), let data = c.bytes {
                let pair = try Protobuf.fields(data)
                guard let key = pair.field(1)?.string, let v = pair.field(2) else { continue }
                var map = output[def.key]?.object ?? [:]
                map[key] = try value(v, kind: String(def.type.dropFirst("Map<String,".count).dropLast()))
                output[def.key] = .map(map)
            } else { output[def.key] = try value(c, kind: def.type) }
        }
        return output
    }

    private static func rawField(_ c: Field) -> JSONValue {
        if let b = c.bytes { return .map(["base64": .string(b.base64EncodedString())]) }
        if let u = c.integer { return .int(Int64(bitPattern: u)) }
        if let d = c.real { return .string(String(d.bitPattern, radix: 16)) }
        return .int(Int64(c.fixed32 ?? 0))
    }
    private static func value(_ c: Field, kind: String) throws -> JSONValue {
        if let u = c.integer {
            let i = Int64(bitPattern: u)
            if let e = Schema.types[kind]?.values, let name = e[Int(i)] { return .string(name) }
            return kind == "Boolean" ? .bool(u != 0) : .int(i)
        }
        if kind == "Double", let real = c.real { return real.isFinite ? .decimal(real) : .string(String(real)) }
        if kind == "String", let s = c.string { return .string(s) }
        if let d = c.bytes, Schema.types[kind]?.fields != nil { return .map(try read(d, kind: kind)) }
        return rawField(c)
    }
}

struct StatusChange {
    let identifier: String
    let full: Bool
    let readings: [String: JSONValue]

    // The attribute service returns a bare VehicleStatusUpdate without a PushMessage.
    // This partial response must preserve other signals received through the channel.
    static func readQuery(_ data: Data, for vehicle: Vehicle) throws -> Self? {
        guard !data.isEmpty else { return nil }
        guard data.count <= 4 * 1024 * 1024 else { throw AppError.formatError }
        var fields = try Message.read(data, kind: "VehicleStatusUpdate")
        guard let id = fields.removeValue(forKey: "fin_or_vin")?.text,
              vehicle.identifiers.contains(id) else { throw AppError.formatError }
        fields.removeValue(forKey: "full_update")
        guard !fields.isEmpty else { return nil }
        return Self(identifier: vehicle.id, full: false, readings: fields)
    }

    func hasAttributes(in branch: StatusEvent.Branch) -> Bool {
        branch == .vep ? !readings.isEmpty : readings.keys.contains { $0 != "fin_or_vin" && $0 != "full_update" }
    }

    func excludingMeasurementsOlder(than previousReadings: [String: JSONValue]?) -> Self {
        guard let previousReadings else { return self }
        let accepted = readings.filter { key, newValue in
            guard let previousValue = previousReadings[key]?.object, let fields = newValue.object,
                  let a = Reading.observationDate(previousValue), let b = Reading.observationDate(fields) else { return true }
            return b >= a
        }
        return Self(identifier: identifier, full: full, readings: accepted)
    }
}
struct StatusEvent {
    enum Branch: String, Codable { case typed = "tipada", vep }
    let branch: Branch
    let sequence: Int64?
    let changes: [StatusChange]

    // ClientMessage and PushMessage use different field numbers.
    var acknowledgment: Data? {
        guard let sequence else { return nil }
        return CommandProtobuf.block(branch == .typed ? 28 : 22, CommandProtobuf.integer(1, UInt64(bitPattern: sequence)))
    }

    static func read(_ message: Data) throws -> [Self] {
        try read(fields: Protobuf.fields(message))
    }

    fileprivate static func read(fields: [Field]) throws -> [Self] {
        var events: [Self] = []
        for field in fields where field.number == 2 || field.number == 24 {
            guard let bytes = field.bytes else { throw AppError.formatError }
            let vep = field.number == 2
            let batch = try Message.read(bytes, kind: vep ? "VEPUpdatesByVIN" : "VehicleStatusUpdates")
            var changes: [StatusChange] = []
            for (key, value) in batch[vep ? "updates" : "vehicle_status_updates"]?.object ?? [:] {
                guard let m = value.object else { continue }
                let identifier = m[vep ? "vin" : "fin_or_vin"]?.text ?? key
                let readings = vep ? (m["attributes"]?.object ?? [:]) : m
                changes.append(.init(identifier: identifier, full: m["full_update"] == .bool(true), readings: readings))
            }
            events.append(.init(branch: vep ? .vep : .typed, sequence: batch["sequence_number"]?.integer, changes: changes))
        }
        return events
    }
}

struct CommandResultBatch {
    let sequence: UInt64?
    let results: [CommandResult]

    static func read(_ root: Data) throws -> [Self] {
        try read(fields: Protobuf.fields(root))
    }

    fileprivate static func read(fields: [Field]) throws -> [Self] {
        try fields.filter { $0.number == 17 }.map { field in
            guard let bytes = field.bytes else { throw AppError.formatError }
            let batch = try Protobuf.fields(bytes)
            var results: [CommandResult] = []
            for pair in batch where pair.number == 2 {
                guard let entry = pair.bytes else { continue }
                let map = try Protobuf.fields(entry)
                guard let key = map.field(1)?.string, let data = map.field(2)?.bytes else { continue }
                let car = try Protobuf.fields(data)
                guard car.field(1)?.string.map({ $0 == key }) ?? true else { continue }
                for process in car where process.number == 2 {
                    guard let data = process.bytes, let value = try Protobuf.fields(data).field(2)?.bytes else { continue }
                    let fields = try Protobuf.fields(value)
                    guard let request = fields.field(2)?.string.flatMap(UUID.init(uuidString:)),
                          let status = fields.field(8)?.integer else { continue }
                    results.append(.init(vehicle: key, request: request, status: status, timestamp: fields.field(3)?.integer,
                                         process: fields.field(1)?.integer, kind: fields.field(7)?.integer,
                                         lockoutSeconds: fields.field(5)?.integer))
                }
            }
            return Self(sequence: batch.field(1)?.integer, results: results)
        }
    }
}

struct GarageFrame {
    let events: [StatusEvent]
    let commands: [CommandResultBatch]
    let requestsPending: Bool

    init(_ data: Data) throws {
        let fields = try Protobuf.fields(data)
        events = try StatusEvent.read(fields: fields)
        commands = try CommandResultBatch.read(fields: fields)
        requestsPending = fields.contains { $0.number == 18 && $0.bytes != nil }
    }
}
