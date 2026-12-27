import Charts
import FyreSwiftUI
import SwiftUI

extension FyreElementRegistry {
    func registerMarks() {
        registerContent("BarMark") { attributes, _ in try AnyChartContent(bar: attributes) }
        registerContent("RectangleMark") { attributes, _ in try AnyChartContent(rectangle: attributes) }
        registerContent("RuleMark") { attributes, _ in try AnyChartContent(rule: attributes) }
        registerContent("PointMark") { attributes, _ in try AnyChartContent(point: attributes) }
        registerContent("LineMark") { attributes, _ in try AnyChartContent(line: attributes) }
        registerContent("AreaMark") { attributes, _ in try AnyChartContent(area: attributes) }
        registerContent("SectorMark") { attributes, _ in try AnyChartContent(sector: attributes) }
        registerContent("Plot") { node, page in
            let marks = page.content(of: node, as: AnyChartContent.self)
            return AnyChartContent(Plot { ForEach(marks) { $0.content } })
        }
    }
}

// MARK: - Where a Mark Is

/// Two values of one type.
private protocol PlottableEnds {
    associatedtype Value: PageValue
    var start: PlottableValue<Value> { get }
    var end: PlottableValue<Value> { get }
}

private struct Ends<Value: PageValue>: PlottableEnds {
    let start, end: PlottableValue<Value>
}

/// Where a mark is on one axis, by the attributes `x`, `xStart` and `xEnd`, or `y`, `yStart` and `yEnd`.
private enum Place {
    /// `x='.value("Day", "Monday")'`
    case value(any PlottableBox)
    /// `xStart='.value("Start", 8)' xEnd='.value("End", 17)'`
    case values(any PlottableEnds)
    /// `xStart="10" xEnd="40"`, in points from the edge of the plot. Without both, it is everything.
    case points(start: CGFloat?, end: CGFloat?)
    /// `x="20"`, which only a rule has.
    case point(CGFloat)
}

/// Either a value or a number of points.
private enum PlaceValue: AddOnValue {
    case value(ChartValue), points(CGFloat)

    init?(_ syntax: FyreSyntax) throws {
        if let value = try ChartValue(syntax) {
            self = .value(value)
        } else if let points = syntax.number {
            self = .points(points)
        } else {
            return nil
        }
    }
}

extension FyreArguments {
    @MainActor
    fileprivate func place(_ axis: String) throws -> Place {
        if let value: ChartValue = try valueIfPresent(axis) { return .value(value.box) }
        let start: PlaceValue? = try valueIfPresent("\(axis)Start"), end: PlaceValue? = try valueIfPresent("\(axis)End")
        switch (start, end) {
        case (.value(let start), .value(let end)): return .values(try ends(start, end, of: axis))
        case (.value, _), (_, .value):
            throw ChartError("'\(axis)Start' and '\(axis)End' both have to be a .value(…), or both a number of points.")
        case (let start, let end): return .points(start: start?.points, end: end?.points)
        }
    }

    private func ends(_ start: ChartValue, _ end: ChartValue, of axis: String) throws -> any PlottableEnds {
        func ends<Box: PlottableBox>(_ start: Box, _ end: any PlottableBox) -> (any PlottableEnds)? {
            (end as? PlottableValue<Box.Value>).map { Ends(start: start.plottable, end: $0) }
        }
        // As in Swift, 3 and 7.5 are two numbers of one type.
        if let ends = ends(start.box, end.box) ?? ends(start.fraction, end.fraction) { return ends }
        throw ChartError("'\(axis)Start' and '\(axis)End' have to be values of the same type.")
    }
}

extension PlaceValue {
    fileprivate var points: CGFloat? { if case .points(let points) = self { points } else { nil } }
}

// MARK: - Marks

extension AnyChartContent {
    /// The message for places that a mark does not have in Swift Charts.
    private static func noPlace(_ mark: String, _ needs: String) -> ChartError {
        ChartError("\(mark) needs \(needs).")
    }

