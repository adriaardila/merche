import Foundation

struct Vehicle: Codable, Identifiable {
    let fields: [String: JSONValue]

    init(fields: [String: JSONValue]) {
        self.fields = fields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let fields = try container.decode([String: JSONValue].self)
        for key in ["vin", "fin", "carline", "licensePlate"] {
            if let value = fields[key], value != .null, value.text == nil { throw AppError.formatError }
        }
        if let value = fields["isOwner"], value != .null {
            guard case .bool = value else { throw AppError.formatError }
        }
        self.fields = fields
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fields)
    }

    var vin: String? { fields["vin"]?.trimmedText }
    var fin: String? { fields["fin"]?.trimmedText }
    var identifiers: [String] { [vin, fin].compactMap { $0 } }
    var id: String { vin ?? fin ?? "" }
    var licensePlate: String? { fields["licensePlate"]?.trimmedText }
    var name: String { fields["carline"]?.trimmedText ?? tr("Vehículo") }

    struct Model {
        let description: String
        let code: String?
        let trimLevel: String?
        let color: String?
        let upholstery: String?
    }

    var model: Model {
        let data = fields["salesRelatedInformation"]?.object
        let variant = data?["baumuster"]?.object
        let names = [variant?["baumusterDescription"], fields["carline"], fields["model"]]
            .compactMap { $0?.trimmedText }
        // Some garages use only the series number for carline.
        let description = names.first { $0.contains(where: \.isLetter) } ?? tr("Vehículo")
        let code = [variant?["baumuster"], fields["modelId"]]
            .compactMap { $0?.trimmedText ?? $0?.integer.map(String.init) }
            .first ?? names.first { !$0.contains(where: \.isLetter) && $0.contains(where: \.isNumber) }
        return Model(description: description, code: code == description ? nil : code,
                     trimLevel: data?["line"]?.object?["description"]?.trimmedText,
                     color: data?["paint"]?.object?["description"]?.trimmedText,
                     upholstery: data?["upholstery"]?.object?["description"]?.trimmedText)
    }

    func merging(with other: Self) -> Self {
        Self(fields: fields.merging(other.fields, uniquingKeysWith: Self.mergeValues))
    }

    private static func mergeValues(_ firstValue: JSONValue, _ other: JSONValue) -> JSONValue {
        switch (firstValue, other) {
        case let (.map(a), .map(b)): return .map(a.merging(b, uniquingKeysWith: mergeValues))
        case let (.array(a), .array(b)): return .array(a + b.filter { !a.contains($0) })
        case (.null, _), (.array([]), _): return other
        case let (.string(text), _) where text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty: return other
        default: return firstValue
        }
    }
}

struct Garage: Codable {
    struct Fleet: Codable { let bookedVehicles: [Vehicle]? }
    let assignedVehicles: [Vehicle]?
    let fleets: [Fleet]?
    let vehicles: [Vehicle]
    private enum CodingKeys: String, CodingKey { case assignedVehicles, fleets }

    init(assignedVehicles: [Vehicle]?, fleets: [Fleet]?) {
        self.assignedVehicles = assignedVehicles
        self.fleets = fleets
        let allVehicles = (assignedVehicles ?? []) + (fleets ?? []).flatMap { $0.bookedVehicles ?? [] }
        vehicles = Self.group(allVehicles, details: { $0 }).compactMap { group in
            guard let firstValue = group.first else { return nil }
            return group.dropFirst().reduce(firstValue) { $0.merging(with: $1) }
        }
    }

    // Use the same grouping rule to merge details within an account and recognize
    // shared vehicles across accounts while keeping their data separate.
    static func group<T>(_ items: [T], details: (T) -> Vehicle) -> [[T]] {
        var vinByFIN: [String: String] = [:]
        for item in items {
            let car = details(item)
            if let fin = car.fin, let vin = car.vin { vinByFIN[fin] = vin }
        }
        var groups: [[T]] = []
        var indices: [String: Int] = [:]
        for item in items {
            let car = details(item)
            guard !car.id.isEmpty else { continue }
            let id = car.vin ?? vinByFIN[car.id] ?? car.id
            if let i = indices[id] {
                groups[i].append(item)
            } else {
                indices[id] = groups.count
                groups.append([item])
            }
        }
        return groups
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(assignedVehicles: c.decodeIfPresent([Vehicle].self, forKey: .assignedVehicles),
                      fleets: c.decodeIfPresent([Fleet].self, forKey: .fleets))
    }
}

