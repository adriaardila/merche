import SwiftUI

private func panelColor(light: NSColor, dark: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    })
}

private let panelBackground = panelColor(light: .windowBackgroundColor, dark: .init(srgbRed: 0.045, green: 0.066, blue: 0.083, alpha: 1))
private let surface = panelColor(light: .controlBackgroundColor, dark: .init(srgbRed: 0.079, green: 0.108, blue: 0.131, alpha: 1))
private let mint = panelColor(light: .init(srgbRed: 0, green: 0.46, blue: 0.34, alpha: 1),
                              dark: .init(srgbRed: 0.40, green: 0.90, blue: 0.75, alpha: 1))
private let sky = panelColor(light: .systemBlue, dark: .init(srgbRed: 0.48, green: 0.78, blue: 0.99, alpha: 1))
private let amber = panelColor(light: .init(srgbRed: 0.75, green: 0.39, blue: 0.02, alpha: 1),
                              dark: .init(srgbRed: 1.0, green: 0.75, blue: 0.43, alpha: 1))

private extension View {
    func panelSurface() -> some View {
        background(surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.10)) }
    }
}

struct TelemetryPanel: View {
    let vehicle: Vehicle
    let cards: VehicleCards
    let visibleItems: [SignalRow]
    @Binding var searchText: String
    @Binding var catalog: Bool
    let open: (SignalRow) -> Void
    @EnvironmentObject private var store: GarageStore
    @State private var allStatuses = false

    private var source: String {
        switch store.source {
        case .file(let name): return name
        case .service: return store.account(for: vehicle.id).map { "Mercedes me · " + $0.name } ?? "Mercedes me"
        case .empty: return tr("Sin fuente")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(source, systemImage: store.source == .service ? "antenna.radiowaves.left.and.right" : "doc")
                        .font(.headline)
                    Spacer()
                    if let status = store.telemetryStatus {
                        Text(status).font(.caption).multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary).frame(maxWidth: 250, alignment: .trailing)
                    }
                }
                statusPanel
                ComparedMeasurements(groups: SignalComparison.create(receivedItems), open: open)
                if store.source == .service && (catalog || !receivedItems.isEmpty) {
                    HistoryView(vehicle: vehicle.id, initialKey: cards.initialHistoryKey,
                                  receivedSignals: catalog ? nil : Set(receivedItems.map(\.id)))
                        .padding(16).panelSurface()
                }
                inventory
            }.padding(20)
        }
        .background(panelBackground)
    }

    private var receivedItems: [SignalRow] { cards.rows }

    @ViewBuilder private var statusPanel: some View {
        let states = receivedItems.filter { row in
            row.normalizedKey != "fullupdate" && CardItem.find(row) == nil && row.displayState != nil
        }
        if !states.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Estados y avisos", systemImage: "switch.2").font(.headline)
                    Spacer()
                    if states.count > 6 {
                        Button(allStatuses ? tr("Ver menos") : tr("Ver los %@", states.count)) { allStatuses.toggle() }
                    }
                }
                let columns = states.count < 4
                    ? Array(repeating: GridItem(.flexible(), spacing: 10), count: states.count)
                    : [GridItem(.adaptive(minimum: 165), spacing: 10)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    ForEach(allStatuses ? states : Array(states.prefix(6))) { row in
                        if let status = row.displayState {
                            InspectableReading { open(row) } content: {
                                HStack(spacing: 10) {
                                    StatusIcon(status: status).frame(width: 32, height: 32)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        if let level = status.levelColor {
                                            ColorLevelIndicator(level: level).font(.headline)
                                        } else {
                                            Text(status.text).font(.headline).lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }.padding(9).frame(maxWidth: .infinity, minHeight: 55, alignment: .leading)
                                    .background(panelBackground, in: RoundedRectangle(cornerRadius: 6))
                            }
                            .help(row.titleWithBranch)
                        }
                    }
                }
            }.padding(16).panelSurface()
        }
    }

    private func points(_ row: SignalRow) -> [GarageStore.Point] {
        store.series(vehicle: vehicle.id, branch: row.branch == "VEP" ? .vep : .typed, key: row.key)
    }

    private var inventory: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Señales").font(.headline)
                Text("\(visibleItems.count)").font(.system(.caption, design: .monospaced)).foregroundStyle(mint)
                Spacer()
                Picker("Señales", selection: $catalog) {
                    Text("Recibidas").tag(false)
                    Text("Catálogo completo").tag(true)
                }.labelsHidden().frame(width: 165)
            }.padding(.horizontal, 15).padding(.top, 14)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar señales", text: $searchText).textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Borrar búsqueda")
                }
            }.padding(8).background(panelBackground, in: RoundedRectangle(cornerRadius: 5)).padding(12)
            if visibleItems.isEmpty {
                EmptyState(searchText.isEmpty ? tr("Sin lecturas disponibles") : tr("Sin coincidencias"))
                    .frame(minHeight: 125)
            } else if catalog {
                SignalGrid(rows: visibleItems, points: points, open: open)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            } else {
                ReceivedSignals(rows: visibleItems, searching: !searchText.isEmpty, points: points, open: open)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }.panelSurface()
    }
}