    fileprivate init(bar attributes: FyreArguments) throws {
        let x = try attributes.place("x"), y = try attributes.place("y")
        let width: MarkDimension = try attributes.valueIfPresent("width") ?? .automatic
        let height: MarkDimension = try attributes.valueIfPresent("height") ?? .automatic
        let stacking: MarkStackingMethod = try attributes.valueIfPresent("stacking") ?? .standard
        func both(_ x: some PlottableBox, _ y: some PlottableBox) -> BarMark {
            BarMark(x: x.plottable, y: y.plottable, width: width, height: height, stacking: stacking)
        }
        func valueAndPoints(_ x: some PlottableBox, _ yStart: CGFloat?, _ yEnd: CGFloat?) -> BarMark {
            BarMark(x: x.plottable, yStart: yStart, yEnd: yEnd, width: width, stacking: stacking)
        }
        func pointsAndValue(_ xStart: CGFloat?, _ xEnd: CGFloat?, _ y: some PlottableBox) -> BarMark {
            BarMark(xStart: xStart, xEnd: xEnd, y: y.plottable, height: height, stacking: stacking)
        }
        func valuesAndValue(_ x: some PlottableEnds, _ y: some PlottableBox) -> BarMark {
            BarMark(xStart: x.start, xEnd: x.end, y: y.plottable, height: height)
        }
        func valueAndValues(_ x: some PlottableBox, _ y: some PlottableEnds) -> BarMark {
            BarMark(x: x.plottable, yStart: y.start, yEnd: y.end, width: width)
        }
        func valuesAndPoints(_ x: some PlottableEnds, _ yStart: CGFloat?, _ yEnd: CGFloat?) -> BarMark {
            BarMark(xStart: x.start, xEnd: x.end, yStart: yStart, yEnd: yEnd)
        }
        func pointsAndValues(_ xStart: CGFloat?, _ xEnd: CGFloat?, _ y: some PlottableEnds) -> BarMark {
            BarMark(xStart: xStart, xEnd: xEnd, yStart: y.start, yEnd: y.end)
        }
        let mark = switch (x, y) {
        case (.value(let x), .value(let y)): both(x, y)
        case (.value(let x), .points(let start, let end)): valueAndPoints(x, start, end)
        case (.points(let start, let end), .value(let y)): pointsAndValue(start, end, y)
        case (.values(let x), .value(let y)): valuesAndValue(x, y)
        case (.value(let x), .values(let y)): valueAndValues(x, y)
        case (.values(let x), .points(let start, let end)): valuesAndPoints(x, start, end)
        case (.points(let start, let end), .values(let y)): pointsAndValues(start, end, y)
        default: throw Self.noPlace("BarMark", "an 'x' or a 'y' with a .value(…)")
        }
        self.init(mark)
    }

    fileprivate init(rectangle attributes: FyreArguments) throws {
        let x = try attributes.place("x"), y = try attributes.place("y")
        let width: MarkDimension = try attributes.valueIfPresent("width") ?? .automatic
        let height: MarkDimension = try attributes.valueIfPresent("height") ?? .automatic
        func both(_ x: some PlottableBox, _ y: some PlottableBox) -> RectangleMark {
            RectangleMark(x: x.plottable, y: y.plottable, width: width, height: height)
        }
        func valueAndPoints(_ x: some PlottableBox, _ yStart: CGFloat?, _ yEnd: CGFloat?) -> RectangleMark {
            RectangleMark(x: x.plottable, yStart: yStart, yEnd: yEnd, width: width)
        }
        func pointsAndValue(_ xStart: CGFloat?, _ xEnd: CGFloat?, _ y: some PlottableBox) -> RectangleMark {
            RectangleMark(xStart: xStart, xEnd: xEnd, y: y.plottable, height: height)
        }
        func valuesAndValue(_ x: some PlottableEnds, _ y: some PlottableBox) -> RectangleMark {
            RectangleMark(xStart: x.start, xEnd: x.end, y: y.plottable, height: height)
        }
        func valueAndValues(_ x: some PlottableBox, _ y: some PlottableEnds) -> RectangleMark {
            RectangleMark(x: x.plottable, yStart: y.start, yEnd: y.end, width: width)
        }
        func valuesAndPoints(_ x: some PlottableEnds, _ yStart: CGFloat?, _ yEnd: CGFloat?) -> RectangleMark {
            RectangleMark(xStart: x.start, xEnd: x.end, yStart: yStart, yEnd: yEnd)
        }
        func pointsAndValues(_ xStart: CGFloat?, _ xEnd: CGFloat?, _ y: some PlottableEnds) -> RectangleMark {
            RectangleMark(xStart: xStart, xEnd: xEnd, yStart: y.start, yEnd: y.end)
        }
        func allValues(_ x: some PlottableEnds, _ y: some PlottableEnds) -> RectangleMark {
            RectangleMark(xStart: x.start, xEnd: x.end, yStart: y.start, yEnd: y.end)
        }
        let mark = switch (x, y) {
        case (.value(let x), .value(let y)): both(x, y)
        case (.value(let x), .points(let start, let end)): valueAndPoints(x, start, end)
        case (.points(let start, let end), .value(let y)): pointsAndValue(start, end, y)
        case (.values(let x), .value(let y)): valuesAndValue(x, y)
        case (.value(let x), .values(let y)): valueAndValues(x, y)
        case (.values(let x), .points(let start, let end)): valuesAndPoints(x, start, end)
        case (.points(let start, let end), .values(let y)): pointsAndValues(start, end, y)
        case (.values(let x), .values(let y)): allValues(x, y)
        case (.points(let xStart, let xEnd), .points(let yStart, let yEnd)):
            RectangleMark(xStart: xStart, xEnd: xEnd, yStart: yStart, yEnd: yEnd)
        default: throw Self.noPlace("RectangleMark", "a start and an end")
        }
        self.init(mark)
    }

