import Foundation

// Store service snapshots separately from imported JSON. Preserve the original
// receipt times across disk writes and app launches.
struct ServiceSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case data = "datos"
        case listedAt = "listado"
        case consumptionDates = "consumos"
        case receipts = "recepciones"
    }

    struct Receipt: Codable {
        private enum CodingKeys: String, CodingKey {
            case fromQuery = "porConsulta"
            case timestamp = "instante"
            case measuredAt = "medicion"
        }

        let fromQuery: Bool
        let timestamp: Date
        let measuredAt: Date?
    }

    var data: Snapshot
    let listedAt: Date
    var consumptionDates: [String: Date] = [:]
    var receipts: [String: [StatusEvent.Branch: Receipt]] = [:]

    func lastReceipt(_ id: String) -> Receipt? {
        receipts[id]?.values.max { $0.timestamp < $1.timestamp }
    }

    // The vehicle list determines additions and removals. The same vehicle
    // may switch between FIN and VIN across responses.
    func updating(_ garage: Garage, at date: Date = Date()) -> Self {
        var updated = Self(data: Snapshot(version: 1, garage: garage, consumptionByVehicle: [:],
                                           statusByVehicle: [:]), listedAt: date)
        for car in garage.vehicles {
            let matches = data.garage.vehicles.filter { previous in
                if let vin = car.vin, let previousVIN = previous.vin { return vin == previousVIN }
                return previous.identifiers.contains(where: car.identifiers.contains)
            }
            guard matches.count == 1, let previousID = matches.first?.id else { continue }
            let id = car.id
            updated.data.consumptionByVehicle[id] = data.consumptionByVehicle[previousID]
            updated.data.statusByVehicle[id] = data.statusByVehicle[previousID]
            if let vep = data.vepByVehicle?[previousID] {
                if updated.data.vepByVehicle == nil { updated.data.vepByVehicle = [:] }
                updated.data.vepByVehicle?[id] = vep
            }
            updated.consumptionDates[id] = consumptionDates[previousID]
            updated.receipts[id] = receipts[previousID]
        }
        return updated
    }
}

// Serialize reads, replacements and deletions. Sign-out waits for pending
// writes so they cannot recreate a deleted file.
struct SnapshotStore {
    private static let queue = DispatchQueue(label: "Merche.snapshots", qos: .utility)
    private let directory: URL

    init(directory: URL) {
        self.directory = directory.appending(path: "Instantaneas")
    }

    private func file(_ account: String) -> URL {
        directory.appending(path: ImageCache.digest(account) + ".json")
    }

    private struct Contents: Codable {
        private enum CodingKeys: String, CodingKey {
            case access = "acceso"
            case snapshot = "copia"
        }

        let access: String
        let snapshot: ServiceSnapshot
    }

    func read(account: String, access: String) throws -> ServiceSnapshot? {
        try Self.queue.sync {
            let url = file(account)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let content = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: url))
            guard content.access == access else { return nil }
            let data = content.snapshot.data
            guard data.version == 1, data.garage.assignedVehicles != nil || data.garage.fleets != nil
            else { throw AppError.file }
            return content.snapshot
        }
    }

    func save(_ snapshot: ServiceSnapshot, account: String, access: String, onFailure: @escaping () -> Void) {
        Self.queue.async {
            do {
                let data = try JSONEncoder().encode(Contents(access: access, snapshot: snapshot))
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try data.write(to: file(account), options: .atomic)
            } catch { onFailure() }
        }
    }

    func delete(account: String) throws {
        try Self.queue.sync {
            let url = file(account)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    static func waitForWrites() { queue.sync {} }
}
