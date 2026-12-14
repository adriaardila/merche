import MapKit
import SwiftUI

struct MapDimensions: Equatable {
    let length: Double
    let width: Double

    static let generic = Self(length: 4.6, width: 2)

    static func vehicleSpecific(_ vehicle: Vehicle) -> Self {
        let fields = vehicle.fields
        let sections = [fields, fields["metadata"]?.object, fields["technicalData"]?.object,
                        fields["salesRelatedInformation"]?.object].compactMap { $0 }
        for section in sections {
            for source in [section["vehicleDimensions"]?.object, section["dimensions"]?.object, section].compactMap({ $0 }) {
                if let measurements = read(source) { return measurements }
            }
        }
        return .generic
    }

    private static func read(_ fields: [String: JSONValue]) -> Self? {
        func meters(_ names: [String], range: ClosedRange<Double>) -> Double? {
            for name in names {
                for key in [name + "Mm", name + "InMm", name] {
                    guard let itemValue = fields[key] else { continue }
                    let value = itemValue.object?["value"] ?? itemValue
                    guard let n = value.number ?? value.text.flatMap({ Double($0.replacingOccurrences(of: ",", with: ".")) }) else { continue }
                    let unitSymbol = key.hasSuffix("Mm") ? "mm" : (itemValue.object?["unit"] ?? fields["unit"])?.text?.lowercased()
                    let measurement: Double
                    switch unitSymbol {
                    case "m", "meter", "meters": measurement = n
                    case "cm", "centimeter", "centimeters": measurement = n / 100
                    case "mm", "millimeter", "millimeters": measurement = n / 1000
                    case nil: measurement = n >= 1000 ? n / 1000 : n
                    default: continue
                    }
                    if range.contains(measurement) { return measurement }
                }
            }
            return nil
        }
        guard let length = meters(["vehicleLength", "length"], range: 0.5...30),
              let width = meters(["vehicleWidthWithMirrors", "vehicleWidthIncludingMirrors", "widthWithMirrors", "widthIncludingMirrors",
                                  "vehicleWidth", "width"], range: 0.5...5),
              length >= width else { return nil }
        return Self(length: length, width: width)
    }
}

