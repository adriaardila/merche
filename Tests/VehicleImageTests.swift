import XCTest
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
@testable import Merche

final class VehicleImageTests: XCTestCase {
    @MainActor func testHeaderDragAndFrameRestoration() async throws {
        let suite = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func start() async throws -> GarageStore {
            let store = GarageStore(directory: directory, defaults: try XCTUnwrap(UserDefaults(suiteName: suite))) { config, log in
                let options = URLSessionConfiguration.ephemeral
                options.protocolClasses = [ImageTransport.self]
                return MercedesService(config, session: URLSession(configuration: options), log: log, imageDirectory: directory)
            }
            try await store.connect(Connection(base: "https://garaje.invalid", consumption: "", events: nil, token: "prueba", country: "es"))
            return store
        }
        let store = try await start()
        store.selected = "H"
        let vehicle = try XCTUnwrap(store.vehicle)
        let seriesData = try await store.showroomViews(for: vehicle.id)
        XCTAssertEqual(seriesData.map(\.degrees), [0, 40, 90])
        let panel = NSHostingView(rootView: ScrollView { VehicleHeader(vehicle: vehicle) }
            .environmentObject(store).frame(width: 720, height: 280))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 280),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = panel
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        func mouse(_ kind: NSEvent.EventType, _ x: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: .init(x: x, y: 140),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        func color() throws -> NSColor {
            let panel = try XCTUnwrap(window.contentView)
            panel.layoutSubtreeIfNeeded()
            let zone = NSRect(x: 350, y: 130, width: 20, height: 20)
            let bitmap = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: zone))
            panel.cacheDisplay(in: zone, to: bitmap)
            return try XCTUnwrap(bitmap.colorAt(x: 5, y: 5)?.usingColorSpace(.deviceRGB))
        }
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertGreaterThan(try color().greenComponent, 0.95)
        try mouse(.leftMouseDown, 350)
        try mouse(.leftMouseUp, 350)
        try await Task.sleep(for: .milliseconds(270))
        XCTAssertNil(window.attachedSheet)
        XCTAssertGreaterThan(try color().greenComponent, 0.95)
        try mouse(.leftMouseDown, 350)
        try mouse(.leftMouseDragged, 450)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertGreaterThan(try color().blueComponent, 0.95)
        XCTAssertNil(store.headerAngle(for: "H"))
        try mouse(.leftMouseDragged, 270)
        try mouse(.leftMouseUp, 270)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertGreaterThan(try color().redComponent, 0.95)
        XCTAssertEqual(store.headerAngle(for: "H"), 0)
        XCTAssertNil(store.headerAngle(for: "A"))
        window.orderOut(nil)
        store.signOut()

        let restoredValue = try await start()
        XCTAssertEqual(restoredValue.selected, "H")
        var first: ShowroomView?
        _ = try await restoredValue.showroomViews(for: "H") { if first == nil { first = $0.first } }
        XCTAssertEqual(first?.degrees, 0)
        XCTAssertEqual(first?.photo.original, seriesData.first?.photo.original)
        XCTAssertFalse(restoredValue.log.calls.contains { $0.operation == .imageDownload })
        let secondPanel = NSHostingView(rootView: VehicleHeader(vehicle: vehicle)
            .environmentObject(restoredValue).frame(width: 720, height: 280))
        window.contentView = secondPanel
        window.orderBack(nil)
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertGreaterThan(try color().redComponent, 0.95)
    }

    @MainActor func testImagesByVehicleAndSession() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GarageStore(directory: directory, defaults: defaults) { config, log in
            let options = URLSessionConfiguration.ephemeral
            options.protocolClasses = [ImageTransport.self]
            return MercedesService(config, session: URLSession(configuration: options), log: log, imageDirectory: directory.appending(path: "Imagenes"))
        }
        let connection = try Connection(base: "https://garaje.invalid", consumption: "https://v3.invalid",
                                        events: nil, token: "prueba", country: "ES")
        try await store.connect(connection)
        let firstValue = try XCTUnwrap(store.vehicle?.id)
        XCTAssertEqual(firstValue, "A")
        await store.loadImage(.exterior, for: firstValue)
        await store.loadImage(.topView, for: firstValue)
        let exterior = try XCTUnwrap(store.images[firstValue]?[.exterior]?.image)
        XCTAssertGreaterThan(exterior.width, exterior.height)
        XCTAssertEqual(store.images[firstValue]?[.exterior]?.id.lastPathComponent, "exterior")
        XCTAssertEqual(store.images[firstValue]?[.topView]?.id.lastPathComponent, "cenital")
        XCTAssertFalse(store.log.calls.contains { $0.request.url?.lastPathComponent == "lateral" })

        let rotation = try await store.showroomViews(for: firstValue)
        XCTAssertEqual(rotation.map(\.degrees), [0, 10, 350])
        XCTAssertTrue(rotation.allSatisfy { !$0.photo.hasTransparency })

        store.selected = "B"
        let second = try XCTUnwrap(store.vehicle?.id)
        await store.loadImage(.exterior, for: second)
        await store.loadImage(.topView, for: second)
        let cover = try XCTUnwrap(store.images[second]?[.exterior])
        XCTAssertEqual(cover.original, ImageTransport.largeOriginal)
        XCTAssertEqual(cover.pixels, CGSize(width: 1920, height: 1440))
        let topView = try XCTUnwrap(store.images[second]?[.topView]?.image)
        XCTAssertGreaterThan(topView.height, topView.width)
        store.selected = "C"
        let third = try XCTUnwrap(store.vehicle?.id)
        await store.loadImage(.exterior, for: third)
        await store.loadImage(.topView, for: third)
        XCTAssertNil(store.images[third])
        store.selected = firstValue
        let count = store.log.calls.count
        await store.loadImage(.exterior, for: firstValue)
        XCTAssertEqual(store.log.calls.count, count)
        await store.refresh()
        XCTAssertTrue(store.images.isEmpty)
        await store.loadImage(.topView, for: second)
        XCTAssertNotNil(store.images[second]?[.topView])
        store.signOut()
        XCTAssertTrue(store.images.isEmpty)
    }
    @MainActor func testSnapshotRestoresCoverAndTopViewOffline() async throws {
        let suite = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            SnapshotStore.waitForWrites()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func open() -> GarageStore {
            GarageStore(directory: directory, defaults: defaults) { config, log in
                let options = URLSessionConfiguration.ephemeral
                options.protocolClasses = [ImageTransport.self]
                return MercedesService(config, session: URLSession(configuration: options), log: log, imageDirectory: directory)
            }
        }
        let cfg = try Connection(base: "https://garaje.invalid", consumption: "https://v3.invalid",
                                 events: nil, token: "prueba", country: "ES")
        let store = open()
        try await store.connect(cfg)
        let views = try await store.showroomViews(for: "H")
        await store.loadImage(.topView, for: "B")
        let layer = try XCTUnwrap(store.images["B"]?[.topView]?.topViewLayers["door_frontleft_open"])
        let offlineMode = try Connection(base: cfg.base.absoluteString, consumption: cfg.consumption.absoluteString,
                                         events: nil, country: cfg.country, sessionID: cfg.sessionID) { throw URLError(.notConnectedToInternet) }
        let restoredValue = open()
        do { try await restoredValue.connect(offlineMode); XCTFail() } catch is URLError {}
        let cover = try await restoredValue.showroomViews(for: "H")
        XCTAssertEqual(cover.first?.degrees, ShowroomView.coverAngle)
        XCTAssertEqual(cover.first?.photo.original, views.first { $0.degrees == ShowroomView.coverAngle }?.photo.original)
        await restoredValue.loadImage(.topView, for: "B")
        XCTAssertEqual(restoredValue.images["B"]?[.topView]?.topViewLayers["door_frontleft_open"]?.frameRect, layer.frameRect)
        XCTAssertTrue(restoredValue.log.calls.isEmpty)
    }

    @MainActor func testCacheAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        func load(_ id: String, scenario: String = "prueba") async throws -> (VehiclePhoto, [Int]) {
            let options = URLSessionConfiguration.ephemeral
            options.urlCache = nil
            options.protocolClasses = [ImageTransport.self]
            let connection = try Connection(base: "https://garaje.invalid", consumption: "https://v3.invalid",
                                            events: nil, token: scenario, country: "ES")
            let log = RequestLog()
            let service = MercedesService(connection, session: URLSession(configuration: options), log: log, imageDirectory: directory)
            defer { service.close() }
            let received = try await service.image(.topView, for: id)
            return (try XCTUnwrap(received), log.calls.filter { $0.operation == .imageDownload }.compactMap(\.httpCode))
        }

        let (first, initial) = try await load("D")
        XCTAssertEqual(initial, [200])
        let (secondItem, unchanged) = try await load("D", scenario: "enlace-renovado")
        XCTAssertNotEqual(first.id, secondItem.id)
        XCTAssertEqual(first.original, secondItem.original)
        XCTAssertTrue(unchanged.isEmpty)
        let (thirdItem, newVersion) = try await load("D", scenario: "revision")
        XCTAssertEqual(newVersion, [200])
        XCTAssertNotEqual(first.original, thirdItem.original)
        let (unlabeled, download) = try await load("A")
        XCTAssertEqual(download, [200])
        let (revalidated, validation) = try await load("A")
        XCTAssertEqual(validation, [304])
        XCTAssertEqual(revalidated.original, unlabeled.original)

        let (withLayers, _) = try await load("B")
        let layer = try XCTUnwrap(withLayers.topViewLayers["door_frontleft_open"])
        XCTAssertEqual(layer.frameRect.minX, -0.4, accuracy: 0.001)
        XCTAssertEqual(layer.frameRect.minY, 6.0 / 32.0, accuracy: 0.001)
        XCTAssertEqual(layer.frameRect.width, 0.6, accuracy: 0.001)
        let (cached, requests) = try await load("B")
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(cached.topViewLayers["door_frontleft_open"]?.frameRect, layer.frameRect)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let zipFile = try XCTUnwrap(files.first { ImageCache.Entry.read($0)?.catalogVersion == "capas-v1" })
        let oldEntry = ImageCache.Entry(original: withLayers.original, catalogVersion: "capas-v1", httpDestination: "")
        try PropertyListEncoder().encode(oldEntry).write(to: zipFile)
        let (migrated, newDownload) = try await load("B")
        XCTAssertEqual(newDownload, [200])
        XCTAssertEqual(migrated.topViewLayers["door_frontleft_open"]?.frameRect, layer.frameRect)

        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try Data([0]).write(to: file)
        }
        let (repaired, recovery) = try await load("A")
        XCTAssertEqual(recovery, [200])
        XCTAssertEqual(repaired.original, unlabeled.original)
    }

}

