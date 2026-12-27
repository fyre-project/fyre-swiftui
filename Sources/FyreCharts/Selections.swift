import Charts
import FyreSwiftUI
import SwiftUI

/// A type that the marks of a page can have, as the page writes it in an attribute, and reads it in an event.
protocol PageValue: Plottable, Comparable, Encodable, Sendable {
    init?(inPage text: String)
    @MainActor init?(_ syntax: FyreSyntax) throws
    associatedtype Sent: Encodable, Equatable
    var sent: Sent { get }
}

extension String: PageValue {
    init(inPage text: String) { self = text }

    init?(_ syntax: FyreSyntax) throws {
        guard let text = syntax.value(as: String.self) else { return nil }
        self = text
    }

    var sent: String { self }
}

extension Int: PageValue {
    init?(inPage text: String) {
        guard let number = Double(text), let whole = Int(exactly: number.rounded()) else { return nil }
        self = whole
    }

    init?(_ syntax: FyreSyntax) throws {
        guard let number = syntax.whole else { return nil }
        self = number
    }

    var sent: Int { self }
}

extension Double: PageValue {
    init?(inPage text: String) {
        guard let number = Double(text), number.isFinite else { return nil }
        self = number
    }

    init?(_ syntax: FyreSyntax) throws {
        guard let number = syntax.number else { return nil }
        self = number
    }

    var sent: Double { self }
}

extension Date: PageValue {
    init?(_ syntax: FyreSyntax) throws {
        guard let date = try PageDate(syntax)?.date else { return nil }
        self = date
    }

    var sent: String { inPage }
}

extension FyreElementRegistry {
    func registerSelections() {
        registerViewModifier("chartXSelection", attributes: ["value", "range"]) { try Selection(.x, $0) }
        registerViewModifier("chartYSelection", attributes: ["value", "range"]) { try Selection(.y, $0) }
        registerViewModifier("chartAngleSelection", attributes: ["value"]) { try Selection(.angle, $0) }
    }

    func registerScrolling() {
        registerViewModifier("chartScrollableAxes") { ScrollableAxes(axes: try $0.value(at: 0)) }
        registerChartSetup("chartXVisibleDomain", \.x.visibleLength, visibleLength)
        registerChartSetup("chartYVisibleDomain", \.y.visibleLength, visibleLength)
        registerViewModifier("chartScrollPosition", attributes: ["x", "y"]) { try ScrollPosition($0) }
        registerViewModifier("chartScrollTargetBehavior") { ScrollTarget(behavior: try $0.value(at: 0)) }
    }
}

// MARK: - Selections

private enum Place: String { case x, y, angle }

extension FyreRenderContext {
    /// A value of the first mark in this chart that has one at this place. All of them have the same type, but if one number is not whole, none counts as whole.
    @MainActor
    fileprivate func value(at place: Place) -> (any PlottableBox)? {
        guard let node else { return nil }
        var whole: (any PlottableBox)?
        for mark in ChartData.marks(of: node) {
            let attributes = FyreArguments(attributesOf: mark)
            for name in place == .angle ? ["angle"] : [place.rawValue, "\(place.rawValue)Start"] {
                guard let value = try? attributes.valueIfPresent(name, as: ChartValue.self)?.box else { continue }
                guard value is PlottableValue<Int> else { return value }
                whole = whole ?? value
            }
        }
        return whole
    }
}

/// `chartXSelection(value: attr(day))` or `chartXSelection(range: attr(days))`. What the user can choose has the type of the marks.
private struct Selection: ViewModifier {
    let place: Place
    let choice: FyreChoice
    let isRange: Bool
    @Environment(\.fyreContext) private var page

    init(_ place: Place, _ arguments: FyreArguments) throws {
        self.place = place
        if place != .angle, let choice = try arguments.choiceIfPresent("range") {
            (self.choice, isRange) = (choice, true)
        } else {
            (choice, isRange) = (try arguments.choice("value"), false)
        }
    }

