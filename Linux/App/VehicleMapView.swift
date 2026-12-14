#if os(Linux)
import CAdwaita
import Foundation

/// The map with the vehicle's last position, like Merche/VehicleMap.swift.
/// TODO: port VehicleMap. Returning nil makes the Summary page show the coordinates instead.
@MainActor
enum VehicleMapView {
    static func widget(vehicle: Vehicle, location: VehicleLocation, silhouette: Data?) -> Widget? { nil }
}
#endif
