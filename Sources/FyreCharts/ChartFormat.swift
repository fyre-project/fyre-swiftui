import Foundation
import FyreSwiftUI

/// How an axis writes its values, as in Swift: `.currency(code: "EUR")`, `.number.precision(.fractionLength(1))` or `.dateTime.month(.wide)`.
enum ChartFormat: AddOnValue {
    case number(FloatingPointFormatStyle<Double>)
    case percent(FloatingPointFormatStyle<Double>.Percent)
    case currency(FloatingPointFormatStyle<Double>.Currency)
    case date(Date.FormatStyle)

    init?(_ syntax: FyreSyntax) throws {
        let chain = syntax.chain, steps = chain.dropFirst()
        guard let first = chain.first else { return nil }
        if let code: String = try first.call("currency", { try $0.value("code") }) {
            guard var format = try Self.apply(steps, to: FloatingPointFormatStyle<Double>.Currency(code: code)) else { return nil }
            for step in steps {
                if let presentation: CurrencyPresentation = try step.call("presentation", { try $0.value(at: 0) }) {
                    format = format.presentation(presentation.value)
                }
            }
            self = .currency(format)
            return
        }
        switch first.member {
        case "number":
            guard let format = try Self.apply(steps, to: FloatingPointFormatStyle<Double>()) else { return nil }
            self = .number(format)
        case "percent":
            guard let format = try Self.apply(steps, to: FloatingPointFormatStyle<Double>.Percent()) else { return nil }
            self = .percent(format)
        case "dateTime":
            guard let format = try Self.dateFormat(steps) else { return nil }
            self = .date(format)
        default:
            return nil
        }
    }

    @MainActor
    private static func apply<Format: NumberFormat>(_ steps: ArraySlice<FyreSyntax>, to format: Format) throws -> Format? {
        var format = format
        for step in steps {
            if let precision: NumberPrecision = try step.call("precision", { try $0.value(at: 0) }) {
                format = format.precision(precision.value)
            } else if let grouping: NumberGrouping = try step.call("grouping", { try $0.value(at: 0) }) {
                format = format.grouping(grouping.value)
            } else if let notation: NumberNotation = try step.call("notation", { try $0.value(at: 0) }) {
                format = format.notation(notation.value)
            } else if let scale: Double = try step.call("scale", { try $0.value(at: 0) }) {
                format = format.scale(scale)
            } else if !(Format.self == FloatingPointFormatStyle<Double>.Currency.self && step.isCall("presentation")) {
                return nil
            }
        }
        return format
    }