private final class ImageTransport: URLProtocol {
    static let largeOriginal = image(width: 1920, height: 1440, color: .black)

    static func image(width: Int = 64, height: Int = 36, color: CGColor) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = NSMutableData()
        let output = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(output))
        return bytes as Data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        if url.host == "imagenes.invalid" {
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "X-SessionId"))
        } else if url.path != "/v2/vehicle/D/topviewimage" {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer prueba")
        }
        let data: Data
        var status = 200
        var headers: [String: String] = [:]
        switch (url.host, url.path) {
        case ("garaje.invalid", "/v2/vehicles"):
            data = Data(#"{"assignedVehicles":[{"vin":"A"},{"fin":"B"},{"vin":"C"},{"vin":"H"}]}"#.utf8)
        case ("garaje.invalid", "/v1/vehicle/H/images"):
            data = Data(#"""
            [
                {"imageKey":"BE090-A27","url":"https://imagenes.invalid/azul","eTag":"v1"},
                {"imageKey":"BE000-A27","url":"https://imagenes.invalid/rojo","eTag":"v1"},
                {"imageKey":"BE040-A27","url":"https://imagenes.invalid/verde","eTag":"v1"}
            ]
            """#.utf8)
        case ("imagenes.invalid", "/rojo"): data = Self.image(color: CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        case ("imagenes.invalid", "/verde"): data = Self.image(color: CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        case ("imagenes.invalid", "/azul"): data = Self.image(color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        case ("garaje.invalid", "/v2/vehicles/A/images/exterior"):
            let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let degrees = parameters.filter { $0.name == "degrees" }.compactMap { $0.value }
            XCTAssertEqual(degrees, ["40", "310"])
            data = Data(#"""
            [
                {"url":"https://imagenes.invalid/invalida","alternativeUrl":"https://imagenes.invalid/exterior"},
                {"url":"https://imagenes.invalid/invalida"},
                {"url":"https://imagenes.invalid/lateral","alternativeUrl":"https://imagenes.invalid/innecesaria"},
                {"url":"https://imagenes.invalid/lateral"}
            ]
            """#.utf8)
        case ("garaje.invalid", "/v2/vehicles/C/images/exterior"):
            data = Data("[]".utf8)
        case ("garaje.invalid", "/v1/vehicle/A/images") where url.query?.contains("BE350-A27") == true:
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let keys = query?.first { $0.name == "imageKeys" }?.value
            XCTAssertEqual(keys, (0..<36).map { String(format: "BE%03d-A27", $0 * 10) }.joined(separator: ","))
            data = Data(#"""
            [
                {"imageKey":"BE350-A27","url":"https://imagenes.invalid/maxima"},
                {"imageKey":"BE010-A27","url":"https://imagenes.invalid/invalida"},
                {"imageKey":"BE010-A27","url":"https://imagenes.invalid/intermedia"},
                {"imageKey":"BE180-A27","url":"https://imagenes.invalid/lateral"},
                {"imageKey":"BE040-A27","url":"https://imagenes.invalid/recorte"},
                {"imageKey":"BE000-A27","url":"https://imagenes.invalid/exterior"},
                {"imageKey":"BE310-A27","url":"https://imagenes.invalid/exterior"}
            ]
            """#.utf8)
        case ("imagenes.invalid", "/intermedia"):
            data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFwAAAADklEQVR4nGP4z8DAAMQACf4B/4PiLjgAAAAASUVORK5CYII=")!
        case ("imagenes.invalid", "/recorte"):
            data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        case ("garaje.invalid", "/v1/vehicle/A/images"), ("garaje.invalid", "/v1/vehicle/C/images"):
            status = 410
            data = Data()
        case ("garaje.invalid", "/v1/vehicle/B/images"):
            let keys = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "imageKeys" }?.value ?? ""
            XCTAssertEqual(keys, "BE040-A27,BE040-A40,BE040-P27,BE310-A27,BE310-A40,BE310-P27")
            data = Data(#"""
            [
                {"imageKey":"BE310-A27","url":"https://imagenes.invalid/innecesaria"},
                {"imageKey":"BE040-P27","url":"https://imagenes.invalid/innecesaria"},
                {"imageKey":"BE040-A27","url":"https://imagenes.invalid/maxima"}
            ]
            """#.utf8)
        case ("imagenes.invalid", "/maxima"):
            data = Self.largeOriginal
        case ("v3.invalid", "/v2/vehicle/C/topviewimage"):
            status = 404
            data = Data()
        case ("v3.invalid", "/v2/vehicle/B/topviewimage"):
            data = Data(#"{"url":"https://imagenes.invalid/cenital.zip","eTag":"capas-v1"}"#.utf8)
        case ("v3.invalid", "/v2/vehicle/D/topviewimage"):
            let token = request.value(forHTTPHeaderField: "Authorization")
            let label = token == "Bearer revision" ? "v2" : "v1"
            let resource = token == "Bearer prueba" ? "exterior" : "cenital"
            data = Data(#"{"url":"https://imagenes.invalid/\#(resource)","eTag":"\#(label)"}"#.utf8)
        case ("v3.invalid", "/v2/vehicle/A/topviewimage"):
            data = Data(#"{"url":"https://imagenes.invalid/cenital"}"#.utf8)
        case ("imagenes.invalid", "/invalida"):
            data = Data("No disponible".utf8)
        case ("imagenes.invalid", "/exterior"), ("imagenes.invalid", "/lateral"):
            data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGP4z8AARAAI/gH/xp559wAAAABJRU5ErkJggg==")!
        case ("imagenes.invalid", "/cenital.zip"):
            data = Data(base64Encoded: "UEsDBBQAAAAIALROjF0MjIyuYAAAAGMAAAAjAAAAdmlld3MvbW9kZWxfZG9vcl9mcm9udGxlZnRfb3Blbi5wbmfrDPBz5+WS4mJgYOD19HAJAtIiQKzBwQYk/xneug2ktDxdHEMq5iQnSLAuThAR4GRJb/t3vM2dV8Z0wjy2vqZAAy63gxoSrMpMDAzz38YvvG3ufheoi8HT1c9lnVNCEwBQSwMEFAAAAAgAtE6MXV1ISKVaAAAAZwAAABMAAAB2aWV3cy9tb2RlbF9jYXIucG5n6wzwc+flkuJiYGDg9fRwCQLSIkCswcEGJP8Z3roNpPQ8XRxDKuYkJ0iwmjA2GTv/F25255UxLbhyIJAZmSHJ1sc0iYFhsnnt/DcaV3YDdTJ4uvq5rHNKaAIAUEsBAhQDFAAAAAgAtE6MXQyMjK5gAAAAYwAAACMAAAAAAAAAAAAAAIABAAAAAHZpZXdzL21vZGVsX2Rvb3JfZnJvbnRsZWZ0X29wZW4ucG5nUEsBAhQDFAAAAAgAtE6MXV1ISKVaAAAAZwAAABMAAAAAAAAAAAAAAIABoQAAAHZpZXdzL21vZGVsX2Nhci5wbmdQSwUGAAAAAAIAAgCSAAAALAEAAAAA")!
        case ("imagenes.invalid", "/cenital"):
            headers = ["ETag": #""foto""#, "Last-Modified": "Mon, 07 Dec 2026 10:00:00 GMT"]
            if request.value(forHTTPHeaderField: "If-None-Match") == headers["ETag"] {
                XCTAssertEqual(request.value(forHTTPHeaderField: "If-Modified-Since"), headers["Last-Modified"])
                status = 304
                data = Data()
            } else {
                data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFwAAAADklEQVR4nGP4z8DAAMQACf4B/4PiLjgAAAAASUVORK5CYII=")!
            }
        default:
            XCTFail("Unexpected path \(url)")
            status = 404
            data = Data()
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
