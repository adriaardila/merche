import AppKit
import SwiftUI

struct VehicleHeader: View {
    let vehicle: Vehicle
    @EnvironmentObject private var store: GarageStore
    @State private var views: [ShowroomView] = []
    @State private var selection = ShowroomView.coverAngle
    @GestureState private var drag: Int?

    private var fixedView: ShowroomView? {
        views.min { ShowroomView.distance($0.degrees, selection) < ShowroomView.distance($1.degrees, selection) }
    }

    private var photo: VehiclePhoto? {
        if let drag, let view = views.first(where: { $0.degrees == drag }) { return view.photo }
        return fixedView?.photo ?? store.images[vehicle.id]?[.exterior]
    }

    var body: some View {
        header
            .overlay {
                if views.count > 1, let start = fixedView?.degrees {
                    GeometryReader { area in
                        Color.clear.contentShape(Rectangle())
                            .gesture(rotation(from: start, width: area.size.width))
                            .modifier(RotationCursor())
                            .help(tr("Arrastra horizontalmente para girar el vehículo"))
                    }
                }
            }
            .transaction { $0.animation = nil }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("Vista exterior de %@", vehicle.name))
            .accessibilityHidden(photo == nil)
            .task { await load() }
    }

    private func rotation(from start: Int, width: CGFloat) -> some Gesture {
        let availableAngles = views.map(\.degrees)
        func destination(_ gesture: DragGesture.Value) -> Int? {
            let delta = gesture.translation
            guard abs(delta.width) > abs(delta.height) else { return nil }
            return ShowroomView.angle(from: start, offset: delta.width, width: width, availableAngles: availableAngles)
        }
        return DragGesture(minimumDistance: 3)
            .updating($drag) { gesture, temporary, _ in temporary = destination(gesture) }
            .onEnded { gesture in
                guard let degrees = destination(gesture), degrees != start else { return }
                selection = degrees
                store.saveAngle(degrees, for: vehicle.id)
            }
    }

    private func load() async {
        guard store.source == .service else { return }
        selection = store.headerAngle(for: vehicle.id) ?? ShowroomView.coverAngle
        do {
            let seriesData = try await store.showroomViews(for: vehicle.id) { views = $0 }
            if !seriesData.isEmpty { views = seriesData }
        } catch is CancellationError {
            return
        } catch {
            // Keep the cached photo if the catalog request fails.
        }
        if views.isEmpty && !Task.isCancelled {
            await store.loadImage(.exterior, for: vehicle.id)
        }
    }

    private var ratio: CGFloat {
        guard let photo, !photo.hasTransparency else { return 2.6 }
        // Keep at least two thirds of the height, including for 4:3 variants.
        return min(2.6, 1.5 * photo.pixels.width / photo.pixels.height)
    }

    private var header: some View {
        Color.clear.aspectRatio(ratio, contentMode: .fit)
            .overlay {
                GeometryReader { area in
                    if let photo, !photo.hasTransparency {
                        // In the 16:9 showroom image the vehicle body sits below center.
                        // Crop mostly from the ceiling and leave some floor below the wheels.
                        let width = area.size.width
                        let height = width * photo.pixels.height / photo.pixels.width
                        photo.representation.resizable().scaledToFill()
                            .frame(width: width, height: area.size.height, alignment: .top)
                            .offset(y: -max(0, height - area.size.height) * 0.84)
                    } else if let photo {
                        Image("Platform").resizable().scaledToFill()
                            .frame(width: area.size.width, height: area.size.height)
                            .overlay {
                                FamilyBackground(vehicle: vehicle)
                                    .mask(LinearGradient(colors: [.black, .black.opacity(0.75), .clear],
                                                         startPoint: .top, endPoint: .bottom))
                            }
                            .overlay {
                                photo.representation.resizable().scaledToFit().padding(.vertical, area.size.height * 0.09)
                            }
                    } else {
                        MercedesStar().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .clipped()
    }
}

private struct RotationCursor: ViewModifier {
    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                if NSCursor.current !== Self.rotation { Self.rotation.set() }
            case .ended:
                restore()
            }
        }
        .onDisappear { restore() }
    }

    private func restore() {
        if NSCursor.current === Self.rotation { NSCursor.arrow.set() }
    }

    private static let rotation: NSCursor = {
        let image = NSImage(size: NSSize(width: 30, height: 24), flipped: true) { rect in
            let arrows = NSBezierPath()
            arrows.lineCapStyle = .round
            arrows.lineJoinStyle = .round
            for direction: CGFloat in [1, -1] {
                func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                    NSPoint(x: rect.midX + direction * x, y: rect.midY + direction * y)
                }
                arrows.move(to: point(-12, 1))
                arrows.curve(to: point(7, -5), controlPoint1: point(-13, -5), controlPoint2: point(-2, -8))
                arrows.move(to: point(4, -9.5))
                arrows.line(to: point(7, -5))
                arrows.line(to: point(2, -2.5))
            }
            NSColor.white.setStroke()
            arrows.lineWidth = 4.5
            arrows.stroke()
            NSColor.black.setStroke()
            arrows.lineWidth = 2.25
            arrows.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: image.size.width / 2, y: image.size.height / 2))
    }()
}