    @MainActor
    private static func dateFormat(_ steps: ArraySlice<FyreSyntax>) throws -> Date.FormatStyle? {
        var format = Date.FormatStyle.dateTime
        for step in steps {
            // Every part can also stand alone, such as `.month()`.
            func width(of part: String) throws -> String? {
                try step.call(part) { try $0.valueIfPresent(at: 0, as: PartWidth.self)?.name ?? "" }
            }
            if let width = try width(of: "year") {
                switch width {
                case "": format = format.year()
                case "defaultDigits": format = format.year(.defaultDigits)
                case "twoDigits": format = format.year(.twoDigits)
                default: return nil
                }
            } else if let width = try width(of: "quarter") {
                switch width {
                case "": format = format.quarter()
                case "abbreviated": format = format.quarter(.abbreviated)
                case "wide": format = format.quarter(.wide)
                case "narrow": format = format.quarter(.narrow)
                case "oneDigit": format = format.quarter(.oneDigit)
                case "twoDigits": format = format.quarter(.twoDigits)
                default: return nil
                }
            } else if let width = try width(of: "month") {
                switch width {
                case "": format = format.month()
                case "abbreviated": format = format.month(.abbreviated)
                case "wide": format = format.month(.wide)
                case "narrow": format = format.month(.narrow)
                case "defaultDigits": format = format.month(.defaultDigits)
                case "twoDigits": format = format.month(.twoDigits)
                default: return nil
                }
            } else if let width = try width(of: "week") {
                switch width {
                case "": format = format.week()
                case "defaultDigits": format = format.week(.defaultDigits)
                case "twoDigits": format = format.week(.twoDigits)
                case "weekOfMonth": format = format.week(.weekOfMonth)
                default: return nil
                }
            } else if let width = try width(of: "day") {
                switch width {
                case "": format = format.day()
                case "defaultDigits": format = format.day(.defaultDigits)
                case "twoDigits": format = format.day(.twoDigits)
                default: return nil
                }
            } else if let width = try width(of: "weekday") {
                switch width {
                case "": format = format.weekday()
                case "abbreviated": format = format.weekday(.abbreviated)
                case "wide": format = format.weekday(.wide)
                case "narrow": format = format.weekday(.narrow)
                case "short": format = format.weekday(.short)
                default: return nil
                }
            } else if let width = try width(of: "hour") {
                switch width {
                case "": format = format.hour()
                default: return nil
                }
            } else if let width = try width(of: "minute") {
                switch width {
                case "": format = format.minute()
                case "defaultDigits": format = format.minute(.defaultDigits)
                case "twoDigits": format = format.minute(.twoDigits)
                default: return nil
                }
            } else if let width = try width(of: "second") {
                switch width {
                case "": format = format.second()
                case "defaultDigits": format = format.second(.defaultDigits)
                case "twoDigits": format = format.second(.twoDigits)
                default: return nil
                }
            } else {
                return nil
            }
        }
        return format
    }
}

/// What the formats for a number, a percentage and an amount of money have in common.
private protocol NumberFormat {
    func precision(_ precision: NumberFormatStyleConfiguration.Precision) -> Self
    func grouping(_ grouping: NumberFormatStyleConfiguration.Grouping) -> Self
    func notation(_ notation: NumberFormatStyleConfiguration.Notation) -> Self
    func scale(_ multiplicand: Double) -> Self
}

extension FloatingPointFormatStyle: NumberFormat {}
extension FloatingPointFormatStyle.Percent: NumberFormat {}
extension FloatingPointFormatStyle.Currency: NumberFormat {}

private struct NumberPrecision: AddOnValue {
    let value: NumberFormatStyleConfiguration.Precision

    init?(_ syntax: FyreSyntax) throws {
        // Foundation ends the app if a number has more digits than it can count.
        let digits = 0...30
        if let count: Int = try syntax.call("fractionLength", { try $0.value(at: 0) }), digits.contains(count) {
            value = .fractionLength(count)
        } else if let count: Int = try syntax.call("significantDigits", { try $0.value(at: 0) }), digits.contains(count), count > 0 {
            value = .significantDigits(count)
        } else if let count: Int = try syntax.call("integerLength", { try $0.value(at: 0) }), digits.contains(count) {
            value = .integerLength(count)
        } else {
            return nil
        }
    }
}

private struct NumberGrouping: AddOnValue {
    let value: NumberFormatStyleConfiguration.Grouping

    init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": value = .automatic
        case "never": value = .never
        default: return nil
        }
    }
}

private struct NumberNotation: AddOnValue {
    let value: NumberFormatStyleConfiguration.Notation

    init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": value = .automatic
        case "compactName": value = .compactName
        case "scientific": value = .scientific
        default: return nil
        }
    }
}

private struct CurrencyPresentation: AddOnValue {
    let value: CurrencyFormatStyleConfiguration.Presentation

    init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "standard": value = .standard
        case "narrow": value = .narrow
        case "isoCode": value = .isoCode
        case "fullName": value = .fullName
        default: return nil
        }
    }
}

/// `.wide` or `.twoDigits`.
private struct PartWidth: AddOnValue {
    let name: String

    init?(_ syntax: FyreSyntax) {
        guard let name = syntax.member else { return nil }
        self.name = name
    }
}
