import SwiftUI
import FyreBridge

/// What the user enters in a form control, and the type of Swift in which its view gets it.
public struct FyreControlType<Value>: Sendable {
    let schema: FyreControlStateSchema
    let role: String
    /// What the value is without an attribute, unless the control says something else.
    let defaultValue: String?
    let read: @MainActor (FyreFormControl<Value>) -> Value
    /// Tells the page what the user has chosen.
    let write: @MainActor (FyreFormControl<Value>, Value, _ isFinal: Bool) -> Void
    /// Says what of the value of the page no view can show. Only a type of the app needs it.
    var check: (@MainActor (FyreFormControl<Value>) -> Void)?
}

extension FyreControlType where Value == String {
    /// A text, such as a `<TextField>` has.
    public static var text: Self {
        Self(schema: .text, role: "textbox", defaultValue: nil, read: { $0.node.typedText }, write: { control, text, isFinal in
            control.write(text, selection: nil, isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == Bool {
    /// On or off, such as a `<Toggle>` has.
    public static var checked: Self {
        Self(schema: .checked, role: "switch", defaultValue: nil, read: { control in
            if case .checked(let isOn) = control.node.controlState { isOn } else { false }
        }, write: { control, isOn, isFinal in
            control.send(.checked(isOn), isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == [String] {
    /// The values that the user has selected, such as a `<Picker>` or a `<List>` has.
    public static var selection: Self {
        Self(schema: .selection, role: "listbox", defaultValue: nil, read: { $0.node.selectedValues }, write: { control, values, isFinal in
            // The page can name them in any order.
            guard Set(values) != Set(control.node.selectedValues) || control.node.hasUnfinishedEdit else { return }
            control.send(.selection(values: values), isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == Double {
    /// A number, such as a `<Slider>` or a `<Stepper>` has.
    public static var numeric: Self {
        Self(schema: .numeric, role: "slider", defaultValue: nil, read: { control in
            if case .numeric(let value, _, _, _) = control.node.controlState { value } else { 0 }
        }, write: { control, value, isFinal in
            guard value.isFinite else { return }
            let range = control.range
            control.send(.numeric(value: value, min: range.min, max: range.max, step: range.step), isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == Date {
    /// A date, a time or both, such as a `<DatePicker>` has. It always has one, and without an attribute it is now.
    public static var date: Self {
        Self(schema: .date, role: "textbox", defaultValue: "now", read: { control in
            guard case .date(let text) = control.node.controlState else { return .now }
            return control.dates.read(text, control.dateParts) ?? .now
        }, write: { control, date, isFinal in
            control.send(.date(iso8601: control.dates.write(date, control.dateParts)), isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == Set<DateComponents> {
    /// Several days, such as a `<MultiDatePicker>` has. They are days of the Gregorian calendar in the time zone of the user.
    public static var multiDate: Self {
        Self(schema: .multiDate, role: "grid", defaultValue: nil, read: { control in
            guard case .multiDate(let days) = control.node.controlState else { return [] }
            let dates = control.dates
            return Set(days.compactMap { dates.read($0, .day) }.map {
                dates.calendar.dateComponents([.calendar, .era, .year, .month, .day], from: $0)
            })
        }, write: { control, days, isFinal in
            let dates = control.dates
            let texts = days.compactMap { ($0.calendar ?? dates.calendar).date(from: $0) }.map { dates.write($0, .day) }
            control.send(.multiDate(iso8601Values: texts.sorted()), isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == Color {
    /// A color, such as a `<ColorPicker>` has. It always has one, and without an attribute it is black.
    public static var color: Self {
        Self(schema: .color, role: "button", defaultValue: "#000000", read: { control in
            guard case .color(let text) = control.node.controlState, let (red, green, blue, alpha) = FyreCSSColor.parseRGBA(from: text) else {
                return Color(.sRGB, red: 0, green: 0, blue: 0)
            }
            return Color(cgColor: CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha))
        }, write: { control, color, isFinal in
            let cssValue = FyreCSSColor.cssValue(from: color.resolve(in: EnvironmentValues()).cgColor)
            control.send(.color(cssValue: cssValue), isFinal: isFinal)
        })
    }
}

extension FyreControlType where Value == [URL] {
    /// Files of the user, such as a `<PhotosPicker>` chooses. No attribute names them: the value is what the view has chosen.
    /// `reset` takes them away, and a script can choose among them. A file of which the app only has a copy is not in the value.
    public static var files: Self {
        Self(schema: .files, role: "button", defaultValue: nil, read: { control in
            guard case .files(let ids) = control.node.controlState else { return [] }
            let files = FyreControlHelpers.files(of: control.node, in: control.page.session)
            return ids.compactMap { files?[$0]?.url }
        }, write: { control, urls, _ in
            guard control.isOpen, let session = control.page.session else { return }
            let element = FyreTransferElement(node: control.node, session: session, isFrozen: control.page.isFrozenSnapshot)
            guard let records = element.receive(.success(urls), as: "change") else { return }
            // The engine says the same, a little later.
            control.node.controlState = .files(records.map(\.id))
        })
    }
}

extension FyreControlType {
    /// A value of a type of the app, such as a price range. The page writes it as JSON in `value`, a script reads and sets the
    /// same text, and a form sends it under the `name` of the control. Without a value, or with one that is no `Wrapped`, the
    /// control has none.
    @MainActor
    public static func json<Wrapped: Codable & Equatable>(_ type: Wrapped.Type) -> Self where Value == Wrapped? {
        @MainActor func decode(_ control: FyreFormControl<Value>) throws -> Wrapped? {
            guard case .json(let text) = control.node.controlState, !text.isEmpty else { return nil }
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        }
        return Self(schema: .json, role: "group", defaultValue: nil, read: { try? decode($0) }, write: { control, value, isFinal in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            do {
                let text = try value.map { String(decoding: try encoder.encode($0), as: UTF8.self) } ?? ""
                // The same value can be written in another way.
                if value != (try? decode(control)) || control.node.hasUnfinishedEdit {
                    control.send(.json(text), isFinal: isFinal)
                }
            } catch {
                control.report("cannot write its value as JSON: \(error.localizedDescription)")
            }
        }, check: { control in
            do {
                _ = try decode(control)
            } catch {
                control.report("has a value that is no \(type), so it has none. \(whereDecodingStopped(error))")
                control.page.session?.discardValue(of: control.node)
            }
        })
    }
}

/// A form control in the view that shows it: its value, and what the user does with it.
///
/// The value comes down from the page, and ``change(to:isFinal:)`` tells the page what the user wants instead. There is no binding to
/// the value. A view of SwiftUI that wants one gets it from both:
///
/// ```swift
/// SwiftUI.Slider(value: Binding { control.value } set: { control.change(to: $0) })
/// ```
@MainActor
public struct FyreFormControl<Value> {
    /// The element of the control.
    public let node: FyreNode
    let type: FyreControlType<Value>
    /// What stands around the element. It knows the page.
    let page: FyreRenderContext
    let timeZone: TimeZone
    let stateAttributes: [FyreStateAttribute]

    /// What the page has, or what the user has chosen since.
    public var value: Value { type.read(self) }

    /// Whether `readonly` keeps the user from changing the value, or what a state attribute says in its place. Then
    /// ``change(to:isFinal:)`` does nothing, and the view disables what changes the value.
    ///
    /// The rules are those of VML 6.5, as for the client's own controls: this is so for a text, a date and a `.json` value. With
    /// every other type, it is always `false`, because the user can still change a switch, a number, a color and files, and
    /// `readonly` means nothing for a choice.
    public var isReadOnly: Bool {
        switch type.schema {
        case .text, .date, .json: node.presenceBool(for: "readonly", session: page.session) || says(.readOnly)
        default: false
        }
    }

    /// Tells the page what the user has chosen. It hears `input`, and with `isFinal` also `change`, once the user is done: a drag
    /// that is not over yet is not final.
    ///
    /// The page hears nothing if the value is the one that it has, or if the control is disabled or read-only.
    public func change(to value: Value, isFinal: Bool = true) {
        type.write(self, value, isFinal)
    }

    /// Says that what the user has entered is wrong, and why, or with `nil` that nothing is, as `setValidity()` of a browser does.
    ///
    /// Then a `<WebForm>` does not send, but goes to the control and shows the text. Say it in the language of the user. A new value
    /// of the page or a script takes it away, so say it whenever the value changes, and also when the view appears, as
    /// `onChange(of:initial:)` does with `initial: true`.
    public func setValidity(_ message: String?) {
        page.session?.setValidity(message, of: node)
    }

    var isOpen: Bool { !node.isDisabled && !isReadOnly }

    /// Sends a value that the user has chosen, if it says something new.
    func send(_ state: FyreControlState, isFinal: Bool) {
        // A drag can end where it last was. The page still hears that it is over.
        guard isOpen, state != node.controlState || isFinal && node.hasUnfinishedEdit else { return }
        FyreControlHelpers.editControl(
            node, state: state, isFinal: isFinal, session: nil, fyreContext: page, isFrozenSnapshot: page.isFrozenSnapshot
        )
    }

    fileprivate func report(_ message: String) {
        FyreDiagnostics.emit(
            code: .attr001, message: "<\(node.tagName)> \(message)", node: node, session: page.session,
            dedupeKey: "control:\(node.instanceID):\(message)", deferSessionRecord: true
        )
    }

    /// Whether a state attribute of the control says this about its element, such as that a date has no time.
    fileprivate func says(_ state: FyreStateAttribute.State) -> Bool {
        stateAttributes.contains { attribute in
            guard attribute.state == state else { return false }
            if attribute.name.isEmpty { return true }
            guard let text = node.attributes[attribute.name] else { return false }
            return attribute.value.map { text.caseInsensitiveCompare($0) == .orderedSame } ?? true
        }
    }
}

extension FyreFormControl where Value == String {
    /// Tells the page the text and what the user has selected in it. While somebody types, that is not final: the page hears
    /// `change` when the user leaves the control or presses something else.
    public func change(to value: String, selection: Range<String.Index>?, isFinal: Bool = false) {
        let positions = selection.map { $0.lowerBound.utf16Offset(in: value)..<$0.upperBound.utf16Offset(in: value) }
        write(value, selection: positions, isFinal: isFinal)
    }

    /// Tells the page that the user has submitted the text, as with the return key.
    public func submit() {
        guard !node.isDisabled, page.session?.drops("submit", of: node, if: page.isFrozenSnapshot) == false else { return }
        page.session?.submit(node.id)
    }
}

extension FyreFormControl {
    fileprivate func write(_ text: String, selection: Range<Int>?, isFinal: Bool) {
        // Without a selection, the one that is there stays with the same text.
        let state = selection == nil && text == node.typedText
            ? node.controlState
            : .text(value: text, selectionStart: selection?.lowerBound, selectionEnd: selection?.upperBound)
        send(state, isFinal: isFinal)
    }
}

extension FyreFormControl where Value == Double {
    fileprivate var range: (min: Double?, max: Double?, step: Double?) {
        if case .numeric(_, let min, let max, let step) = node.controlState { (min, max, step) } else { (nil, nil, nil) }
    }

    /// The lowest value of the control, from `min`.
    public var min: Double? { range.min }
    /// The highest value of the control, from `max`.
    public var max: Double? { range.max }
    /// The distance between two values, from `step`.
    public var step: Double? { range.step }
}

extension FyreFormControl {
    fileprivate var dates: FyreDates { FyreDates(in: timeZone) }

    fileprivate var dateParts: FyreDates.Parts {
        if says(.timeOnly) { return says(.seconds) ? .timeWithSeconds : .time }
        return says(.dayOnly) ? .day : .dayAndTime
    }
}

extension FyreFormControl where Value == Date {
    private var ends: (first: Date?, last: Date?) {
        dates.range(from: node.attributeValue(for: "min"), to: node.attributeValue(for: "max"), dateParts)
    }

    /// The first moment that the user can choose, from `min`.
    public var min: Date? { ends.first }
    /// The last moment that the user can choose, from `max`. The last day counts as a whole.
    public var max: Date? {
        let last = ends.last
        return dateParts == .day ? last.map { dates.endOfDay($0).addingTimeInterval(-1) } : last
    }
}

/// Lets a control with a type of the app say what it cannot show.
struct FyreControlCheck<Value, Content: View>: View {
    let control: FyreFormControl<Value>
    let content: Content

    var body: some View {
        content.onEveryChange(of: control.node.controlState, initial: true) { control.type.check?(control) }
    }
}

/// Where and why the decoding of a value has stopped. It does not show the value, which can be a secret.
private func whereDecodingStopped(_ error: any Error) -> String {
    let context: DecodingError.Context? = switch error as? DecodingError {
    case .typeMismatch(_, let context), .valueNotFound(_, let context), .keyNotFound(_, let context), .dataCorrupted(let context):
        context
    default:
        nil
    }
    guard let context else { return error.localizedDescription }
    let path = context.codingPath.map(\.stringValue).joined(separator: ".")
    return path.isEmpty ? context.debugDescription : "At \(path): \(context.debugDescription)"
}

extension FyreElementRegistry {
    /// Registers a form control of the app: an element in which people choose a value that a `<WebForm>` sends.
    ///
    /// ```swift
    /// registry.registerFormControl("StarRating", .numeric, valueAlias: nil) { StarRating(rating: $0) }
    /// ```
    ///
    /// ```swift
    /// struct StarRating: View {
    ///     let rating: FyreFormControl<Double>
    ///
    ///     var body: some View {
    ///         HStack {
    ///             ForEach(1...5, id: \.self) { star in
    ///                 Button("\(star) of 5 stars", systemImage: Double(star) <= rating.value ? "star.fill" : "star") {
    ///                     rating.change(to: Double(star))
    ///                 }
    ///             }
    ///         }
    ///         .labelStyle(.iconOnly)
    ///     }
    /// }
    /// ```
    ///
    /// The page writes `<StarRating name="stars" value="4"/>`. Every form control has `name`, `form`, `disabled`, `required` and
    /// `readonly`, and `value` as an alias of the attribute with its value. A script finds the value in `value`, and the page hears
    /// `input` and `change`. A number also has `min`, `max` and `step`, a date `min` and `max`, and a text `focus`, `blur` and,
    /// unless it always has several lines (``FyreStateAttribute`` `.multiline` without the name of an attribute), `submit`. The
    /// client's own controls are registered in the same way.
    ///
    /// A control can have any view, with children, slots, attributes and events of its own. The names that a page cannot write are
    /// refused with `FYRE-TAG-004`, as for ``registerView(_:descriptor:_:)``.
    ///
    /// - Parameters:
    ///   - type: What the user chooses, such as `.text` or `.numeric`, or `.json(PriceRange.self)` for a type of the app.
    ///   - valueAlias: The attribute that `value` is an alias of, such as `isOn` for a `<Toggle>`, or `nil` if the page only writes
    ///     `value`.
    ///   - onlyWithValue: The element is only a control if the page has written its value, as a `<List>` is only with a `selection`.
    ///   - role: The role for assistive technologies, instead of the one of the type.
    ///   - defaultValue: The value without an attribute, as the page would write it.
    ///   - valueIsSecret: The value is a password, so that no style, log or saved file sees it.
    ///   - defaultMin: The lowest number without `min`.
    ///   - defaultMax: The highest number without `max`.
    ///   - stateAttributes: The attributes that say something about the element, such as that a date has no time.
    ///   - sendsEachMember: A form sends each member of a `.json` value as a field of its own, such as `price[low]` and `price[high]`.
    ///   - reportsTextSelection: The view tells the page what the user has selected in a text, with `change(to:selection:isFinal:)`.
    public func registerFormControl<Value, Content: View>(
        _ tagName: String,
        _ type: FyreControlType<Value>,
        valueAlias: String?,
        onlyWithValue: Bool = false,
        role: String? = nil,
        defaultValue: String? = nil,
        valueIsSecret: Bool = false,
        defaultMin: String? = nil,
        defaultMax: String? = nil,
        stateAttributes: [FyreStateAttribute] = [],
        sendsEachMember: Bool = false,
        reportsTextSelection: Bool = false,
        observedAttributes: [String] = [],
        templateSlots: [String] = [],
        jsProperties: [String] = [],
        jsMethods: [String] = [],
        dispatchedEvents: [String] = [],
        _ make: @escaping @MainActor (FyreFormControl<Value>) throws -> Content
    ) {
        let schema = type.schema, isText = schema == .text
        let names = ["value"] + [valueAlias].compactMap(\.self)
        let ranges: [String] = switch schema {
        case .numeric: ["min", "max", "step"]
        case .date, .multiDate: ["min", "max"]
        default: []
        }
        // In a text of several lines, the Return key starts a new one.
        let submits = isText && !stateAttributes.contains { $0.state == .multiline && $0.name.isEmpty }
        let selection = isText && reportsTextSelection ? ["selectionStart", "selectionEnd"] : []
        let traits = FyreControlTraits(
            valueAlias: valueAlias ?? "",
            formRoleAttributes: onlyWithValue ? names : [],
            sendsEachMember: sendsEachMember,
            minAttributes: ranges.filter { $0 == "min" },
            maxAttributes: ranges.filter { $0 == "max" },
            stepAttributes: ranges.filter { $0 == "step" },
            defaultMin: defaultMin,
            defaultMax: defaultMax,
            selectionStartAttribute: selection.first ?? "",
            selectionEndAttribute: selection.last ?? ""
        )
        func merged(_ lists: [String]...) -> [String] {
            var seen: Set<String> = []
            return lists.joined().filter { seen.insert($0).inserted }
        }
        let descriptor = FyreElementDescriptor(
            control: traits,
            observedAttributes: merged(names, ranges, observedAttributes, ["disabled"]),
            controlStateSchema: schema,
            defaultValue: defaultValue ?? type.defaultValue,
            valueIsSecret: valueIsSecret,
            stateAttributes: stateAttributes,
            defaultAriaRole: role ?? type.role,
            templateSlots: templateSlots,
            jsProperties: merged(["value"], schema == .checked ? ["checked"] : [], Array(names.dropFirst()), selection, jsProperties),
            jsMethods: merged(isText ? ["focus", "blur"] : [], jsMethods),
            dispatchedEvents: merged(["input", "change"], submits ? ["submit"] : [], isText ? ["focus", "blur"] : [], dispatchedEvents)
        )
        register(Content.self, as: tagName, contextSpecificModifiers: false, descriptor: descriptor) { node, surroundings in
            let control = FyreFormControl(
                node: node, type: type, page: surroundings.context.withNode(node), timeZone: surroundings.timeZone,
                stateAttributes: stateAttributes
            )
            let content = try make(control)
            let shown = type.check == nil ? AnyView(content) : AnyView(FyreControlCheck(control: control, content: content))
            // A text can have the focus in a toolbar, too.
            return isText ? AnyView(shown.modifier(FyreToolbarFocus())) : shown
        }
    }
}
