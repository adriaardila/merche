import SwiftUI

struct MercedesStar: View {
    var side: CGFloat = 72

    var body: some View {
        Image(.mercedesStar)
            .resizable().scaledToFit().frame(width: side, height: side)
            .foregroundStyle(.gray.opacity(0.45))
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct EmptyState<Actions: View>: View {
    let title: String
    let description: String?
    let actions: Actions

    init(_ title: String, description: String? = nil, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.description = description
        self.actions = actions()
    }

    var body: some View {
        ContentUnavailableView {
            Label { Text(title) } icon: { MercedesStar() }
        } description: {
            if let description { Text(description) }
        } actions: {
            actions
        }
        .centerEmptyState()
    }
}

extension View {
    func centerEmptyState() -> some View {
        multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

// An empty state inside a ScrollView needs the available panel height.
struct ScrollablePanel<Contents: View>: View {
    @ViewBuilder let content: Contents

    var body: some View {
        GeometryReader { area in
            ScrollView {
                content.frame(minHeight: area.size.height, alignment: .top)
            }
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary).allowsHitTesting(false) }
    }
}

struct Overview: View {
    let v: Vehicle
    @Binding var section: AppSection
    @EnvironmentObject var store: GarageStore
    @State private var detail: SignalRow?
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VehicleHeader(vehicle: v)
                    .id(store.session.uuidString + v.id)
                content.padding(22)
            }
        }.background(Color(nsColor: .controlBackgroundColor))
        .task(id: store.session.uuidString + v.id) { await store.loadImage(.topView, for: v.id) }
        .onChange(of: v.id) { _, _ in detail = nil }
        .sheet(item: $detail) { row in
            let value = row.branch == "VEP" ? store.data.vepByVehicle?[v.id]?[row.key] : store.data.statusByVehicle[v.id]?[row.key]
            SignalDetail(row: .init(key: row.key, kind: row.kind, branch: row.branch, value: value))
        }
    }

    @ViewBuilder private var content: some View {
        let rows = SignalRow.create(typedReadings: store.data.statusByVehicle[v.id] ?? [:],
                                    vep: store.data.vepByVehicle?[v.id] ?? [:], selection: .presentKeys)
        let cards = VehicleCards(vehicle: v, fields: rows, consumption: store.data.consumptionByVehicle[v.id])
        let measurements = cards.overviewMeasurements
        VStack(alignment: .leading, spacing: 16) {
            if let status = store.telemetryStatus {
                Label(status, systemImage: "waveform.path.ecg").font(.caption).foregroundStyle(.secondary)
            }
            if store.selectedAccount?.isConnected == true {
                ControlsPanel(v: v, center: store.controls, account: store.selectedAccount?.name, compact: true)
                    .id(store.session.uuidString + v.id)
            }
            if !measurements.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(measurements, id: \.signal) { measurement in
                        let charge = VehicleCharge(battery: measurement.row, rows: cards.rows)
                        MeasurementCard(signal: measurement.signal, row: measurement.row, charge: charge)
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            if let consumption = cards.consumption {
                ConsumptionCard(consumption: consumption)
                if let timestamp = store.cachedConsumption {
                    Label(tr("Consumo guardado el ") + formattedDate(timestamp), systemImage: "clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if store.loadingConsumption.contains(v.id) {
                ProgressView("Consultando consumo…").controlSize(.small)
            }
            if let error = store.consumptionErrors[v.id], !store.loadingConsumption.contains(v.id) {
                HStack {
                    DisclosureGroup("No se pudo actualizar el consumo") {
                        Text(error).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Spacer()
                    Button("Reintentar") { Task { await store.loadConsumption(v.id) } }
                }.font(.callout).foregroundStyle(.secondary)
            }
            if let location = store.data.location(for: v.id) {
                VehicleMap(vehicle: v, location: location, silhouette: store.images[v.id]?[.topView]?.mapSilhouette)
                    .id(store.session.uuidString + v.id)
            }
            let groups = VehicleInventory(cards.rows).cards.filter { $0.group.withSchema }
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Estado del vehículo").font(.headline)
                        Spacer()
                        Button("Ver telemetría") { section = .status }
                    }
                    VehicleStatusSummary(cards: groups, photo: store.images[v.id]?[.topView], open: { detail = $0 })
                        .id(store.session.uuidString + v.id)
                }
            }
        }
    }
}

private struct MeasurementCard: View {
    let signal: Signal
    let row: SignalRow
    let charge: VehicleCharge?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(signal.name).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(2).minimumScaleFactor(0.85)
                        Text(row.summary).font(.title2.weight(.semibold)).monospacedDigit()
                            .lineLimit(2).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                    if let charge {
                        VehicleBattery(charge: charge).frame(width: 29, height: 54)
                    } else {
                        Image(signal.pictogram).resizable().scaledToFit().frame(width: 26, height: 26)
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }.frame(minHeight: 54)
                if let charge, !charge.detail.isEmpty {
                    Text(charge.detail).font(.caption)
                        .foregroundStyle(charge.status == .error ? Color.red : Color.secondary)
                }
                Spacer(minLength: 0)
                if let d = row.reading?.observedAt { Text(formattedDate(d)).font(.caption).foregroundStyle(.secondary) }
            }.frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

struct ConsumptionCard: View {
    let consumption: Consumption

