import SwiftUI

private func cardBlue(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.41, green: 0.80, blue: 1) : Color(red: 0.02, green: 0.41, blue: 0.65)
}

private extension VehicleGroup {
    var tabName: String {
        switch self {
        case .openings: tr("Ventanillas")
        case .doors: tr("Puertas")
        case .roof: tr("Techo")
        case .cabin: tr("Clima")
        default: tr(rawValue)
        }
    }

    var image: Image {
        switch self {
        case .tires: Image(.tirePressure)
        case .openings: Image(.carBody)
        case .doors: Image(.locked)
        case .roof: Image(.sunroof)
        case .cabin: Image(.climateControl)
        case .fuel: Image(.refueling)
        case .adBlue: Image(.adBlueLevel)
        case .oil: Image(systemName: "oilcan")
        case .maintenance: Image(.workshopService)
        }
    }
}

private extension CardReading {
    var captionText: String {
        switch position {
        case .hood: tr("Capó")
        case .tailgate: primary ? tr("Portón") : tr("Cierre del portón")
        case .frontCenter, .rearCenter: temperature == nil ? label : position.map { tr($0.rawValue) } ?? label
        default: label
        }
    }

    var requiresLabel: Bool {
        guard !primary, row.bodyPart != .doorLock else { return false }
        return row.enumValue?.kind != "TireMarkerEnumAttribute$TireMarker" || row.normalizedKey.contains("inner")
    }
}

struct ReceivedSignals: View {
    let rows: [SignalRow]
    let searching: Bool
    let points: (SignalRow) -> [GarageStore.Point]
    let open: (SignalRow) -> Void

    var body: some View {
        // The five overview tabs already display these signals with the vehicle.
        let groups = Dictionary(grouping: rows) { CardItem.find($0)?.group.withSchema == true }
        let inOverview = groups[true] ?? []
        let inventory = VehicleInventory(groups[false] ?? [])
        let individualValues = searching ? inventory.individualValues + inOverview : inventory.individualValues
        VStack(alignment: .leading, spacing: 10) {
            if !inventory.cards.isEmpty {
                CardLayout(minimum: 352, space: 12) {
                    ForEach(inventory.cards) { details in
                        TelemetryCardView(details: details, photo: nil, open: open)
                    }
                }
            }
            if !individualValues.isEmpty {
                SignalGrid(rows: individualValues, points: points, open: open)
            }
            if !searching, !inOverview.isEmpty {
                DisclosureGroup {
                    SignalGrid(rows: inOverview, points: points, open: open)
                        .padding(.top, 6)
                } label: {
                    HStack {
                        Text("Estado del vehículo")
                        Text(inOverview.count, format: .number).monospacedDigit().foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
            }
        }
    }
}

struct VehicleStatusSummary: View {
    let cards: [TelemetryCard]
    let photo: VehiclePhoto?
    let open: (SignalRow) -> Void
    @State private var selection: VehicleGroup?

    var body: some View {
        if let current = cards.first(where: { $0.id == selection }) ?? cards.first {
            TelemetryCardView(details: current, photo: photo, open: open,
                                tabs: StatusTabs(cards: cards, activeGroup: current.id, select: { selection = $0 }))
                .onChange(of: cards.map(\.id), initial: true) { _, _ in
                    selection = current.id
                }
        }
    }
}

private struct StatusTabs: View {
    let cards: [TelemetryCard]
    let activeGroup: VehicleGroup
    let select: (VehicleGroup) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(compactLayout: false)
            row(compactLayout: true)
        }
        .background(alignment: .bottom) { Divider() }
    }

