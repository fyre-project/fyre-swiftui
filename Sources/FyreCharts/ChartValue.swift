import Charts
import Foundation
import FyreSwiftUI
import SwiftUI

/// A value whose type is only known when the page is there: a text, a number or a date.
protocol PlottableBox {
    associatedtype Value: PageValue
    var plottable: PlottableValue<Value> { get }
}

extension PlottableValue: PlottableBox where Value: PageValue {
    var plottable: Self { self }
}

/// What a mark shows on an axis, such as `.value("Day", "Monday")`, or `.value("Hours", 8..<17)` for everything between two values.
struct ChartValue: AddOnValue {
    let box: any PlottableBox
    let kind: ChartData.Kind
    /// The number or the date in seconds, or both ends of a range. A text has none.
    let bounds: ClosedRange<Double>?
    let isRange: Bool
    let text: String?
    private let label: Text

    /// The same value for a mark whose other end is not a whole number.
    var fraction: any PlottableBox {
        if case .number = kind, !isRange, let bounds { PlottableValue.value(label, bounds.lowerBound) } else { box }
    }

    private init(_ label: Text, _ value: Plotted) {
        self.label = label
        box = value.box(label)
        (kind, isRange) = (value.kind, value.isRange)
        bounds = value.bounds
        text = if case .text(let text) = value { text } else { nil }
    }

    private init(_ label: Text, _ day: Date, unit: Calendar.Component) {
        self.label = label
        box = PlottableValue.value(label, day, unit: unit)
        (kind, isRange, text) = (.date, false, nil)
        bounds = day.timeIntervalSinceReferenceDate...day.timeIntervalSinceReferenceDate
    }

    init?(_ syntax: FyreSyntax) throws {
        let value: Self? = try syntax.call("value") { arguments in
            let label: Text = try arguments.value(at: 0)
            guard let unit: CalendarUnit = try arguments.valueIfPresent("unit") else { return Self(label, try arguments.value(at: 1)) }
            return Self(label, try arguments.value(at: 1, as: PageDate.self).date, unit: unit.component)
        }
        guard let value else { return nil }
        self = value
    }
}

/// The second argument of `.value(_:_:)`.
private enum Plotted: AddOnValue {
    /// As in Swift, `12` is a whole number, and `12.5` is none. The marks at an axis with whole numbers are whole, too.
    case text(String), whole(Int), number(Double), date(Date)
    case wholes(Range<Int>), numbers(Range<Double>), dates(Range<Date>)

    init?(_ syntax: FyreSyntax) throws {
        if let range = syntax.range {
            guard !range.isClosed else { return nil }
            if let lower = range.lower.whole, let upper = range.upper.whole, lower <= upper {
                self = .wholes(lower..<upper)
            } else if let lower = range.lower.number, let upper = range.upper.number, lower <= upper {
                self = .numbers(lower..<upper)
            } else if let lower = try PageDate(range.lower), let upper = try PageDate(range.upper), lower.date <= upper.date {
                self = .dates(lower.date..<upper.date)
            } else {
                return nil
            }
        } else if let whole = syntax.whole {
            self = .whole(whole)
        } else if let number = syntax.number {
            self = .number(number)
        } else if let text = syntax.value(as: String.self) {
            self = .text(text)
        } else if let date = try PageDate(syntax) {
            self = .date(date.date)
        } else {
            return nil
        }
    }

    var kind: ChartData.Kind {
        switch self {
        case .text: .text
        case .whole, .number, .wholes, .numbers: .number
        case .date, .dates: .date
        }
    }

    var isRange: Bool {
        switch self {
        case .wholes, .numbers, .dates: true
        case .text, .whole, .number, .date: false
        }
    }

    var bounds: ClosedRange<Double>? {
        switch self {
        case .text: nil
        case .whole(let number): Double(number)...Double(number)
        case .number(let number): number...number
        case .date(let date): date.timeIntervalSinceReferenceDate...date.timeIntervalSinceReferenceDate
        case .wholes(let range): Double(range.lowerBound)...Double(range.upperBound)
        case .numbers(let range): range.lowerBound...range.upperBound
        case .dates(let range): range.lowerBound.timeIntervalSinceReferenceDate...range.upperBound.timeIntervalSinceReferenceDate
        }
    }

    func box(_ label: Text) -> any PlottableBox {
        switch self {
        case .text(let text): PlottableValue.value(label, text)
        case .whole(let number): PlottableValue.value(label, number)
        case .number(let number): PlottableValue.value(label, number)
        case .date(let date): PlottableValue.value(label, date)
        case .wholes(let range): PlottableValue.value(label, range)
        case .numbers(let range): PlottableValue.value(label, range)
        case .dates(let range): PlottableValue.value(label, range)
        }
    }
}

extension FyreSyntax {
    /// A number without a decimal point.
    var whole: Int? { value(as: Int.self) }

    /// A number that a chart can show. Swift Charts ends the app if it cannot count from one end of an axis to the other.
    var number: Double? { value(as: Double.self).flatMap { abs($0) <= 1e300 ? $0 : nil } }
}

/// A date where only a date can stand, such as `"2026-12-26"`, or a date in Swift, where a text could stand, too:
/// `Date("2026-12-26T18:30", strategy: .iso8601)`.
struct PageDate: AddOnValue {
    let date: Date

    init?(_ syntax: FyreSyntax) throws {
        let text = try syntax.value(as: String.self) ?? syntax.call("Date") { arguments in
            guard arguments.callIfPresent("strategy", named: "iso8601") != nil else { return try arguments.value("strategy") }
            return try arguments.value(at: 0)
        }
        guard let date = text.flatMap(Date.init(inPage:)) else { return nil }
        self.date = date
    }
}

/// A part of a date, such as `.month`.
struct CalendarUnit: AddOnValue {
    private static let units: [String: Calendar.Component] = [
        "era": .era, "year": .year, "yearForWeekOfYear": .yearForWeekOfYear, "quarter": .quarter, "month": .month, "weekOfYear": .weekOfYear,
        "weekOfMonth": .weekOfMonth, "weekday": .weekday, "weekdayOrdinal": .weekdayOrdinal, "dayOfYear": .dayOfYear, "day": .day, "hour": .hour,
        "minute": .minute, "second": .second, "nanosecond": .nanosecond,
    ]

    let component: Calendar.Component

    init?(_ syntax: FyreSyntax) {
        guard let component = syntax.member.flatMap({ Self.units[$0] }) else { return nil }
        self.component = component
    }
}

/// Several values of one type, such as the `domain` of a scale or the `values` of an axis.
enum PlottedList: AddOnValue {
    case texts([String]), wholes([Int]), numbers([Double]), dates([Date])

    init?(_ syntax: FyreSyntax) throws {
        if let numbers = syntax.value(as: [Int].self) {
            self = .wholes(numbers)
        } else if let numbers = syntax.value(as: [Double].self), numbers.allSatisfy({ abs($0) <= 1e300 }) {
            self = .numbers(numbers)
        } else if let texts = syntax.value(as: [String].self) {
            self = .texts(texts)
        } else if let dates = try [PageDate](syntax) {
            self = .dates(dates.map(\.date))
        } else {
            return nil
        }
    }
}
