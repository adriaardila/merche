import SwiftUI
import Charts

struct TelemetryArchive: View {
    let initialVehicle: String?
    @EnvironmentObject private var store: GarageStore
    @Environment(\.dismiss) private var close
    @State private var vehicles: [HistoryVehicle] = []
    @State private var chosen = ""
    @State private var isLoading = true
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Histórico local de telemetría").font(.title2.bold())
                Spacer()
                Button("Cerrar") { close() }.keyboardShortcut(.cancelAction)
            }
            if let failure { Text(failure).foregroundStyle(.secondary).centerEmptyState() }
            else if isLoading { ProgressView().centerEmptyState() }
            else if vehicles.isEmpty {
                EmptyState(tr("Sin telemetría guardada"), description: tr("El histórico se crea al recibir lecturas de Mercedes me."))
            } else {
                Picker("Vehículo", selection: $chosen) {
                    ForEach(vehicles) { Text($0.name == $0.id ? $0.id : $0.name + " · " + $0.id).tag($0.id) }
                }
                Divider()
                ScrollablePanel {
                    HistoryView(vehicle: chosen, initialKey: nil, showTitle: false).id(chosen).padding(2)
                }
            }
        }
        .padding(22).frame(minWidth: 620, idealWidth: 760, minHeight: 450, idealHeight: 580)
        .task {
            do {
                vehicles = try await store.telemetryHistory.vehicles()
                chosen = vehicles.first { $0.id == initialVehicle }?.id ?? vehicles.first?.id ?? ""
            } catch { failure = error.localizedDescription }
            isLoading = false
        }
    }
}

private struct HistoryQuery: Hashable {
    let vehicle: String
    let receivedItems: Set<String>?
    let signal: Int64?
    let range: HistoryRange
    let fromTime: Date
    let untilTime: Date
    let limit: Int
}

struct HistoryView: View {
    let vehicle: String
    let initialKey: String?
    var receivedSignals: Set<String>? = nil
    var showTitle = true
    @EnvironmentObject private var store: GarageStore
    @Environment(\.debug) private var debug
    @State private var signals: [HistorySignal] = []
    @State private var signalID: Int64?
    @State private var range = HistoryRange.hour
    @State private var fromTime = Date.now.addingTimeInterval(-86400)
    @State private var untilTime = Date.now
    @State private var limit = 30
    @State private var period: HistoryPeriod?
    @State private var failure: String?
    @State private var isLoading = true
    @State private var expanded = false
    @State private var detail: HistoryChange?

    private var selection: HistorySignal? { signals.first { $0.id == signalID } }
    private var filter: HistoryQuery {
        .init(vehicle: vehicle, receivedItems: receivedSignals, signal: signalID, range: range, fromTime: fromTime, untilTime: untilTime, limit: limit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if showTitle {
                    Label("Histórico", systemImage: "clock.arrow.circlepath").font(.headline)
                    Spacer()
                }
                Picker("Periodo", selection: $range) {
                    ForEach(HistoryRange.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
                }.frame(maxWidth: 210)
            }
            if range == .dates {
                ViewThatFits(in: .horizontal) {
                    HStack { dates }
                    VStack(alignment: .leading) { dates }
                }
            }
            if !signals.isEmpty {
                Picker("Señal", selection: $signalID) {
                    ForEach(signals) { Text($0.label).tag(Optional($0.id)) }
                }
            }
            if let error = store.historyError, error != failure { Label(error, systemImage: "exclamationmark.triangle") }
            if let failure { Text(failure).foregroundStyle(.secondary).centerEmptyState() }
            else if isLoading { ProgressView().controlSize(.small).centerEmptyState() }
            else if let period, let selection, !period.changes.isEmpty {
                if !period.points.isEmpty, let firstValue = period.changes.first, row(firstValue, selection).enumValue == nil {
                    HistoryChart(period: period, signal: selection).id(filter)
                    DisclosureGroup("Lecturas recibidas", isExpanded: $expanded) { changes(period, selection) }
                } else {
                    changes(period, selection)
                }
            } else {
                Text(signals.isEmpty ? tr("Todavía no hay lecturas guardadas.") : tr("Sin lecturas en este periodo."))
                    .foregroundStyle(.secondary).padding(.vertical, 12).centerEmptyState()
            }
        }
        .task(id: filter) { await update(filter) }
        .onChange(of: signalID) { limit = 30; expanded = false }
        .onChange(of: range) { limit = 30 }
        .sheet(item: $detail) { change in
            if let selection {
                SignalDetail(row: row(change, selection))
            }
        }
    }

    @ViewBuilder private var dates: some View {
        DatePicker("Desde", selection: $fromTime, in: ...untilTime, displayedComponents: [.date, .hourAndMinute])
        DatePicker("Hasta", selection: $untilTime, in: fromTime..., displayedComponents: [.date, .hourAndMinute])
    }