struct ComparedMeasurements: View {
    let groups: [SignalComparison]
    let open: (SignalRow) -> Void
    @State private var chosen: String?

    var body: some View {
        if let group = groups.first(where: { $0.id == chosen }) ?? groups.first {
            let byTitle = Dictionary(grouping: group.rows, by: \.title)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label(groups.count == 1 ? group.title : tr("Comparar medidas"), systemImage: "tablecells")
                        .font(.headline)
                    Spacer()
                    if groups.count > 1 {
                        Picker("Medidas", selection: Binding(get: { group.id }, set: { chosen = $0 })) {
                            ForEach(groups) { Text($0.title + " · " + $0.unitSymbol).tag($0.id) }
                        }.labelsHidden().frame(maxWidth: 240)
                    }
                }.padding(.bottom, 8)
                ForEach(group.rows) { row in
                    if let reading = row.reading, let value = reading.magnitude {
                        let repeatedValue = (byTitle[row.title]?.count ?? 0) > 1
                        let title = repeatedValue ? row.titleWithBranch : row.title
                        if row.id != group.rows.first?.id { Divider() }
                        InspectableReading { open(row) } content: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Text(formattedNumber(value)).font(.system(size: 17, weight: .semibold, design: .rounded))
                                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
                                Text(group.unitSymbol).foregroundStyle(.secondary).fixedSize()
                            }.padding(.vertical, 7).contentShape(Rectangle())
                        }
                        .accessibilityLabel(title)
                        .accessibilityValue(reading.format(value))
                    }
                }
            }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 9).panelSurface()
        }
    }
}

struct SignalGrid: View {
    let rows: [SignalRow]
    let points: (SignalRow) -> [GarageStore.Point]
    let open: (SignalRow) -> Void
    private let space: CGFloat = 8
    private let margin: CGFloat = 10
    private let minimumWidth: CGFloat = 165