struct VehicleMap: View {
    let vehicle: Vehicle
    let location: VehicleLocation
    let silhouette: CGImage?
    @State private var centerRequest = 0

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label { Text("Última ubicación") } icon: {
                        Image(.carLocation)
                            .resizable().scaledToFit().frame(width: 22, height: 22)
                    }.font(.headline)
                    Spacer()
                    if let timestamp = location.observedAt {
                        Text(formattedDate(timestamp)).font(.caption).foregroundStyle(.secondary)
                    }
                    Button { centerRequest += 1 } label: {
                        Label { Text("Centrar en el vehículo") } icon: {
                            Image(.carMarker).resizable().scaledToFit().frame(width: 20, height: 20)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .help(tr("Centrar en el vehículo"))
                }
                InteractiveMap(name: vehicle.licensePlate ?? vehicle.name, location: location,
                               silhouette: silhouette, dimensions: .vehicleSpecific(vehicle),
                               centerRequest: centerRequest)
                    .frame(height: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

private struct InteractiveMap: NSViewRepresentable {
    let name: String
    let location: VehicleLocation
    let silhouette: CGImage?
    let dimensions: MapDimensions
    let centerRequest: Int

    func makeNSView(context: Context) -> SummaryMap {
        let map = SummaryMap()
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsZoomControls = true
        map.showsScale = true
        map.delegate = map
        map.setVisibleMapRect(.world, animated: false)
        return map
    }

    func updateNSView(_ map: SummaryMap, context: Context) {
        // MapKit may resize the map when centering or changing the annotation. Wait
        // for SwiftUI to finish laying out the overview before updating the visible region.
        DispatchQueue.main.async { [weak map] in
            map?.update(name: name, location: location, silhouette: silhouette,
                        dimensions: dimensions, centerRequest: centerRequest)
        }
    }
}

private final class SummaryMap: MKMapView, MKMapViewDelegate {
    private var annotation: MKPointAnnotation?
    private var lastCenter = 0
    private var silhouette: CGImage?
    private var dimensions: MapDimensions?
    private var heading: Double?

    func update(name: String, location: VehicleLocation, silhouette: CGImage?,
                dimensions: MapDimensions, centerRequest: Int) {
        self.silhouette = silhouette
        self.dimensions = dimensions
        heading = location.heading
        let center = annotation == nil || lastCenter != centerRequest
        lastCenter = centerRequest
        let point = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        if let annotation {
            if annotation.title != name { annotation.title = name }
            let previous = annotation.coordinate
            if previous.latitude != point.latitude || previous.longitude != point.longitude {
                // Follow the car while its previous position remains centered.
                let pixel = convert(previous, toPointTo: self)
                let centered = hypot(pixel.x - bounds.midX, pixel.y - bounds.midY) < 2
                annotation.coordinate = point
                if centered && !center { setCenter(point, animated: false) }
            }
        } else {
            let newAnnotation = MKPointAnnotation()
            newAnnotation.coordinate = point
            newAnnotation.title = name
            annotation = newAnnotation
            addAnnotation(newAnnotation)
        }
        if center {
            setRegion(MKCoordinateRegion(center: point, latitudinalMeters: 70, longitudinalMeters: 70), animated: false)
        }
        updateSymbol()
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let vehicleAnnotation = self.annotation, annotation === vehicleAnnotation else { return nil }
        let identifier = "vehicle"
        let view = dequeueReusableAnnotationView(withIdentifier: identifier) as? VehicleAnnotationView
            ?? VehicleAnnotationView(annotation: annotation, reuseIdentifier: identifier)
        view.annotation = annotation
        view.canShowCallout = true
        configure(view, for: vehicleAnnotation)
        return view
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { updateSymbol() }

    private func updateSymbol() {
        if let annotation, let view = view(for: annotation) as? VehicleAnnotationView { configure(view, for: annotation) }
    }

    private func configure(_ view: VehicleAnnotationView, for annotation: MKPointAnnotation) {
        guard let dimensions else { return }
        let pointsPerMeter = MKMapPointsPerMeterAtLatitude(annotation.coordinate.latitude) * bounds.width / visibleMapRect.width
        view.update(silhouette: silhouette, dimensions: dimensions, pointsPerMeter: pointsPerMeter,
                    heading: heading, name: annotation.title ?? tr("Vehículo"))
    }

    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        let position = convert(event.locationInWindow, from: nil)
        let anchor = MKMapPoint(convert(position, toCoordinateFrom: self))
        let rect = visibleMapRect
        let steps = max(-8, min(8, event.scrollingDeltaY))
        let scale = min(pow(0.82, steps), MKMapRect.world.width / rect.width)
        let zoomedRect = MKMapRect(x: anchor.x + (rect.minX - anchor.x) * scale,
                                   y: anchor.y + (rect.minY - anchor.y) * scale,
                                   width: rect.width * scale, height: rect.height * scale)
        setVisibleMapRect(zoomedRect, animated: false)
    }
}

final class VehicleAnnotationView: MKAnnotationView {

    private static let star: NSImage = {
        let render = ImageRenderer(content: MercedesStar(side: 24).padding(2).background(.white, in: Circle()))
        render.scale = 2
        return render.nsImage ?? VehicleAnnotationView.point
    }()

    private static let point = NSImage(size: CGSize(width: 14, height: 14), flipped: false) { rect in
        let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1.25, dy: 1.25))
        NSColor.systemBlue.setFill()
        circle.fill()
        NSColor.white.setStroke()
        circle.lineWidth = 2
        circle.stroke()
        return true
    }

    private var lastBase: CGImage?
    private var lastSize = CGSize.zero
    private var lastHeading: Double?
    private let captionText = NSTextField(labelWithString: "")

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        clipsToBounds = false
        captionText.font = .systemFont(ofSize: 10, weight: .semibold)
        captionText.drawsBackground = true
        captionText.backgroundColor = .windowBackgroundColor.withAlphaComponent(0.9)
        captionText.alignment = .center
        captionText.setAccessibilityElement(false)
        addSubview(captionText)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let y = isFlipped ? bounds.maxY + 2 : bounds.minY - captionText.frame.height - 2
        captionText.setFrameOrigin(.init(x: bounds.midX - captionText.frame.width / 2, y: y))
    }

    func update(silhouette: CGImage?, dimensions: MapDimensions, pointsPerMeter: Double,
                heading: Double?, name: String) {
        let detail = heading.map { tr("Rumbo %@°", formattedNumber($0)) } ?? tr("Sin rumbo recibido")
        let help = name + " · " + detail
        if toolTip != help {
            toolTip = help
            setAccessibilityLabel(help)
        }
        if captionText.stringValue != name {
            captionText.stringValue = name
            captionText.sizeToFit()
            needsLayout = true
        }
        let size = CGSize(width: dimensions.width * pointsPerMeter, height: dimensions.length * pointsPerMeter)
        let scaled = (8...4096).contains(size.height)
        guard let heading, scaled, let base = silhouette else {
            let symbol = scaled && silhouette == nil ? Self.star : Self.point
            if image !== symbol { image = symbol }
            lastBase = nil
            return
        }
        guard lastBase !== base || lastSize != size || lastHeading != heading else { return }
        lastBase = base
        lastSize = size
        lastHeading = heading

        // AppKit's Y axis points north. Compass headings increase toward the east.
        let angle = -heading * .pi / 180
        let wrapper = CGRect(origin: .zero, size: size).applying(CGAffineTransform(rotationAngle: angle)).size
        image = NSImage(size: wrapper, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: angle)
            ctx.interpolationQuality = .high
            ctx.draw(base, in: CGRect(x: -size.width / 2, y: -size.height / 2,
                                      width: size.width, height: size.height))
            ctx.restoreGState()
            return true
        }
    }
}