struct Consumption: Codable {
    struct Individual: Codable { let avg: Double?; let consumptionType: String? }
    struct GroupStatistics: Codable { let min: Double?; let avg: Double?; let max: Double? }
    struct Branch: Codable {
        let unit: String?
        let individual: Individual?
        let group: GroupStatistics?
        var unitSymbol: String { MeasurementUnit.symbol(unit).map(MeasurementUnit.label) ?? tr("Unidad desconocida") }
    }
    let electric: Branch?
    let liquid: Branch?
}

enum Signal: String, CaseIterable {
    case battery = "soc", fuel = "tanklevelpercent", electricRange = "rangeelectric", fuelRange = "rangeliquid", odometer = "odo"
    case frontLeft = "tirepressure_front_left", frontRight = "tirepressure_front_right"
    case rearLeft = "tirepressure_rear_left", rearRight = "tirepressure_rear_right"
    var name: String {
        switch self {
        case .battery: tr("Batería")
        case .fuel: tr("Combustible")
        case .electricRange: tr("Autonomía eléctrica")
        case .fuelRange: tr("Autonomía de combustible")
        case .odometer: tr("Odómetro")
        case .frontLeft: tr("Delantera izquierda")
        case .frontRight: tr("Delantera derecha")
        case .rearLeft: tr("Trasera izquierda")
        case .rearRight: tr("Trasera derecha")
        }
    }
}

struct Reading {
    let value: Double?
    let unit: String?
    let durationUnit: DurationUnit?
    private let key: String?
    private let receivedText: String?
    let status: String?
    let observedAt: Date?
    let displayValue: String?
    init(_ raw: JSONValue) { self.init(raw, key: nil) }

    init(_ raw: JSONValue, key: String?) {
        self.key = key
        let c = raw.object ?? [:]
        unit = MeasurementUnit.received(in: c, key: key)
        durationUnit = DurationUnit.resolve(key: key, unitSymbol: unit)
        let itemValue = c["value"] ?? c["int_value"] ?? c["intValue"] ?? c["double_value"] ?? c["doubleValue"]
        let content = itemValue ?? c["string_value"] ?? c["stringValue"] ?? raw
        receivedText = content.text
        if durationUnit != nil {
            value = content.number ?? content.text.flatMap(DurationUnit.number)
        } else {
            value = itemValue?.number
        }
        displayValue = (c["display_value"] ?? c["displayValue"])?.text
        status = Self.status(in: c)
        observedAt = Self.observationDate(c)
    }

    static func observationDate(_ fields: [String: JSONValue]) -> Date? {
        if let ts = fields["metadata"]?.object?["timestamp"]?.object, let seconds = ts["seconds"]?.number {
            return Date(timeIntervalSince1970: seconds + (ts["nanos"]?.number ?? 0) / 1e9)
        }
        if let ms = (fields["timestamp_in_ms"] ?? fields["timestampInMs"])?.number {
            return Date(timeIntervalSince1970: ms / 1_000)
        }
        return fields["observedAt"]?.text.flatMap { ISO8601DateFormatter().date(from: $0) }
    }
    static func status(in fields: [String: JSONValue]) -> String? {
        let status = fields["metadata"]?.object?["status"] ?? fields["status"]
        if let n = status?.integer { return Schema.types["Status"]?.values?[Int(n)] ?? "UNRECOGNIZED" }
        let code = status?.text?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch code {
        case "VALUE_VALID": return "VALUE_SET"
        case "VALUE_INVALID": return "INVALID"
        case "VALUE_NOT_AVAILABLE": return "NOT_AVAILABLE"
        default: return code
        }
    }
    var validValue: Double? { status == "VALUE_SET" ? value : nil }
    var unitSymbol: String { unit ?? "" }
    // A snapshot may contain a measurement and its unit without status metadata.
    var magnitude: Double? { status == nil && (unit != nil || durationUnit != nil) ? value : validValue }

    var durationText: String? {
        guard status == nil || status == "VALUE_SET" else { return nil }
        if let durationUnit, let n = value ?? displayValue.flatMap(DurationUnit.number) {
            return durationUnit.text(n)
        }
        guard unit == nil || durationUnit != nil, let text = displayValue ?? receivedText else { return nil }
        return DurationUnit.breakDown(text, key: key)
    }