    var body: some View {
        let byTitle = Dictionary(grouping: rows, by: \.title)
        let zones = rows.map(\.zoneTemperatures)
        let cards = ForEach(Array(zip(rows, zones)), id: \.0.id) { row, zones in
            card(row, zones: zones, showBranch: (byTitle[row.title]?.count ?? 0) > 1)
                .layoutValue(key: DoubleCard.self, value: zones.count > 1)
        }
        if zones.contains(where: { $0.count > 1 }) {
            CardLayout(minimum: minimumWidth, space: space) { cards }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: space)], alignment: .leading, spacing: space) {
                cards
            }
        }
    }

    private func card(_ row: SignalRow, zones: [ZoneTemperature], showBranch: Bool) -> some View {
        let title = showBranch ? row.titleWithBranch : row.title
        let summary = row.summary
        return InspectableReading { open(row) } content: {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                let status = row.displayState
                if !zones.isEmpty {
                    let column = GridItem(.adaptive(minimum: minimumWidth - 2 * margin), spacing: space + 2 * margin, alignment: .topLeading)
                    LazyVGrid(columns: [column], alignment: .leading, spacing: space) {
                        ForEach(zones.indices, id: \.self) { i in
                            let zone = zones[i]
                            VStack(alignment: .leading, spacing: 3) {
                                Text(zone.name).font(.caption).foregroundStyle(.secondary)
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(zone.temperature).font(.headline).monospacedDigit()
                                    if let activity = zone.activity {
                                        Text(activity).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else if let level = status?.levelColor {
                    ColorLevelIndicator(level: level).font(.headline)
                } else {
                    HStack(spacing: 6) {
                        Text(summary).font(.headline).monospacedDigit()
                            .foregroundStyle(row.value == nil ? .secondary : .primary)
                            .lineLimit(row.reading?.durationText == nil ? 2 : nil)
                        Spacer(minLength: 0)
                        if let level = row.percentage {
                            LevelRing(level: level, color: mint).frame(width: 21, height: 21)
                        } else if let status {
                            StatusIcon(status: status).frame(width: 23, height: 23)
                        } else {
                            let seriesData = points(row)
                            if seriesData.count > 1 {
                                Trace(points: seriesData, color: sky).frame(width: 36, height: 16)
                            } else if row.received, let icon = row.pictogram {
                                Image(icon).resizable().scaledToFit().frame(width: 22, height: 22)
                                    .foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(margin).frame(maxWidth: .infinity, minHeight: 65, maxHeight: .infinity, alignment: .topLeading)
            .background(panelBackground, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.08)) }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(zones.isEmpty ? summary : zones.map(\.accessibilityText).joined(separator: ". ")))
    }
}


private enum DoubleCard: LayoutValueKey {
    static let defaultValue = false
}

struct CardLayout: Layout {
    let minimum: CGFloat
    let space: CGFloat

    private func frames(width: CGFloat, cards: Subviews) -> [CGRect] {
        let columns = max(1, Int((width + space) / (minimum + space)))
        let step = (width + space) / CGFloat(columns)
        var result: [CGRect] = []
        var rowStart = 0
        var column = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        func closeRow() {
            for i in rowStart..<result.count { result[i].size.height = rowHeight }
            rowStart = result.count
            y += rowHeight + space
            rowHeight = 0
            column = 0
        }
        for card in cards {
            let cells = card[DoubleCard.self] ? min(2, columns) : 1
            if column + cells > columns { closeRow() }
            let cardWidth = CGFloat(cells) * step - space
            let height = card.sizeThatFits(.init(width: cardWidth, height: nil)).height
            result.append(CGRect(x: CGFloat(column) * step, y: y, width: cardWidth, height: height))
            rowHeight = max(rowHeight, height)
            column += cells
        }
        closeRow()
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimum
        return CGSize(width: width, height: frames(width: width, cards: subviews).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (card, frameRect) in zip(subviews, frames(width: bounds.width, cards: subviews)) {
            card.place(at: CGPoint(x: bounds.minX + frameRect.minX, y: bounds.minY + frameRect.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frameRect.size))
        }
    }
}

private struct LevelRing: View {
    let level: Double
    let color: Color
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: 3)
            Circle().trim(from: 0, to: level / 100).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }.padding(2).accessibilityHidden(true)
    }
}

private struct StatusIcon: View {
    let status: DisplayState
    private var color: Color {
        if let level = status.levelColor { return level.color }
        return switch status.tone {
        case .neutral: sky
        case .active: mint
        case .warning: amber
        case .alert: .red
        }
    }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.12))
            status.icon.image.resizable().scaledToFit().padding(5).foregroundStyle(color)
        }.accessibilityHidden(true)
    }
}

private struct Trace: View {
    let points: [GarageStore.Point]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard let firstValue = points.first, let lastValue = points.last,
                  let minimum = points.map(\.value).min(), let maximum = points.map(\.value).max() else { return }
            let duration = lastValue.timestamp.timeIntervalSince(firstValue.timestamp)
            guard duration > 0 else { return }
            var line = Path()
            for (index, point) in points.enumerated() {
                let x = point.timestamp.timeIntervalSince(firstValue.timestamp) / duration
                let y = maximum == minimum ? 0.5 : (maximum - point.value) / (maximum - minimum)
                let position = CGPoint(x: x * size.width, y: 1 + y * (size.height - 2))
                if index == 0 { line.move(to: position) } else { line.addLine(to: position) }
            }
            context.stroke(line, with: .color(color), lineWidth: 1.5)
        }.accessibilityHidden(true)
    }
}
