import SwiftUI
import XCTest

@testable import Merche

@MainActor
final class VehicleControlsTests: XCTestCase {
    private func decode(_ commands: String) throws -> CommandCapabilities {
        try JSONDecoder().decode(CommandCapabilities.self, from: Data(("{\"commands\":[" + commands + "]}").utf8))
    }
    private let maximum =
        #"{"commandName":"BATTERY_MAX_SOC_CONFIGURE","isAvailable":true,"parameters":[{"parameterName":"MAX_SOC","minValue":50,"maxValue":100,"steps":10}]}"#

    func testExplicitAvailabilityAndFullCatalog() throws {
        XCTAssertEqual(Set(CommandDefinition.all.map(\.id)).count, 55)
        let entries = [
            #"{"commandName":"DOORS_LOCK","isAvailable":true}"#,
            #"{"commandName":"DOORS_LOCK","isAvailable":false}"#,
            #"{"commandName":"ENGINE_START"}"#,
            #"{"commandName":"UNKNOWN","isAvailable":true}"#,
            #"{"commandName":"FUTURO","isAvailable":true}"#,
            #"{"commandName":"DOORS_UNLOCK","isAvailable":true}"#,
            #"{"commandName":"DOORS_UNLOCK","isAvailable":true}"#,
            maximum,
        ]
        let catalog = try decode(entries.joined(separator: ","))
        XCTAssertEqual(Set(catalog.availableCommands.keys), ["DOORS_UNLOCK", "BATTERY_MAX_SOC_CONFIGURE"])
        XCTAssertEqual(Set(CommandContract.contracts.keys), Set(CommandDefinition.all.map(\.id)))
        XCTAssertEqual(Set(CommandContract.contracts.values.map(\.field)).count, 55)
    }

    private func parameter(_ name: String, _ options: [String]? = nil, bool: String? = nil) -> CommandParameter {
        .init(parameterName: name, allowedEnums: options, allowedBools: bool, minValue: nil, maxValue: nil, steps: nil)
    }

    private func capability(_ name: String, _ parameters: [CommandParameter] = []) -> CommandCapability {
        .init(commandName: name, isAvailable: true, parameters: parameters)
    }

    private func interval(_ name: String, _ minimum: Double, _ maximum: Double, step: Double?) -> CommandParameter {
        .init(parameterName: name, allowedEnums: nil, allowedBools: nil, minValue: minimum, maxValue: maximum, steps: step)
    }

    func testPositionsAndChargePreserveZeroAndFilterByStep() throws {
        let windows = try XCTUnwrap(CommandContract.contracts["WINDOWS_MOVE"])
        let left = "WINDOW_FRONT_LEFT", right = "WINDOW_FRONT_RIGHT"
        let c = capability("WINDOWS_MOVE", [parameter(left), interval(right, 5, 95, step: 20)])
        let options = windows.offered(c).map { NumericCommandOptions(field: $0.0, parameter: $0.1) }
        XCTAssertEqual(options.first?.values, (0...100).map(String.init))
        XCTAssertEqual(options.last?.values, ["5", "25", "45", "65", "85"])
        XCTAssertFalse(options.contains(where: \.allowsOther))
        let zero = try XCTUnwrap(options.first?.values.first)
        XCTAssertEqual(try windows.encodedParameters([[left: zero, right: ""]], capability: c), Data([18, 2, 8, 0]))
        XCTAssertThrowsError(try windows.encodedParameters([[left: "", right: ""]], capability: c))

        let roof = try XCTUnwrap(CommandContract.contracts["SUNROOF_MOVE"]?.entries.first)
        let positions = NumericCommandOptions(field: roof, parameter: interval("SUNROOF", 0, 300, step: 100))
        XCTAssertEqual(positions.values, ["0", "100", "200"])
        let battery = try XCTUnwrap(try decode(maximum).availableCommands["BATTERY_MAX_SOC_CONFIGURE"])
        let (field, bounds) = try XCTUnwrap(CommandContract.contracts["BATTERY_MAX_SOC_CONFIGURE"]?.offered(battery).first)
        XCTAssertEqual(NumericCommandOptions(field: field, parameter: bounds).values, ["50", "60", "70", "80", "90", "100"])
    }

    func testTimeMenuRespectsStepFromMidnight() throws {
        let field = try XCTUnwrap(CommandContract.contracts["WEEK_PROFILE_CONFIGURE"]?.entries.last)
        let p = interval(field.id, 485, 625, step: 45)
        let schedule = CommandTimes(field: field, parameter: p)
        XCTAssertEqual(schedule.hours, [8, 9, 10])
        XCTAssertEqual(schedule.minutes, [8: [5, 50], 9: [35], 10: [20]])
        XCTAssertEqual(schedule.selection(hour: 8, minute: nil), "08:05")
        XCTAssertEqual(schedule.selection(hour: 8, minute: 50), "08:50")
        XCTAssertEqual(schedule.selection(hour: 9, minute: 50), "09:35")
        XCTAssertEqual(schedule.selection(hour: 11, minute: nil), "")
        XCTAssertEqual(try field.number(schedule.selection(hour: 10, minute: 20), for: p), 620)
        let day = CommandTimes(field: field, parameter: parameter(field.id))
        XCTAssertEqual(day.selection(hour: 0, minute: nil), "00:00")
        XCTAssertEqual(day.selection(hour: 23, minute: 59), "23:59")
        XCTAssertEqual(day.minutes.values.map(\.count).reduce(0, +), 1440)
    }

    func testProfilePickersKeepReceivedValues() throws {
        let profile = try XCTUnwrap(CommandContract.contracts["WEEK_PROFILE_CONFIGURE_V2"])
        let time = try XCTUnwrap(profile.entries.first { $0.id == "HOUR" })
        let minute = try XCTUnwrap(profile.entries.first { $0.id == "MINUTE" })
        XCTAssertEqual(NumericCommandOptions(field: time, parameter: parameter(time.id)).values, (0...23).map(String.init))
        let quarters = NumericCommandOptions(field: minute, parameter: interval(minute.id, 0, 60, step: 15))
        XCTAssertEqual(quarters.values, ["0", "15", "30", "45"])
        let id = try XCTUnwrap(CommandContract.contracts["CHARGING_CLOCK_TIMER_CONFIGURE"]?.entries.first)
        let noRange = NumericCommandOptions(field: id, parameter: parameter(id.id))
        XCTAssertTrue(noRange.allowsOther)
        XCTAssertTrue(noRange.values.isEmpty)
        XCTAssertEqual(NumericCommandOptions(field: id, parameter: interval(id.id, 1, 3, step: nil)).values, ["1", "2", "3"])
    }

    func testDecimalOptionsAndWideLimits() throws {
        let temperature = try XCTUnwrap(CommandContract.contracts["TEMPERATURE_CONFIGURE"]?.entries.last)
        let p = interval(temperature.id, 19.8, 20.1, step: 0.1)
        let options = NumericCommandOptions(field: temperature, parameter: p)
        XCTAssertEqual(options.values, ["19.8", "19.9", "20", "20.1"])
        XCTAssertFalse(options.allowsOther)
        let alarm = try XCTUnwrap(CommandContract.contracts["THEFTALARM_START"]?.entries.first)
        let wideLayout = interval(alarm.id, 10, Double.greatestFiniteMagnitude, step: 10)
        let duration = NumericCommandOptions(field: alarm, parameter: wideLayout)
        XCTAssertTrue(duration.allowsOther)
        XCTAssertTrue(duration.values.contains("30"))
        XCTAssertFalse(duration.values.contains("15"))
        XCTAssertTrue(duration.values.allSatisfy { (try? alarm.number($0, for: wideLayout)) != nil })
        let length = interval(alarm.id, 600, 1200, step: 1)
        XCTAssertEqual(NumericCommandOptions(field: alarm, parameter: length).values, ["600", "1200"])
    }