    fileprivate init(rule attributes: FyreArguments) throws {
        func across(_ xStart: CGFloat?, _ xEnd: CGFloat?, _ y: some PlottableBox) -> RuleMark {
            RuleMark(xStart: xStart, xEnd: xEnd, y: y.plottable)
        }
        func across(_ x: some PlottableEnds, _ y: some PlottableBox) -> RuleMark {
            RuleMark(xStart: x.start, xEnd: x.end, y: y.plottable)
        }
        func across(_ x: some PlottableEnds, _ y: CGFloat?) -> RuleMark {
            RuleMark(xStart: x.start, xEnd: x.end, y: y)
        }
        func up(_ x: some PlottableBox, _ yStart: CGFloat?, _ yEnd: CGFloat?) -> RuleMark {
            RuleMark(x: x.plottable, yStart: yStart, yEnd: yEnd)
        }
        func up(_ x: some PlottableBox, _ y: some PlottableEnds) -> RuleMark {
            RuleMark(x: x.plottable, yStart: y.start, yEnd: y.end)
        }
        func up(_ x: CGFloat?, _ y: some PlottableEnds) -> RuleMark {
            RuleMark(x: x, yStart: y.start, yEnd: y.end)
        }
        let mark = switch (try attributes.pointOrPlace("x"), try attributes.pointOrPlace("y")) {
        case (.points(let start, let end), .value(let y)): across(start, end, y)
        case (.values(let x), .value(let y)): across(x, y)
        case (.values(let x), .points(nil, nil)): across(x, nil)
        case (.values(let x), .point(let y)): across(x, y)
        case (.value(let x), .points(let start, let end)): up(x, start, end)
        case (.value(let x), .values(let y)): up(x, y)
        case (.points(nil, nil), .values(let y)): up(nil, y)
        case (.point(let x), .values(let y)): up(x, y)
        default: throw Self.noPlace("RuleMark", "one 'x' or one 'y' with a .value(…), or a start and an end")
        }
        self.init(mark)
    }

    fileprivate init(point attributes: FyreArguments) throws {
        func point(_ x: some PlottableBox, _ y: some PlottableBox) -> PointMark { PointMark(x: x.plottable, y: y.plottable) }
        func point(_ x: some PlottableBox, _ y: CGFloat?) -> PointMark { PointMark(x: x.plottable, y: y) }
        func point(_ x: CGFloat?, _ y: some PlottableBox) -> PointMark { PointMark(x: x, y: y.plottable) }
        let x: PlaceValue? = try attributes.valueIfPresent("x"), y: PlaceValue? = try attributes.valueIfPresent("y")
        let mark = switch (x, y) {
        case (.value(let x), .value(let y)): point(x.box, y.box)
        case (.value(let x), _): point(x.box, y?.points)
        case (_, .value(let y)): point(x?.points, y.box)
        default: throw Self.noPlace("PointMark", "an 'x' or a 'y' with a .value(…)")
        }
        self.init(mark)
    }

    fileprivate init(line attributes: FyreArguments) throws {
        func line(_ x: some PlottableBox, _ y: some PlottableBox) -> LineMark { LineMark(x: x.plottable, y: y.plottable) }
        func line(_ x: some PlottableBox, _ y: some PlottableBox, _ series: some PlottableBox) -> LineMark {
            LineMark(x: x.plottable, y: y.plottable, series: series.plottable)
        }
        let x: ChartValue = try attributes.value("x"), y: ChartValue = try attributes.value("y")
        if let series: ChartValue = try attributes.valueIfPresent("series") {
            self.init(line(x.box, y.box, series.box))
        } else {
            self.init(line(x.box, y.box))
        }
    }

