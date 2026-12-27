import Charts
import FyreSwiftUI
import SwiftUI

extension FyreElementRegistry {
    /// Lets the pages of your app show charts.
    ///
    /// ```swift
    /// let registry = FyreElementRegistry.standard()
    /// registry.registerCharts()
    /// ```
    ///
    /// A page then has `<Chart>`, the marks, the parts of an axis, and their modifiers, with the names and arguments of Swift Charts:
    ///
    /// ```xml
    /// <Chart style="chartYAxisLabel('Orders')">
    ///   <BarMark x='.value("Day", "Monday")' y='.value("Orders", 12)' style="foregroundStyle(.blue)"/>
    ///   <BarMark x='.value("Day", "Tuesday")' y='.value("Orders", 19)' style="foregroundStyle(.blue)"/>
    /// </Chart>
    /// ```
    public func registerCharts() {
        registerView("Chart") { ChartView(node: $0) }
        registerMarks()
        registerMarkModifiers()
        registerAxes()
        registerChartModifiers()
        registerScales()
    }
}

private struct ChartView: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page
    @Environment(\.chartSetup) private var setup

    var body: some View {
        setup.apply(to: Chart(page.content(of: node, as: AnyChartContent.self)) { $0.content }, of: node, in: page)
    }
}