    func testQuantitiesWithoutExplicitLimitsAndWithUnusualSteps() throws {
        let alarm = try XCTUnwrap(CommandContract.contracts["THEFTALARM_START"]?.entries.first)
        let options = NumericCommandOptions(field: alarm, parameter: parameter(alarm.id))
        XCTAssertEqual(CommandQuantity.duration.shortcuts(options.values), ["5", "10", "30", "60", "300"])
        XCTAssertEqual(CommandQuantity.duration.label("90"), "1 min 30 s")
        XCTAssertEqual(CommandQuantity.duration.label("120"), "2 min")
        XCTAssertEqual(options.adjacentNumber(to: "300", forward: true), "301")
        XCTAssertNil(options.adjacentNumber(to: "1", forward: false))
        XCTAssertNil(options.adjacentNumber(to: String(Int32.max), forward: true))
        let unusual = NumericCommandOptions(field: alarm, parameter: interval(alarm.id, 0, 100000, step: 7))
        XCTAssertEqual(unusual.values.first, "7")
        XCTAssertEqual(unusual.adjacentNumber(to: "7", forward: true), "14")
        let fractions = NumericCommandOptions(field: alarm, parameter: interval(alarm.id, 1, 2000, step: 1.5))
        XCTAssertEqual(fractions.adjacentNumber(to: "1", forward: true), "4")
        XCTAssertEqual(fractions.adjacentNumber(to: "4", forward: false), "1")
        let climate = try XCTUnwrap(CommandContract.contracts["TEMPERATURE_CONFIGURE"]?.entries.last)
        let degrees = NumericCommandOptions(field: climate, parameter: interval(climate.id, 20.2, 21.3, step: nil))
        XCTAssertEqual(degrees.values, ["20.2", "20.7", "21.2", "21.3"])
        let free = NumericCommandOptions(field: climate, parameter: parameter(climate.id))
        XCTAssertEqual(free.adjacentNumber(to: "20", forward: true), "20.5")
        XCTAssertEqual(free.temperatureScale(selection: "30.5").last, "30.5")
        XCTAssertEqual(CommandQuantity.temperature.label("20.5"), "20,5 °C")
        XCTAssertEqual(CommandQuantity.repetitions.label("1"), "1 vez")
        XCTAssertEqual(CommandQuantity.repetitions.label("2"), "2 veces")
    }

    func testCompositeTimesRespectStepsAndPreserveCommandFields() throws {
        let profile = try XCTUnwrap(CommandContract.contracts["WEEK_PROFILE_CONFIGURE_V2"])
        let c = capability("WEEK_PROFILE_CONFIGURE_V2", [
            parameter("IDENTIFIER"), interval("HOUR", 6, 12, step: 2), interval("MINUTE", 0, 59, step: 15),
            parameter("TIME_PROFILE_DAYS", ["MONDAY"]),
        ])
        let pair = try XCTUnwrap(CompositeCommandTime.pairs(profile.offered(c))["HOUR"])
        var row = ["IDENTIFIER": "1", "HOUR": "8", "MINUTE": "0", "TIME_PROFILE_DAYS": "MONDAY"]
        let original = try profile.encodedParameters([row], capability: c)
        XCTAssertEqual(pair.read(row), "08:00")
        let previous = try XCTUnwrap(pair.options.adjacentTime(to: pair.read(row), forward: false))
        XCTAssertEqual(previous, "06:45")
        pair.write(previous, in: &row)
        XCTAssertEqual(row["HOUR"], "6")
        XCTAssertEqual(row["MINUTE"], "45")
        pair.write(try XCTUnwrap(pair.options.adjacentTime(to: previous, forward: true)), in: &row)
        XCTAssertEqual(try profile.encodedParameters([row], capability: c), original)
        XCTAssertNil(pair.options.adjacentTime(to: "06:00", forward: false))
        XCTAssertNil(pair.options.adjacentTime(to: "12:45", forward: true))
        pair.write("", in: &row)
        XCTAssertEqual(row, ["IDENTIFIER": "1", "TIME_PROFILE_DAYS": "MONDAY"])
        XCTAssertThrowsError(try profile.encodedParameters([row], capability: c))

        let charge = try XCTUnwrap(CommandContract.contracts["CHARGING_CLOCK_TIMER_CONFIGURE"])
        let prefix = CommandContract.schedulePrefix
        let fields = ["START_TIME_HOUR", "START_TIME_MIN", "END_TIME_HOUR", "END_TIME_MIN"].map { parameter(prefix + $0) }
        let keyValuePairs = CompositeCommandTime.pairs(charge.offered(capability("CHARGING_CLOCK_TIMER_CONFIGURE", fields)))
        var schedule = [String: String]()
        try XCTUnwrap(keyValuePairs[prefix + "START_TIME_HOUR"]).write("23:45", in: &schedule)
        try XCTUnwrap(keyValuePairs[prefix + "END_TIME_HOUR"]).write("00:00", in: &schedule)
        XCTAssertEqual(schedule, [prefix + "START_TIME_HOUR": "23", prefix + "START_TIME_MIN": "45",
                                  prefix + "END_TIME_HOUR": "0", prefix + "END_TIME_MIN": "0"])
    }

