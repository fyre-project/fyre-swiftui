import Charts
import FyreSwiftUI
import SwiftUI

/// What the modifiers around a chart say about its scales and axes.
///
/// They only note it here, and the chart applies it itself, in one `body` with its marks. Swift Charts ends the app if a scale cannot show the values. When
/// both came to it on their own ways, there would be a moment with the new values and the old scale.
struct ChartSetup {
    var x = AxisSetup(), y = AxisSetup()
    var color: ForegroundStyleScale?
    var size: SymbolSizeScale?
}

extension EnvironmentValues {
    @Entry var chartSetup = ChartSetup()
}

extension FyreElementRegistry {
    /// Registers a modifier that the chart applies itself. As in SwiftUI, it can also stand on a view around several charts, and the one next to a chart counts.
    func registerChartSetup<Part>(
        _ name: String, _ part: WritableKeyPath<ChartSetup, Part?>, _ make: @escaping @MainActor (FyreArguments) throws -> Part
    ) {
        registerViewModifier(name) { SetUpChart(part: part, value: try make($0)) }
    }
}

private struct SetUpChart<Part>: ViewModifier {
    let part: WritableKeyPath<ChartSetup, Part?>
    let value: Part

    func body(content: Content) -> some View { content.transformEnvironment(\.chartSetup) { $0[keyPath: part] = value } }
}

/// Everything about one axis.
struct AxisSetup {
    /// Swift Charts makes a whole axis at once, and its time grows with the square of their number: 1000 values already need seconds.
    static let maxValues = 1000.0
    /// It also makes the axis of a chart that scrolls as a whole.
    static let maxScreens = 200.0

    var scale: PositionScale?
    var marks: AxisContentOfPage?
    var visibleLength: Double?

    /// Gives `chart` this axis, without what its marks cannot have. The author of the page reads why.
    @MainActor
    func apply(to chart: AnyView, axis: Axis, of node: FyreNode, in page: FyreRenderContext) -> AnyView {
        guard scale != nil || marks != nil || visibleLength != nil else { return chart }
        let parts = marks?.parts() ?? [], letter = axis == .horizontal ? "X" : "Y"
        let needsData = scale?.type != nil || visibleLength != nil || parts.contains { $0.step != nil }
        let data = needsData ? ChartData(for: axis == .horizontal ? .x : .y, of: node, in: page, domain: scale?.domain) : nil
        var chart = chart
        if let scale { chart = scale.body(content: chart, type: page.type(of: scale.type, for: data, in: "chart\(letter)Scale")) }
        if let marks {
            chart = marks.body(content: chart, axis: axis, parts.filter { part in
                guard let step = part.step, let length = data?.length, length / step > Self.maxValues else { return true }
                page.leaveOut("An <AxisMarks> in chart\(letter)Axis", because: "It would get more than \(Int(Self.maxValues)) values.")
                return false
            })
        }
        if let visibleLength {
            // A chart with a single value has no length by itself, and version 26 ends the app if a page only wants to see almost nothing of it.
            if let length = data?.length, (length > 0 ? length : 1) / visibleLength > Self.maxScreens {
                page.leaveOut(
                    "chart\(letter)VisibleDomain",
                    because: "The chart would be more than \(Int(Self.maxScreens)) times as long as what one can see of it."
                )
            } else if axis == .horizontal {
                chart = AnyView(chart.chartXVisibleDomain(length: visibleLength))
            } else {
                chart = AnyView(chart.chartYVisibleDomain(length: visibleLength))
            }
        }
        return chart
    }
}

extension ChartSetup {
    /// `chart` with everything that its marks can have.
    @MainActor
    func apply(to chart: some View, of node: FyreNode, in page: FyreRenderContext) -> AnyView {
        var chart = x.apply(to: AnyView(chart), axis: .horizontal, of: node, in: page)
        chart = y.apply(to: chart, axis: .vertical, of: node, in: page)
        if let color {
            let data = color.type.map { _ in ChartData(for: .color, of: node, in: page, domain: color.domain) }
            chart = color.body(content: chart, type: page.type(of: color.type, for: data, in: "chartForegroundStyleScale"))
        }
        if let size {
            let data = size.type.map { _ in ChartData(for: .size, of: node, in: page, domain: size.domain) }
            chart = size.body(content: chart, type: page.type(of: size.type, for: data, in: "chartSymbolSizeScale"))
        }
        return chart
    }
}

extension FyreRenderContext {
    /// The type of a scale, or `nil` if it cannot show the values. Then the author of the page reads why.
    @MainActor
    fileprivate func type(of type: PageScaleType?, for data: ChartData?, in modifier: String) -> ScaleType? {
        guard let type, let problem = data?.problem(with: type.kind) else { return type?.type }
        leaveOut("The type in \(modifier)", because: problem)
        return nil
    }
}
