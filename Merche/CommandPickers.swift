import SwiftUI

private struct CommandStepButton: View {
    let forward: Bool
    let name: String
    let destination: String?
    let label: String
    @Binding var text: String

    var body: some View {
        let action = (forward ? tr("Aumentar") : tr("Disminuir")) + " · " + name
        let help = destination == nil ? action : action + " · " + label
        Button {
            if let destination { text = destination }
        } label: {
            Image(systemName: forward ? "plus" : "minus").frame(width: 14)
        }
        .buttonRepeatBehavior(.enabled)
        .disabled(destination == nil)
        .help(help).accessibilityLabel(help)
    }
}

struct CommandTimePicker: View {
    let name: String
    let options: CommandTimes
    let empty: String
    @Binding var text: String

    private var hour: Int? { Int(text.prefix(2)) }
    private var minute: Int? { Int(text.suffix(2)) }

    private func step(_ forward: Bool) -> some View {
        let destination = options.adjacentTime(to: text, forward: forward)
        return CommandStepButton(forward: forward, name: name, destination: destination, label: destination ?? "", text: $text)
    }

    var body: some View {
        HStack(spacing: 5) {
            step(false)
            Picker(name + tr(", hora"), selection: Binding(
                get: { hour },
                set: { updated in
                    text = updated.map { options.selection(hour: $0, minute: minute) } ?? ""
                })
            ) {
                Text(empty).tag(Int?.none)
                ForEach(options.hours, id: \.self) { h in
                    Text(String(format: "%02d", h)).tag(Optional(h))
                }
            }
            .frame(width: 120)
            Text(":").accessibilityHidden(true)
            Picker(name + tr(", minutos"), selection: Binding(
                get: { minute },
                set: { newValue in
                    if let hour { text = options.selection(hour: hour, minute: newValue) }
                })
            ) {
                if let hour {
                    ForEach(options.minutes[hour] ?? [], id: \.self) { m in
                        Text(String(format: "%02d", m)).tag(Optional(m))
                    }
                } else {
                    Text("Minutos").tag(Int?.none)
                }
            }
            .frame(width: 90).disabled(hour == nil)
            step(true)
        }
        .pickerStyle(.menu).labelsHidden().monospacedDigit()
        .disabled(options.hours.isEmpty)
    }
}

struct AlertEndTimePicker: View {
    let field: CommandField
    let parameter: CommandParameter
    @Binding var text: String

    private func endTime(in minutes: Int) -> String? {
        let timestamp = Int(Date().timeIntervalSince1970) + minutes * 60
        // When the service accepts only whole minutes, use the minute shown in the picker.
        return [timestamp, timestamp / 60 * 60].map(String.init).first { (try? field.number($0, for: parameter)) != nil }
    }

    var body: some View {
        DatePicker(field.name, selection: Binding(
            get: { Date(timeIntervalSince1970: Double(text) ?? Date().addingTimeInterval(3600).timeIntervalSince1970) },
            set: { text = String(Int($0.timeIntervalSince1970)) }))
            .labelsHidden()
            .onAppear {
                if text.isEmpty { text = endTime(in: 60) ?? "" }
            }
        HStack {
            ForEach([15, 30, 60, 120], id: \.self) { minutes in
                Button(minutes < 60 ? tr("En %@ min", minutes) : tr("En %@ h", minutes / 60)) {
                    if let value = endTime(in: minutes) { text = value }
                }
                .disabled(endTime(in: minutes) == nil)
            }
        }
    }
}

struct CommandAdjustmentPicker: View {
    let field: CommandField
    let parameter: CommandParameter
    let optional: Bool
    @Binding var text: String

    private var carWindow: Bool { field.id.hasPrefix("WINDOW_") && !field.id.hasSuffix("_BLIND") }
    private var roof: Bool {
        if case .roof = field.kind { return true }
        return false
    }
    private var empty: String { optional ? tr("Sin cambiar") : tr("Sin elegir") }
    private var reading: String {
        guard !text.isEmpty else { return empty }
        if let magnitude = CommandQuantity(field) { return magnitude.label(text) }
        if roof { return roofPosition(text) }
        return text + (carWindow ? tr(" % de apertura") : " %")
    }

    private static let roofPositions = [
        (value: "0", name: "Inclinado"), (value: "100", name: "Cerrado"), (value: "200", name: "Abierto"),
    ]

    private func roofPosition(_ value: String) -> String {
        if let position = Self.roofPositions.first(where: { $0.value == value }) { return tr(position.name) }
        guard let number = Int(value) else { return empty }
        return number < 100 ? tr("Inclinación parcial") : tr("Apertura parcial")
    }

