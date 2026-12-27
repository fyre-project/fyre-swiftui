import Charts
import Foundation
import FyreSwiftUI

/// What is wrong with a chart, in words for the author of the page.
struct ChartError: LocalizedError {
    let errorDescription: String?

    init(_ description: String) { errorDescription = description }
}

/// The values that one scale of a chart gets: one axis, the colors, or the sizes of the symbols.
///
/// Swift Charts ends the app if a scale cannot show its values, or never comes back from millions of grid lines. In Swift, the author of the chart
/// finds that at once. The values of a page come from a server, and can change at any time. So the package looks at them first, and leaves out a modifier
/// that would end the app.
@MainActor
struct ChartData {
    enum Kind { case text, number, date }

    enum Scale {
        case x, y, angle, color, size

        /// The attributes of a mark, or the modifier, that have the values.
        fileprivate var attributes: [String] {
            switch self {
            case .x: ["x", "xStart", "xEnd"]
            case .y: ["y", "yStart", "yEnd"]
            case .angle: ["angle"]
            case .color, .size: []
            }
        }

        fileprivate var modifier: String? {
            switch self {
            case .color: "foregroundStyle"
            case .size: "symbolSize"
            case .x, .y, .angle: nil
            }
        }
    }

    private(set) var kinds: Set<Kind> = []
    /// Each text takes as much room on an axis as the number 1.
    private var texts: Set<String> = []
    private(set) var lowest = Double.infinity
    private(set) var highest = -Double.infinity
    /// Whether a bar or an area goes from 0 to its value here.
    private(set) var goesFromZero = false
    /// Whether the chart itself says which values the scale covers.
    private(set) var hasDomain = false
    /// Without a domain, an axis of numbers begins at 0. `chartYScale(domain: .automatic(includesZero: false))` says that it does not.
    private var includesZero = true

    /// Reads all marks of `chart`. The view that asks is updated when one of them changes. `domain` is what the chart itself says about the scale.
    init(for scale: Scale, of chart: FyreNode, in page: FyreRenderContext, domain: ScaleValues?) {
        for mark in Self.marks(of: chart) {
            let attributes = FyreArguments(attributesOf: mark)
            for name in scale.attributes {
                guard let value = try? attributes.valueIfPresent(name, as: ChartValue.self) else { continue }
                add(value)
                if name.count == 1, !value.isRange, ["BarMark", "AreaMark"].contains(mark.tagName) { goesFromZero = true }
            }
            if let modifier = scale.modifier {
                for call in page.calls(of: modifier, on: mark) {
                    if let value = try? call.valueIfPresent("by", as: ChartValue.self) { add(value) }
                }
            }
        }
        includesZero = domain?.includesZero ?? true
        if let names = domain?.texts {
            kinds.insert(.text)
            texts = Set(names)
        }
        if let bounds = domain?.bounds {
            hasDomain = true
            (lowest, highest) = (bounds.lowerBound, bounds.upperBound)
        }
    }

    private mutating func add(_ value: ChartValue) {
        kinds.insert(value.kind)
        if let text = value.text { texts.insert(text) }
        guard let bounds = value.bounds else { return }
        (lowest, highest) = (min(lowest, bounds.lowerBound), max(highest, bounds.upperBound))
    }

    /// How much an axis can cover at most, in numbers or in seconds.
    var length: Double {
        guard highest >= lowest else { return Double(texts.count) }
        return Double(texts.count) + numbersLength
    }

    private var numbersLength: Double {
        hasDomain || !includesZero || kinds == [.date] ? highest - lowest : max(highest, 0) - min(lowest, 0)
    }

    /// Why a scale of this type cannot show these values, or `nil`.
    func problem(with type: PageScaleType.Kind) -> String? {
        // Version 26 ends the app over a text with any other type, and over this one if there is something else, too. Version 27 makes no use of the type then.
        if kinds.contains(.text) {
            guard case .category = type else { return "Texts can only have the type .category, which they also have without saying so." }
            return kinds == [.text] ? nil : "Only texts can have the type .category, and here is something else, too."
        }
        let lowest = goesFromZero && !hasDomain ? min(lowest, 0) : lowest
        switch type {
        case .linear:
            return nil
        case .date:
            return "Swift Charts shows no chart with the type .date. An axis with dates needs no type."
        case .category:
            return kinds.isEmpty ? nil : "Only texts can have the type .category."
        case .log:
            guard lowest <= 0 else { return nil }
            let reason = goesFromZero && !hasDomain ? "A bar and an area begin at 0" : "There is a value that is not above 0"
            return "\(reason), which a scale of the type .log does not have. Say a domain that begins above 0."
        case .squareRoot:
            return lowest < 0 ? "There is a value below 0, which has no square root." : nil
        case .power(let exponent):
            guard exponent > 0 else { return "The exponent has to be above 0." }
            guard lowest >= 0 || hasDomain && exponent == exponent.rounded() else {
                return "There is a value below 0. Say a domain, and take a whole exponent."
            }
            let largest = max(abs(lowest), abs(highest), 10)
            return !largest.isFinite || exponent * log10(largest) < 300 ? nil : "The exponent is too large for these values."
        case .symmetricLog(let slope):
            return slope > 0 ? nil : "The slope has to be above 0."
        }
    }

    /// All marks of a chart, also those in a `<Plot>` or a `<Group>`.
    static func marks(of chart: FyreNode) -> [FyreNode] {
        var marks: [FyreNode] = [], rest = Array(chart.nonTemplateChildren().reversed())
        while let mark = rest.popLast() {
            marks.append(mark)
            rest += mark.nonTemplateChildren().reversed()
        }
        return marks
    }
}