    func body(content: Content) -> some View {
        if let value = page.value(at: place) { selecting(content, value) } else { AnyView(content) }
    }

    private func selecting<Box: PlottableBox>(_ content: Content, _ box: Box) -> AnyView {
        let text = choice.text(in: page)
        if isRange {
            let selected = text.flatMap { ClosedRange<Box.Value>(inPage: $0) }
            func sent(_ range: ClosedRange<Box.Value>) -> [Box.Value.Sent] { [range.lowerBound.sent, range.upperBound.sent] }
            let binding = Binding { selected } set: { range in
                choice.tell(range.map(sent), isInAttribute: range.map(sent) == selected.map(sent), in: page)
            }
            return place == .x ? AnyView(content.chartXSelection(range: binding)) : AnyView(content.chartYSelection(range: binding))
        }
        let selected = text.flatMap(Box.Value.init(inPage:))
        let binding = Binding { selected } set: { choice.tell($0?.sent, isInAttribute: $0?.sent == selected?.sent, in: page) }
        return switch place {
        case .x: AnyView(content.chartXSelection(value: binding))
        case .y: AnyView(content.chartYSelection(value: binding))
        case .angle: AnyView(content.chartAngleSelection(value: binding))
        }
    }
}

extension ClosedRange where Bound: PageValue {
    /// `[1, 5]` or `["Monday", "Friday"]`, as in the event.
    @MainActor
    fileprivate init?(inPage text: String) {
        guard let ends = FyreSyntax(text)?.elements, ends.count == 2, let first = try? Bound(ends[0]), let last = try? Bound(ends[1]),
              first <= last else { return nil }
        self = first...last
    }
}

// MARK: - Scrolling

private struct ScrollableAxes: ViewModifier {
    let axes: Axis.Set

    func body(content: Content) -> some View { content.chartScrollableAxes(axes) }
}

@MainActor
private func visibleLength(_ arguments: FyreArguments) throws -> Double {
    let length: Double = try arguments.value("length")
    guard length > 0, length.isFinite else { throw ChartError("The length has to be above 0.") }
    return length
}

/// `chartScrollPosition(initialX: 20)`, or `chartScrollPosition(x: attr(day))`, which also tells the page where the user has scrolled to.
private struct ScrollPosition: ViewModifier {
    private enum Position {
        case initial(any PageValue), choice(FyreChoice)
    }

    private let axis: Axis
    private let position: Position
    @Environment(\.fyreContext) private var page

    init(_ arguments: FyreArguments) throws {
        if let start: InitialValue = try arguments.valueIfPresent("initialX") {
            (axis, position) = (.horizontal, .initial(start.value))
        } else if let start: InitialValue = try arguments.valueIfPresent("initialY") {
            (axis, position) = (.vertical, .initial(start.value))
        } else if let choice = try arguments.choiceIfPresent("x") {
            (axis, position) = (.horizontal, .choice(choice))
        } else {
            (axis, position) = (.vertical, .choice(try arguments.choice("y")))
        }
    }

    func body(content: Content) -> some View {
        switch position {
        case .initial(let value): starting(content, at: value)
        case .choice(let choice):
            if let value = page.value(at: axis == .horizontal ? .x : .y) { following(content, choice, value) } else { AnyView(content) }
        }
    }

    private func starting(_ content: Content, at value: some PageValue) -> AnyView {
        axis == .horizontal
            ? AnyView(content.chartScrollPosition(initialX: value)) : AnyView(content.chartScrollPosition(initialY: value))
    }

    private func following<Box: PlottableBox>(_ content: Content, _ choice: FyreChoice, _: Box) -> AnyView {
        guard let position = choice.text(in: page).flatMap(Box.Value.init(inPage:)) else { return AnyView(content) }
        return AnyView(content.modifier(FollowedPosition(axis: axis, wanted: position, choice: choice)))
    }
}

/// A text, a number or a date.
private struct InitialValue: AddOnValue {
    let value: any PageValue