    private func update(_ query: HistoryQuery) async {
        isLoading = true
        period = nil
        var revision = -1
        var nextUpdate = Date.distantPast
        while !Task.isCancelled {
            let now = Date.now
            if revision != store.historyRevision || now >= nextUpdate {
                let current = store.historyRevision
                do {
                    let savedKeys = try await store.telemetryHistory.signals(for: query.vehicle)
                    let array = savedKeys.filter { query.receivedItems?.contains($0.branch + "/" + $0.key) ?? true }
                    try Task.checkCancellation()
                    signals = array
                    let selectedValue = array.first { $0.id == query.signal }
                        ?? array.first { $0.key == initialKey }
                        ?? array.first { $0.key == "soc" } ?? array.first
                    if signalID != selectedValue?.id { signalID = selectedValue?.id; return }
                    if let selectedValue {
                        let interval = query.range.bounds(now: now, fromTime: query.fromTime, untilTime: query.untilTime)
                        let updatedPeriod = try await store.telemetryHistory.loadPeriod(selectedValue, range: interval, changeLimit: query.limit,
                                                                      receivedOnly: query.receivedItems != nil)
                        try Task.checkCancellation()
                        period = updatedPeriod
                    }
                    revision = current
                    failure = nil
                    nextUpdate = [.all, .dates].contains(query.range) ? .distantFuture : now.addingTimeInterval(30)
                } catch {
                    if Task.isCancelled { return }
                    failure = error.localizedDescription
                    nextUpdate = now.addingTimeInterval(10)
                    revision = current
                }
                isLoading = false
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    private func row(_ change: HistoryChange, _ signal: HistorySignal) -> SignalRow {
        .init(key: signal.key, kind: signal.branch == "VEP" ? "VehicleAttributeStatus" : Schema.catalog[signal.key],
              branch: signal.branch, value: change.value)
    }

    private func changes(_ period: HistoryPeriod, _ signal: HistorySignal) -> some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(period.changes) { change in
                InspectableReading { detail = change } content: {
                    HStack {
                        Text(change.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: Language.current.locale))).foregroundStyle(.secondary)
                        Spacer()
                        let sample = row(change, signal)
                        if let level = sample.displayState?.levelColor {
                            ColorLevelIndicator(level: level).frame(maxWidth: 165)
                        } else {
                            Text(sample.summary).lineLimit(sample.reading?.durationText == nil ? 1 : nil)
                                .multilineTextAlignment(.trailing)
                        }
                        if debug { Image(systemName: "chevron.right").font(.caption2) }
                    }.contentShape(Rectangle())
                }
            }
            if period.hasMoreChanges { Button("Mostrar más lecturas") { limit += 30 } }
        }.font(.callout.monospacedDigit()).padding(.top, 6)
    }
}

private struct HistoryChart: View {
    let period: HistoryPeriod
    let signal: HistorySignal
    @State private var timestamp: Date?

    private var selected: HistoryPoint? {
        guard let timestamp else { return nil }
        return period.points.min { abs($0.timestamp.timeIntervalSince(timestamp)) < abs($1.timestamp.timeIntervalSince(timestamp)) }
    }

    var body: some View {
        let duration = DurationUnit.resolve(key: signal.key, unitSymbol: signal.unitSymbol)
        let time = TelemetryTime(key: signal.key)
        let domain = period.domain
        let scale = domain.lowerBound == domain.upperBound
            ? domain.lowerBound.addingTimeInterval(-1)...domain.upperBound.addingTimeInterval(1) : domain
        let multipleDays = !Calendar.current.isDate(domain.lowerBound, inSameDayAs: domain.upperBound)
        Chart {
            ForEach(period.points) { point in
                LineMark(x: .value(tr("Recepción"), point.timestamp), y: .value(tr("Valor"), point.value),
                         series: .value(tr("Tramo"), point.segment))
                    .foregroundStyle(.teal).lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value(tr("Recepción"), point.timestamp), y: .value(tr("Valor"), point.value))
                    .foregroundStyle(.teal).symbolSize(period.points.count > 40 ? 5 : 18)
            }
            if let selected {
                RuleMark(x: .value(tr("Recepción"), selected.timestamp)).foregroundStyle(.secondary)
            }
        }
        .chartXScale(domain: scale, range: .plotDimension(startPadding: 2, endPadding: multipleDays ? 80 : 34))
        .chartXSelection(value: $timestamp)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis {
            if let time {
                AxisMarks(position: .leading) { marker in
                    AxisGridLine()
                    AxisTick()
                    if let n = marker.as(Double.self), let text = time.text(.decimal(n), unitSymbol: signal.unitSymbol) {
                        AxisValueLabel { Text(text) }
                    }
                }
            } else {
                AxisMarks(position: .leading)
            }
        }
        .chartYAxisLabel(time != nil ? tr("Hora") : duration.map { tr($0.rawValue) } ?? MeasurementUnit.label(signal.unitSymbol))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: multipleDays ? .dateTime.day().month().hour().minute() : .dateTime.hour().minute())
            }
        }
        .frame(height: 150)
        HStack {
            Text(tr("Hora de recepción · ") + (period.numericCount == 1 ? tr("1 muestra") : tr("%@ muestras", period.numericCount)))
            Spacer()
            if let selected {
                let value = time?.text(.decimal(selected.value), unitSymbol: signal.unitSymbol) ?? duration?.text(selected.value)
                    ?? [formattedNumber(selected.value), MeasurementUnit.label(signal.unitSymbol)].filter { !$0.isEmpty }.joined(separator: " ")
                Text(selected.timestamp.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: Language.current.locale)) + " · " + value)
            }
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
}