    private func controls<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
        if let control = view as? T { return [control] }
        return view.subviews.flatMap { controls(kind, in: $0) }
    }

    private func moveSlider(_ fraction: Double, in host: NSView) throws {
        let bar = try XCTUnwrap(controls(NSSlider.self, in: host).first)
        bar.doubleValue = bar.minValue + fraction * (bar.maxValue - bar.minValue)
        XCTAssertTrue(bar.sendAction(bar.action, to: bar.target))
    }

    func testPercentageSlidersSupportZeroResetAndRestrictedRanges() throws {
        let window = try XCTUnwrap(CommandContract.contracts["WINDOWS_MOVE"]?.entries.first)
        let charge = try XCTUnwrap(CommandContract.contracts["BATTERY_MAX_SOC_CONFIGURE"]?.entries.first)
        var position = ""
        func selector(_ field: CommandField, _ bounds: CommandParameter) -> some View {
            CommandAdjustmentPicker(field: field, parameter: bounds, optional: !field.isRequired,
                text: Binding(get: { position }, set: { position = $0 })).frame(width: 440)
        }
        let host = NSHostingView(rootView: selector(window, parameter(window.id)))
        host.setFrameSize(host.fittingSize)
        func show(_ field: CommandField, _ bounds: CommandParameter) {
            host.rootView = selector(field, bounds)
            host.layoutSubtreeIfNeeded()
        }

        show(window, parameter(window.id))
        XCTAssertTrue(position.isEmpty)
        XCTAssertTrue(controls(NSPopUpButton.self, in: host).isEmpty)
        try XCTUnwrap(controls(NSButton.self, in: host).first).performClick(nil)
        XCTAssertEqual(position, "0")
        try moveSlider(0.387, in: host)
        XCTAssertEqual(position, "39")
        show(window, parameter(window.id))
        try XCTUnwrap(controls(NSButton.self, in: host).last).performClick(nil)
        XCTAssertEqual(position, "100")
        try XCTUnwrap(controls(NSButton.self, in: host).first).performClick(nil)
        XCTAssertTrue(position.isEmpty)

        show(charge, interval(charge.id, 50, 100, step: 10))
        XCTAssertTrue(position.isEmpty)
        try moveSlider(0.6, in: host)
        XCTAssertEqual(position, "80")
        position = ""
        show(window, interval(window.id, 5, 95, step: 20))
        try moveSlider(1, in: host)
        XCTAssertEqual(position, "85")
        position = ""
        show(charge, interval(charge.id, 80, 80, step: 5))
        XCTAssertTrue(controls(NSSlider.self, in: host).isEmpty)
        try XCTUnwrap(controls(NSButton.self, in: host).first).performClick(nil)
        XCTAssertEqual(position, "80")
        position = ""
        show(charge, interval(charge.id, 101, 105, step: 1))
        XCTAssertTrue(controls(NSSlider.self, in: host).isEmpty)
        XCTAssertTrue(controls(NSButton.self, in: host).isEmpty)
        XCTAssertTrue(position.isEmpty)
    }

    func testRoofShortcutsIntermediateAdjustmentAndReset() throws {
        let contract = try XCTUnwrap(CommandContract.contracts["SUNROOF_MOVE"])
        let field = try XCTUnwrap(contract.entries.first)
        let sunroofCapability = capability("SUNROOF_MOVE", [parameter(field.id), parameter("SUNROOF_BLIND_REAR")])
        var position = ""
        func selector(_ bounds: CommandParameter) -> some View {
            CommandAdjustmentPicker(field: field, parameter: bounds, optional: true,
                text: Binding(get: { position }, set: { position = $0 })).frame(width: 440)
        }
        let host = NSHostingView(rootView: selector(parameter(field.id)))
        host.setFrameSize(host.fittingSize)
        func show(_ bounds: CommandParameter) -> [NSButton] {
            host.rootView = selector(bounds)
            host.layoutSubtreeIfNeeded()
            return controls(NSButton.self, in: host)
        }

        let buttons = show(parameter(field.id))
        XCTAssertTrue(controls(NSPopUpButton.self, in: host).isEmpty)
        XCTAssertTrue(position.isEmpty)
        let bar = try XCTUnwrap(controls(NSSlider.self, in: host).first)
        XCTAssertEqual(bar.doubleValue, (bar.minValue + bar.maxValue) / 2, accuracy: 0.001)
        XCTAssertThrowsError(try contract.encodedParameters([[field.id: position]], capability: sunroofCapability))
        XCTAssertEqual(buttons.count, 3)
        for (button, value) in zip(buttons, ["0", "100", "200"]) {
            button.performClick(nil)
            XCTAssertEqual(position, value)
        }
        try moveSlider(0.25, in: host)
        XCTAssertEqual(position, "50")
        try moveSlider(0.75, in: host)
        XCTAssertEqual(position, "150")
        try XCTUnwrap(show(parameter(field.id)).first).performClick(nil)
        XCTAssertTrue(position.isEmpty)
        let blindOnly = [field.id: position, "SUNROOF_BLIND_REAR": "75"]
        XCTAssertEqual(try contract.encodedParameters([blindOnly], capability: sunroofCapability), Data([34, 2, 8, 75]))

        let restrictedValues = show(interval(field.id, 40, 190, step: 30))
        XCTAssertEqual(restrictedValues.count, 1)
        try XCTUnwrap(restrictedValues.first).performClick(nil)
        XCTAssertEqual(position, "100")
        try moveSlider(0.79, in: host)
        XCTAssertEqual(position, "160")
        position = ""
        XCTAssertTrue(show(interval(field.id, 110, 180, step: 20)).isEmpty)
        try moveSlider(1, in: host)
        XCTAssertEqual(position, "170")
        position = ""
        let single = show(interval(field.id, 60, 60, step: 1))
        XCTAssertTrue(controls(NSSlider.self, in: host).isEmpty)
        try XCTUnwrap(single.first).performClick(nil)
        XCTAssertEqual(position, "60")
        position = ""
        XCTAssertTrue(show(interval(field.id, 201, 202, step: 1)).isEmpty)
        XCTAssertTrue(controls(NSSlider.self, in: host).isEmpty)
    }

    func testTemperatureButtonsRepeatsAndDurations() throws {
        let climate = try XCTUnwrap(CommandContract.contracts["TEMPERATURE_CONFIGURE"]?.entries.last)
        let signal = try XCTUnwrap(CommandContract.contracts["SIGPOS_START"])
        let horn = try XCTUnwrap(signal.entries.first { $0.id == "HORN_REPEAT" })
        let duration = try XCTUnwrap(signal.entries.first { $0.id == "SIGPOS_DURATION" })
        let bounds = interval(climate.id, 19.8, 20.1, step: 0.1)
        var value = ""
        func selector(_ field: CommandField, _ p: CommandParameter) -> some View {
            CommandAdjustmentPicker(field: field, parameter: p, optional: !field.isRequired,
                text: Binding(get: { value }, set: { value = $0 })).frame(width: 440)
        }
        let host = NSHostingView(rootView: selector(climate, bounds))
        host.setFrameSize(host.fittingSize)
        func buttons(_ field: CommandField, _ p: CommandParameter) -> [NSButton] {
            host.rootView = selector(field, p)
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(controls(NSPopUpButton.self, in: host).isEmpty)
            XCTAssertFalse(controls(NSTextField.self, in: host).contains(where: \.isEditable))
            return controls(NSButton.self, in: host)
        }
        XCTAssertFalse(try XCTUnwrap(buttons(climate, bounds).first).isEnabled)
        XCTAssertTrue(value.isEmpty)
        try moveSlider(0.65, in: host)
        XCTAssertEqual(value, "20")
        try XCTUnwrap(buttons(climate, bounds).last).performClick(nil)
        XCTAssertEqual(value, "20.1")
        XCTAssertFalse(try XCTUnwrap(buttons(climate, bounds).last).isEnabled)
        try XCTUnwrap(buttons(climate, bounds).dropFirst().first).performClick(nil)
        XCTAssertEqual(value, "20")
        try XCTUnwrap(buttons(climate, bounds).first).performClick(nil)
        XCTAssertTrue(value.isEmpty)

        let repetitions = interval(horn.id, 0, 8, step: 2)
        try XCTUnwrap(buttons(horn, repetitions).dropFirst().first).performClick(nil)
        XCTAssertEqual(value, "0")
        try XCTUnwrap(buttons(horn, repetitions).last).performClick(nil)
        XCTAssertEqual(value, "2")
        try XCTUnwrap(buttons(horn, repetitions).first).performClick(nil)
        XCTAssertTrue(value.isEmpty)
        let seconds = interval(duration.id, 0, 60, step: 5)
        try XCTUnwrap(buttons(duration, seconds).dropFirst(2).first).performClick(nil)
        XCTAssertEqual(value, "10")
        try XCTUnwrap(buttons(duration, seconds).last).performClick(nil)
        XCTAssertEqual(value, "15")
        let c = capability("SIGPOS_START", [parameter("SIGPOS_TYPE", ["LIGHT_AND_HORN"]), repetitions, seconds])
        XCTAssertEqual(try signal.content([["SIGPOS_TYPE": "LIGHT_AND_HORN", horn.id: "2", duration.id: value]], capability: c),
                       Data([40, 2, 8, 2, 32, 15]))
    }

    func testTimeSelectionInMacOSMenus() throws {
        let time = try XCTUnwrap(CommandContract.contracts["WEEK_PROFILE_CONFIGURE"]?.entries.last)
        let schedules = CommandTimes(field: time, parameter: interval(time.id, 485, 625, step: 45))
        var output = ""
        func pickers() -> some View {
            CommandTimePicker(name: time.name, options: schedules, empty: "Elegir…",
                text: Binding(get: { output }, set: { output = $0 }))
        }
        let host = NSHostingView(rootView: pickers())
        host.setFrameSize(host.fittingSize)
        func select(_ index: Int, _ title: String) throws {
            let menu = try XCTUnwrap(controls(NSPopUpButton.self, in: host).dropFirst(index).first?.menu)
            let item = try XCTUnwrap(menu.items.firstIndex { $0.title == title })
            menu.performActionForItem(at: item)
            host.rootView = pickers()
            host.layoutSubtreeIfNeeded()
        }
        host.layoutSubtreeIfNeeded()
        try select(0, "08")
        XCTAssertEqual(output, "08:05")
        try select(1, "50")
        XCTAssertEqual(output, "08:50")
        try XCTUnwrap(controls(NSButton.self, in: host).last).performClick(nil)
        XCTAssertEqual(output, "09:35")
        host.rootView = pickers()
        host.layoutSubtreeIfNeeded()
        try XCTUnwrap(controls(NSButton.self, in: host).first).performClick(nil)
        XCTAssertEqual(output, "08:50")
        try select(0, "09")
        XCTAssertEqual(output, "09:35")
        try select(0, "Elegir…")
        XCTAssertTrue(output.isEmpty)
    }

    func testParameterlessMessagesRejectPIN() throws {
        let commands = [
            "THEFTALARM_DESELECT_DAMAGEDETECTION": 14, "THEFTALARM_DESELECT_INTERIOR": 15, "THEFTALARM_DESELECT_TOW": 16,
            "THEFTALARM_SELECT_DAMAGEDETECTION": 17, "THEFTALARM_SELECT_INTERIOR": 18, "ENGINE_STOP": 20,
            "THEFTALARM_SELECT_TOW": 37, "THEFTALARM_STOP": 39, "INTERIOR_MONITORING_TAKE_PICTURE": 66,
            "EXTERIOR_MONITORING_TAKE_PICTURE": 67, "THEFTALARM_SELECT_PICTURE_TAKING": 69,
            "THEFTALARM_DESELECT_PICTURE_TAKING": 70, "CHILDPRESENCEDETECTION_TAKEPICTURE": 73,
            "STAGEMODE_START": 74, "STAGEMODE_STOP": 75,
        ]
        for (name, label) in commands {
            let contract = try XCTUnwrap(CommandContract.contracts[name])
            let c = capability(name)
            XCTAssertEqual(contract.field, label)
            XCTAssertEqual(try contract.content([[:]], capability: c), Data())
            XCTAssertThrowsError(try contract.content([[:]], capability: c, pin: "0000"))
            XCTAssertThrowsError(try contract.content([["PIN": "0000"]], capability: c))
            XCTAssertThrowsError(try contract.content([[:]], capability: capability("DOORS_UNLOCK")))
        }
    }

    func testTenPINMessagesPreserveLeadingZerosAndRejectOtherFormats() throws {
        let protectedItems = [
            "DOORS_UNLOCK": 6, "SUNROOF_OPEN": 9, "SUNROOF_LIFT": 11, "WINDOWS_OPEN": 12, "ENGINE_START": 19,
            "WINDOWS_VENTILATE": 43, "WINDOWS_MOVE": 44, "SUNROOF_MOVE": 47, "CHARGE_COUPLER_STOP": 60,
            "CHILDPRESENCEDETECTION_DEACTIVATEALARM": 65,
        ]
        XCTAssertEqual(Set(CommandContract.contracts.filter { $0.value.requiresPIN }.keys), Set(protectedItems.keys))
        for (name, label) in protectedItems {
            let contract = try XCTUnwrap(CommandContract.contracts[name])
            XCTAssertEqual(contract.field, label)
            var c = capability(name)
            var row: [String: String] = [:]
            var expectedValue = Data([10, 4, 48, 48, 49, 50])
            if name == "WINDOWS_MOVE" || name == "SUNROOF_MOVE" {
                let key = name == "WINDOWS_MOVE" ? "WINDOW_FRONT_LEFT" : "SUNROOF"
                c = capability(name, [parameter(key)])
                row[key] = "0"
                expectedValue += Data([18, 2, 8, 0])
            }
            XCTAssertEqual(try contract.content([row], capability: c, pin: "0012"), expectedValue, name)
            XCTAssertThrowsError(try contract.content([row], capability: c))
            for invalid in ["", "012", "00001", " 012", "12a4", "１２３４", "1234\n"] {
                XCTAssertThrowsError(try contract.content([row], capability: c, pin: invalid))
            }
        }
    }

    func testDoorWindowAndRoofTargets() throws {
        var doors = capability("DOORS_UNLOCK", [parameter("DOORS", ["FRONT_LEFT", "TRUNK"])])
        doors.capabilityInformation = ["DOUBLE_DOOR_LOCK"]
        let unlock = try XCTUnwrap(CommandContract.contracts["DOORS_UNLOCK"])
        let pin = Data([10, 4, 48, 49, 50, 51])
        XCTAssertEqual(
            try unlock.content([["DOORS": "FRONT_LEFT,TRUNK"]], capability: doors, pin: "0123"),
            pin + Data([16, 1, 16, 5]))
        for invalid in ["", "FRONT_LEFT,", "TRUNK,TRUNK", "REAR_LEFT"] {
            XCTAssertThrowsError(try unlock.content([["DOORS": invalid]], capability: doors, pin: "0123"))
        }
        let windows = try XCTUnwrap(CommandContract.contracts["WINDOWS_MOVE"])
        let keys = [
            "WINDOW_FRONT_LEFT", "WINDOW_FRONT_RIGHT", "WINDOW_REAR_BLIND", "WINDOW_REAR_LEFT",
            "WINDOW_REAR_LEFT_BLIND", "WINDOW_REAR_RIGHT", "WINDOW_REAR_RIGHT_BLIND",
        ]
        let allItems = capability("WINDOWS_MOVE", keys.map { parameter($0) })
        let row = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, String($0)) })
        XCTAssertEqual(
            try windows.content([row], capability: allItems, pin: "0123"),
            pin + Data([18, 2, 8, 0, 26, 2, 8, 1, 34, 2, 8, 2, 42, 2, 8, 3, 50, 2, 8, 4, 58, 2, 8, 5, 66, 2, 8, 6]))
        var two = capability("WINDOWS_MOVE", [parameter(keys[0]), parameter(keys[1])])
        two.capabilityInformation = ["TWO_CONTROLLABLE_WINDOWS"]
        XCTAssertTrue(windows.supports(two))
        XCTAssertThrowsError(try windows.content([row], capability: two, pin: "0123"))
        XCTAssertThrowsError(try windows.content([[:]], capability: allItems, pin: "0123"))
        XCTAssertThrowsError(try windows.content([[keys[0]: "101"]], capability: allItems, pin: "0123"))
        let roof = try XCTUnwrap(CommandContract.contracts["SUNROOF_MOVE"])
        let sunroofCapability = capability("SUNROOF_MOVE", [parameter("SUNROOF"), parameter("SUNROOF_BLIND_REAR")])
        XCTAssertEqual(
            try roof.content([["SUNROOF": "200", "SUNROOF_BLIND_REAR": "75"]], capability: sunroofCapability, pin: "0123"),
            pin + Data([18, 3, 8, 200, 1, 34, 2, 8, 75]))
        XCTAssertThrowsError(try roof.content([["SUNROOF": "201"]], capability: sunroofCapability, pin: "0123"))
    }

    func testAlarmDurationAndSeatPositions() throws {
        let alarm = try XCTUnwrap(CommandContract.contracts["THEFTALARM_START"])
        XCTAssertEqual(alarm.field, 38)
        let c = capability("THEFTALARM_START")
        let duration = "ALARM_DURATION_IN_SECONDS"
        XCTAssertEqual(try alarm.content([[duration: "15"]], capability: c), Data([8, 15]))
        for value in ["", "0", "-1", "1.5", "nan"] {
            XCTAssertThrowsError(try alarm.content([[duration: value]], capability: c))
        }
        let seats = try XCTUnwrap(CommandContract.contracts["REMOTE_SEAT_BALLET_CONFIGURE"])
        XCTAssertEqual(seats.field, 78)
        let positions: [String: UInt8] = [
            "BAGGAGE_MODE": 7, "STANDARD_MODE": 39, "EXECUTIVE_MODE": 45, "PEOPLE_AND_BAGGAGE_MODE": 47,
        ]
        for (key, value) in positions {
            let c = capability("REMOTE_SEAT_BALLET_CONFIGURE", [parameter("PRESET_POSITION", [key])])
            XCTAssertEqual(try seats.content([["PRESET_POSITION": key]], capability: c), Data([8, value]))
            XCTAssertThrowsError(try seats.content([["PRESET_POSITION": "UNKNOWN"]], capability: c))
        }
    }

    func testMultiDayChargingSchedulesAndExplicitRemoval() throws {
        let schedule = try XCTUnwrap(CommandContract.contracts["CHARGING_CLOCK_TIMER_CONFIGURE"])
        XCTAssertEqual(schedule.field, 71)
        let prefix = "CLOCK_TIMER_CONFIGURE_ENTRY_"
        let fields = ["TIMER_ID", "START_TIME_HOUR", "START_TIME_MIN", "END_TIME_HOUR", "END_TIME_MIN"].map {
            parameter(prefix + $0)
        }
        let c = capability(
            "CHARGING_CLOCK_TIMER_CONFIGURE",
            fields + [
                parameter(prefix + "ACTION", ["ACTIVATE", "DEACTIVATE", "DELETE"]),
                parameter(prefix + "DAYS", ["MONDAY", "WEDNESDAY", "FRIDAY"]),
            ])
        var active = [
            prefix + "ACTION": "ACTIVATE", prefix + "TIMER_ID": "1", prefix + "DAYS": "MONDAY,FRIDAY",
            prefix + "START_TIME_HOUR": "23", prefix + "START_TIME_MIN": "15", prefix + "END_TIME_HOUR": "6",
            prefix + "END_TIME_MIN": "0",
        ]
        let remove = [prefix + "ACTION": "DELETE", prefix + "TIMER_ID": "2"]
        XCTAssertEqual(
            try schedule.content([active, remove], capability: c),
            Data([10, 16, 48, 1, 8, 2, 32, 23, 40, 15, 16, 6, 24, 0, 56, 0, 56, 4, 10, 4, 48, 2, 8, 0]))
        let large = [prefix + "ACTION": "DEACTIVATE", prefix + "TIMER_ID": "9007199254740993"]
        XCTAssertEqual(
            try schedule.content([large], capability: c), Data([10, 11, 48, 129, 128, 128, 128, 128, 128, 128, 16, 8, 1]))
        XCTAssertThrowsError(try schedule.content([remove, remove], capability: c))
        XCTAssertThrowsError(try schedule.content([[prefix + "TIMER_ID": "1"]], capability: c))
        for invalid in ["60", "-1", "", "20.5"] {
            active[prefix + "START_TIME_MIN"] = invalid
            XCTAssertThrowsError(try schedule.content([active], capability: c))
        }
    }

    func testProfilesActionsAndWrappersInOneBlock() throws {
        let profile = try XCTUnwrap(CommandContract.contracts["WEEK_PROFILE_CONFIGURE_V2"])
        XCTAssertEqual(profile.field, 41)
        let logical = ["ACTIVE", "ACTION_LIST_CHARGING", "ACTION_LIST_PRECOND", "ACTION_LIST_BATTERY_PRECOND"]
        let c = capability(
            "WEEK_PROFILE_CONFIGURE_V2",
            [
                parameter("WEEKLY_PROFILE"), parameter("IDENTIFIER"), parameter("HOUR"), parameter("MINUTE"),
                parameter("TIME_PROFILE_DAYS", ["MONDAY", "SUNDAY"]), parameter("SCHEDULE_TYPE", ["RECURRING"]),
                parameter("APPLICATION_IDENTIFIER"), parameter("USER_PROFILE"),
            ] + logical.map { parameter($0, bool: "TRUE_AND_FALSE") })
        var row = [
            "IDENTIFIER": "0", "HOUR": "8", "MINUTE": "30", "TIME_PROFILE_DAYS": "MONDAY,SUNDAY",
            "ACTIVE": "FALSE", "APPLICATION_IDENTIFIER": "3", "ACTION_LIST_CHARGING": "TRUE",
            "ACTION_LIST_PRECOND": "FALSE", "ACTION_LIST_BATTERY_PRECOND": "TRUE",
            "SCHEDULE_TYPE": "RECURRING", "USER_PROFILE": "U",
        ]
        let expectedValue = Data([
            10, 41, 10, 2, 8, 0, 18, 2, 8, 8, 26, 2, 8, 30, 32, 0, 32, 6, 42, 2, 8, 0, 48, 3, 64, 1, 74, 1, 85, 58, 12, 10, 2,
            8, 1, 18, 2, 8, 0, 26, 2, 8, 1,
        ])
        XCTAssertEqual(try profile.content([row], capability: c), expectedValue)
        XCTAssertThrowsError(try profile.content([row, row], capability: c))
        row["HOUR"] = "24"
        XCTAssertThrowsError(try profile.content([row], capability: c))
        row["HOUR"] = "8"
        row["TIME_PROFILE_DAYS"] = "TUESDAY"
        XCTAssertThrowsError(try profile.content([row], capability: c))
    }

    func testCopyOnlyCompleteCompatibleProfilesForCurrentAccount() throws {
        let c = capability(
            "WEEK_PROFILE_CONFIGURE_V2",
            [
                parameter("IDENTIFIER"), parameter("HOUR"), parameter("MINUTE"),
                parameter("TIME_PROFILE_DAYS", ["MONDAY", "SUNDAY"]),
                parameter("ACTIVE", bool: "TRUE_AND_FALSE"), parameter("SCHEDULE_TYPE", ["RECURRING"]),
                parameter("ACTION_LIST_CHARGING", bool: "TRUE_AND_FALSE"),
            ])
        var data = Snapshot.empty
        let row: JSONValue = .map([
            "id": .int(1), "hour": .int(8), "minute": .int(0), "active": .bool(false),
            "days": .array([.string("MONDAY"), .string("SUNDAY")]),
            "action_list": .array([.map(["charging": .bool(true)])]),
            "schedule_type": .string("WEEKLY_PROFILE_SCHEDULE_TYPE_RECURRING"),
        ])
        func reading(_ rows: [JSONValue], total: Int64) -> JSONValue {
            .map([
                "metadata": .map(["status": .string("VALUE_SET")]),
                "value": .map(["current_number_of_time_profiles": .int(total), "time_profiles": .array(rows)]),
            ])
        }
        data.statusByVehicle["D"] = ["weekly_profile": reading([row], total: 1)]
        XCTAssertNil(CommandSchedule(vehicle: "OTRO", data: data, capability: c))
        let profile = try XCTUnwrap(CommandSchedule(vehicle: "D", data: data, capability: c))
        XCTAssertEqual(
            profile.entries,
            [
                [
                    "IDENTIFIER": "1", "HOUR": "8", "MINUTE": "0", "ACTIVE": "FALSE",
                    "TIME_PROFILE_DAYS": "MONDAY,SUNDAY", "SCHEDULE_TYPE": "RECURRING", "ACTION_LIST_CHARGING": "TRUE",
                ]
            ])
        data.statusByVehicle["D"] = ["weekly_profile": reading([row], total: 2)]
        XCTAssertNil(CommandSchedule(vehicle: "D", data: data, capability: c))
        data.statusByVehicle["D"] = ["weekly_profile": reading([row, .map(["campo_42": .int(9)])], total: 2)]
        XCTAssertNil(CommandSchedule(vehicle: "D", data: data, capability: c))
        data.statusByVehicle = [:]
        let vep: JSONValue = .map([
            "identifier": .int(3), "hour": .map(["value": .int(15)]), "minute": .map(["value": .int(5)]),
            "days": .array([.string("Mo")]), "active": .map(["value": .bool(true)]),
        ])
        data.vepByVehicle = [
            "D": [
                "weeklyProfile": .map([
                    "status": .string("VALUE_SET"), "weekly_profile_value": .map(["time_profiles": .array([vep])]),
                ])
            ]
        ]
        XCTAssertEqual(
            CommandSchedule(vehicle: "D", data: data, capability: c)?.entries,
            [["IDENTIFIER": "3", "HOUR": "15", "MINUTE": "5", "TIME_PROFILE_DAYS": "MONDAY", "ACTIVE": "TRUE"]])
    }

    func testCopyChargingSchedulesSkipsRemovedAndInvalidEntries() throws {
        let prefix = "CLOCK_TIMER_CONFIGURE_ENTRY_"
        let fields = ["TIMER_ID", "START_TIME_HOUR", "START_TIME_MIN", "END_TIME_HOUR", "END_TIME_MIN"].map {
            parameter(prefix + $0)
        }
        let c = capability(
            "CHARGING_CLOCK_TIMER_CONFIGURE",
            fields + [
                parameter(prefix + "ACTION", ["ACTIVATE", "DEACTIVATE", "DELETE"]),
                parameter(prefix + "DAYS", ["MONDAY", "WEDNESDAY", "FRIDAY"]),
            ])
        var data = Snapshot.empty
        let active: JSONValue = .map([
            "timer_id": .int(4), "action": .string("CHARGING_TIMER_ACTION_ACTIVE"),
            "start_time_hour": .int(23), "start_time_min": .int(0), "end_time_hour": .int(6), "end_time_min": .int(30),
            "days": .array([.string("Mo"), .string("Fr")]),
        ])
        let removed: JSONValue = .map(["timer_id": .int(5), "action": .string("CHARGING_TIMER_ACTION_DELETED")])
        let value: JSONValue = .map(["entries": .array([active, removed])])
        data.vepByVehicle = ["D": ["charging_timer": .map(["status": .string("VALUE_SET"), "charging_timer": value])]]
        let schedule = try XCTUnwrap(CommandSchedule(vehicle: "D", data: data, capability: c))
        XCTAssertEqual(schedule.entries.count, 1)
        XCTAssertEqual(schedule.entries[0][prefix + "TIMER_ID"], "4")
        XCTAssertEqual(schedule.entries[0][prefix + "DAYS"], "MONDAY,FRIDAY")
        XCTAssertEqual(schedule.entries[0][prefix + "START_TIME_MIN"], "0")
        data.vepByVehicle = ["D": ["charging_timer": .map(["status": .string("INVALID"), "charging_timer": value])]]
        XCTAssertNil(CommandSchedule(vehicle: "D", data: data, capability: c))
    }

    func testUpdateIdentifiers() throws {
        for (key, label) in ["REMOTE_UPDATE_START": 68, "REMOTE_UPDATE_DOWNLOAD": 79, "REMOTE_UPDATE_INSTALLATION": 80] {
            let contract = try XCTUnwrap(CommandContract.contracts[key])
            XCTAssertEqual(contract.field, label)
            let field = label == 68 ? "PKG_ID" : "CAMPAIGN_ID"
            let c = capability(key, [parameter(field)])
            XCTAssertEqual(try contract.content([[field: "A1"]], capability: c), Data([10, 2, 65, 49]))
            XCTAssertThrowsError(try contract.content([[field: "A\n1"]], capability: c))
            XCTAssertThrowsError(try contract.content([[:]], capability: c))
            let twoIDs = [[field: "A1", "RELEASE_PKG_ID": "R2"]]
            XCTAssertThrowsError(try contract.content(twoIDs, capability: c))
            if label == 68 {
                XCTAssertEqual(
                    try contract.content(twoIDs, capability: capability(key)), Data([10, 2, 65, 49, 18, 2, 82, 50]))
            }
        }
    }

    func testValidPayloadWithUnknownFieldsAndExactFrame() throws {
        let c = try XCTUnwrap(try decode(maximum).availableCommands["BATTERY_MAX_SOC_CONFIGURE"])
        let contract = try XCTUnwrap(CommandContract.contracts["BATTERY_MAX_SOC_CONFIGURE"])
        XCTAssertThrowsError(try contract.content([["MAX_SOC": "35"]], capability: c))
        XCTAssertThrowsError(try contract.content([["MAX_SOC": "85"]], capability: c))
        XCTAssertThrowsError(try contract.content([["MAX_SOC": "80", "NUEVO": "1"]], capability: c))
        XCTAssertThrowsError(try contract.content([[:]], capability: c))
        let uuid = UUID()
        let frame = try contract.message(vehicle: "DEMO", request: uuid, rows: [["MAX_SOC": "80"]], capability: c)
        // Expected wire fields are ClientMessage.commandRequest, vin, request_id, battery_max_soc and tracking_id.
        let uid = Data(uuid.uuidString.utf8)
        let expected =
            Data([0x1a, 49, 10, 4]) + Data("DEMO".utf8) + Data([58, 36]) + uid
            + Data([0xe2, 1, 2, 8, 80, 42, 36]) + uid
        XCTAssertEqual(frame, expected)
        let extra = try XCTUnwrap(
            try decode(
                #"{"commandName":"BATTERY_MAX_SOC_CONFIGURE","isAvailable":true,"parameters":[{"parameterName":"MAX_SOC"},{"parameterName":"OTHER"}]}"#
            ).availableCommands.values.first)
        XCTAssertFalse(contract.supports(extra))
    }

    func testOptionsAndWrappedValues() throws {
        let response = try decode(
            #"{"commandName":"ZEV_PRECONDITION_CONFIGURE_SEATS","isAvailable":true,"parameters":[{"parameterName":"FRONT_LEFT_SEAT","allowedBools":"ONLY_FALSE"}]}"#
        )
        let c = try XCTUnwrap(response.availableCommands.values.first)
        let contract = try XCTUnwrap(CommandContract.contracts["ZEV_PRECONDITION_CONFIGURE_SEATS"])
        XCTAssertThrowsError(try contract.content([["FRONT_LEFT_SEAT": "TRUE"]], capability: c))
        XCTAssertEqual(try contract.content([["FRONT_LEFT_SEAT": "FALSE"]], capability: c), Data([42, 2, 8, 0]))
        var restricted = c
        restricted.capabilityInformation = ["ONLY_DRIVER_OR_ALL_SEATS"]
        XCTAssertFalse(contract.supports(restricted))
    }

    func testAuthenticatedHTTPQuery() async throws {
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [CapabilityTransport.self]
        let cfg = try Connection(base: "https://mandos.invalid", consumption: "", events: nil, token: "sintetico", country: "es")
        let service = MercedesService(cfg, session: URLSession(configuration: options))
        defer { service.close() }
        let response = try await service.commandCapabilities("F1")
        XCTAssertEqual(response.availableCommands.count, 1)
        do {
            _ = try await service.commandCapabilities("../F1")
            XCTFail("Accepted an invalid path identifier")
        } catch AppError.identifier {}
    }

    func testVehicleUpdatesByPackageOrCampaign() async throws {
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [CapabilityTransport.self]
        let cfg = try Connection(
            base: "https://mandos.invalid", consumption: "https://actualizaciones.invalid", events: nil, token: "sintetico",
            country: "es")
        let log = RequestLog()
        let service = MercedesService(cfg, session: URLSession(configuration: options), log: log)
        defer { service.close() }
        let center = VehicleControls()
        let keys = ["REMOTE_UPDATE_START", "REMOTE_UPDATE_DOWNLOAD", "REMOTE_UPDATE_INSTALLATION"]
        let response = CommandCapabilities(commands: keys.map { capability($0) })
        center.connect(updates: service.updates) { _ in response }
        center.selectVehicle("F1")
        await center.load("F1")
        let revision = center.revision
        for key in keys {
            let options = try await center.updates(vehicle: "F1", revision: revision, control: key)
            XCTAssertEqual(options.map(\.id), key == "REMOTE_UPDATE_START" ? ["P1"] : ["C1", "C4"])
            XCTAssertEqual(options.first?.title, "Mapas")
        }
        XCTAssertEqual(log.calls.count, 3)
        XCTAssertEqual(log.calls.first?.displayPath, "/v2/vehicle/{VIN o FIN}/softwareupdate")
        center.selectVehicle("F2")
        do {
            _ = try await center.updates(vehicle: "F1", revision: revision, control: keys[0])
            XCTFail("Reused the previous vehicle")
        } catch CommandError.unavailable {}
        XCTAssertEqual(log.calls.count, 3)
    }

    func testProtectedSubmissionRejectionAndReconnectWithoutRetry() async throws {
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "DOORS_UNLOCK" })
        let c = capability(control.id)
        let response = CommandCapabilities(commands: [c])
        let center = VehicleControls()
        var queries = 0
        var submissions = [Data]()
        center.connect { _ in
            queries += 1
            return response
        }
        center.selectVehicle("V1")
        await center.load("V1")
        let revision = center.revision
        func send(_ pin: String?) async {
            await center.send(control, capability: c, rows: [[:]], vehicle: "V1", revision: revision, pin: pin)
        }
        await send("0123")
        XCTAssertEqual(queries, 1)
        center.channel { submissions.append($0) }
        await send(nil)
        await send("12")
        XCTAssertEqual(queries, 1)
        XCTAssertTrue(submissions.isEmpty)
        await send("0123")
        await send("0123")
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(submissions.count, 1)
        let request = try XCTUnwrap(center.activity["V1"]?.request)
        let id = Data(request.uuidString.utf8)
        let expectedValue = Data([26, 50, 10, 2, 86, 49, 58, 36]) + id + Data([50, 6, 10, 4, 48, 49, 50, 51, 42, 36]) + id
        XCTAssertEqual(submissions.first, expectedValue)
        center.receive(
            .init(vehicle: "V1", request: request, status: 8, timestamp: 1, process: 42, kind: 6), vehicle: "V1")
        XCTAssertTrue(center.activity["V1"]?.pending == true)
        XCTAssertTrue(center.activity["V1"]?.text.contains("PIN validado") == true)
        let query = center.pendingResponse()
        XCTAssertEqual(
            query, CommandProtobuf.block(21, CommandProtobuf.block(1, Data([10, 2, 86, 49, 16, 42, 26, 36]) + id + Data([32, 6]))))
        let command = CommandProtobuf.block(2, id) + Data([24, 2, 40, 30, 64, 6])
        let byPID = CommandProtobuf.block(2, Data([8, 1]) + CommandProtobuf.block(2, command))
        let byVIN = CommandProtobuf.block(2, CommandProtobuf.block(1, Data("V1".utf8)) + CommandProtobuf.block(2, byPID))
        let frameData = try GarageFrame(CommandProtobuf.block(17, Data([8, 1]) + byVIN))
        let rejection = try XCTUnwrap(frameData.commands.first?.results.first)
        center.receive(rejection, vehicle: rejection.vehicle)
        XCTAssertTrue(center.activity["V1"]?.text.contains("30 s") == true)
        XCTAssertTrue(center.activity["V1"]?.isFinal == true)
        center.channel(nil)
        center.channel { submissions.append($0) }
        XCTAssertEqual(center.pendingResponse(), Data([170, 1, 0]))
        XCTAssertEqual(submissions.count, 1)
        center.close()
    }

    func testSessionChangeOrDisconnectDuringPINCheck() async throws {
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "ENGINE_START" })
        let c = capability(control.id)
        let response = CommandCapabilities(commands: [c])
        for change in ["cuenta", "canal", "condiciones"] {
            let center = VehicleControls()
            var submissions = 0
            center.connect { _ in response }
            center.selectVehicle("V1")
            await center.load("V1")
            let revision = center.revision
            center.channel { _ in submissions += 1 }
            center.connect { _ in
                switch change {
                case "cuenta":
                    center.selectVehicle(nil)
                    center.selectVehicle("V1")
                case "canal":
                    center.channel(nil)
                    center.channel { _ in submissions += 1 }
                default: return .init(commands: [])
                }
                return response
            }
            await center.send(control, capability: c, rows: [[:]], vehicle: "V1", revision: revision, pin: "0012")
            XCTAssertEqual(submissions, 0, change)
            XCTAssertFalse(center.activity["V1"]?.pending == true)
            center.close()
        }
    }

    func testRenderFormsWithAndWithoutPIN() throws {
        let car = Vehicle(fields: ["vin": .string("DEMO"), "carline": .string("EQE de prueba")])
        let cases = [
            capability("DOORS_LOCK"),
            capability("DOORS_UNLOCK", [parameter("DOORS", ["FRONT_LEFT", "FRONT_RIGHT", "REAR_LEFT", "REAR_RIGHT", "TRUNK"])]),
            capability("WINDOWS_MOVE", [
                interval("WINDOW_FRONT_LEFT", 0, 100, step: 5), parameter("WINDOW_FRONT_RIGHT"),
                parameter("WINDOW_REAR_LEFT"), parameter("WINDOW_REAR_RIGHT"),
            ]),
            capability("BATTERY_MAX_SOC_CONFIGURE", [interval("MAX_SOC", 50, 100, step: 10)]),
            capability("CHARGING_CONFIGURE", [
                interval("MAX_SOC", 50, 100, step: 10), interval("MIN_SOC", 10, 40, step: 5),
                interval("TARGET_SOC", 50, 100, step: 5),
            ]),
            capability("WINDOWS_BLIND_MOVE", [parameter("WINDOW_REAR_BLIND"), interval("WINDOW_REAR_LEFT_BLIND", 5, 95, step: 20)]),
            capability("TEMPERATURE_CONFIGURE", [
                parameter("TEMPERATURE_POINTS_ZONE", ["FRONT_LEFT", "FRONT_RIGHT"]),
                interval("TEMPERATURE_POINTS_TEMPERATURE", 16, 28, step: 0.5),
            ]),
            capability("THEFTALARM_START"),
            capability("SPEEDALERT_START", [interval("THRESHOLD", 30, 120, step: 10), parameter("ALERT_END_TIME")]),
            capability("SIGPOS_START", [
                parameter("SIGPOS_TYPE", ["LIGHT_ONLY", "HORN_ONLY", "LIGHT_AND_HORN"]),
                interval("HORN_REPEAT", 1, 10, step: 1),
                parameter("HORN_TYPE", ["HORN_OFF", "HORN_LOW_VOLUME", "HORN_HIGH_VOLUME"]),
                parameter("LIGHT_TYPE", ["LIGHT_OFF", "DIPPED_HEAD_LIGHT", "WARNING_LIGHT"]),
                interval("SIGPOS_DURATION", 0, 60, step: 5),
            ]),
            capability("SUNROOF_MOVE", [parameter("SUNROOF"), parameter("SUNROOF_BLIND_FRONT"), parameter("SUNROOF_BLIND_REAR")]),
            capability("INTERIOR_MONITORING_TAKE_PICTURE"),
            capability("WEEK_PROFILE_CONFIGURE", [parameter("WEEKLY_SET_HU_DAY", ["MONDAY"]), parameter("WEEKLY_SET_HU_TIME")]),
            capability("ENGINE_START"),
            capability("STAGEMODE_STOP"),
            capability(
                "WEEK_PROFILE_CONFIGURE_V2",
                [
                    interval("IDENTIFIER", 1, 3, step: 1), parameter("HOUR"), parameter("MINUTE"),
                    parameter("TIME_PROFILE_DAYS", ["MONDAY", "WEDNESDAY", "FRIDAY"]),
                    parameter("SCHEDULE_TYPE", ["NO_SELECTION", "RECURRING", "NON_RECURRING", "NON_RECURRING_AUTO_DELETE"]),
                ]),
        ]
        for c in cases {
            let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == c.commandName })
            let contract = try XCTUnwrap(CommandContract.contracts[control.id])
            var sentRequests = [[[String: String]]]()
            var scheduleData: CommandSchedule?
            if control.id == "WEEK_PROFILE_CONFIGURE_V2" {
                var data = Snapshot.empty
                let profile: JSONValue = .map(["id": .int(1), "hour": .int(8), "minute": .int(0), "days": .array([.string("MONDAY")])])
                data.statusByVehicle[car.id] = ["weekly_profile": .map([
                    "metadata": .map(["status": .string("VALUE_SET")]),
                    "value": .map(["time_profiles": .array([profile])]),
                ])]
                scheduleData = try XCTUnwrap(CommandSchedule(vehicle: car.id, data: data, capability: c))
            }
            let view = CommandForm(
                v: car, account: "Personal", control: control, contract: contract, capability: c, uncertain: false,
                scheduleData: scheduleData, fetchUpdates: { [] }
            ) { rows, _ in sentRequests.append(rows) }
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            func update() {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                host.setFrameSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
            }
            func select(_ index: Int, _ title: String) throws {
                let menu = try XCTUnwrap(controls(NSPopUpButton.self, in: host).dropFirst(index).first?.menu)
                let item = try XCTUnwrap(menu.items.firstIndex { $0.title == title }, title)
                menu.performActionForItem(at: item)
                update()
            }
            func takeScreenshot(_ name: String) throws {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            func hasPIN(_ view: NSView) -> Bool {
                view is NSSecureTextField || view.subviews.contains(where: hasPIN)
            }
            XCTAssertEqual(hasPIN(host), contract.requiresPIN, control.id)
            let bars = controls(NSSlider.self, in: host)
            let sliders = contract.offered(c).filter { field, _ in
                switch field.kind {
                case .percentage, .roof, .decimal: return true
                default: return false
                }
            }
            XCTAssertEqual(bars.count, sliders.count, control.id)
            if control.id == "SUNROOF_MOVE" {
                XCTAssertTrue(controls(NSPopUpButton.self, in: host).isEmpty)
                try takeScreenshot("Roof unchanged")
            }
            switch control.id {
            case "TEMPERATURE_CONFIGURE":
                try select(0, "Delantera izquierda")
            case "SIGPOS_START":
                try select(0, "Luces y claxon")
                let buttons = controls(NSButton.self, in: host).filter { !($0 is NSPopUpButton) }
                try XCTUnwrap(buttons.dropFirst(3).first).performClick(nil)
                try XCTUnwrap(buttons.dropFirst(9).first).performClick(nil)
                update()
            case "THEFTALARM_START":
                try XCTUnwrap(controls(NSButton.self, in: host).dropFirst(3).first).performClick(nil)
                update()
            case "SPEEDALERT_START":
                try select(0, "90")
                try XCTUnwrap(controls(NSButton.self, in: host).dropLast(2).last).performClick(nil)
                update()
            case "WEEK_PROFILE_CONFIGURE":
                try select(0, "Lunes")
                try select(1, "08")
                try select(2, "30")
            case "WEEK_PROFILE_CONFIGURE_V2":
                try XCTUnwrap(controls(NSButton.self, in: host).first).performClick(nil)
                update()
                let pickers = controls(NSPopUpButton.self, in: host)
                XCTAssertEqual(pickers.map(\.title), ["1", "08", "00"])
                try select(1, "07")
                try select(2, "45")
                XCTAssertEqual(pickers.map(\.title), ["1", "07", "45"])
                let repetition = try XCTUnwrap(controls(NSSegmentedControl.self, in: host).first)
                repetition.selectedSegment = 2
                XCTAssertTrue(repetition.sendAction(repetition.action, to: repetition.target))
                update()
            default: break
            }
            if !bars.isEmpty {
                let buttons = controls(NSButton.self, in: host).count
                let fraction = control.id == "TEMPERATURE_CONFIGURE" ? 0.46 : 0.6
                try moveSlider(control.id == "SUNROOF_MOVE" ? 0.75 : fraction, in: host)
                let limit = Date(timeIntervalSinceNow: 1)
                repeat {
                    update()
                } while controls(NSButton.self, in: host).count == buttons && Date() < limit
                XCTAssertEqual(controls(NSButton.self, in: host).count, buttons + 1, "Missing the clear selection button")
            }
            if ["WINDOWS_MOVE", "SUNROOF_MOVE", "WEEK_PROFILE_CONFIGURE", "TEMPERATURE_CONFIGURE", "THEFTALARM_START", "SIGPOS_START"]
                .contains(control.id)
            {
                func hasFreeText(_ view: NSView) -> Bool {
                    if let field = view as? NSTextField { return field.isEditable && !(field is NSSecureTextField) }
                    return view.subviews.contains(where: hasFreeText)
                }
                XCTAssertFalse(hasFreeText(host), control.id)
            }
            try takeScreenshot("Form " + control.id)
            XCTAssertTrue(sentRequests.isEmpty, "Changing a value must not send a command")
            let examples = [
                "TEMPERATURE_CONFIGURE": ["TEMPERATURE_POINTS_ZONE": "FRONT_LEFT", "TEMPERATURE_POINTS_TEMPERATURE": "21.5"],
                "SIGPOS_START": ["SIGPOS_TYPE": "LIGHT_AND_HORN", "HORN_REPEAT": "3", "SIGPOS_DURATION": "10"],
                "THEFTALARM_START": ["ALARM_DURATION_IN_SECONDS": "30"],
                "WEEK_PROFILE_CONFIGURE": ["WEEKLY_SET_HU_DAY": "MONDAY", "WEEKLY_SET_HU_TIME": "08:30"],
            ]
            if let expectedValue = examples[control.id] {
                try XCTUnwrap(controls(NSButton.self, in: host).last).performClick(nil)
                XCTAssertEqual(sentRequests, [[expectedValue]], control.id)
            } else if control.id == "SPEEDALERT_START" {
                try XCTUnwrap(controls(NSButton.self, in: host).last).performClick(nil)
                let end = try XCTUnwrap(sentRequests.first?.first?["ALERT_END_TIME"].flatMap(Double.init))
                XCTAssertEqual(end - Date().timeIntervalSince1970, 7200, accuracy: 2)
            }
        }
    }

    func testLanguageChangeDuringSubmission() async throws {
        let preferences = LanguagePreferences.shared
        let initial = preferences.system
        defer { preferences.updateSystemLanguage([initial.rawValue]) }
        let center = VehicleControls()
        let response = try decode(maximum)
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "BATTERY_MAX_SOC_CONFIGURE" })
        let capability = try XCTUnwrap(response.availableCommands[control.id])
        center.connect { _ in response }
        center.selectVehicle("V1")
        await center.load("V1")
        var submissions = 0
        center.channel { _ in
            submissions += 1
            preferences.updateSystemLanguage(["de"])
        }
        await center.send(control, capability: capability, rows: [["MAX_SOC": "80"]], vehicle: "V1", revision: center.revision)
        let activity = try XCTUnwrap(center.activity["V1"])
        XCTAssertEqual(submissions, 1)
        XCTAssertEqual(activity.status, .sent)
        let key = "Enviada · esperando respuesta del servicio"
        XCTAssertEqual(activity.text, Language.de.text(key))
        preferences.updateSystemLanguage(["en"])
        XCTAssertEqual(activity.text, Language.en.text(key))
        center.close()
    }

    func testSubmitFromActualSelectionAndMatchConfirmation() async throws {
        let center = VehicleControls()
        let response = try decode(maximum)
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "BATTERY_MAX_SOC_CONFIGURE" })
        let cap = try XCTUnwrap(response.availableCommands[control.id])
        var queries = 0
        var submissions = 0
        center.connect { _ in
            queries += 1
            return response
        }
        center.selectVehicle("V1")
        await center.load("V1")
        center.channel { _ in submissions += 1 }
        let revision = center.revision
        await center.send(control, capability: cap, rows: [["MAX_SOC": "80"]], vehicle: "V1", revision: revision)
        await center.send(control, capability: cap, rows: [["MAX_SOC": "80"]], vehicle: "V1", revision: revision)
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(submissions, 1)
        let uuid = try XCTUnwrap(center.activity["V1"]?.request)
        center.receive(.init(vehicle: "V9", request: uuid, status: 5, timestamp: 1), vehicle: "V9")
        center.receive(.init(vehicle: "V1", request: UUID(), status: 5, timestamp: 1), vehicle: "V1")
        XCTAssertTrue(center.activity["V1"]?.pending == true)
        let command = CommandProtobuf.block(2, Data(uuid.uuidString.utf8)) + Data([24, 15, 64, 5])
        let byPID = CommandProtobuf.block(2, Data([8, 1]) + CommandProtobuf.block(2, command))
        let byVIN = CommandProtobuf.block(2, CommandProtobuf.block(1, Data("V1".utf8)) + CommandProtobuf.block(2, byPID))
        let batch = CommandProtobuf.block(17, Data([8, 1]) + byVIN)
        let frameData = try GarageFrame(batch)
        let result = try XCTUnwrap(frameData.commands.first?.results.first)
        XCTAssertEqual(result.vehicle, "V1")
        XCTAssertEqual(result.request, uuid)
        center.receive(result, vehicle: result.vehicle)
        XCTAssertEqual(center.activity["V1"]?.text, "Ejecución confirmada")
        center.receive(.init(vehicle: "V1", request: uuid, status: 2, timestamp: 16), vehicle: "V1")
        XCTAssertTrue(center.activity["V1"]?.isFinal == true)
        XCTAssertFalse(center.activity["V1"]?.pending == true)
        center.close()
        XCTAssertTrue(center.activity.isEmpty)
        XCTAssertTrue(center.availableCommands.isEmpty)
        XCTAssertFalse(center.connected)
    }

    func testRevocationVehicleChangeAndUncertainResult() async throws {
        let response = try decode(maximum)
        let center = VehicleControls()
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "BATTERY_MAX_SOC_CONFIGURE" })
        let cap = try XCTUnwrap(response.availableCommands[control.id])
        var queries = 0
        var submissions = 0
        center.selectVehicle("V1")
        center.connect { _ in
            queries += 1
            return queries == 1 ? response : .init(commands: [])
        }
        await center.load("V1")
        center.channel { _ in submissions += 1 }
        await center.send(control, capability: cap, rows: [["MAX_SOC": "80"]], vehicle: "V1", revision: center.revision)
        XCTAssertTrue(center.availableCommands.isEmpty)
        XCTAssertEqual(submissions, 0)
        center.connect { _ in response }
        await center.load("V1", force: true)
        center.connect { _ in
            center.selectVehicle("V2")
            return response
        }
        await center.send(control, capability: cap, rows: [["MAX_SOC": "80"]], vehicle: "V1", revision: center.revision)
        XCTAssertEqual(submissions, 0)
        XCTAssertTrue(center.availableCommands.isEmpty)
        center.connect { _ in response }
        await center.load("V2")
        center.channel { _ in
            submissions += 1
            throw URLError(.networkConnectionLost)
        }
        await center.send(control, capability: cap, rows: [["MAX_SOC": "80"]], vehicle: "V2", revision: center.revision)
        XCTAssertEqual(submissions, 1)
        XCTAssertEqual(center.activity["V2"]?.text, "Sin confirmación del vehículo")
        XCTAssertFalse(center.activity["V2"]?.isFinal == true)
    }

    func testPendingQueryDoesNotRepeatCommandAfterReconnect() async throws {
        let center = VehicleControls()
        let response = try decode(maximum)
        let control = try XCTUnwrap(CommandDefinition.all.first { $0.id == "BATTERY_MAX_SOC_CONFIGURE" })
        let cap = try XCTUnwrap(response.availableCommands[control.id])
        var submissions = 0
        center.connect { _ in response }
        center.selectVehicle("V1")
        center.channel { _ in submissions += 1 }
        await center.load("V1")
        await center.send(control, capability: cap, rows: [["MAX_SOC": "80"]], vehicle: "V1", revision: center.revision)
        let uuid = try XCTUnwrap(center.activity["V1"]?.request)
        center.receive(.init(vehicle: "V1", request: uuid, status: 2, timestamp: 1, process: 42, kind: 23), vehicle: "V1")
        center.channel(nil)
        XCTAssertTrue(center.activity["V1"]?.uncertain == true)
        XCTAssertTrue(try GarageFrame(Data([0x92, 0x01, 0])).requestsPending)
        let pending = Data([10, 2, 86, 49, 16, 42, 26, 36]) + Data(uuid.uuidString.utf8) + Data([32, 23])
        XCTAssertEqual(center.pendingResponse(), CommandProtobuf.block(21, CommandProtobuf.block(1, pending)))
        center.receive(.init(vehicle: "V1", request: uuid, status: 2, timestamp: 2), vehicle: "V1")
        XCTAssertEqual(center.activity["V1"]?.text, "Sin confirmación del vehículo")
        center.receive(.init(vehicle: "V1", request: uuid, status: 5, timestamp: 3), vehicle: "V1")
        XCTAssertEqual(center.pendingResponse(), Data([0xaa, 0x01, 0]))
        XCTAssertEqual(submissions, 1)
    }

    func testRenderAvailableControls() async throws {
        let center = VehicleControls()
        let car = Vehicle(fields: ["vin": .string("DEMO"), "carline": .string("EQE de prueba")])
        let response = try decode([maximum, #"{"commandName":"DOORS_UNLOCK","isAvailable":true}"#].joined(separator: ","))
        center.selectVehicle(car.id)
        center.connect { _ in response }
        center.channel { _ in }
        await center.load(car.id)
        let host = NSHostingView(rootView: ControlsPanel(v: car, center: center))
        host.frame = .init(x: 0, y: 0, width: 660, height: 500)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "Controls by vehicle"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private final class CapabilityTransport: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let updates = url.host == "actualizaciones.invalid"
        if updates {
            XCTAssertEqual(url.path, "/v2/vehicle/F1/softwareupdate")
        } else {
            XCTAssertEqual(url.host, "mandos.invalid")
            XCTAssertEqual(url.path, "/v1/vehicle/F1/capabilities/commands")
        }
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sintetico")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-ApplicationName"), AppIdentifiers().name)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let array = """
            {"updates":[
                {"title":"Mapas","installed":false,"status":"PENDING","campaignId":"C1","remoteUpdateStart":{"packageId":"P1","startable":true}},
                {"installed":true,"status":"SUCCESSFUL","campaignId":"C2"},
                {"installed":false,"status":"OBSOLETE","campaignId":"C3"},
                {"installed":false,"status":"FAILED","retryable":true,"campaignId":"C4","remoteUpdateStart":{"packageId":"P4","startable":false}},
                {"installed":false,"status":"FAILED","retryable":false,"campaignId":"C5"}
            ]}
            """
        let controls = #"{"commands":[{"commandName":"AUXHEAT_START","isAvailable":true}]}"#
        client?.urlProtocol(self, didLoad: Data((updates ? array : controls).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