    private func row(compactLayout: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(cards) { details in
                let group = details.group
                let current = group == activeGroup
                let warning = details.hasWarning
                let description = tr(group.rawValue) + (warning ? tr(" · Hay avisos") : "")
                Button { select(group) } label: {
                    let layout = compactLayout ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 7))
                    layout {
                        group.image.resizable().scaledToFit().frame(width: 19, height: 19)
                        Text(group.tabName).font(.system(size: compactLayout ? 11 : 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(current ? cardBlue(scheme) : .secondary)
                    .overlay(alignment: compactLayout ? .top : .trailing) {
                        if warning {
                            Circle().fill(.orange).frame(width: 8, height: 8)
                                .offset(x: compactLayout ? 18 : 14, y: compactLayout ? 1 : 0)
                        }
                    }
                    .frame(minWidth: compactLayout ? 82 : 142, maxWidth: .infinity, minHeight: compactLayout ? 57 : 47)
                    .background(current ? cardBlue(scheme).opacity(0.065) : .clear)
                    .overlay(alignment: .bottom) {
                        if current { Capsule().fill(cardBlue(scheme)).frame(height: 2).padding(.horizontal, 12) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(description)
                .accessibilityLabel(description)
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }
}

private struct TelemetryCardView: View {
    let details: TelemetryCard
    let photo: VehiclePhoto?
    let open: (SignalRow) -> Void
    var tabs: StatusTabs?
    @Environment(\.colorScheme) private var scheme
    @State private var highlighted: CardReading.ID?

    private var blue: Color { cardBlue(scheme) }
    private var inOverview: Bool { tabs != nil }
    private let diagramHeight: CGFloat = 236
    private let carSpace: CGFloat = 170

    var body: some View {
        let zones = Dictionary(grouping: details.readings, by: \.position)
        let central = VehiclePosition.allCases.filter { !$0.sideView }.flatMap { zones[$0] ?? [] }
        let sideViews = VehiclePosition.sides.contains { zones[$0.position] != nil }
        let generalOnly = !sideViews && central.isEmpty
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        VStack(spacing: 0) {
            if let tabs {
                tabs
            } else {
                HStack(spacing: 10) {
                    details.group.image.resizable().scaledToFit().frame(width: 21, height: 21)
                        .foregroundStyle(blue).accessibilityHidden(true)
                    Text(tr(details.group.rawValue)).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 17).padding(.top, 16)
            }

            if inOverview {
                VStack(spacing: 0) {
                    if sideViews {
                        axis(.frontLeft, .frontRight, zones: zones)
                        axis(.rearLeft, .rearRight, zones: zones)
                    } else {
                        besideCar(generalOnly ? zones[nil] ?? [] : central)
                    }
                }
                .frame(maxWidth: 620, minHeight: diagramHeight)
                .overlay(alignment: .top) {
                    car(zones).frame(height: diagramHeight)
                }
                .padding(.horizontal, 10).padding(.vertical, 12)
                if sideViews && !central.isEmpty {
                    Divider().padding(.horizontal, 16)
                    data(central).padding(.horizontal, 17).padding(.vertical, 12)
                }
            } else {
                data(details.readings, inFooter: true).padding(17)
            }

            if inOverview, !generalOnly, let generalItems = zones[nil] {
                data(generalItems, inFooter: true)
                    .padding(.horizontal, 17).padding(.vertical, 11)
                    .background(blue.opacity(scheme == .dark ? 0.07 : 0.045))
                    .overlay(alignment: .top) { Divider() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(scheme == .dark ? Color(red: 0.075, green: 0.10, blue: 0.125) : Color(nsColor: .controlBackgroundColor))
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false) }
        .onChange(of: details.id) { _, _ in highlighted = nil }
    }

    private typealias Zones = [VehiclePosition?: [CardReading]]

    private func besideCar(_ readings: [CardReading]) -> some View {
        let half = (readings.count + 1) / 2
        return HStack(spacing: carSpace) {
            ForEach(0..<2, id: \.self) { side in
                VStack(spacing: 22) {
                    ForEach(side == 0 ? readings.prefix(half) : readings.dropFirst(half)) { reading in
                        button(reading, neighbors: readings) { branch in
                            VStack(spacing: 4) {
                                Text([reading.captionText, branch].compactMap { $0 }.joined(separator: " · "))
                                    .font(.callout).foregroundStyle(.secondary)
                                value(reading, highlighted: true)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity)
            }
        }.multilineTextAlignment(.center)
    }

    // Align both positions on each axle even when only one reading is available.
    private func axis(_ left: VehiclePosition, _ right: VehiclePosition, zones: Zones) -> some View {
        HStack(spacing: carSpace) {
            ForEach([left, right], id: \.self) { position in
                let readings = (zones[position] ?? []).sorted { $0.primary && !$1.primary }
                sideView(position, readings: readings)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: diagramHeight / 2, maxHeight: .infinity)
    }

    private func sideView(_ position: VehiclePosition, readings: [CardReading]) -> some View {
        VStack(spacing: 4) {
            if !readings.isEmpty {
                Text(tr(position.rawValue))
                    .font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            ForEach(readings) { reading in
                button(reading, neighbors: readings) { branch in
                    VStack(spacing: 3) {
                        if reading.requiresLabel { Text(reading.label).font(.caption).foregroundStyle(.secondary) }
                        if let branch {
                            HStack(spacing: 4) {
                                Text(branch).font(.caption).foregroundStyle(.secondary)
                                value(reading)
                            }
                        } else {
                            value(reading, highlighted: reading.primary)
                        }
                        if details.group == .tires, reading.primary, let timestamp = reading.row.reading?.observedAt {
                            Text(formattedDate(timestamp)).font(.caption2).foregroundStyle(.secondary)
                                .monospacedDigit().minimumScaleFactor(0.9)
                        }
                    }.frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder private func data(_ readings: [CardReading], inFooter: Bool = false) -> some View {
        if inFooter, let unique = readings.first, readings.count == 1 {
            button(unique, neighbors: readings) { _ in
                HStack(spacing: 6) {
                    if unique.label == tr("Última medición") {
                        Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    Text(unique.captionText).foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    value(unique)
                }.font(.callout)
            }
        } else {
            let minimum: CGFloat = inFooter || readings.count != 3 ? 136 : 96
            let columns = inOverview && readings.count <= 3
                ? Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: readings.count)
                : [GridItem(.adaptive(minimum: minimum), spacing: 10, alignment: .topLeading)]
            LazyVGrid(columns: columns,
                      alignment: .leading, spacing: 12) {
                ForEach(readings) { reading in
                    button(reading, neighbors: readings) { branch in
                        VStack(alignment: inOverview ? .center : .leading, spacing: 4) {
                            Text([reading.captionText, branch].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                            value(reading)
                        }
                        .multilineTextAlignment(inOverview ? .center : .leading)
                        .frame(maxWidth: .infinity, alignment: inOverview ? .center : .leading)
                    }
                }
            }
        }
    }

    private func button(_ reading: CardReading, neighbors: [CardReading],
                        @ViewBuilder content: (String?) -> some View) -> some View {
        let row = reading.row
        let duplicate = neighbors.contains { $0.row.branch != row.branch && $0.captionText == reading.captionText }
        let branch = duplicate ? row.branchSuffix : nil
        return InspectableReading { open(row) } content: {
            content(branch).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
        }
        .background {
            if highlighted == reading.id {
                RoundedRectangle(cornerRadius: 6).fill(blue.opacity(0.1)).padding(-3)
            }
        }
        .onHover { inside in
            if inside { highlighted = reading.id }
            else if highlighted == reading.id { highlighted = nil }
        }
        .help([row.titleWithBranch, row.reading?.observedAt.map(formattedDate)].compactMap { $0 }.joined(separator: " · "))
        .accessibilityLabel(Text([reading.position.map { tr($0.rawValue) }, reading.label, branch].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text([reading.text, row.reading?.observedAt.map(formattedDate)].compactMap { $0 }.joined(separator: ", ")))
    }

    @ViewBuilder private func value(_ reading: CardReading, highlighted: Bool = false) -> some View {
        if highlighted, details.group == .tires, let measurement = reading.row.reading,
           let n = measurement.magnitude, measurement.format(n) == reading.text {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(formattedNumber(n)).font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit()
                if !measurement.unitSymbol.isEmpty {
                    Text(measurement.unitSymbol).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                }
            }
        } else if let temperature = reading.temperature {
            VStack(alignment: reading.position?.sideView == true ? .center : .leading, spacing: 2) {
                Text(temperature).font(highlighted ? .title3.weight(.semibold) : .callout.weight(.medium)).monospacedDigit()
                if let activity = reading.activity { Text(activity).font(.caption).foregroundStyle(.secondary) }
            }
        } else {
            HStack(spacing: 4) {
                if reading.row.bodyPart == .doorLock, let status = reading.row.displayState {
                    status.icon.image.resizable().scaledToFit().frame(width: 13, height: 13).accessibilityHidden(true)
                }
                Text(reading.text).monospacedDigit()
            }
            .font(.system(size: highlighted ? 15 : 12, weight: highlighted ? .semibold : .medium))
            .foregroundStyle(warningColor(reading.warning) ?? .primary)
        }
    }

    private func warningColor(_ tone: DisplayState.Tone?) -> Color? {
        switch tone {
        case .warning: scheme == .dark ? .orange : Color(red: 0.68, green: 0.32, blue: 0.01)
        case .alert: .red
        default: nil
        }
    }

    private func annotation(_ readings: [CardReading]) -> Color? {
        let warnings = readings.compactMap(\.warning)
        if warnings.contains(.alert) { return .red }
        if warnings.contains(.warning) { return .orange }
        return readings.contains { $0.id == highlighted } ? blue : nil
    }

    @ViewBuilder private func car(_ zones: Zones) -> some View {
        if let photo, let base = photo.mapSilhouette {
            let layers = details.layers.compactMap { photo.topViewLayers[$0] }
            // Use the same scale on every tab, including when a door or the tailgate extends outward.
            let fallbackValue = (tabs?.cards ?? [details]).flatMap(\.layers).compactMap { photo.topViewLayers[$0] }
            let bounds = fallbackValue.reduce(CGRect(x: 0, y: 0, width: 1, height: 1)) { $0.union($1.frameRect) }
            let maxWidth = min(108, 80 / max(0.5 - bounds.minX, bounds.maxX - 0.5))
            let maxHeight = 112 / max(0.5 - bounds.minY, bounds.maxY - 0.5)
            let scale = min(maxWidth / CGFloat(base.width), maxHeight / CGFloat(base.height))
            let width = CGFloat(base.width) * scale, height = CGFloat(base.height) * scale
            Image(decorative: base, scale: 1).resizable().interpolation(.high)
                .frame(width: width, height: height)
                .overlay(alignment: .topLeading) {
                    ForEach(layers.indices, id: \.self) { i in
                        let layer = layers[i]
                        Image(decorative: layer.image, scale: 1).resizable().interpolation(.high)
                            .frame(width: width * layer.frameRect.width, height: height * layer.frameRect.height)
                            .offset(x: width * layer.frameRect.minX, y: height * layer.frameRect.minY)
                    }
                }
                .compositingGroup()
                .shadow(color: .black.opacity(scheme == .dark ? 0.46 : 0.23), radius: 5, y: 4)
                .overlay {
                    ForEach(VehiclePosition.allCases, id: \.self) { position in
                        if let readings = zones[position], let tone = annotation(readings) {
                            let point = position.anchorPoint(in: details.group, photo: photo)
                            Circle().fill(tone).frame(width: 9, height: 9)
                                .overlay { Circle().stroke(.white, lineWidth: 1.5) }
                                .background { Circle().fill(tone.opacity(0.22)).padding(-5) }
                                .position(x: width * point.x, y: height * point.y)
                        }
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
        } else {
            MercedesStar()
        }
    }
}
