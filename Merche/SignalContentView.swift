import SwiftUI
import Charts

struct SignalContentView: View {
    let row: SignalRow

    var body: some View {
        if row.timeText == nil, let payload = row.payload, let reading = row.reading, reading.status == nil || reading.status == "VALUE_SET" {
            switch payload.value {
            case .array(let array) where !array.isEmpty:
                let sample = Array(array.prefix(32))
                let item = EnumValues.item(of: payload.kind)
                if reading.durationUnit == nil, !EnumValues.isEnum(item), sample.allSatisfy({ $0.number?.isFinite == true }) {
                    Chart(Array(sample.enumerated()), id: \.offset) { index, item in
                        if let n = item.number {
                            BarMark(x: .value(tr("Posición"), String(index + 1)), y: .value(tr("Valor"), n))
                                .foregroundStyle(.teal)
                        }
                    }.chartXAxisLabel("Posición").chartYAxisLabel(MeasurementUnit.label(reading.unitSymbol)).frame(height: 130)
                    if array.count > sample.count {
                        Text(tr("Primeros %@ de %@ elementos", sample.count, array.count)).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    ContentFields(value: payload.value, kind: payload.kind, itemUnits: reading.durationUnit)
                }
                Divider()
            case .map(let fields) where !fields.isEmpty:
                ContentFields(value: payload.value, kind: payload.kind)
                Divider()
            default: EmptyView()
            }
        }
    }
}

private struct ContentFields: View {
    let value: JSONValue
    let kind: String?
    var itemUnits: DurationUnit? = nil

    @ViewBuilder var body: some View {
        switch value {
        case .map(let fields):
            ForEach(fields.keys.sorted().prefix(32), id: \.self) { key in
                if let field = fields[key] {
                    ContentRow(name: SignalNames.title(key, fallback: tr("Campo adicional")), value: field, kind: EnumValues.field(key, of: kind),
                               key: key)
                }
            }
            if fields.count > 32 { Text(tr("Primeros 32 de %@ campos", fields.count)).font(.caption).foregroundStyle(.secondary) }
        case .array(let array):
            ForEach(Array(array.prefix(32).enumerated()), id: \.offset) { index, item in
                ContentRow(name: tr("Elemento %@", index + 1), value: item, kind: EnumValues.item(of: kind),
                           itemUnit: itemUnits)
            }
            if array.count > 32 { Text(tr("Primeros 32 de %@ elementos", array.count)).font(.caption).foregroundStyle(.secondary) }
        default: EmptyView()
        }
    }
}

private struct ContentRow: View {
    let name: String
    let value: JSONValue
    let kind: String?
    var key: String? = nil
    var itemUnit: DurationUnit? = nil
    private var reading: Reading { Reading(value, key: key) }

    @ViewBuilder var body: some View {
        if let time = TelemetryTime(key: key, kind: kind)?.text(value, kind: kind) ?? TelemetryTime.isoTime(value) {
            line(time)
        } else {
            switch value {
            case .array(let values) where !values.isEmpty: dropdown
            case .map(let fields) where !fields.isEmpty: dropdown
            default:
                let duration = reading.durationText ?? value.number.flatMap { itemUnit?.text($0) }
                line(EnumValues.label(value, kind: kind) ?? duration ?? value.summary)
            }
        }
    }

    private func line(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text(text).textSelection(.enabled)
        }
    }

    private var dropdown: some View {
        DisclosureGroup {
            ContentFields(value: value, kind: kind, itemUnits: reading.durationUnit ?? itemUnit).padding(.leading, 8)
        } label: {
            HStack {
                Text(name)
                Spacer()
                Text(reading.durationText ?? (reading.magnitude != nil || (reading.status != nil && reading.status != "VALUE_SET") ? reading.text : value.summary))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