    @ViewBuilder private func roofControls(_ values: [String]) -> some View {
        let shortcuts = values.count == 1 ? values : Self.roofPositions.map(\.value).filter(values.contains)
        if !shortcuts.isEmpty {
            HStack {
                ForEach(shortcuts, id: \.self) { value in
                    Button { text = value } label: {
                        Text(roofPosition(value)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(text == value ? Color.accentColor : Color.primary)
                    .accessibilityAddTraits(text == value ? .isSelected : [])
                }
            }
        }
        if values.count > 1 {
            bar(values).tint(text.isEmpty ? Color.gray : Color.accentColor)
        }
    }

    private func endpoint(_ value: String) -> String {
        if let magnitude = CommandQuantity(field) { return magnitude.label(value) }
        if carWindow {
            if value == "0" { return tr("Cerrada (0 %)") }
            if value == "100" { return tr("Abierta (100 %)") }
        }
        return value + " %"
    }

    private func button(_ value: String) -> some View {
        Button(endpoint(value)) { text = value }
            .font(.caption).buttonStyle(.borderless)
            .accessibilityLabel(field.name + ", " + endpoint(value))
    }

    private func bar(_ values: [String]) -> some View {
        let range = 0...Double(values.count - 1)
        // Show the roof as closed initially without adding that value to the command.
        let start = roof ? values.firstIndex(of: "100") ?? 0 : 0
        let currentIndex = values.firstIndex(of: text)
        let detail = roof ? currentIndex.map { tr(", posición %@ de %@", $0 + 1, values.count) } ?? "" : ""
        // Index only valid positions. Omit tick marks on dense scales.
        let selection = Binding<Double>(
            get: { Double(values.firstIndex(of: text) ?? start) },
            set: { index in
                guard range.contains(index) else { return }
                text = values[Int(index.rounded())]
            })
        return Group {
            if values.count <= 11 {
                Slider(value: selection, in: range, step: 1)
            } else {
                Slider(value: selection, in: range)
            }
        }
        .accessibilityLabel(field.name).accessibilityValue(reading + detail)
    }

    private func controls(_ magnitude: CommandQuantity, options: NumericCommandOptions) -> some View {
        let values = magnitude == .temperature ? options.temperatureScale(selection: text) : options.values
        func step(_ forward: Bool) -> some View {
            let destination = options.adjacentNumber(to: text, forward: forward)
            return CommandStepButton(forward: forward, name: field.name, destination: destination,
                label: destination.map { magnitude.label($0) } ?? "", text: $text)
        }
        return HStack(spacing: 6) {
            step(false)
            if magnitude == .temperature, values.count > 1, let firstValue = values.first, let lastValue = values.last {
                button(firstValue)
                bar(values)
                button(lastValue)
            } else {
                ForEach(magnitude.shortcuts(values), id: \.self) { value in
                    Button { text = value } label: {
                        Text(magnitude.label(value, brief: true))
                            .monospacedDigit().lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .foregroundStyle(text == value ? Color.accentColor : Color.primary)
                    .accessibilityLabel(field.name + ", " + magnitude.label(value))
                    .accessibilityAddTraits(text == value ? .isSelected : [])
                }
            }
            step(true)
        }
    }

    var body: some View {
        let options = NumericCommandOptions(field: field, parameter: parameter)
        let values = options.values
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(field.name).font(.headline)
                Spacer()
                Text(reading).monospacedDigit()
                    .fontWeight(text.isEmpty ? .regular : .semibold)
                    .foregroundStyle(text.isEmpty ? Color.secondary : Color.accentColor)
                if !text.isEmpty {
                    let remove = optional ? tr("Dejar sin cambiar") : tr("Quitar selección")
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help(remove).accessibilityLabel(remove + ", " + field.name)
                }
            }
            if let firstValue = values.first, let lastValue = values.last {
                if let magnitude = CommandQuantity(field) {
                    controls(magnitude, options: options)
                } else if roof {
                    roofControls(values)
                } else if values.count == 1 {
                    button(firstValue)
                } else {
                    HStack(spacing: 10) {
                        button(firstValue)
                        bar(values)
                        button(lastValue)
                    }
                }
            } else {
                Text("No hay valores disponibles.").foregroundStyle(.secondary)
            }
        }
    }
}

struct CommandNumberPicker: View {
    let field: CommandField
    let parameter: CommandParameter
    let empty: String
    @Binding var text: String
    @State private var custom = false

    private func label(_ value: String) -> String {
        switch field.kind {
        case .hourOfDay, .minute: return value.count == 1 ? "0" + value : value
        default: return value
        }
    }

    var body: some View {
        let options = NumericCommandOptions(field: field, parameter: parameter)
        if !options.values.isEmpty {
            Picker(field.name, selection: Binding(
                get: { custom ? "otro" : text },
                set: { value in
                    custom = value == "otro"
                    text = custom ? "" : value
                })
            ) {
                Text(empty).tag("")
                ForEach(options.values, id: \.self) { value in
                    Text(label(value)).tag(value)
                }
                if options.allowsOther { Text("Otro valor…").tag("otro") }
            }
            .pickerStyle(.menu).labelsHidden().monospacedDigit()
        } else if !options.allowsOther {
            Text("No hay valores disponibles.").foregroundStyle(.secondary)
        }
        if options.allowsOther && (custom || options.values.isEmpty) {
            TextField(text: Binding(get: { text }, set: { value in
                if value.utf8.allSatisfy({ (48...57).contains($0) }) {
                    text = value
                }
            })) { EmptyView() }
            .accessibilityLabel(field.name).autocorrectionDisabled()
            let bounds = [
                parameter.minValue.map { tr("Mínimo ") + formattedNumber($0) }, parameter.maxValue.map { tr("Máximo ") + formattedNumber($0) },
                parameter.steps.map { tr("Paso ") + formattedNumber($0) },
            ].compactMap { $0 }
            if !bounds.isEmpty { Text(bounds.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