    fileprivate init(sector attributes: FyreArguments) throws {
        let innerRadius: MarkDimension = try attributes.valueIfPresent("innerRadius") ?? .automatic
        let outerRadius: MarkDimension = try attributes.valueIfPresent("outerRadius") ?? .automatic
        let angularInset: CGFloat? = try attributes.valueIfPresent("angularInset")
        func sector(_ angle: some PlottableBox) -> SectorMark {
            SectorMark(angle: angle.plottable, innerRadius: innerRadius, outerRadius: outerRadius, angularInset: angularInset)
        }
        let angle: ChartValue = try attributes.value("angle")
        guard angle.kind == .number else { throw ChartError("'angle' has to be a number.") }
        self.init(sector(angle.box))
    }

    fileprivate init(area attributes: FyreArguments) throws {
        let stacking: MarkStackingMethod = try attributes.valueIfPresent("stacking") ?? .standard
        func area(_ x: some PlottableBox, _ y: some PlottableBox) -> AreaMark {
            AreaMark(x: x.plottable, y: y.plottable, stacking: stacking)
        }
        func area(_ x: some PlottableBox, _ y: some PlottableBox, _ series: some PlottableBox) -> AreaMark {
            AreaMark(x: x.plottable, y: y.plottable, series: series.plottable, stacking: stacking)
        }
        func area(_ x: some PlottableEnds, _ y: some PlottableBox) -> AreaMark { AreaMark(xStart: x.start, xEnd: x.end, y: y.plottable) }
        func area(_ x: some PlottableEnds, _ y: some PlottableBox, _ series: some PlottableBox) -> AreaMark {
            AreaMark(xStart: x.start, xEnd: x.end, y: y.plottable, series: series.plottable)
        }
        func area(_ x: some PlottableBox, _ y: some PlottableEnds) -> AreaMark { AreaMark(x: x.plottable, yStart: y.start, yEnd: y.end) }
        func area(_ x: some PlottableBox, _ y: some PlottableEnds, _ series: some PlottableBox) -> AreaMark {
            AreaMark(x: x.plottable, yStart: y.start, yEnd: y.end, series: series.plottable)
        }
        let series: ChartValue? = try attributes.valueIfPresent("series")
        let mark = switch (try attributes.place("x"), try attributes.place("y"), series?.box) {
        case (.value(let x), .value(let y), nil): area(x, y)
        case (.value(let x), .value(let y), let series?): area(x, y, series)
        case (.values(let x), .value(let y), nil): area(x, y)
        case (.values(let x), .value(let y), let series?): area(x, y, series)
        case (.value(let x), .values(let y), nil): area(x, y)
        case (.value(let x), .values(let y), let series?): area(x, y, series)
        default: throw Self.noPlace("AreaMark", "an 'x' and a 'y' with a .value(…), and for one of them it can be a start and an end")
        }
        self.init(mark)
    }
}

extension FyreArguments {
    /// Like ``place(_:)``, and it also knows `x="20"`.
    @MainActor
    fileprivate func pointOrPlace(_ axis: String) throws -> Place {
        switch try valueIfPresent(axis, as: PlaceValue.self) {
        case .value(let value): .value(value.box)
        case .points(let points): .point(points)
        case nil: try place(axis)
        }
    }
}

// MARK: - Types

extension MarkDimension: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        if let ratio: Self = try syntax.call("ratio", { .ratio(try $0.value(at: 0)) }) {
            self = ratio
        } else if let inset: Self = try syntax.call("inset", { .inset(try $0.value(at: 0)) }) {
            self = inset
        } else if let fixed: Self = try syntax.call("fixed", { .fixed(try $0.value(at: 0)) }) {
            self = fixed
        } else if let points = syntax.number {
            self = .fixed(points)
        } else if syntax.member == "automatic" {
            self = .automatic
        } else {
            return nil
        }
    }
}

extension MarkStackingMethod: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "standard": self = .standard
        case "normalized": self = .normalized
        case "center": self = .center
        case "unstacked": self = .unstacked
        default: return nil
        }
    }
}