    var body: some View {
        Card {
            ViewThatFits(in: .horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 14) {
                    rows(consumption, inColumns: true)
                }
                VStack(alignment: .leading, spacing: 14) {
                    rows(consumption, inColumns: false)
                }
            }
        }
    }

    @ViewBuilder private func rows(_ c: Consumption, inColumns: Bool) -> some View {
        if let branch = c.electric { row(tr("Consumo eléctrico"), .electricConsumption, branch, inColumns: inColumns) }
        if c.electric != nil && c.liquid != nil { Divider().gridCellUnsizedAxes(.horizontal) }
        if let branch = c.liquid { row(tr("Consumo de combustible"), .overallConsumption, branch, inColumns: inColumns) }
    }

    @ViewBuilder private func row(_ title: String, _ icon: ImageResource, _ r: Consumption.Branch, inColumns: Bool) -> some View {
        if inColumns {
            GridRow {
                individual(title, icon, r)
                if let group = r.group {
                    Rectangle().fill(.quaternary).frame(width: 1).gridCellUnsizedAxes(.vertical)
                    reference(group, r.unitSymbol)
                }
            }
        } else {
            individual(title, icon, r)
            if let group = r.group { reference(group, r.unitSymbol) }
        }
    }

    private func individual(_ title: String, _ icon: ImageResource, _ r: Consumption.Branch) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label { Text(title) } icon: {
                Image(icon).resizable().scaledToFit().frame(width: 22, height: 22)
            }.font(.headline)
            if let average = r.individual?.avg {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(formattedNumber(average)).font(.system(size: 30, weight: .medium, design: .rounded)).monospacedDigit()
                    Text(r.unitSymbol).font(.title3).foregroundStyle(.secondary)
                }
                Text(period(r.individual?.consumptionType)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func reference(_ group: Consumption.GroupStatistics, _ unitSymbol: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Grupo de referencia").font(.headline)
            HStack {
                digit(tr("Mínimo"), group.min, unitSymbol)
                digit(tr("Media"), group.avg, unitSymbol)
                digit(tr("Máximo"), group.max, unitSymbol)
            }
        }
    }

    private func period(_ kind: String?) -> String {
        switch kind { case "SINCE_RESET": tr("Media desde el último reinicio"); case "LIFETIME": tr("Media histórica"); default: kind ?? tr("Media individual") }
    }
    @ViewBuilder private func digit(_ name: String, _ value: Double?, _ unitSymbol: String) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Text(formattedNumber(value) + " " + unitSymbol).font(.headline).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
