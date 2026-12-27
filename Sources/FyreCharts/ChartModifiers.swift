import Charts
import FyreSwiftUI
import SwiftUI

extension FyreElementRegistry {
    func registerChartModifiers() {
        registerViewModifier("chartXAxisLabel") { try AxisLabel(axis: .horizontal, $0) }
        registerViewModifier("chartYAxisLabel") { try AxisLabel(axis: .vertical, $0) }
        registerViewModifier("chartLegend") { try Legend($0) }
        registerViewModifier("chartBackground") { try Layer(isInFront: false, $0) }
        registerViewModifier("chartOverlay") { try Layer(isInFront: true, $0) }
        registerScrolling()
        registerSelections()
    }
}

private struct AxisLabel: ViewModifier {
    let axis: Axis
    let title: String?
    let template: FyreTemplate?
    let position: AnnotationPosition
    let alignment: Alignment?
    let spacing: CGFloat?
    @Environment(\.fyreContext) private var page

    init(axis: Axis, _ arguments: FyreArguments) throws {
        self.axis = axis
        template = try arguments.valueIfPresent("content")
        title = template == nil ? try arguments.value(at: 0) : nil
        position = try arguments.valueIfPresent("position") ?? .automatic
        alignment = try arguments.valueIfPresent("alignment")
        spacing = try arguments.valueIfPresent("spacing")
    }

    func body(content: Content) -> some View {
        if let title {
            if axis == .horizontal {
                content.chartXAxisLabel(title, position: position, alignment: alignment, spacing: spacing)
            } else {
                content.chartYAxisLabel(title, position: position, alignment: alignment, spacing: spacing)
            }
        } else {
            if axis == .horizontal {
                content.chartXAxisLabel(position: position, alignment: alignment, spacing: spacing) { template?.views(in: page) }
            } else {
                content.chartYAxisLabel(position: position, alignment: alignment, spacing: spacing) { template?.views(in: page) }
            }
        }
    }
}

private struct Legend: ViewModifier {
    let visibility: Visibility?
    let template: FyreTemplate?
    let position: AnnotationPosition
    let alignment: Alignment?
    let spacing: CGFloat?

    init(_ arguments: FyreArguments) throws {
        visibility = try arguments.valueIfPresent(at: 0)
        template = try arguments.valueIfPresent("content")
        position = try arguments.valueIfPresent("position") ?? .automatic
        alignment = try arguments.valueIfPresent("alignment")
        spacing = try arguments.valueIfPresent("spacing")
    }

    func body(content: Content) -> some View {
        if let visibility {
            content.chartLegend(visibility)
        } else if let template {
            content.chartLegend(position: position, alignment: alignment, spacing: spacing) { template }
        } else {
            content.chartLegend(position: position, alignment: alignment, spacing: spacing)
        }
    }
}

/// `chartBackground` and `chartOverlay`. Swift also gives their content a `ChartProxy`, which only code can use.
private struct Layer: ViewModifier {
    let isInFront: Bool
    let alignment: Alignment
    let template: FyreTemplate

    init(isInFront: Bool, _ arguments: FyreArguments) throws {
        self.isInFront = isInFront
        alignment = try arguments.valueIfPresent("alignment") ?? .center
        template = try arguments.value("content")
    }

    func body(content: Content) -> some View {
        if isInFront {
            content.chartOverlay(alignment: alignment) { _ in template }
        } else {
            content.chartBackground(alignment: alignment) { _ in template }
        }
    }
}
