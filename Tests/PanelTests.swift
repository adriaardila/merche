import AppKit
import MapKit
import SwiftUI
import XCTest
@testable import Merche

@MainActor
final class PanelTests: XCTestCase {
    func testMarkerWithoutPhotoKeepsStarUpright() throws {
        let marker = VehicleAnnotationView(annotation: MKPointAnnotation(), reuseIdentifier: nil)
        marker.update(silhouette: nil, dimensions: .generic, pointsPerMeter: 10, heading: nil, name: "Muestra")
        let star = try XCTUnwrap(marker.image)
        XCTAssertEqual(star.size, CGSize(width: 28, height: 28))
        let capture = XCTAttachment(image: star)
        capture.name = "Map-without-photo"
        capture.lifetime = .keepAlways
        add(capture)
        marker.update(silhouette: nil, dimensions: .generic, pointsPerMeter: 15, heading: 90, name: "Muestra")
        XCTAssertTrue(marker.image === star)
        XCTAssertEqual(marker.toolTip, "Muestra · Rumbo 90°")
        marker.update(silhouette: nil, dimensions: .generic, pointsPerMeter: 1, heading: 90, name: "Muestra")
        XCTAssertEqual(marker.image?.size, CGSize(width: 14, height: 14))
    }

    func testSilhouetteFrontPointsEastAndWest() throws {
        let photo = NSImage(size: .init(width: 80, height: 100), flipped: false) { _ in
            NSColor.blue.setFill()
            NSRect(x: 10, y: 8, width: 20, height: 45).fill()
            NSColor.red.setFill()
            NSRect(x: 10, y: 53, width: 20, height: 15).fill()
            return true
        }
        let image = try XCTUnwrap(photo.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let silhouette = try XCTUnwrap(TopViewSilhouette.trim(image))
        XCTAssertEqual(silhouette.width * 3, silhouette.height)
        let marker = VehicleAnnotationView(annotation: MKPointAnnotation(), reuseIdentifier: nil)
        for heading in [90.0, 270.0] {
            marker.update(silhouette: silhouette, dimensions: .init(length: 6, width: 2), pointsPerMeter: 10,
                          heading: heading, name: "Muestra")
            let rendered = try XCTUnwrap(marker.image)
            XCTAssertEqual(rendered.size.width, 60, accuracy: 0.01)
            XCTAssertEqual(rendered.size.height, 20, accuracy: 0.01)
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(rendered.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            let front = heading == 90 ? 7 * bitmap.pixelsWide / 8 : bitmap.pixelsWide / 8
            let color = try XCTUnwrap(bitmap.colorAt(x: front, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(color.redComponent, 0.9)
            XCTAssertGreaterThan(color.alphaComponent, 0.9)
        }
    }

    func testHeaderDragUsesCompleteFrames() {
        func rotate(_ start: Int, _ distance: CGFloat, _ degrees: [Int] = ShowroomView.angles) -> Int? {
            ShowroomView.angle(from: start, offset: distance, width: 720, availableAngles: degrees)
        }
        XCTAssertEqual(rotate(40, 0), 40)
        XCTAssertEqual(rotate(40, -8), 40)
        XCTAssertEqual(rotate(40, -12), 30)
        XCTAssertEqual(rotate(40, 12), 50)
        XCTAssertEqual(rotate(350, 20), 0)
        XCTAssertEqual(rotate(0, -20), 350)
        XCTAssertEqual(rotate(310, 1440), 310)
        XCTAssertEqual(rotate(40, 90, [0, 40, 90, 350]), 90)
        XCTAssertEqual(rotate(40, -120, [40]), 40)
        XCTAssertNil(rotate(40, -120, []))
        XCTAssertNil(ShowroomView.angle(from: 40, offset: 12, width: 0, availableAngles: [40, 90]))
    }

    func testIndependentVehicleAnglesIncludingFrontView() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let firstValue = GarageStore(defaults: defaults)
        XCTAssertNil(firstValue.headerAngle(for: "A"))
        firstValue.saveAngle(0, for: "A")
        firstValue.saveAngle(350, for: "B")
        firstValue.saveAngle(361, for: "B")
        let restoredValue = GarageStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restoredValue.headerAngle(for: "A"), 0)
        XCTAssertEqual(restoredValue.headerAngle(for: "B"), 350)
        XCTAssertNil(restoredValue.headerAngle(for: "C"))
    }

    private func click(in panel: NSView, x: CGFloat, y: CGFloat = 58) throws {
        let window = try XCTUnwrap(panel.window)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let point = panel.convert(event.locationInWindow, from: nil)
            let target = try XCTUnwrap(panel.hitTest(point))
            if kind == .leftMouseDown { target.mouseDown(with: event) }
            else { target.mouseUp(with: event) }
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }

    func testAccountDetails() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { SnapshotStore.waitForWrites(); try? FileManager.default.removeItem(at: directory) }
        let store = GarageStore(directory: directory, defaults: defaults) { cfg, log in
            MercedesService(cfg, session: MockProfile.session(), log: log)
        }
        let cfg = try Connection(base: "https://garaje.invalid", consumption: "", events: nil, token: "uno", country: "ES")
        try await store.connect(cfg)
        let account = try XCTUnwrap(store.accounts.first)
        var data = AccountInfo()
        await store.fetchDetails(account) { data.receive($0) }
        data.photo = nil
        data.session = SessionData(expiresAt: Date(), refreshable: true, permissions: "openid offline_access",
                                   subject: "persona-1", identity: [:])
        let summary = HistorySummary(signals: 35, readings: 750, first: Date().addingTimeInterval(-3600), last: Date())
        data.agreements = [
            AccountAgreement("Condiciones de uso de los servicios digitales para vehículos conectados",
                             "Aceptado · v2 · 2 dic 2026, 12:45:00", href: "https://documentos.example.invalid/condiciones.pdf"),
            AccountAgreement("Comunicaciones comerciales", "Rechazado · v1"),
            AccountAgreement("Información de privacidad", "Sin revisar · v3", href: "https://documentos.example.invalid/privacidad"),
            AccountAgreement("Servicios de navegación", "Aceptado · v5", href: "https://documentos.example.invalid/navegacion"),
            AccountAgreement("Preferencias de comunicación", "Pendiente", href: "https://documentos.example.invalid/preferencias")
        ]
        XCTAssertEqual(AccountCard.Category.allCases, [.profile, .garage, .session, .agreements])
        for category in AccountCard.Category.allCases {
            let card = AccountCard(account: account, data: data, saved: true, telemetryHistory: ["COMPARTIDO": summary],
                                   update: {}, category: category)
            try await takeScreenshot(card.background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, category == .session ? .dark : .light),
                name: "Account-" + category.rawValue, width: 446, height: 498)
        }
        data.failures[.agreements] = "Mercedes me ha devuelto información incompleta."
        let partial = AccountCard(account: account, data: data, saved: true, telemetryHistory: nil,
                                  update: {}, category: .agreements)
        try await takeScreenshot(partial.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark),
                                 name: "Account-partial-agreements", width: 446, height: 498)
        let basic = SessionData(expiresAt: nil, refreshable: false, permissions: "openid", subject: nil, identity: [:])
        let noContact = AccountCard(account: account, data: AccountInfo(session: basic), saved: true,
                                    telemetryHistory: nil, update: {})
        try await takeScreenshot(noContact.background(Color(nsColor: .windowBackgroundColor)),
                                 name: "Account-without-contact", width: 446, height: 498)
    }

    private final class DetailsObserver: NSObject {
        var details: NSPopover?
        @objc func isPresented(_ warning: Notification) { details = warning.object as? NSPopover }

        @MainActor func waitFor() async throws -> NSPopover {
            let limit = ContinuousClock.now + .seconds(2)
            while details == nil && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            return try XCTUnwrap(details)
        }
    }

    func testVehicleDetailsFromHeader() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GarageStore(defaults: defaults)
        let observer = DetailsObserver()
        let center = NotificationCenter.default
        center.addObserver(observer, selector: #selector(DetailsObserver.isPresented(_:)), name: NSPopover.didShowNotification, object: nil)
        defer { center.removeObserver(observer) }
        let car = Vehicle(fields: ["carline": .string("Clase G"), "vin": .string("DEMO-G"),
                                   "licensePlate": .string("G · DEMO"), "isOwner": .bool(true)])
        let full = car.merging(with: Vehicle(fields: [
            "fin": .string("FIN-DEMO-G"), "salesRelatedInformation": .map([
                "line": .map(["description": .string("AMG Line"), "code": .string("P31")]),
                "paint": .map(["description": .string("Azul espectral metalizado")]),
                "upholstery": .map(["description": .string("Cuero napa negro con costuras en gris")])
            ]),
            "vehicleConnectivity": .string("BUILTIN"), "authorizationType": .string("USER"),
            "userManual": .map(["pdfUrl": .string("https://manual.invalid/guia.pdf")]),
            "equipamiento": .array((1...20).map { .string("Opción de muestra \($0)") })
        ]))
        func expand(_ vehicle: Vehicle, width: CGFloat, section: AppSection) async throws -> CGFloat {
            observer.details = nil
            let bar = VehicleSidebar(vehicle: vehicle, section: .constant(section))
                .environmentObject(store).frame(width: width)
                .background(Color(nsColor: .windowBackgroundColor))
            let panel = NSHostingView(rootView: bar)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: panel.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = panel
            window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
            window.orderBack(nil)
            defer {
                observer.details?.animates = false
                observer.details?.close()
                window.orderOut(nil)
            }
            window.displayIfNeeded()
            try attach(panel, name: "Header-" + section.rawValue)
            // The info button sits to the right of the "Clase G" label.
            try clickControl(in: panel, point: NSPoint(x: 139, y: panel.bounds.height - 30))
            let details = try await observer.waitFor()
            XCTAssertTrue(details.isShown)
            let root = try XCTUnwrap(details.contentViewController?.view)
            try attach(root, name: "Vehicle-details-" + section.rawValue)
            let height = root.bounds.height
            let lockState = NSPoint(x: root.bounds.width - 28, y: root.isFlipped ? 24 : height - 24)
            details.animates = false
            try clickControl(in: root, point: root.convert(lockState, to: nil))
            XCTAssertFalse(details.isShown)
            return height
        }
        let brief = try await expand(car, width: 900, section: .summary)
        let controls = try await expand(car, width: 640, section: .controls)
        let longText = try await expand(full, width: 540, section: .status)
        XCTAssertEqual(brief, controls, accuracy: 1)
        XCTAssertGreaterThan(longText, brief)
        XCTAssertLessThan(longText, 460)
    }

    func testAccountDetailsStayOpenOnAgreements() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { SnapshotStore.waitForWrites(); try? FileManager.default.removeItem(at: directory) }
        let store = GarageStore(directory: directory, defaults: defaults) { cfg, log in
            MercedesService(cfg, session: MockProfile.session(), log: log)
        }
        try await store.connect(Connection(base: "https://garaje.invalid", consumption: "", events: nil, token: "uno", country: "ES"))
        let account = try XCTUnwrap(store.accounts.first)
        var data = AccountInfo()
        let documents = ["https://documentos.example.invalid/condiciones", "https://documentos.example.invalid/privacidad"]
        data.agreements = [
            AccountAgreement("Condiciones", "Aceptado", href: documents[0]),
            AccountAgreement("Privacidad", "Sin revisar", href: documents[1])
        ]
        var destinations: [URL] = []

        let observer = DetailsObserver()
        let center = NotificationCenter.default
        center.addObserver(observer, selector: #selector(DetailsObserver.isPresented(_:)), name: NSPopover.didShowNotification, object: nil)
        defer { center.removeObserver(observer) }
        let view = Color.clear.frame(width: 50, height: 50).popover(isPresented: .constant(true), arrowEdge: .trailing) {
            AccountCard(account: account, data: data, saved: true, telemetryHistory: nil, update: {})
                .environment(\.openURL, OpenURLAction { url in
                    destinations.append(url)
                    return .handled
                })
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderBack(nil)
        defer {
            observer.details?.animates = false
            observer.details?.close()
            window.orderOut(nil)
            window.contentViewController = nil
        }
        let details = try await observer.waitFor()
        let root = try XCTUnwrap(details.contentViewController?.view)
        func selector(_ view: NSView) -> NSSegmentedControl? {
            if let control = view as? NSSegmentedControl { return control }
            for child in view.subviews {
                if let control = selector(child) { return control }
            }
            return nil
        }
        let tabs = try XCTUnwrap(selector(root))
        func selectVehicle(_ category: AccountCard.Category, behavior: NSPopover.Behavior) async throws {
            let index = try XCTUnwrap(AccountCard.Category.allCases.firstIndex(of: category))
            tabs.selectedSegment = index
            tabs.sendAction(tabs.action, to: tabs.target)
            let limit = ContinuousClock.now + .seconds(2)
            while details.behavior != behavior && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(details.behavior, behavior)
        }
        XCTAssertEqual(details.behavior, .transient)
        try await selectVehicle(.agreements, behavior: .applicationDefined)
        root.layoutSubtreeIfNeeded()
        for y in [203, 255] {
            let title = root.convert(NSPoint(x: 48, y: y), to: nil)
            try clickControl(in: root, point: title)
            XCTAssertTrue(details.isShown)
            XCTAssertTrue(details.contentViewController?.view === root)
            XCTAssertEqual(details.behavior, .applicationDefined)
        }
        XCTAssertEqual(destinations.map(\.absoluteString), documents)
        try await selectVehicle(.profile, behavior: .transient)
    }

    func testTitleOpensOnlySelectedAgreementLink() async throws {
        let href = "https://documentos.example.invalid/condiciones.pdf?v=2#texto"
        let agreement = AccountAgreement("Condiciones", "Aceptado", href: href)
        var destinations: [URL] = []
        let view = AgreementRow(agreement: agreement).frame(width: 350)
            .environment(\.openURL, OpenURLAction { destination in
                destinations.append(destination)
                return .handled
            })
        try await takeScreenshot(view, name: "Agreement-link", width: 350, height: 60) { panel in
            XCTAssertTrue(destinations.isEmpty)
            try self.clickControl(in: panel, point: NSPoint(x: 28, y: 40))
        }
        XCTAssertEqual(destinations.map(\.absoluteString), [href])
    }

    private func clickControl(in panel: NSView, point: NSPoint) throws {
        let windowNumber = try XCTUnwrap(panel.window).windowNumber
        func event(_ kind: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let press = try event(.leftMouseDown)
        let end = try event(.leftMouseUp)
        let local = panel.superview?.convert(press.locationInWindow, from: nil) ?? press.locationInWindow
        let target = try XCTUnwrap(panel.hitTest(local))
        // AppKit may consume the second event while processing the first.
        NSApp.postEvent(end, atStart: true)
        target.mouseDown(with: press)
        if let pending = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
            target.mouseUp(with: pending)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    func testAboutPanelCredits() throws {
        let contact = "Luis Medel <luis@luismedel.com>"
        let english = AboutPanel.credits(in: .en).string
        XCTAssertTrue(english.hasPrefix("macOS version: " + contact + "\n"))
        XCTAssertTrue(english.contains("unofficial client for Mercedes me"))
        for language in Language.allCases {
            let credits = AboutPanel.credits(in: language)
            XCTAssertTrue(credits.string.contains(contact), language.rawValue)
            XCTAssertTrue(credits.string.contains("Mercedes-Benz"), language.rawValue)
            let email = try XCTUnwrap(credits.string.range(of: "luis@luismedel.com"))
            let range = NSRange(email, in: credits.string)
            var linkedRange = NSRange()
            let link = try XCTUnwrap(credits.attribute(.link, at: range.location, effectiveRange: &linkedRange) as? String)
            XCTAssertEqual(link, "mailto:luis@luismedel.com")
            XCTAssertEqual(linkedRange, range)
        }
    }

    func testHeaderAndFileCommands() throws {
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let file = try XCTUnwrap(menu.items.compactMap(\.submenu).first { $0.item(withTitle: "Importar instantánea…") != nil })
        XCTAssertEqual(file.item(withTitle: "Importar instantánea…")?.keyEquivalent, "o")
        XCTAssertNotNil(file.item(withTitle: "Histórico local de telemetría…"))

        let bar = try XCTUnwrap(NSApp.windows.first { $0.title == "Merche" }?.toolbar)
        let debug = ProcessInfo.processInfo.environment["MERCHE_DEBUG"] != nil || UserDefaults.standard.bool(forKey: DebugMode.key)
        XCTAssertFalse(bar.items.contains { $0.label == "Fuente de datos" })
        XCTAssertEqual(bar.items.contains { $0.label == "Llamadas de red" }, debug)
    }

    func testDebugModeFromAdvancedSettings() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GarageStore(defaults: defaults)
        var opened = 0
        let reading = InspectableReading { opened += 1 } content: {
            Text("50 %").frame(width: 100, height: 50).contentShape(Rectangle())
        }.modifier(DebugMode()).defaultAppStorage(defaults)
        let panel = NSHostingView(rootView: reading)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 50),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = panel
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        panel.layoutSubtreeIfNeeded()

        let settings = SettingsView(tab: .constant(.advanced)).environmentObject(store)
            .environmentObject(MercedesSignIn(keychain: MercedesKeychain(service: suite))).defaultAppStorage(defaults)
        try await takeScreenshot(settings, name: "Debug-mode", width: 590, height: 500) { view in
            @MainActor func findSwitch(_ view: NSView) -> NSSwitch? {
                if let control = view as? NSSwitch { return control }
                return view.subviews.lazy.compactMap(findSwitch).first
            }
            let control = try XCTUnwrap(findSwitch(view))
            let forced = ProcessInfo.processInfo.environment["MERCHE_DEBUG"] != nil
            XCTAssertEqual(control.isEnabled, !forced)
            XCTAssertEqual(control.state, forced ? .on : .off)
            try self.click(in: panel, x: 50, y: 25)
            XCTAssertEqual(opened, forced ? 1 : 0)
            XCTAssertNil(defaults.object(forKey: DebugMode.key))
            guard !forced else { return }

            let frame = control.convert(control.bounds, to: nil)
            let point = NSPoint(x: frame.midX, y: frame.midY)
            try self.clickControl(in: view, point: point)
            XCTAssertTrue(try XCTUnwrap(UserDefaults(suiteName: suite)).bool(forKey: DebugMode.key))
            try self.click(in: panel, x: 50, y: 25)
            XCTAssertEqual(opened, 1)
            try self.clickControl(in: view, point: point)
            XCTAssertFalse(defaults.bool(forKey: DebugMode.key))
            try self.click(in: panel, x: 50, y: 25)
            XCTAssertEqual(opened, 1)
        }
    }

    func testViewsWithoutAccount() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = GarageStore(directory: directory, defaults: defaults)
        let access = MercedesSignIn(keychain: MercedesKeychain(service: suite))
        let primary = MainView(tab: .constant(.accounts)).environmentObject(store).environmentObject(access)
        let accounts = AccountSettings().environmentObject(store).environmentObject(access)
        try await takeScreenshot(primary.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)),
                                 name: "Initial-garage", width: 920, height: 610)
        try await takeScreenshot(accounts.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)),
                                 name: "Settings-without-accounts", width: 590, height: 420)
        XCTAssertEqual(store.source, .empty)
        XCTAssertTrue(store.accounts.isEmpty)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let empty = directory.appending(path: "Vacio.json")
        try JSONEncoder().encode(Snapshot.empty).write(to: empty)
        try store.importSnapshot(empty)
        try await takeScreenshot(primary.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)),
                                 name: "Empty-garage", width: 920, height: 610)
        try store.importSnapshot(try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Sample Garage", withExtension: "json")))
        store.selected = nil
        try await takeScreenshot(primary.defaultAppStorage(defaults).background(Color(nsColor: .windowBackgroundColor)),
                                 name: "Garage-without-selection", width: 920, height: 610)
    }

    func testCenteredMessagesInEmptyWindows() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = GarageStore(directory: directory, defaults: defaults)
        let access = MercedesSignIn(keychain: MercedesKeychain(service: suite))

        func recheck(_ view: some View, _ name: String, _ width: CGFloat, _ height: CGFloat, theme: ColorScheme = .light) async throws {
            let content = view.environmentObject(store).environmentObject(access).defaultAppStorage(defaults)
                .frame(width: width, height: height).background(.background).environment(\.colorScheme, theme)
            let panel = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: width, height: height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = panel
            window.orderBack(nil)
            defer {
                window.orderOut(nil)
                window.contentView = nil
            }
            // The history view queries the local database before displaying the message.
            try await Task.sleep(for: .milliseconds(120))
            window.displayIfNeeded()
            let image = try attach(panel, name: name)
            let w = image.pixelsWide, h = image.pixelsHigh
            // Exclude the header and footer to measure just the message.
            let background = try XCTUnwrap(image.colorAt(x: 0, y: h / 2)?.usingColorSpace(.deviceRGB)).redComponent
            let columns = stride(from: 0, to: w, by: 2).filter { x in
                stride(from: 2 * h / 5, to: 7 * h / 10, by: 4).contains { y in
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return abs(color.redComponent - background) > 0.15
                }
            }
            let start = try XCTUnwrap(columns.first, name)
            let end = try XCTUnwrap(columns.last, name)
            XCTAssertGreaterThan(end - start, w / 6, name)
            XCTAssertEqual(CGFloat(start + end) / 2, CGFloat(w) / 2, accuracy: 5, name)
        }

        try await recheck(AccountSettings(), "Cuentas-vacias", 590, 420)
        try await recheck(RequestHistory(log: store.log), "Red-vacia", 660, 360)
        try await recheck(TelemetryArchive(initialVehicle: nil), "Historico-vacio", 760, 580)
        try await recheck(TelemetryArchive(initialVehicle: nil), "Historico-estrecho", 620, 450, theme: .dark)
        let car = Vehicle(fields: ["vin": .string("DEMO")])
        let center = VehicleControls()
        center.selectVehicle(car.id)
        center.connect { _ in CommandCapabilities(commands: []) }
        await center.load(car.id)
        try await recheck(ControlsPanel(v: car, center: center), "Mandos-vacios", 780, 500)
    }

    func testLanguageInSettingsAndCommands() async throws {
        let preferences = LanguagePreferences.shared
        let initial = preferences.system
        defer { preferences.updateSystemLanguage([initial.rawValue]) }
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let appMenu = try XCTUnwrap(menu.items.first?.submenu)
        let file = try XCTUnwrap(menu.items.compactMap(\.submenu).first {
            $0.item(withTitle: tr("Importar instantánea…")) != nil
        })
        let unknown = SignalRow(key: "future_key", kind: nil, branch: "Tipada", value: .string("Verde"))
        let distances = ["distance_start", "distance_reset"].map {
            SignalRow(key: $0, kind: nil, branch: "Tipada", value: .map(["value": .int(1), "unit": .string("km")]))
        }
        let comparison = try XCTUnwrap(SignalComparison.create(distances).first)
        let selection = comparison.id
        for language in Language.allCases {
            preferences.updateSystemLanguage([language.rawValue])
            try await Task.sleep(for: .milliseconds(100))
            // AppKit requests menu contents immediately before displaying the menu.
            appMenu.delegate?.menuNeedsUpdate?(appMenu)
            XCTAssertNotNil(appMenu.item(withTitle: language.text("Acerca de Merche")))
            file.delegate?.menuNeedsUpdate?(file)
            XCTAssertEqual(file.item(withTitle: language.text("Importar instantánea…"))?.keyEquivalent, "o")
            XCTAssertEqual(tr("Resumen"), language.text("Resumen"))
            XCTAssertEqual(unknown.id, "Tipada/future_key")
            XCTAssertEqual(unknown.summary, "Verde")
            XCTAssertNil(unknown.branchSuffix)
            XCTAssertEqual(unknown.titleWithBranch, unknown.title)
            let battery = language.text("Batería")
            let vep = SignalRow(key: "soc", kind: nil, branch: "VEP", value: nil)
            XCTAssertEqual(vep.titleWithBranch, battery + " · VEP")
            XCTAssertEqual(HistorySignal(id: 1, key: "soc", branch: "Tipada", unitSymbol: "%").label, battery + " · %")
            XCTAssertEqual(HistorySignal(id: 2, key: "soc", branch: "Tipada", unitSymbol: "").label, battery)
            XCTAssertEqual(HistorySignal(id: 3, key: "soc", branch: "VEP", unitSymbol: "%").label, battery + " · VEP · %")
            XCTAssertEqual(SignalComparison.create(distances).first?.id, selection)
            XCTAssertEqual(comparison.title, language.text("Distancias de viaje"))
            XCTAssertEqual(Signal.battery.name, language.text("Batería"))
            XCTAssertEqual(SignalNames.title("chargingpower"), language.text("Potencia de carga"))
            XCTAssertEqual(formattedNumber(1.5), language == .en ? "1.5" : "1,5")
            let view = GeneralSettings().environment(\.locale, Language.current.locale)
                .background(Color(nsColor: .windowBackgroundColor))
            try await takeScreenshot(view, name: "General-" + language.rawValue, width: 590, height: 360)
        }
    }

    func testSettingsWithTwoAccounts() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { SnapshotStore.waitForWrites(); try? FileManager.default.removeItem(at: directory) }
        let store = GarageStore(directory: directory, defaults: defaults) { cfg, log in
            MercedesService(cfg, session: AccountTransport.session(), log: log)
        }
        let access = MercedesSignIn(keychain: MercedesKeychain(service: suite))
        for account in ["uno", "dos"] {
            let cfg = try Connection(base: "https://garaje.invalid", consumption: "", events: nil, token: account, country: "ES")
            try await store.connect(cfg, account: account)
        }
        store.renameAccount("uno", name: "Personal")
        store.renameAccount("dos", name: "Trabajo")
        let views: [(String, AnyView)] = [
            ("General", AnyView(GeneralSettings())),
            ("Cuentas", AnyView(AccountSettings())),
            ("Avanzado", AnyView(AdvancedSettings(defaults: defaults)))
        ]
        for (name, view) in views {
            try await takeScreenshot(view.environmentObject(store).environmentObject(access).defaultAppStorage(defaults)
                .background(Color(nsColor: .windowBackgroundColor)),
                name: "Settings-" + name, width: 590, height: name == "Avanzado" ? 500 : 420)
        }
        store.selected = "COMUN"
        let primary = MainView(tab: .constant(.accounts))
            .environmentObject(store).environmentObject(access).defaultAppStorage(defaults)
        try await takeScreenshot(primary.background(Color(nsColor: .windowBackgroundColor)), name: "Multiple-accounts", width: 1000, height: 650)

        let shared = try XCTUnwrap(store.vehicle).merging(with: Vehicle(fields: [
            "carline": .string("295"), "salesRelatedInformation": .map([
                "baumuster": .map(["baumuster": .string("295.010"), "baumusterDescription": .string("EQE 350 4MATIC")]),
                "line": .map(["description": .string("AMG Line")]),
                "paint": .map(["description": .string("Azul espectral metalizado")]),
                "upholstery": .map(["description": .string("Cuero napa negro con costuras en gris")])
            ])
        ]))
        let bar = VehicleSidebar(vehicle: shared, section: .constant(.summary)).environmentObject(store)
        func captureBar(_ name: String, width: CGFloat, theme: ColorScheme) async throws -> CGFloat {
            let view = bar.frame(width: width)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, theme)
            let height = NSHostingView(rootView: view).fittingSize.height
            try await takeScreenshot(view, name: name, width: width, height: height)
            return height
        }
        let wide = try await captureBar("Header", width: 920, theme: .light)
        let narrow = try await captureBar("Narrow-header", width: 540, theme: .dark)
        XCTAssertGreaterThan(narrow, wide, "The narrow header should wrap the data onto more rows")
    }

    func testViewsWithSampleVehicle() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = GarageStore(directory: dir, defaults: defaults)
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Sample Garage", withExtension: "json"))
        try store.importSnapshot(file)
        let v = try XCTUnwrap(store.vehicle)
        XCTAssertEqual(AppSection.allCases, [.summary, .controls, .status])
        let views: [(String, AnyView)] = [
            ("Resumen", AnyView(Overview(v: v, section: .constant(.summary)))),
            ("Telemetria", AnyView(SignalExplorer(v: v)))
        ]
        for (name, view) in views {
            try await takeScreenshot(view.environmentObject(store), name: name)
        }
        let electric = try XCTUnwrap(store.data.garage.vehicles.first { $0.id == "DEMO-EQE" })
        try await takeScreenshot(Overview(v: electric, section: .constant(.summary)).environmentObject(store),
                                 name: "Electric-overview", width: 750, height: 1040) { panel in
            XCTAssertNil(self.findMap(in: panel))
        }
        var hybrid = store.data
        hybrid.consumptionByVehicle[v.id] = Consumption(
            electric: try XCTUnwrap(hybrid.consumptionByVehicle["DEMO-EQE"]?.electric),
            liquid: try XCTUnwrap(hybrid.consumptionByVehicle[v.id]?.liquid))
        let combined = dir.appending(path: "hibrido.json")
        try JSONEncoder().encode(hybrid).write(to: combined)
        try store.importSnapshot(combined)
        let cards = VehicleCards(vehicle: v, fields: [], consumption: store.data.consumptionByVehicle[v.id])
        let card = ConsumptionCard(consumption: try XCTUnwrap(cards.consumption))
        try await takeScreenshot(card, name: "Hybrid-consumption", width: 790, height: 240)
        try await takeScreenshot(card, name: "Narrow-consumption", width: 455, height: 390)

        var partial = store.data
        partial.consumptionByVehicle[v.id] = nil
        var readings = try XCTUnwrap(partial.statusByVehicle[v.id])
        for key in ["position_lat", "position_long", "rangeliquid"] { readings[key] = nil }
        readings["soc"] = .map(["status": .string("NOT_AVAILABLE")])
        readings["charge_flap_a_c_status"] = .string("CLOSED")
        readings["window_status_overall"] = .string("OPEN")
        partial.statusByVehicle[v.id] = readings
        let partialFile = dir.appending(path: "parcial.json")
        try JSONEncoder().encode(partial).write(to: partialFile)
        try store.importSnapshot(partialFile)
        try await takeScreenshot(Overview(v: v, section: .constant(.summary)).environmentObject(store),
                                 name: "Partial-overview", width: 690, height: 915)
    }

    func testCombustionCardsWithoutUsableElectricReadings() {
        let typedReadings: [String: JSONValue] = [
            "odo": .map(["value": .int(10), "status": .string("INVALID")]),
            "soc": .map(["value": .int(75), "metadata": .map(["status": .int(4)])]),
            "rangeelectric": .map(["value": .int(210), "status": .string("VALUE_NOT_SET")]),
            "chargingactive": .bool(false), "chargingstatus": .string("NO_CHARGING"),
            "charging_power": .int(0), "max_soc": .int(100), "charge_flap_a_c_status": .string("CLOSED"),
            "starter_battery_state": .string("GREEN"), "windowstatusfrontleft": .string("OPEN"),
            "tanklevelpercent": .map(["value": .int(0), "unit": .string("PERCENT")])
        ]
        let vep: [String: JSONValue] = [
            "rangeLiquid": .map(["intValue": .int(0), "status": .int(0)]),
            "chargingTimer": .string("OFF"), "hvBatteryPrecondState": .string("OFF"),
            "precondActive": .map(["boolValue": .bool(false)]), "chargingFuture": .int(1)
        ]
        let fields = SignalRow.create(typedReadings: typedReadings, vep: vep, selection: .catalog)
        let cards = VehicleCards(vehicle: Vehicle(fields: [:]), fields: fields, consumption: nil)
        XCTAssertEqual(cards.overviewMeasurements.map(\.signal), [.fuelRange, .fuel])
        XCTAssertEqual(cards.overviewMeasurements.map(\.row.summary), ["0", "0 %"])
        XCTAssertEqual(cards.initialHistoryKey, "tanklevelpercent")
        XCTAssertEqual(Set(cards.rows.map(\.key)), ["starter_battery_state", "windowstatusfrontleft",
                                                    "tanklevelpercent", "rangeLiquid", "precondActive", "chargingFuture"])
        XCTAssertEqual(VehicleInventory(cards.rows).cards.map(\.group), [.openings, .cabin, .fuel])
        XCTAssertEqual(fields.first { $0.key == "soc" }?.value, typedReadings["soc"])
        XCTAssertNotNil(fields.first { $0.key == "chargingTimer" })
    }

    func testCardsWithoutDataOrEmptyTabs() {
        let fields = SignalRow.create(typedReadings: [
            "sunroofstatus": .string("UNKNOWN"), "windowstatusfrontleft": .string("   "),
            "tirepressure_front_left": .map(["status": .int(3), "value": .decimal(2.2)]),
            "temperature_points": .map(["value": .array([])]), "odo": .map(["unit": .string("km")])
        ], vep: [
            "doorStatusFrontLeft": .map(["unsupportedValue": .bool(true)]),
            "temperaturePoints": .map(["temperature_points_value": .map(["temperature_points": .array([])])]),
            "soc": .map(["unsupported_value": .int(0)]), "rangeElectric": .map(["displayValue": .string("N/A")]),
            "chargeFlaps": .map(["nil_value": .bool(true)])
        ], selection: .presentKeys)
        let empty = Consumption.Branch(unit: "KWH_PER_100KM", individual: .init(avg: nil, consumptionType: "LIFETIME"),
                                       group: .init(min: nil, avg: nil, max: nil))
        let cards = VehicleCards(vehicle: Vehicle(fields: [:]), fields: fields,
                                         consumption: Consumption(electric: empty, liquid: nil))
        XCTAssertTrue(cards.rows.isEmpty)
        XCTAssertTrue(cards.overviewMeasurements.isEmpty)
        XCTAssertNil(cards.initialHistoryKey)
        XCTAssertNil(cards.consumption)
        XCTAssertTrue(VehicleInventory(cards.rows).cards.isEmpty)
    }

    func testElectricAndHybridCardsAndVEPFallback() {
        let fields = SignalRow.create(typedReadings: [
            "soc": .map(["value": .int(88), "status": .string("INVALID")]),
            "rangeelectric": .int(0), "tanklevelpercent": .int(50), "doorstatusgas": .string("CLOSED"),
            "range_ad_blue": .int(0), "oil_level": .int(0), "engine_hood_status": .string("OPEN"),
            "chargingactive": .bool(false), "charging_power": .int(0)
        ], vep: ["soc": .map(["intValue": .int(0), "status": .int(0)]), "rangeElectric": .int(15)],
           selection: .presentKeys)
        let electric = Vehicle(fields: ["electricVehicleType": .string("BATTERY")])
        let cards = VehicleCards(vehicle: electric, fields: fields, consumption: nil)
        XCTAssertEqual(cards.overviewMeasurements.map(\.row.id), ["Tipada/rangeelectric", "VEP/soc"])
        XCTAssertEqual(cards.initialHistoryKey, "soc")
        XCTAssertEqual(Set(cards.rows.map(\.key)), ["soc", "rangeelectric", "rangeElectric", "engine_hood_status",
                                                    "chargingactive", "charging_power"])
        let hybrid = VehicleCards(vehicle: Vehicle(fields: [:]), fields: fields, consumption: nil)
        XCTAssertTrue(hybrid.rows.contains { $0.key == "tanklevelpercent" })
        XCTAssertTrue(hybrid.rows.contains { $0.key == "chargingactive" })
        XCTAssertEqual(hybrid.rows.filter { $0.normalizedKey == "rangeelectric" }.count, 2)
    }

    func testPartialConsumptionAndPowertrainCompatibility() throws {
        let electricRange = Consumption.Branch(unit: "KWH_PER_100KM", individual: .init(avg: 0, consumptionType: "LIFETIME"),
                                               group: .init(min: nil, avg: nil, max: nil))
        let fuelRange = Consumption.Branch(unit: "LITER_PER_100KM", individual: nil, group: .init(min: nil, avg: 6.5, max: nil))
        func consumption(_ engine: String) throws -> Consumption {
            let vehicle = Vehicle(fields: ["engineType": .string(engine)])
            let cards = VehicleCards(vehicle: vehicle, fields: [], consumption: .init(electric: electricRange, liquid: fuelRange))
            return try XCTUnwrap(cards.consumption)
        }
        XCTAssertNil(try consumption("BEV").liquid)
        XCTAssertNil(try consumption("ICE").electric)
        let hybrid = try consumption("PHEV")
        XCTAssertEqual(hybrid.electric?.individual?.avg, 0)
        XCTAssertNil(hybrid.electric?.group)
        XCTAssertEqual(hybrid.liquid?.group?.avg, 6.5)
    }

    func testIssueCanIndicateServiceUnavailability() {
        let fields = SignalRow.create(typedReadings: [
            "child_presence_detection_warning_last_event": .map(["value": .string("WARNING_ACTIVE_ECALL_NOT_AVAILABLE")]),
            "rangeelectric": .map(["status": .string("NOT_AVAILABLE")]),
            "tanklevelpercent": .int(53), "chargingstatus": .string("CHARGING_ERROR")
        ], vep: [:], selection: .presentKeys)
        let cards = VehicleCards(vehicle: Vehicle(fields: [:]), fields: fields, consumption: nil)
        XCTAssertEqual(Set(cards.rows.map(\.key)), ["child_presence_detection_warning_last_event",
                                                    "tanklevelpercent", "chargingstatus"])
    }

    private func mockService(withTopView: Bool = false) async throws -> GarageStore {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [MockHTTP.self]
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        let cache = ImageCache(directory: directory.appending(path: "Imagenes"))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = GarageStore(directory: directory, defaults: defaults) { cfg, log in
            MercedesService(cfg, session: URLSession(configuration: options), log: log, imageDirectory: cache.directory)
        }
        let cfg = try Connection(base: "https://garaje.invalid", consumption: "", events: nil, token: "prueba", country: "es")
        try await store.connect(cfg)
        if withTopView {
            // A synthetic photo lets the test verify vehicle scale and heading on the map.
            let photo = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFwAAAADklEQVR4nGP4z8DAAMQACf4B/4PiLjgAAAAASUVORK5CYII="))
            let url = try XCTUnwrap(URL(string: "https://imagenes.invalid/cenital"))
            let reference = ImageReference(eTag: nil, imageKey: nil, url: url.absoluteString, alternativeUrl: nil)
            let file = cache.file(base: cfg.consumption, vehicle: "V1", view: .topView,
                                  reference: reference, url: url, fallback: false)
            let entry = ImageCache.Entry(original: photo, catalogVersion: nil, httpDestination: ImageCache.digest(url.absoluteString))
            entry.save(file, response: try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
            await store.loadImage(.topView, for: "V1")
            XCTAssertNotNil(store.images["V1"]?[.topView]?.mapSilhouette)
        }
        return store
    }

    func testVehicleSpecificOrGenericMeasurements() {
        func resolve(_ fields: [String: JSONValue]) -> MapDimensions {
            .vehicleSpecific(Vehicle(fields: fields))
        }
        let measurements = MapDimensions(length: 4.9, width: 2.1)
        XCTAssertEqual(resolve(["carline": .string("EQE 350+")]), .generic)
        XCTAssertEqual(resolve(["vehicleLength": .int(4900), "vehicleWidth": .int(2100)]), measurements)
        XCTAssertEqual(resolve(["metadata": .map(["dimensions": .map([
            "length": .decimal(4.9), "widthWithMirrors": .decimal(2.1), "width": .decimal(1.9)
        ])])]), measurements)
        XCTAssertEqual(resolve(["vehicleDimensions": .map([
            "length": .map(["value": .int(490), "unit": .string("CM")]), "widthMm": .int(2100)
        ])]), measurements)
        XCTAssertEqual(resolve(["length": .decimal(4.9)]), .generic)
        XCTAssertEqual(resolve(["length": .decimal(4.9), "width": .int(0)]), .generic)
        XCTAssertEqual(resolve(["dimensions": .map(["length": .int(5), "width": .int(2), "unit": .string("ft")])]), .generic)
    }

    func testMapTracksTwoPositionsWithoutViewRefresh() async throws {
        let store = try await mockService(withTopView: true)
        let original = try XCTUnwrap(store.vehicle)
        let vehicle = original.merging(with: Vehicle(fields: ["dimensions": .map(["length": .int(5120), "width": .int(2080)])]))
        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let measurements = MapDimensions(length: 5.12, width: 2.08)
        preferences.set(Data(#"{"largo":4.1,"ancho":1.95}"#.utf8), forKey: "dimensionesMapa." + vehicle.id)
        let frame = NSRect(x: 0, y: 0, width: 620, height: 910)
        let summary = Overview(v: vehicle, section: .constant(.summary)).environmentObject(store).defaultAppStorage(preferences)
        let panel = NSHostingView(rootView: summary.frame(width: frame.width, height: frame.height))
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = panel
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        window.displayIfNeeded()
        panel.layoutSubtreeIfNeeded()
        XCTAssertNil(findMap(in: panel))

        func receive(_ latitude: Double, sequence: Int64) async throws {
            let coordinates: [String: JSONValue] = ["position_lat": .map(["value": .decimal(latitude)]),
                                                    "position_long": .map(["value": .decimal(-3.7074)])]
            store.receive(.init(branch: .typed, sequence: sequence, changes: [
                .init(identifier: vehicle.id, full: false, readings: coordinates)
            ]))
            try await waitForMarker(in: panel, latitude: latitude, longitude: -3.7074)
        }
        try await receive(40.4154, sequence: 1)
        let map = try XCTUnwrap(findMap(in: panel))
        XCTAssertGreaterThan(map.visibleRect.height, 200)
        XCTAssertTrue(panel.bounds.contains(map.convert(map.bounds, to: panel)))
        XCTAssertEqual(map.annotations.compactMap { $0.title ?? nil }, ["1234 DEM"])
        let marker = try XCTUnwrap(map.annotations.first)
        func checkScale(heading: Int, sequence: Int64) async throws {
            store.receive(.init(branch: .vep, sequence: sequence, changes: [
                .init(identifier: vehicle.id, full: false,
                      readings: ["positionHeading": .map(["doubleValue": .int(Int64(heading))])])
            ]))
            let limit = ContinuousClock.now + .seconds(2)
            while map.view(for: marker)?.toolTip?.hasSuffix("Rumbo \(heading)°") != true, ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            let view = try XCTUnwrap(map.view(for: marker))
            let size = try XCTUnwrap(view.image?.size)
            let rect = map.visibleMapRect
            let meters = MKMapPoint(x: rect.minX, y: rect.midY).distance(to: .init(x: rect.maxX, y: rect.midY))
            let length = (heading == 90 ? size.width : size.height) * meters / map.bounds.width
            XCTAssertEqual(length, measurements.length, accuracy: 0.1)
            let width = (heading == 90 ? size.height : size.width) * meters / map.bounds.width
            XCTAssertEqual(width, measurements.width, accuracy: 0.1)
            XCTAssertEqual(view.bounds.width, size.width, accuracy: 1)
            XCTAssertEqual(view.bounds.height, size.height, accuracy: 1)
        }
        try await checkScale(heading: 90, sequence: 1)
        let rect = map.visibleMapRect
        let initialLength = try XCTUnwrap(map.view(for: marker)?.image?.size.width)
        map.setVisibleMapRect(rect.insetBy(dx: rect.width / 8, dy: rect.height / 8), animated: false)
        let zoomLimit = ContinuousClock.now + .seconds(2)
        while (map.view(for: marker)?.image?.size.width ?? 0) <= initialLength * 1.1, ContinuousClock.now < zoomLimit {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(try XCTUnwrap(map.view(for: marker)?.image?.size.width), initialLength * 1.1)
        try await checkScale(heading: 0, sequence: 2)
        try await receive(40.4210, sequence: 2)
        XCTAssertEqual(map.centerCoordinate.latitude, 40.4210, accuracy: 0.00005)
        try await explore(map, in: window)
        let center = map.centerCoordinate
        let width = map.visibleMapRect.width
        try await receive(40.4300, sequence: 3)
        XCTAssertEqual(map.centerCoordinate.latitude, center.latitude, accuracy: 0.00005)
        XCTAssertEqual(map.centerCoordinate.longitude, center.longitude, accuracy: 0.00005)
        XCTAssertEqual(map.visibleMapRect.width, width, accuracy: width * 0.001)
    }

    private func explore(_ map: MKMapView, in window: NSWindow) async throws {
        let point = map.convert(NSPoint(x: map.bounds.midX - 70, y: map.bounds.midY), to: nil)
        let content = try XCTUnwrap(window.contentView)
        // hitTest takes coordinates in the superview even when NSHostingView flips the Y axis.
        let destination = try XCTUnwrap(content.hitTest(content.superview?.convert(point, from: nil) ?? point))
        XCTAssertTrue(destination.isDescendant(of: map), "Click reached \(type(of: destination))")
        func mouse(_ kind: NSEvent.EventType, in point: NSPoint, clicks: Int = 1) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
            window.sendEvent(event)
        }
        let scale = map.visibleMapRect.size.width
        for clicks in 1...2 {
            try mouse(.leftMouseDown, in: point, clicks: clicks)
            try mouse(.leftMouseUp, in: point, clicks: clicks)
        }
        let limit = ContinuousClock.now + .seconds(2)
        while map.visibleMapRect.size.width >= scale * 0.9, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertLessThan(map.visibleMapRect.size.width, scale * 0.9, "Double-clicking should zoom in")
        try await Task.sleep(for: .milliseconds(450))
        let initialLongitude = map.centerCoordinate.longitude
        try mouse(.leftMouseDown, in: point)
        for step in 1...8 {
            try mouse(.leftMouseDragged, in: NSPoint(x: point.x + CGFloat(step * 10), y: point.y))
            try await Task.sleep(for: .milliseconds(16))
        }
        try mouse(.leftMouseUp, in: NSPoint(x: point.x + 80, y: point.y))
        let byPoint = map.region.span.longitudeDelta / map.bounds.width
        XCTAssertGreaterThan(abs(map.centerCoordinate.longitude - initialLongitude), 10 * byPoint)
        let wheelScale = map.visibleMapRect.size.width
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                          wheel1: 3, wheel2: 0, wheel3: 0))
        // AppKit assigns no window to a synthetic scroll event offscreen.
        // Send it to the view under the pointer using the event's local coordinates.
        wheel.location = CGPoint(x: point.x, y: try XCTUnwrap(NSScreen.screens.first).frame.maxY - point.y)
        destination.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: wheel)))
        XCTAssertLessThan(map.visibleMapRect.size.width, wheelScale * 0.95)
    }

    func testSignalPresentationAndComparisons() async throws {
        func row(_ key: String, _ value: JSONValue?, branch: String = "Tipada") -> SignalRow {
            SignalRow(key: key, kind: nil, branch: branch, value: value)
        }
        func measurement(_ n: Int64, _ unitSymbol: String, status: String = "VALUE_SET") -> JSONValue {
            .map(["value": .int(n), "unit": .string(unitSymbol), "status": .string(status)])
        }
        XCTAssertEqual(SignalNames.title("windowStatusOverall"), "Ventanillas")
        XCTAssertEqual(SignalNames.title("chargingPower"), "Potencia de carga")
        XCTAssertEqual(SignalNames.title("chargingstatus"), "Estado de la carga")
        XCTAssertEqual(SignalNames.title("warningbrakefluid"), "Aviso de líquido de frenos")
        XCTAssertEqual(SignalNames.title("futureGPSMode"), "Future GPS mode")
        XCTAssertEqual(SignalNames.title("X902"), "Señal adicional")
        let file = try XCTUnwrap(Bundle.main.url(forResource: "TelemetryNames", withExtension: "json"))
        let names = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        XCTAssertTrue(Set(Schema.catalog.keys).isSubset(of: Set(names.keys)))
        let closed = row("window_status_overall", .map(["value": .string("CLOSED")]))
        XCTAssertEqual(closed.summary, "Cerradas")
        XCTAssertEqual(closed.content, .string("CLOSED"))
        XCTAssertEqual(row("warningbrakefluid", .map(["bool_value": .bool(false)]), branch: "VEP").summary, "Sin aviso")
        XCTAssertNil(row("codigoFuturo", .string("OPEN")).displayState)
        let noData = row("soc", measurement(0, "PERCENT", status: "NOT_AVAILABLE"))
        XCTAssertNil(noData.percentage)
        XCTAssertEqual(noData.summary, "No disponible")
        XCTAssertNil(row("soc", measurement(101, "PERCENT")).percentage)
        let battery = row("soc", measurement(0, "PERCENT"))
        XCTAssertEqual(battery.percentage, 0)
        let target = row("targetSoc", measurement(80, "PERCENT"), branch: "VEP")
        let km = row("rangeelectric", measurement(300, "KILOMETERS"))
        let miles = row("rangeliquid", measurement(50, "MILES"))
        let groups = SignalComparison.create([battery, target, noData, km, miles])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.rows.map(\.id), [battery.id, target.id])
        let composite = JSONValue.map(["charge_programs_value": .array([.int(1), .int(2)]), "changed": .bool(true)])
        XCTAssertEqual(row("chargePrograms", composite, branch: "VEP").content, .array([.int(1), .int(2)]))
        try await takeScreenshot(SignalDetail(row: row("perfil_nuevo", .array([.int(-2), .int(0), .int(4)]))),
                     name: "List-detail")
    }

    func testNumericComparisonWithZeroDecimalsAndBothBranches() async throws {
        func measurement(_ key: String, _ n: Double, _ unitSymbol: String, branch: String = "Tipada") -> SignalRow {
            SignalRow(key: key, kind: nil, branch: branch, value: .map(["value": .decimal(n), "unit": .string(unitSymbol)]))
        }
        let groups = SignalComparison.create([
            measurement("distance_z_e_start", 0, "KILOMETERS"),
            measurement("distanceZEStart", 12.35, "km", branch: "VEP"),
            measurement("distance_z_e_reset", 18405.67, "km"),
            measurement("electricconsumptionstart", 15.8, "KWH_PER_100KM"),
            measurement("electricconsumptionreset", 17.45, "KWH_PER_100KM")
        ])
        XCTAssertEqual(groups.map(\.unitSymbol), ["km", "kWh/100 km"])
        let distances = try XCTUnwrap(groups.first)
        XCTAssertEqual(distances.rows.map(\.summary), ["0 km", "12,35 km", "18.405,67 km"])
        var isPresented: String?
        let view = ComparedMeasurements(groups: groups, open: { isPresented = $0.id })
            .environment(\.debug, true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        func selector(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton { return button }
            return view.subviews.compactMap { selector(in: $0) }.first
        }
        for width: CGFloat in [420, 760] {
            try await takeScreenshot(view, name: "Comparison-cards-\(Int(width))", width: width, height: 186) { panel in
                try self.click(in: panel, x: width - 52, y: panel.bounds.height - 61)
                XCTAssertEqual(isPresented, "Tipada/distance_z_e_start")
                try self.click(in: panel, x: 60, y: panel.bounds.height - 98)
                XCTAssertEqual(isPresented, "VEP/distanceZEStart")
                let menu = try XCTUnwrap(selector(in: panel)?.menu)
                let consumption = try XCTUnwrap(menu.items.firstIndex { $0.title == "Consumo eléctrico · kWh/100 km" })
                menu.performActionForItem(at: consumption)
                // SwiftUI replaces the rows on the next UI cycle.
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
                panel.layoutSubtreeIfNeeded()
                XCTAssertEqual(selector(in: panel)?.titleOfSelectedItem, "Consumo eléctrico · kWh/100 km")
                if width == 420 { try self.attach(panel, name: "Consumption-comparison") }
                try self.click(in: panel, x: width - 52, y: panel.bounds.height - 61)
                XCTAssertEqual(isPresented, "Tipada/electricconsumptionstart")
            }
        }
    }

    func testSignalCardsAtTwoWidths() async throws {
        let rows = SignalRow.create(typedReadings: [
            "charging_power": .map(["value": .int(11), "unit": .string("kW")]),
            "driven_time_start": .int(95), "serviceintervaldays": .int(430),
            "language_h_u": .map(["value": .int(13)])
        ], vep: ["chargingPower": .map(["doubleValue": .decimal(10.5), "unit": .string("kW")])], selection: .receivedItems)
        var isPresented: String?
        let view = SignalGrid(rows: rows, points: { _ in [] }, open: { isPresented = $0.id })
            .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.black).environment(\.colorScheme, .dark)
        try await takeScreenshot(view.environment(\.debug, false), name: "Cards-without-debugging", width: 400) { panel in
            try self.click(in: panel, x: 100, y: panel.bounds.height - 35)
            XCTAssertNil(isPresented)
        }
        for (width, columns): (CGFloat, Int) in [(400, 2), (780, 4)] {
            try await takeScreenshot(view.environment(\.debug, true), name: "Cards-\(Int(width))", width: width) { panel in
                for column in 0..<columns {
                    let center = width * (CGFloat(column) + 0.5) / CGFloat(columns)
                    try self.click(in: panel, x: center, y: panel.bounds.height - 35)
                    XCTAssertEqual(isPresented, rows[column].id)
                }
                try self.click(in: panel, x: 65, y: panel.bounds.height - 120)
                XCTAssertEqual(isPresented, rows[columns].id)
            }
        }
    }

    func testZoneTemperaturesInBothBranches() throws {
        let points: [JSONValue] = [
            .map(["temperature": .map(["value": .int(0), "unit": .int(1)]), "active": .bool(false)]),
            .map(["zone": .int(2), "temperature": .map(["value": .decimal(22.5), "unit": .string("CELSIUS")])]),
            .map(["zone": .string("REAR_CENTER"), "temperature": .map(["value": .int(98), "status": .string("INVALID")])])
        ]
        let typed = SignalRow(key: "temperature_points", kind: Schema.catalog["temperature_points"], branch: "Tipada",
                              value: .map(["value": .array(points)]))
        let zones = typed.zoneTemperatures
        XCTAssertEqual(zones.map(\.name), ["Delante a la izquierda", "Delante a la derecha", "Centro trasero"])
        XCTAssertEqual(zones.map(\.temperature), ["0 °C", "22,5 °C", "Lectura inválida"])
        XCTAssertEqual(zones.map(\.activity), ["Inactiva", nil, nil])

        let vep = SignalRow(key: "temperaturePoints", kind: "VehicleAttributeStatus", branch: "VEP", value: .map([
            "temperaturePointsValue": .map(["temperaturePoints": .array([
                .map(["zone": .string("frontLeft"), "temperature": .int(20), "temperatureDisplayValue": .string("68"),
                      "active": .map(["value": .bool(true)])]),
                .map(["zone": .string("frontRight"), "temperature_display_value": .string("70 °F")])
            ])]), "temperature_unit": .int(2)
        ]))
        XCTAssertEqual(vep.zoneTemperatures.map(\.accessibilityText),
                       ["Delante a la izquierda, 68 °F, Activa", "Delante a la derecha, 70 °F"])
        for value: JSONValue? in [nil, .array([]), .map(["value": .array(points), "status": .string("NOT_AVAILABLE")])] {
            XCTAssertTrue(SignalRow(key: typed.key, kind: typed.kind, branch: typed.branch, value: value).zoneTemperatures.isEmpty)
        }
    }

    func testTemperatureCardSpansTwoColumns() async throws {
        let points: [JSONValue] = [
            .map(["zone": .string("frontLeft"), "temperature": .decimal(20.5)]),
            .map(["zone": .string("frontRight"), "temperature": .int(22)])
        ]
        let zones = SignalRow(key: "temperaturePoints", kind: "VehicleAttributeStatus", branch: "VEP", value: .map([
            "temperature_points_value": .map(["temperature_points": .array(points)]), "temperature_unit": .string("CELSIUS")
        ]))
        let battery = SignalRow(key: "soc", kind: Schema.catalog["soc"], branch: "Tipada",
                                value: .map(["value": .int(78), "unit": .string("percent")]))
        let drivingRange = SignalRow(key: "rangeelectric", kind: Schema.catalog["rangeelectric"], branch: "Tipada",
                                     value: .map(["value": .int(247), "unit": .string("kilometers")]))
        var isPresented: String?
        func view(_ rows: [SignalRow]) -> some View {
            SignalGrid(rows: rows, points: { _ in [] }, open: { isPresented = $0.id })
                .environment(\.debug, true)
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.black).environment(\.colorScheme, .dark)
        }
        try await takeScreenshot(view([battery, zones, drivingRange]), name: "Temperature-cards", width: 736, height: 104) { panel in
            // Both edges and the gap between the cells belong to the same button.
            for x: CGFloat in [210, 368, 530] {
                isPresented = nil
                try self.click(in: panel, x: x, y: 58)
                XCTAssertEqual(isPresented, zones.id)
            }
            try self.click(in: panel, x: 620, y: 58)
            XCTAssertEqual(isPresented, drivingRange.id)
        }
        try await takeScreenshot(view([battery, zones, drivingRange]), name: "Temperature-cards-two-columns", width: 400, height: 270) { panel in
            for x: CGFloat in [36, 355] {
                isPresented = nil
                try self.click(in: panel, x: x, y: 152)
                XCTAssertEqual(isPresented, zones.id)
            }
        }
        try await takeScreenshot(view([zones, battery]), name: "Narrow-temperature-cards", width: 220, height: 220) { panel in
            isPresented = nil
            try self.click(in: panel, x: 70, y: 122)
            XCTAssertEqual(isPresented, zones.id)
            try self.click(in: panel, x: 70, y: 60)
            XCTAssertEqual(isPresented, battery.id)
        }
    }

    func testReceivedSignalsFilterEachBranchAndPreserveNewValuesAndCodes() {
        let typedReadings: [String: JSONValue] = [
            "soc": .map(["value": .int(99), "metadata": .map(["status": .int(1)])]),
            "odo": .map(["metadata": .map(["timestamp": .map(["seconds": .int(2)])])]),
            "rangeliquid": .map(["value": .null]),
            "sunroofstatus": .map(["value": .string("CLOSED"), "metadata": .map(["status": .string("NOT_AVAILABLE")])]),
            "futura": .map(["campo_999": .array([])]),
            "listaVacia": .array([]),
            "nota": .string("Alerta no recibida por el taller"),
            "presion": .map(["metadata": .map(["status": .string("INVALID")])])
        ]
        let vep: [String: JSONValue] = [
            "soc": .map(["int_value": .int(0), "status": .int(0)]),
            "cierre": .map(["bool_value": .bool(false)]),
            "capo": .map(["status": .string("VALUE_NOT_RECEIVED"), "bool_value": .bool(true)]),
            "ventana": .map(["displayValue": .string("  No recibida\n"), "intValue": .int(3)]),
            "puerta": .string("Sin recibir"),
            "techo": .map(["nil_value": .bool(true)]),
            "tapa": .null,
            "bateria": .map(["status": .int(4), "int_value": .int(80)]),
            "maletero": .map(["status": .string("VALUE_NOT_AVAILABLE")]),
            "carga": .map(["display_value": .string("No disponible")])
        ]
        let fields = SignalRow.create(typedReadings: typedReadings, vep: vep, selection: .catalog)
        let receivedItems = Set(SignalRow.create(typedReadings: typedReadings, vep: vep, selection: .receivedItems).map(\.id))
        XCTAssertEqual(receivedItems, ["Tipada/futura", "Tipada/listaVacia", "Tipada/nota", "Tipada/presion", "VEP/soc", "VEP/cierre"])
        XCTAssertEqual(fields.first { $0.id == "Tipada/soc" }?.value, typedReadings["soc"])
        XCTAssertEqual(fields.first { $0.id == "VEP/capo" }?.summary, "No recibida")
        XCTAssertEqual(fields.first { $0.id == "VEP/bateria" }?.summary, "No disponible")
    }

    func testLabelsForAllSchemaEnums() throws {
        let resource = try XCTUnwrap(Bundle.main.url(forResource: "TelemetryValues", withExtension: "json"))
        let labels = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: resource))
        let enumerations = Schema.types.compactMapValues(\.values)
        XCTAssertEqual(Set(labels.keys), Set(enumerations.values.flatMap { $0.values }))
        for (kind, values) in enumerations {
            for (index, code) in values {
                let text = try XCTUnwrap(labels[code])
                XCTAssertFalse(text.isEmpty || text.contains("_"), "\(kind) · \(code)")
                XCTAssertEqual(EnumValues.label(.int(Int64(index)), kind: kind), text)
                XCTAssertEqual(EnumValues.label(.string(code), kind: kind), text)
            }
        }
    }

    func testEnumsInVEPReadingsAndNestedObjects() async throws {
        func row(_ key: String, _ value: JSONValue, branch: String = "Tipada") -> SignalRow {
            SignalRow(key: key, kind: branch == "Tipada" ? Schema.catalog[key] : "VehicleAttributeStatus",
                      branch: branch, value: value)
        }
        let sample = JSONValue.map(["value": .int(4), "metadata": .map(["status": .int(0)])])
        let contact = row("ignitionstate", sample)
        XCTAssertEqual(contact.summary, "Contacto puesto")
        XCTAssertEqual(contact.value, sample)
        XCTAssertEqual(row("language_h_u", sample).summary, "Español")
        XCTAssertEqual(row("ignitionstate", .int(3)).summary, "3") // Unassigned index.
        XCTAssertEqual(row("ignitionstate", .string("MODO_FUTURO")).summary, "MODO_FUTURO")
        XCTAssertEqual(row("nota", .string("IGNITION_ON")).summary, "IGNITION_ON")
        XCTAssertEqual(row("ignitionstate", .map(["value": .int(4), "status": .int(4)])).summary, "No disponible")

        XCTAssertEqual(row("ignitionState", .map(["stringValue": .string("IGNITION_ON")]), branch: "VEP").summary, "Contacto puesto")
        XCTAssertNil(row("ignitionState", .map(["int_value": .int(4)]), branch: "VEP").enumValue)
        XCTAssertEqual(row("batteryHealth", .map(["battery_health": .int(5), "changed": .bool(false)]), branch: "VEP").summary,
                       "Batería sustituida")
        let warnings = row("auxheatwarnings", .map(["value": .array([.int(4), .string("LOW_VOLTAGE")])]))
        XCTAssertEqual(warnings.summary, "Combustible en reserva · Tensión baja")
        let flaps = row("chargeFlaps", .map(["charge_flaps": .map(["entries": .array([
            .map(["id": .int(1), "position_state": .int(3)])
        ])])]), branch: "VEP")
        let entries = EnumValues.field("entries", of: flaps.payload?.kind)
        let position = EnumValues.field("position_state", of: EnumValues.item(of: entries))
        XCTAssertEqual(EnumValues.label(.int(3), kind: position), "Tapa pulsada")
        try await takeScreenshot(SignalDetail(row: contact), name: "Contact-detail")
        try await takeScreenshot(SignalDetail(row: flaps), name: "Flap-detail")
    }

    func testColorScalesBySignalAndBranch() async throws {
        func row(_ key: String, _ value: JSONValue?, _ branch: String = "Tipada") -> SignalRow {
            .init(key: key, kind: Schema.catalog[key], branch: branch, value: value)
        }
        let colors = ["Rojo", "Naranja", "Amarillo", "Verde amarillento", "Verde"]
        // The protocol added orange and yellow-green after red.
        let startup = [2, 3, 1, 4, 0].map { row("starter_battery_state", .map(["value": .int($0)])) }
        for (i, signal) in startup.enumerated() {
            let level = try XCTUnwrap(signal.displayState?.levelColor)
            XCTAssertEqual(level.name, colors[i])
            XCTAssertEqual(level.position, i + 1)
            XCTAssertEqual(level.total, 5)
        }

        for (i, code) in ["RED", "YELLOW", "GREEN"].enumerated() {
            let index = Int64(2 - i)
            for signal in [row("vehicle_health_status", .string(code)), row("battery_health", .int(index)),
                           row("batteryHealth", .map(["battery_health": .int(index)]), "VEP"),
                           row("batteryHealth", .map(["stringValue": .string("BATTERY_\(code)_STATE")]), "VEP")] {
                let level = try XCTUnwrap(signal.displayState?.levelColor)
                XCTAssertEqual(level.position, i + 1)
                XCTAssertEqual(level.total, 3)
            }
        }
        let yellow = row("vehicleHealthStatus", .map(["intValue": .int(99), "displayValue": .string(" Amarillo ")]), "VEP")
        XCTAssertEqual(yellow.summary, "Amarillo · Nivel 2 de 3")
        for signal in [row("color_pintura", .string("GREEN")), row("starter_battery_state", nil),
                       row("starter_battery_state", .int(99)), row("batteryHealth", .map(["int_value": .int(1)]), "VEP"),
                       row("starterBatteryState", .map(["displayValue": .string(" 0 ")]), "VEP"),
                       row("batteryHealth", .map(["nil_value": .bool(true), "display_value": .string("GREEN")]), "VEP"),
                       row("batteryHealth", .map(["unsupportedValue": .string("GREEN")]), "VEP")] {
            XCTAssertNil(signal.displayState?.levelColor)
        }
        for status in ["INVALID", "NOT_AVAILABLE", "VALUE_NOT_SET"] {
            XCTAssertNil(row("battery_health", .map(["value": .string("GREEN"), "status": .string(status)])).displayState?.levelColor)
        }
        let replaced = row("battery_health", .string("BATTERY_CHANGED"))
        XCTAssertNil(replaced.displayState?.levelColor)
        XCTAssertEqual(replaced.summary, "Batería sustituida")
        XCTAssertNil(LevelColor(code: "CHARGING_SCHEDULE_USE_CASE_ID_GREEN_CHARGING", kind: "ChargingScheduleUseCaseId"))

        let cards = [startup[3], yellow, row("battery_health", .int(2))]
        let view = SignalGrid(rows: cards, points: { _ in [] }, open: { _ in })
            .padding().environment(\.colorScheme, .dark).background(Color.black)
        try await takeScreenshot(view, name: "Color-levels", width: 600, height: 100)
        try await takeScreenshot(SignalDetail(row: startup[3]), name: "Color-level-detail")
    }

    func testOpeningIconsByFieldAndBranch() throws {
        func row(_ key: String, _ value: JSONValue?, _ branch: String = "Tipada") -> SignalRow {
            .init(key: key, kind: Schema.catalog[key], branch: branch, value: value)
        }
        func check(_ signal: SignalRow, _ text: String, _ expectedValue: ImageResource?,
                   file: StaticString = #filePath, line: UInt = #line) throws {
            XCTAssertEqual(signal.summary, text, file: file, line: line)
            let status = try XCTUnwrap(signal.displayState, file: file, line: line)
            switch status.icon {
            case .asset(let resource): XCTAssertEqual(resource, expectedValue, file: file, line: line)
            case .system: XCTAssertNil(expectedValue, file: file, line: line)
            }
        }

        // Index zero maps to three different positions depending on the signal.
        let zero = JSONValue.map(["value": .int(0), "metadata": .map(["status": .int(0)])])
        try check(row("windowstatusfrontleft", zero), "Entreabierta", .partiallyOpenWindow)
        try check(row("window_status_overall", zero), "Apertura detectada", .openWindow)
        try check(row("sunroofstatus", zero), "Cerrado", .sunroof)
        try check(row("windowstatusrearleft", .string("AIRING_POSITION")), "En ventilación", .windowVentilation)
        try check(row("sunroofStatus", .map(["stringValue": .string("LIFTING_OPEN")]), "VEP"), "Elevado", .roofVentilation)
        try check(row("windowStatusOverall", .map(["int_value": .int(1), "display_value": .string("CLOSED")]), "VEP"),
                  "Cerradas", .closedWindow)
        try check(row("sunroofStatus", .map(["int_value": .int(0)]), "VEP"), "Código 0", nil)
        for (status, text) in [("INVALID", "Lectura inválida"), ("VALUE_NOT_SET", "Sin lectura"), ("NOT_AVAILABLE", "No disponible")] {
            try check(row("sunroofstatus", .map(["value": .string("CLOSED"), "metadata": .map(["status": .string(status)])])), text, nil)
        }
        try check(row("sunroofstatus", .string("NUEVO_ESTADO")), "NUEVO_ESTADO", nil)
        try check(row("sunroofStatus", .map(["nil_value": .bool(true), "display_value": .string("CLOSED")]), "VEP"), "Sin lectura", nil)
        XCTAssertNil(row("sunroofstatus", nil).displayState)
        XCTAssertNil(row("sunroof_event_active", .bool(true)).bodyPart)
        XCTAssertNil(row("sunroof_status_rear_blind", .string("COMPLETELY_OPENED")).bodyPart)
    }

    func testGroupingByItemWithPartialData() throws {
        let zones: JSONValue = .map(["value": .array([
            .map(["zone": .string("FRONT_LEFT"), "temperature": .map(["value": .int(21), "unit": .string("CELSIUS")])]),
            .map(["zone": .string("REAR_2_CENTER"), "temperature": .map(["value": .int(19), "unit": .string("CELSIUS")])])
        ])])
        let typedReadings: [String: JSONValue] = [
            "temperature_points": zones, "precond_seat_front_left": .bool(false),
            "decklidstatus": .string("OPEN"), "doorlockstatusdecklid": .string("LOCKED"),
            "windowstatusfrontleft": .string("CLOSED"), "windowstatusrearright": .string("No disponible"),
            "tirepressure_front_left": .map(["value": .int(0), "unit": .string("BAR")]),
            "tire_pressure_inner_rear_right": .int(3), "tire_sensor_available": .bool(false),
            "tank_level_ad_blue": .int(10), "range_ad_blue": .int(3200), "campo_nuevo": .int(5)
        ]
        let vep: [String: JSONValue] = ["windowStatusFrontLeft": .map(["stringValue": .string("OPEN")])]
        let rows = SignalRow.create(typedReadings: typedReadings, vep: vep, selection: .receivedItems)
        let inventory = VehicleInventory(rows)
        XCTAssertEqual(inventory.individualValues.map(\.key), ["campo_nuevo"])
        XCTAssertEqual(Set(inventory.cards.flatMap { $0.readings.map(\.row.id) } + inventory.individualValues.map(\.id)), Set(rows.map(\.id)))
        let windows = try XCTUnwrap(inventory.cards.first { $0.group == .openings })
        XCTAssertEqual(windows.readings.filter { $0.position == .frontLeft }.map(\.text).sorted(), ["Abierta", "Cerrada"])
        XCTAssertEqual(windows.readings.filter { $0.position == .tailgate }.count, 2)
        XCTAssertFalse(windows.readings.contains { $0.position == .rearRight })
        let wheels = try XCTUnwrap(inventory.cards.first { $0.group == .tires })
        XCTAssertEqual(wheels.readings.first { $0.position == .frontLeft }?.text, "0 bar")
        XCTAssertEqual(wheels.readings.first { $0.position == .rearRight }?.label, "Presión interior")
        XCTAssertNil(wheels.readings.first { $0.row.key == "tire_sensor_available" }?.position)
        let climate = try XCTUnwrap(inventory.cards.first { $0.group == .cabin })
        XCTAssertEqual(climate.readings.filter { $0.position == .frontLeft }.count, 2)
        XCTAssertEqual(climate.readings.first { $0.position == nil }?.text, "19 °C")
        let notReceived = SignalRow.create(typedReadings: [:], vep: [:], selection: .catalog)
        XCTAssertTrue(VehicleInventory(notReceived).cards.isEmpty)
        XCTAssertEqual(VehicleInventory(notReceived).individualValues.map(\.id), notReceived.map(\.id))
    }

    func testOpeningLayersForConfirmedStates() throws {
        let typedReadings: [String: JSONValue] = ["decklidstatus": .string("OPEN"), "doorstatusfrontleft": .string("OPEN"),
                                                  "windowstatusfrontleft": .string("AIRING_POSITION"), "sunroofstatus": .string("LIFTING_OPEN")]
        func layers(_ group: VehicleGroup, _ vep: [String: JSONValue] = [:]) throws -> [String] {
            let rows = SignalRow.create(typedReadings: typedReadings, vep: vep, selection: .receivedItems)
            return try XCTUnwrap(VehicleInventory(rows).cards.first { $0.group == group }).layers
        }
        XCTAssertEqual(try layers(.openings), ["door_frontleft_open", "window_frontleft_ventilatedooropened", "trunk_open"])
        XCTAssertEqual(try layers(.doors), ["door_frontleft_open"])
        XCTAssertEqual(try layers(.roof), ["sunroof_ventilate"])
        XCTAssertEqual(try layers(.openings, ["doorStatusFrontLeft": .map(["stringValue": .string("CLOSED")])]), ["trunk_open"])
        XCTAssertEqual(try layers(.roof, ["sunroofStatus": .map(["stringValue": .string("UNKNOWN")])]), [])
    }

    func testPressureMarkersUseReceivedWarnings() throws {
        let fields: [String: JSONValue] = [
            "tirepressure_front_left": .map(["value": .int(0), "unit": .string("BAR")]),
            "tire_marker_front_right": .map(["value": .int(2)]),
            "tire_marker_rear_left": .map(["value": .int(3), "status": .string("INVALID")]),
            "tire_marker_rear_right": .string("NO_WARNING")
        ]
        let vep: [String: JSONValue] = ["tireMarkerFrontLeft": .map(["intValue": .int(2)])]
        let rows = SignalRow.create(typedReadings: fields, vep: vep, selection: .receivedItems)
        let details = try XCTUnwrap(VehicleInventory(rows).cards.first)
        XCTAssertEqual(details.readings.count, 5)
        XCTAssertEqual(details.readings.filter { $0.warning == .warning }.map(\.position), [.frontRight])
        XCTAssertEqual(details.readings.first { $0.row.key == "tire_marker_rear_left" }?.text, "Lectura inválida")
    }

    private var tiresAndWindows: [String: JSONValue] {
        [
            "windowstatusfrontleft": .string("INTERMEDIATE"), "windowstatusfrontright": .string("CLOSED"),
            "windowstatusrearleft": .string("CLOSED"), "windowstatusrearright": .string("CLOSED"),
            "engine_hood_status": .string("CLOSED"), "decklidstatus": .string("OPEN"),
            "doorlockstatusdecklid": .string("UNLOCKED"), "window_status_overall": .string("OPEN"),
            "tirepressure_front_left": .map(["value": .decimal(2.4), "unit": .string("BAR")]),
            "tirepressure_front_right": .map(["value": .decimal(2.5), "unit": .string("BAR")]),
            "tirepressure_rear_left": .map(["value": .decimal(2.6), "unit": .string("BAR")]),
            "tirepressure_rear_right": .map(["value": .decimal(2.6), "unit": .string("BAR")]),
            "tire_press_meas_timestamp": .int(1_797_062_645)
        ]
    }

    func testWarningIndicatorPerTab() {
        func warnings(_ fields: [String: JSONValue], vep: [String: JSONValue] = [:]) -> [VehicleGroup] {
            let rows = SignalRow.create(typedReadings: fields, vep: vep, selection: .receivedItems)
            return VehicleInventory(rows).cards.filter(\.hasWarning).map(\.id)
        }
        XCTAssertEqual(warnings(tiresAndWindows), [.openings])
        XCTAssertEqual(warnings(["doorlockstatusvehicle": .string("VEHICLE_UNLOCKED"),
                                 "tire_marker_rear_right": .int(2), "sunroofstatus": .string("LIFTING_OPEN"),
                                 "precond_error": .int(4)]), [.tires, .doors, .roof, .cabin])
        let regularValues: [String: JSONValue] = [
            "window_status_overall": .string("CLOSED"), "doorlockstatusvehicle": .string("LOCKED"),
            "sunroofstatus": .string("UNKNOWN"), "precond_error": .int(0), "tire_marker_rear_right": .int(0),
            "tirepressure_front_left": .map(["value": .int(0), "unit": .string("BAR")]),
            "windowstatusfrontleft": .map(["value": .string("OPEN"), "status": .string("INVALID")])
        ]
        XCTAssertTrue(warnings(regularValues).isEmpty)
        XCTAssertEqual(warnings(regularValues, vep: ["windowStatusFrontLeft": .map(["stringValue": .string("OPEN")])]), [.openings])
    }

    func testOverviewStatusTabs() async throws {
        var fields = tiresAndWindows
        fields["sunroofstatus"] = .string("LIFTING_OPEN")
        fields["sunroof_status_front_blind"] = .string("COMPLETELY_CLOSED")
        fields["sunroof_status_rear_blind"] = .string("COMPLETELY_CLOSED")
        fields["precond_active"] = .bool(false)
        for (side, _) in VehiclePosition.sides {
            fields["doorstatus" + side] = .string("CLOSED")
            fields["doorlockstatus" + side] = .string("LOCKED")
        }
        let rows = SignalRow.create(typedReadings: fields, vep: [:], selection: .receivedItems)
        let cards = VehicleInventory(rows).cards
        XCTAssertEqual(cards.map(\.id), [.tires, .openings, .doors, .roof, .cabin])
        for width: CGFloat in [860, 500] {
            let compactLayout = width == 500
            let name = "Fichas-cenitales-resumen-\(Int(width))"
            var isPresented: String?
            let view = VehicleStatusSummary(cards: cards, photo: nil, open: { isPresented = $0.key })
                .environment(\.debug, true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(12)
                .background(Color(white: compactLayout ? 0.95 : 0.04))
                .environment(\.colorScheme, compactLayout ? .light : .dark)
            try await takeScreenshot(view, name: name, width: width, height: compactLayout ? 440 : 430) { panel in
                let height = panel.bounds.height
                @MainActor func select(_ index: Int) throws {
                    try self.click(in: panel, x: 12 + (CGFloat(index) + 0.5) * (width - 24) / 5, y: height - 34)
                    panel.layoutSubtreeIfNeeded()
                    panel.window?.displayIfNeeded()
                }
                try select(1)
                try self.attach(panel, name: name + "-ventanillas")
                XCTAssertNil(isPresented)
                let left: CGFloat = compactLayout ? 92 : 233
                let front: CGFloat = compactLayout ? 150 : 140
                try self.click(in: panel, x: left, y: height - front)
                XCTAssertEqual(isPresented, "windowstatusfrontleft")
                try select(2)
                try self.click(in: panel, x: left, y: height - front + 9)
                XCTAssertEqual(isPresented, "doorstatusfrontleft")
                try select(3)
                try self.attach(panel, name: name + "-techo")
                try select(4)
                try self.attach(panel, name: name + "-clima")
                try self.click(in: panel, x: left, y: height - (compactLayout ? 216 : 200))
                XCTAssertEqual(isPresented, "precond_active")
                try select(0)
                try self.click(in: panel, x: left, y: height - front)
                XCTAssertEqual(isPresented, "tirepressure_front_left")
            }
        }
    }

    func testTabKeepsSelectionUntilGroupDisappears() throws {
        var reading: SignalRow?
        func view(_ fields: [String: JSONValue]) -> some View {
            let rows = SignalRow.create(typedReadings: fields, vep: [:], selection: .receivedItems)
            return VehicleStatusSummary(cards: VehicleInventory(rows).cards, photo: nil, open: { reading = $0 })
                .environment(\.debug, true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 800, height: 420, alignment: .top)
        }
        var fields: [String: JSONValue] = [
            "tirepressure_front_left": .map(["value": .decimal(2.4), "unit": .string("BAR")]),
            "windowstatusfrontleft": .string("OPEN")
        ]
        let panel = NSHostingView(rootView: view(fields))
        let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 800, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = panel
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        try click(in: panel, x: 600, y: 396)
        try click(in: panel, x: 202, y: 293)
        XCTAssertEqual(reading?.summary, "Abierta")

        fields["windowstatusfrontleft"] = .string("CLOSED")
        fields["sunroofstatus"] = .string("OPEN")
        panel.rootView = view(fields)
        panel.layoutSubtreeIfNeeded()
        try click(in: panel, x: 202, y: 293)
        XCTAssertEqual(reading?.summary, "Cerrada")

        fields.removeValue(forKey: "windowstatusfrontleft")
        panel.rootView = view(fields)
        panel.layoutSubtreeIfNeeded()
        try click(in: panel, x: 202, y: 293)
        XCTAssertEqual(reading?.key, "tirepressure_front_left")
    }

    func testCollapsedTelemetryStatusInLightAndDarkModes() async throws {
        var fields = tiresAndWindows
        fields["doorstatusfrontleft"] = .string("CLOSED")
        fields["sunroofstatus"] = .string("LIFTING_OPEN")
        fields["precond_active"] = .bool(false)
        let rows = SignalRow.create(typedReadings: fields, vep: [:], selection: .receivedItems)
        XCTAssertEqual(Set(rows.compactMap { CardItem.find($0)?.group }),
                       Set(VehicleGroup.allCases.filter(\.withSchema)))
        for scheme in [ColorScheme.light, .dark] {
            var isPresented: String?
            let view = ReceivedSignals(rows: rows, searching: false, points: { _ in [] }, open: { isPresented = $0.id })
                .environment(\.debug, true)
                .padding(12).frame(width: 790, alignment: .leading)
                .background(scheme == .dark ? Color(white: 0.04) : Color(white: 0.95)).environment(\.colorScheme, scheme)
            let height = NSHostingView(rootView: view).fittingSize.height
            XCTAssertLessThan(height, 75, "A single row should replace the five top views")
            let name = scheme == .dark ? "Tarjetas-estado-oscuro" : "Tarjetas-estado-claro"
            try await takeScreenshot(view.frame(maxHeight: .infinity, alignment: .top), name: name, width: 790, height: 510) { panel in
                try self.click(in: panel, x: 18, y: panel.bounds.height - 24)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
                panel.layoutSubtreeIfNeeded()
                try self.attach(panel, name: name + "-desplegado")
                try self.click(in: panel, x: 85, y: panel.bounds.height - 78)
                XCTAssertEqual(isPresented, "Tipada/decklidstatus")
                try self.click(in: panel, x: 290, y: panel.bounds.height - 78)
                XCTAssertEqual(isPresented, "Tipada/doorlockstatusdecklid")
                try self.click(in: panel, x: 665, y: panel.bounds.height - 154)
                XCTAssertEqual(isPresented, "Tipada/tirepressure_front_left")
            }
        }
    }

    func testOverviewSignalSearchAtTwoWidths() async throws {
        let vep: [String: JSONValue] = ["windowStatusFrontRight": .map(["stringValue": .string("OPEN")])]
        let fields: [String: JSONValue] = ["windowstatusfrontright": .string("CLOSED")]
        let rows = SignalRow.create(typedReadings: fields, vep: vep, selection: .receivedItems)
        XCTAssertEqual(Set(rows.map(\.id)), ["Tipada/windowstatusfrontright", "VEP/windowStatusFrontRight"])
        for width: CGFloat in [376, 884] {
            var isPresented: String?
            let view = ReceivedSignals(rows: rows, searching: true, points: { _ in [] }, open: { isPresented = $0.id })
                .environment(\.debug, true)
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(white: 0.95)).environment(\.colorScheme, .light)
            try await takeScreenshot(view, name: "Search-cards-\(Int(width))", width: width, height: 130) { panel in
                let columns: CGFloat = width == 376 ? 2 : 5
                for (i, row) in rows.enumerated() {
                    let center = width * (CGFloat(i) + 0.5) / columns
                    try self.click(in: panel, x: center, y: panel.bounds.height - 35)
                    XCTAssertEqual(isPresented, row.id)
                }
            }
        }
    }

    func testTelemetryKeepsCardsMissingFromOverview() async throws {
        let fields: [String: JSONValue] = [
            "tanklevelpercent": .int(60), "rangeliquid": .int(350),
            "tank_level_ad_blue": .int(10), "range_ad_blue": .int(3200),
            "oillevel": .int(4), "oilwarninglevel": .string("OK"),
            "serviceintervaldays": .int(100), "serviceintervaldistance": .int(4800),
            "tirepressure_front_left": .map(["value": .int(0), "unit": .string("BAR")]),
            "campo_nuevo": .int(5)
        ]
        let rows = SignalRow.create(typedReadings: fields, vep: [:], selection: .receivedItems)
        var isPresented: String?
        let view = ReceivedSignals(rows: rows, searching: false, points: { _ in [] }, open: { isPresented = $0.key })
            .environment(\.debug, true)
            .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(white: 0.95)).environment(\.colorScheme, .light)
        try await takeScreenshot(view, name: "Telemetry-cards", width: 820, height: 460) { panel in
            try self.click(in: panel, x: 100, y: panel.bounds.height - 80)
            XCTAssertTrue(["rangeliquid", "tanklevelpercent"].contains(isPresented ?? ""))
            try self.click(in: panel, x: 500, y: panel.bounds.height - 80)
            XCTAssertTrue(["range_ad_blue", "tank_level_ad_blue"].contains(isPresented ?? ""))
            try self.click(in: panel, x: 100, y: panel.bounds.height - 194)
            XCTAssertTrue(["oillevel", "oilwarninglevel"].contains(isPresented ?? ""))
            try self.click(in: panel, x: 500, y: panel.bounds.height - 194)
            XCTAssertTrue(["serviceintervaldays", "serviceintervaldistance"].contains(isPresented ?? ""))
            try self.click(in: panel, x: 100, y: panel.bounds.height - 282)
            XCTAssertEqual(isPresented, "campo_nuevo")
        }
    }

    func testPanelWithServiceSeries() async throws {
        let store = try await mockService()
        let v = try XCTUnwrap(store.vehicle)
        let start = Date.now.addingTimeInterval(-48 * 60)
        for (i, charge) in [54, 54, 55, 55, 57, 57, 57, 58, 60, 60, 61, 62].enumerated() {
            let date = start.addingTimeInterval(Double(i * 4 * 60))
            func reading(_ value: Int, _ unitSymbol: String) -> JSONValue {
                .map(["value": .int(Int64(value)), "status": .string("VALUE_SET"), "unit": .string(unitSymbol),
                      "observedAt": .string(ISO8601DateFormatter().string(from: date))])
            }
            let fields = ["soc": reading(charge, "PERCENT"), "rangeelectric": reading(225 + i * 2, "KILOMETERS"),
                          "odo": reading(18405, "KILOMETERS"), "target_soc": reading(80, "PERCENT"),
                          "window_status_overall": .map(["value": .string("CLOSED")]),
                          "chargingstatus": .map(["value": .string("CHARGING")])]
            store.receive(.init(branch: .typed, sequence: Int64(i), changes: [
                .init(identifier: v.id, full: false, readings: fields)
            ]), at: date)
        }
        store.receive(.init(branch: .vep, sequence: 1, changes: [
            .init(identifier: v.id, full: false, readings: ["modo_de_carga": .string("Carga doméstica")])
        ]))
        XCTAssertEqual(store.series(vehicle: v.id, branch: .typed, key: "soc").count, 12)
        store.defaults.set(true, forKey: DebugMode.key)
        defer { store.defaults.removeObject(forKey: DebugMode.key) }
        try await takeScreenshot(SignalExplorer(v: v).environmentObject(store).modifier(DebugMode())
            .defaultAppStorage(store.defaults), name: "Telemetry-series") { panel in
            let window = try XCTUnwrap(panel.window)
            @MainActor func checkDetail(isOpen: Bool) {
                let deadline = Date(timeIntervalSinceNow: 3)
                while (window.attachedSheet != nil) != isOpen && Date.now < deadline {
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
                }
                XCTAssertEqual(window.attachedSheet != nil, isOpen)
            }
            XCTAssertNil(window.attachedSheet)
            // The status and warnings section sits directly below the header.
            try self.click(in: panel, x: 100, y: panel.bounds.height - 116)
            checkDetail(isOpen: true)
            store.defaults.set(false, forKey: DebugMode.key)
            checkDetail(isOpen: ProcessInfo.processInfo.environment["MERCHE_DEBUG"] != nil)
            if let detail = window.attachedSheet { window.endSheet(detail) }
        }
    }

    private func findMap(in view: NSView) -> MKMapView? {
        if let map = view as? MKMapView { return map }
        for child in view.subviews {
            if let map = findMap(in: child) { return map }
        }
        return nil
    }

    private func hasMarker(_ view: NSView, latitude: Double, longitude: Double) -> Bool {
        findMap(in: view)?.annotations.contains {
            abs($0.coordinate.latitude - latitude) < 0.00001
                && abs($0.coordinate.longitude - longitude) < 0.00001
        } == true
    }

    private func waitForMarker(in view: NSView, latitude: Double, longitude: Double) async throws {
        let limit = ContinuousClock.now + .seconds(3)
        while !hasMarker(view, latitude: latitude, longitude: longitude), ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(hasMarker(view, latitude: latitude, longitude: longitude))
    }

    private func takeScreenshot(_ view: some View, name: String, width: CGFloat = 840, height: CGFloat? = nil,
                                check: ((NSView) throws -> Void)? = nil) async throws {
        let frame = NSRect(x: 0, y: 0, width: width, height: height ?? (["Resumen", "Telemetry-series"].contains(name) ? 940 : 610))
        let panel = NSHostingView(rootView: view.frame(width: frame.width, height: frame.height))
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = panel
        if ["Resumen", "Telemetry-series"].contains(name) || name.hasPrefix("Garaje-") || name.hasPrefix("Tarjetas-") || name.hasPrefix("Fichas-cenitales") {
            window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
            window.orderBack(nil)
        }
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        panel.layoutSubtreeIfNeeded()
        if name == "Resumen" {
            try await waitForMarker(in: panel, latitude: 40.4154, longitude: -3.7074)
            let map = try XCTUnwrap(findMap(in: panel))
            let marker = try XCTUnwrap(map.annotations.first)
            let limit = ContinuousClock.now + .seconds(3)
            func mapCenter() -> CGPoint? {
                guard let view = map.view(for: marker) else { return nil }
                return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: map)
            }
            while abs((mapCenter()?.x ?? -1) - map.bounds.midX) > 2, ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            let view = try XCTUnwrap(map.view(for: marker))
            XCTAssertNotNil(view.window)
            let center = try XCTUnwrap(mapCenter())
            XCTAssertEqual(center.x, map.bounds.midX, accuracy: 2)
            XCTAssertEqual(center.y, map.bounds.midY, accuracy: 2)
            XCTAssertEqual(map.centerCoordinate.latitude, marker.coordinate.latitude, accuracy: 0.00005)
            XCTAssertGreaterThan(try XCTUnwrap(view.image).size.width, 8)
            window.displayIfNeeded()
        } else if name == "Telemetry-series" {
            func historyPicker(_ view: NSView) -> NSPopUpButton? {
                if let selector = view as? NSPopUpButton, selector.title == "Batería · %" { return selector }
                return view.subviews.lazy.compactMap(historyPicker).first
            }
            let limit = ContinuousClock.now + .seconds(3)
            while historyPicker(panel) == nil, ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            // The chart finishes querying and rendering after selection of the first signal.
            try await Task.sleep(for: .milliseconds(180))
            window.displayIfNeeded()
            panel.layoutSubtreeIfNeeded()
            let selector = try XCTUnwrap(historyPicker(panel))
            // Without the indicator row, the picker sits in the upper half of this window.
            XCTAssertGreaterThan(selector.convert(selector.bounds, to: nil).midY, panel.bounds.midY)
        }
        try attach(panel, name: name)
        try check?(panel)
    }

    @discardableResult
    private func attach(_ panel: NSView, name: String) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
        panel.cacheDisplay(in: panel.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        // Compressed size depends on display scale. Check the PNG contents.
        let image = try XCTUnwrap(NSBitmapImageRep(data: data), name)
        let background = try XCTUnwrap(image.colorAt(x: 0, y: 0), name)
        let rows = stride(from: 0, to: image.pixelsHigh, by: max(1, image.pixelsHigh / 100))
        let columns = stride(from: 0, to: image.pixelsWide, by: max(1, image.pixelsWide / 100))
        XCTAssertTrue(rows.contains { y in
            columns.contains { x in image.colorAt(x: x, y: y) != background }
        }, "Captura uniforme: \(name)")
        let capture = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
        return bitmap
    }
}
