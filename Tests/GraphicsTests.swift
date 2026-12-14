import AppKit
import SwiftUI
import XCTest
@testable import Merche

@MainActor
final class GraphicsTests: XCTestCase {
    func testAppNameAndIdentifier() {
        let app = Bundle.main
        XCTAssertEqual(app.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "Merche")
        XCTAssertEqual(app.object(forInfoDictionaryKey: "CFBundleName") as? String, "Merche")
        XCTAssertEqual(app.executableURL?.lastPathComponent, "Merche")
        XCTAssertTrue(NSApp.windows.contains { $0.title == "Merche" })
        XCTAssertEqual(app.bundleIdentifier, "com.merche")
        XCTAssertEqual(Bundle(for: Self.self).bundleIdentifier, "com.merche.pruebas")
        XCTAssertEqual(MercedesKeychain().service, "com.merche.oauth")
    }

    func testStarIconAtAllScales() throws {
        let app = Bundle.main
        XCTAssertEqual(app.object(forInfoDictionaryKey: "CFBundleIconName") as? String, "AppIcon")
        XCTAssertEqual(app.object(forInfoDictionaryKey: "CFBundleIconFile") as? String, "AppIcon")
        let file = try XCTUnwrap(app.url(forResource: "AppIcon", withExtension: "icns"))
        let catalog = try XCTUnwrap(app.image(forResource: "AppIcon"))
        let icns = try XCTUnwrap(NSImage(contentsOf: file))
        let system = NSWorkspace.shared.icon(forFile: app.bundlePath)
        let icons = [("Assets.car", catalog), ("AppIcon.icns", icns), ("macOS", system)]

        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                for (source, image) in icons {
                    let label = "\(source) · \(points) pt at \(scale)×"
                    let variants = image.representations.filter {
                        $0.size == NSSize(width: points, height: points) &&
                        $0.pixelsWide == pixels && $0.pixelsHigh == pixels
                    }
                    XCTAssertFalse(variants.isEmpty, label)
                    for variant in variants {
                        try checkStar(variant, label)
                    }
                }
            }
        }

        // AppKit returns a snapshot of the active icon, usually at the display scale.
        let active = try XCTUnwrap(NSApplication.shared.applicationIconImage)
        XCTAssertFalse(active.representations.isEmpty)
        for variant in active.representations {
            try checkStar(variant, "Icono en ejecución")
        }
    }

    private func checkStar(_ variant: NSImageRep, _ label: String) throws {
        let side = min(variant.pixelsWide, 128)
        let ratio: CGFloat
        switch variant.size.width {
        case 16: ratio = 10.0 / 16
        case 32: ratio = 18.0 / 32
        default: ratio = (46.0 / 72) * (824.0 / 1024)
        }
        let margin = CGFloat(side) * (1 - ratio) / 2
        let pattern = try silhouette(side: side, useAlpha: true) { frameRect in
            NSImage(resource: .mercedesStar).draw(in: frameRect.insetBy(dx: margin, dy: margin))
        }
        let white = try silhouette(side: side) { _ = variant.draw(in: $0) }
        XCTAssertGreaterThan(white[(side / 2) * side + side / 2], 200, label)
        // Compare the white silhouette to the SVG alpha channel, allowing for antialiased edges.
        let error = zip(white, pattern).reduce(0) { $0 + abs($1.0 - $1.1) }
        XCTAssertLessThan(error, pattern.reduce(0, +) / (side <= 32 ? 2 : 4), label)
    }

    private func silhouette(side: Int, useAlpha: Bool = false, draw: (NSRect) -> Void) throws -> [Int] {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: side * 4, bitsPerPixel: 32))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        let frameRect = NSRect(x: 0, y: 0, width: side, height: side)
        NSColor.clear.setFill()
        frameRect.fill(using: .copy)
        draw(frameRect)
        let rgba = try XCTUnwrap(bitmap.bitmapData)
        return stride(from: 0, to: side * side * 4, by: 4).map { i in
            Int(useAlpha ? rgba[i + 3] : min(rgba[i], rgba[i + 1], rgba[i + 2]))
        }
    }

    func testControlAndSignalingIcons() throws {
        for control in CommandDefinition.all {
            let icon = try XCTUnwrap(control.icon, control.id)
            XCTAssertTrue(NSImage(resource: icon).isTemplate, control.id)
        }
        let position = try XCTUnwrap(CommandDefinition.all.first { $0.id == "SIGPOS_START" })
        XCTAssertEqual(position.animations(signaling: "LIGHT_ONLY"), [.lights])
        XCTAssertEqual(position.animations(signaling: "HORN_ONLY"), [.horn])
        XCTAssertEqual(position.animations(signaling: "LIGHT_AND_HORN"), [.lights, .horn])
        XCTAssertEqual(position.animations(signaling: nil), [])
        for animation in CommandAnimation.allCases {
            let sheetImage = NSImage(resource: animation.image)
            XCTAssertEqual(sheetImage.size, CGSize(width: 8 * 112, height: 6 * 112))
        }
    }

    func testBrandAndModelFamily() {
        func family(_ name: String, _ marker: String = "") -> VehicleFamily {
            VehicleFamily(Vehicle(fields: ["carline": .string(name), "brand": .string(marker)]))
        }
        XCTAssertEqual(family("Clase G"), .mercedes)
        XCTAssertEqual(family("GLC 300 AMG Line"), .mercedes)
        XCTAssertEqual(family("EQS 450+ AMG Line"), .eq)
        XCTAssertEqual(family("EQE350+"), .eq)
        XCTAssertEqual(family("Mercedes-AMG EQE 53"), .amg)
        XCTAssertEqual(family("EQS SUV", "Mercedes-Maybach"), .maybach)
        XCTAssertEqual(family("EQUIPAMIENTO"), .mercedes)
    }

    func testCommandAnimationsAdvanceAndLoop() throws {
        for animation in CommandAnimation.allCases {
            func frame(_ fraction: Double) throws -> Data {
                let view = CommandFrame(animation: animation, side: 56, elapsed: fraction * animation.duration)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let result = try XCTUnwrap(renderer.cgImage)
                XCTAssertEqual(result.width, 112)
                return try XCTUnwrap(NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]))
            }
            let firstValue = try frame(0)
            XCTAssertEqual(try frame(1.001), firstValue)
            let samples = try [0.125, 0.25, 0.5, 0.75].map(frame)
            XCTAssertTrue(samples.contains { $0 != firstValue }, String(describing: animation))
        }
    }

    private func measurement(_ key: String, _ value: JSONValue, unitSymbol: String? = nil, status: String = "VALUE_SET",
                             branch: String = "Tipada") -> SignalRow {
        var data: [String: JSONValue] = ["value": value, "status": .string(status)]
        if let unitSymbol { data["unit"] = .string(unitSymbol) }
        return SignalRow(key: key, kind: Schema.catalog[key], branch: branch, value: .map(data))
    }

    func testBatteryRespectsUnitStatusBranchAndLimit() throws {
        let battery = measurement("soc", .decimal(72.5), unitSymbol: "PERCENT")
        let limit = measurement("max_soc", .int(80), unitSymbol: "%")
        let pause = measurement("chargingstatus", .int(2))
        let error = measurement("chargingStatus", .string("CHARGING_ERROR"), branch: "VEP")
        let charge = try XCTUnwrap(VehicleCharge(battery: battery, rows: [error, limit, pause]))
        XCTAssertEqual(charge.percentage, 72.5)
        XCTAssertEqual(charge.limit, 80)
        XCTAssertEqual(charge.status, .pause)
        XCTAssertEqual(charge.detail, "En pausa · Límite 80 %")
        XCTAssertEqual(VehicleCharge(battery: battery, rows: [error])?.status, .error)
        XCTAssertEqual(VehicleCharge(battery: battery, rows: [measurement("chargingactive", .bool(true))])?.status, .charging)
        XCTAssertEqual(VehicleCharge(battery: battery, rows: [measurement("chargingstatus", .int(0))])?.status, .charging)
        XCTAssertEqual(VehicleCharge(battery: battery, rows: [measurement("chargingstatus", .int(0), status: "INVALID")])?.status, .level)
        XCTAssertNil(VehicleCharge(battery: battery, rows: [measurement("max_soc", .int(101), unitSymbol: "%")])?.limit)
        XCTAssertEqual(VehicleCharge(battery: measurement("soc", .int(0), unitSymbol: "%"), rows: [])?.percentage, 0)
        for noLevel in [measurement("soc", .int(101), unitSymbol: "%"), measurement("soc", .int(40), unitSymbol: "km"),
                        measurement("tanklevelpercent", .int(60), unitSymbol: "%"), measurement("soc", .int(50), unitSymbol: "%", status: "INVALID")] {
            XCTAssertNil(VehicleCharge(battery: noLevel, rows: []))
        }
    }

    func testWarningsPreserveTextAndStatus() throws {
        for key in ["warningbrakefluid", "warningbrakeliningwear", "warningcoolantlevellow", "warningwashwater", "warningenginelight"] {
            for active in [true, false] {
                let status = try XCTUnwrap(measurement(key, .bool(active)).displayState)
                XCTAssertEqual(status.text, active ? "Aviso activo" : "Sin aviso")
                guard case .asset = status.icon else { return XCTFail(key) }
            }
        }
        XCTAssertNil(measurement("plugType", .string("UNKNOWN")).pictogram)
        XCTAssertEqual(measurement("plugType", .string("CCS")).pictogram, .ccsConnector)
        XCTAssertEqual(measurement("plugType", .string("TYPE_2")).pictogram, .typeTwoConnector)
    }

    func testElectricOverviewAndActivity() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = GarageStore(directory: folder, defaults: preferences)
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Sample Garage", withExtension: "json"))
        var data = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: file))
        let car = try XCTUnwrap(data.garage.vehicles.first { $0.id == "DEMO-EQE" })
        data.statusByVehicle[car.id]?["chargingstatus"] = measurement("chargingstatus", .int(0)).value
        data.statusByVehicle[car.id]?["max_soc"] = measurement("max_soc", .int(80), unitSymbol: "%").value
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sample = folder.appending(path: "eqe.json")
        try JSONEncoder().encode(data).write(to: sample)
        try store.importSnapshot(sample)
        let summary = Overview(v: car, section: .constant(.summary)).environmentObject(store)
        try takeScreenshot(summary.frame(width: 560, height: 565), "Overview-EQ")
        try takeScreenshot(SignalExplorer(v: car).environmentObject(store).frame(width: 720, height: 520)
            .environment(\.colorScheme, .dark), "Telemetria-EQ")
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "SIGPOS_START" })
        let activity = VehicleControls.Activity(request: UUID(), control: control, animations: [.lights, .horn],
                                              status: .sent, pending: true, transmitted: true)
        var finished = activity
        finished.pending = false
        finished.status = .unconfirmed
        try takeScreenshot(VStack(alignment: .leading) {
            CommandActivity(activity: activity, compact: false)
            CommandActivity(activity: finished, compact: false)
        }.padding().background(.background), "Actividad-pendiente-y-terminada")
    }

    private func takeScreenshot(_ view: some View, _ name: String) throws {
        let panel = NSHostingView(rootView: view)
        panel.frame.size = panel.fittingSize
        panel.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
        panel.cacheDisplay(in: panel.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 1000)
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