    init?(_ syntax: FyreSyntax) throws {
        if let number = try Int(syntax) {
            value = number
        } else if let number = try Double(syntax) {
            value = number
        } else if let text = try String(syntax) {
            value = text
        } else if let date = try Date(syntax) {
            value = date
        } else {
            return nil
        }
    }
}

/// The user scrolls without waiting for the page. It only moves the chart when it writes another value.
private struct FollowedPosition<Value: PageValue>: ViewModifier {
    let axis: Axis
    let wanted: Value
    let choice: FyreChoice
    @State private var position: Value
    @Environment(\.fyreContext) private var page

    init(axis: Axis, wanted: Value, choice: FyreChoice) {
        (self.axis, self.wanted, self.choice) = (axis, wanted, choice)
        _position = State(initialValue: wanted)
    }

    func body(content: Content) -> some View {
        Group {
            if axis == .horizontal { content.chartScrollPosition(x: $position) } else { content.chartScrollPosition(y: $position) }
        }
        .onEveryChange(of: wanted) { position = wanted }
        .task(every: position) {
            // Not for every frame.
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
            choice.tell(position.sent, isInAttribute: position.sent == wanted.sent, in: page)
        }
    }
}

private struct ScrollTarget: ViewModifier {
    let behavior: ChartScrollTarget

    func body(content: Content) -> some View { content.chartScrollTargetBehavior(behavior.value) }
}

/// `.valueAligned(unit: 10, majorAlignment: .page)`, or for dates `.valueAligned(matching: DateComponents(hour: 0))`.
private struct ChartScrollTarget: AddOnValue {
    let value: ValueAlignedChartScrollTargetBehavior

    init?(_ syntax: FyreSyntax) throws {
        let value: ValueAlignedChartScrollTargetBehavior? = try syntax.call("valueAligned") { arguments in
            let limit: ValueAlignedLimitBehavior = try arguments.valueIfPresent("limitBehavior") ?? .automatic
            if let parts: DateParts = try arguments.valueIfPresent("matching") {
                let major: DateAlignment? = try arguments.valueIfPresent("majorAlignment")
                return .valueAligned(matching: parts.components, majorAlignment: major?.value, limitBehavior: limit)
            }
            let major: NumberAlignment? = try arguments.valueIfPresent("majorAlignment"), unit: Double = try arguments.value("unit")
            guard unit > 0 else { throw ChartError("The unit has to be above 0.") }
            return .valueAligned(unit: unit, majorAlignment: major?.value, limitBehavior: limit)
        }
        guard let value else { return nil }
        self.value = value
    }
}

private struct NumberAlignment: AddOnValue {
    let value: MajorValueAlignment<Double>

    init?(_ syntax: FyreSyntax) throws {
        if let unit: Double = try syntax.call("unit", { try $0.value(at: 0) }), unit > 0 {
            value = .unit(unit)
        } else if syntax.member == "page" {
            value = .page
        } else {
            return nil
        }
    }
}

private struct DateAlignment: AddOnValue {
    let value: MajorValueAlignment<Date>

    init?(_ syntax: FyreSyntax) throws {
        if let parts: DateParts = try syntax.call("matching", { try $0.value(at: 0) }) {
            value = .matching(parts.components)
        } else if syntax.member == "page" {
            value = .page
        } else {
            return nil
        }
    }
}

/// `DateComponents(day: 1)`
private struct DateParts: AddOnValue {
    let components: DateComponents

    init?(_ syntax: FyreSyntax) throws {
        let components = try syntax.call("DateComponents") { arguments in
            DateComponents(
                year: try arguments.valueIfPresent("year"), month: try arguments.valueIfPresent("month"),
                day: try arguments.valueIfPresent("day"), hour: try arguments.valueIfPresent("hour"),
                minute: try arguments.valueIfPresent("minute"), second: try arguments.valueIfPresent("second"),
                weekday: try arguments.valueIfPresent("weekday")
            )
        }
        guard let components else { return nil }
        self.components = components
    }
}

extension ValueAlignedLimitBehavior: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "always": self = .always
        case "never": self = .never
        default: return nil
        }
    }
}