    func format(_ n: Double) -> String {
        [formattedNumber(n), MeasurementUnit.label(unitSymbol)].filter { !$0.isEmpty }.joined(separator: " ")
    }
    func serviceText(content: JSONValue?) -> String? {
        guard let text = displayValue ?? content?.text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let unit, Double(trimmed.replacingOccurrences(of: ",", with: "."))?.isFinite == true {
            return trimmed + " " + MeasurementUnit.label(unit)
        }
        return text
    }
    var text: String {
        if let durationText { return durationText }
        if let displayed = displayValue, !displayed.isEmpty, (unit == nil || unit == "formato 12 h" || unit == "formato 24 h"),
           status == nil || status == "VALUE_SET" { return displayed }
        guard let magnitude else {
            switch status {
            case "INVALID": return tr("Lectura inválida")
            case "NOT_AVAILABLE": return tr("No disponible")
            case "VALUE_NOT_SET", nil: return tr("Sin lectura")
            case "VALUE_NOT_RECEIVED", "NOT_RECEIVED", "NO RECIBIDA", "NO RECIBIDO": return tr("No recibida")
            default: return tr("Estado desconocido")
            }
        }
        return format(magnitude)
    }
}

func formattedNumber(_ value: Double) -> String {
    value.formatted(.number.locale(Language.current.locale).precision(.fractionLength(0...2)))
}
func formattedDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Language.current.locale))
}

private struct PositionReading {
    let value: Double?
    let timestamp: Date?

    init?(_ raw: JSONValue?) {
        guard let raw else { return nil }
        let reading = Reading(raw)
        let fields = raw.object
        // Protobuf may omit VALUE_SET because its numeric code is zero.
        let missingStatus = fields?["metadata"]?.object?["status"] == nil && fields?["status"] == nil
        value = missingStatus ? reading.value : reading.validValue
        timestamp = reading.observedAt
    }
}

struct VehicleLocation: Equatable {
    let latitude: Double
    let longitude: Double
    let observedAt: Date?
    fileprivate(set) var heading: Double?

    init?(latitude: JSONValue?, longitude: JSONValue?) {
        guard let lat = PositionReading(latitude), let lon = PositionReading(longitude),
              let y = lat.value, (-90...90).contains(y),
              let x = lon.value, (-180...180).contains(x) else { return nil }
        self.latitude = y
        self.longitude = x
        if let a = lat.timestamp, let b = lon.timestamp {
            guard a == b else { return nil }
            observedAt = a
        } else { observedAt = nil }
    }
}

struct Snapshot: Codable {
    let version: Int
    let garage: Garage
    var consumptionByVehicle: [String: Consumption]
    var statusByVehicle: [String: [String: JSONValue]]
    var vepByVehicle: [String: [String: JSONValue]]?

    func location(for id: String) -> VehicleLocation? {
        let status = statusByVehicle[id]
        let attributes = vepByVehicle?[id]
        let typed = VehicleLocation(latitude: status?["position_lat"], longitude: status?["position_long"])
        let vep = VehicleLocation(latitude: attributes?["position_lat"], longitude: attributes?["position_long"])
            ?? VehicleLocation(latitude: attributes?["positionLat"], longitude: attributes?["positionLong"])
        let useVEP: Bool
        if let a = typed?.observedAt, let b = vep?.observedAt { useVEP = b > a }
        else { useVEP = typed == nil }
        guard var position = useVEP ? vep : typed else { return nil }

        let typedHeading = PositionReading(status?["position_heading"])
        let vepHeading = PositionReading(attributes?["position_heading"] ?? attributes?["positionHeading"])
        let preferred = useVEP ? vepHeading : typedHeading
        let other = useVEP ? typedHeading : vepHeading
        let latest = (other?.timestamp ?? .distantPast) > (preferred?.timestamp ?? .distantPast) ? other : preferred ?? other
        if let degrees = latest?.value, (0...360).contains(degrees) {
            position.heading = degrees == 360 ? 0 : degrees
        }
        return position
    }

    static func read(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let s = try decoder.decode(Self.self, from: data)
        guard s.version == 1, s.garage.assignedVehicles != nil || s.garage.fleets != nil else { throw AppError.file }
        return s
    }
    static let empty = Self(version: 1, garage: Garage(assignedVehicles: [], fleets: []), consumptionByVehicle: [:], statusByVehicle: [:])
}

enum AppError: LocalizedError {
    case file, address, formatError, http(Int), identifier

    static func httpDetails(_ code: Int) -> String? {
        switch code {
        case 401: tr("El servicio rechazó las credenciales de acceso.")
        case 403: tr("La cuenta no tiene acceso a este recurso.")
        default: nil
        }
    }

    var errorDescription: String? {
        switch self {
        case .file: tr("El archivo debe ser una instantánea JSON de MyMercedes, versión 1.")
        case .address: tr("La configuración de la conexión no es válida.")
        case .formatError: tr("El servicio devolvió datos con un formato inesperado.")
        case .identifier: tr("El identificador del vehículo no es válido para esta consulta.")
        case let .http(code): Self.httpDetails(code) ?? tr("El servicio respondió con HTTP %@.", code)
        }
    }
}
