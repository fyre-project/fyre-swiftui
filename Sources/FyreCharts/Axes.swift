import Charts
import FyreSwiftUI
import SwiftUI

extension FyreElementRegistry {
    func registerAxes() {
        registerViewModifier("chartXAxis") { try AxisModifier(\.x.marks, $0) }
        registerViewModifier("chartYAxis") { try AxisModifier(\.y.marks, $0) }
        registerContent("AxisMarks") { attributes, page in
            try axisMarks(attributes, page.node.map { page.content(of: $0, as: AnyAxisMark.self).map(\.content) } ?? [])
        }
        registerContent("AxisGridLine") { attributes, _ in
            AnyAxisMark(AxisGridLine(centered: try attributes.valueIfPresent("centered"), stroke: try attributes.valueIfPresent("stroke")))
        }
        registerContent("AxisTick") { attributes, _ in
            let centered: Bool? = try attributes.valueIfPresent("centered"), stroke: StrokeStyle? = try attributes.valueIfPresent("stroke")
            return switch try attributes.valueIfPresent("length", as: TickLength.self) {
            case .points(let length): AnyAxisMark(AxisTick(centered: centered, length: length, stroke: stroke))
            case .length(let length): AnyAxisMark(AxisTick(centered: centered, length: length, stroke: stroke))
            case nil: AnyAxisMark(AxisTick(centered: centered, stroke: stroke))
            }
        }
        registerContent("AxisValueLabel") { attributes, page in try axisValueLabel(attributes, page) }

        registerContentModifier("compositingLayer") { _ in
            { (axis: AxisPart) in AxisPart(content: AnyAxisContent(axis.content.compositingLayer()), step: axis.step) }
        }
        registerContentModifier("foregroundStyle") { arguments in
            let style: AnyShapeStyle = try arguments.value(at: 0)
            return { (mark: AnyAxisMark) in AnyAxisMark(mark.foregroundStyle(style)) }
        }
        registerContentModifier("font") { arguments in
            let font: Font? = try arguments.valueIfPresent(at: 0)
            return { (mark: AnyAxisMark) in AnyAxisMark(mark.font(font)) }
        }
        registerContentModifier("offset") { arguments in
            if let size: CGSize = try arguments.valueIfPresent(at: 0) {
                return { (mark: AnyAxisMark) in AnyAxisMark(mark.offset(size)) }
            }
            let x: CGFloat = try arguments.valueIfPresent("x") ?? 0, y: CGFloat = try arguments.valueIfPresent("y") ?? 0
            return { (mark: AnyAxisMark) in AnyAxisMark(mark.offset(x: x, y: y)) }
        }
    }
}

/// An `<AxisMarks>`.
struct AxisPart {
    let content: AnyAxisContent
    /// What lies between two values, as a number or in seconds, if the page says that.
    let step: Double?
}

/// `chartXAxis` or `chartYAxis`, for the charts inside.
private struct AxisModifier: ViewModifier {
    let axis: WritableKeyPath<ChartSetup, AxisContentOfPage?>
    let source: AxisContentOfPage.Source
    @Environment(\.fyreContext) private var page

    init(_ axis: WritableKeyPath<ChartSetup, AxisContentOfPage?>, _ arguments: FyreArguments) throws {
        self.axis = axis
        if let template: FyreTemplate = try arguments.valueIfPresent("content") {
            source = .template(template)
        } else {
            source = .visibility(try arguments.value(at: 0))
        }
    }

    func body(content: Content) -> some View {
        content.transformEnvironment(\.chartSetup) { $0[keyPath: axis] = AxisContentOfPage(source: source, page: page) }
    }
}

/// What a page says about an axis: `.hidden`, or its parts in a template.
struct AxisContentOfPage {
    enum Source {
        case visibility(Visibility), template(FyreTemplate)
    }

    let source: Source
    /// The one around the modifier, whose element has the template.
    let page: FyreRenderContext

    @MainActor
    func parts() -> [AxisPart] {
        if case .template(let template) = source { template.content(in: page, as: AxisPart.self).map(\.content) } else { [] }
    }

    @MainActor
    func body(content: AnyView, axis: Axis, _ parts: [AxisPart]) -> AnyView {
        switch (source, axis) {
        case (.visibility(let visibility), .horizontal): AnyView(content.chartXAxis(visibility))
        case (.visibility(let visibility), .vertical): AnyView(content.chartYAxis(visibility))
        case (.template, .horizontal): AnyView(content.chartXAxis { all(parts) })
        case (.template, .vertical): AnyView(content.chartYAxis { all(parts) })
        }
    }
}

/// All parts of an axis in one.
private func all(_ parts: [AxisPart]) -> AnyAxisContent {
    // Swift Charts has no `ForEach` for them.
    func both(_ first: AnyAxisContent, _ second: AxisPart) -> AnyAxisContent {
        @AxisContentBuilder var both: some AxisContent {
            first
            second.content
        }
        return AnyAxisContent(both)
    }
    @AxisContentBuilder var nothing: some AxisContent {}
    guard let first = parts.first else { return AnyAxisContent(nothing) }
    return parts.dropFirst().reduce(first.content, both)
}

/// `<AxisMarks>` with what each value gets, or without anything inside for a grid line, a tick and a label.
@MainActor
private func axisMarks(_ attributes: FyreArguments, _ marks: [AnyAxisMark]) throws -> AxisPart {
    let values: AxisValues = try attributes.valueIfPresent("values") ?? .marks(.automatic, step: nil)
    let step: Double? = if case .marks(_, let step) = values { step } else { nil }
    return AxisPart(content: try axisContent(attributes, values, marks), step: step)
}

@MainActor
private func axisContent(_ attributes: FyreArguments, _ values: AxisValues, _ marks: [AnyAxisMark]) throws -> AnyAxisContent {
    let preset: AxisMarkPreset = try attributes.valueIfPresent("preset") ?? .automatic
    let position: AxisMarkPosition = try attributes.valueIfPresent("position") ?? .automatic
    let format: ChartFormat? = try attributes.valueIfPresent("format")
    let stroke: StrokeStyle? = try attributes.valueIfPresent("stroke")

    func content<Value: PageValue>(_ values: [Value]) -> AnyAxisContent {
        AnyAxisContent(AxisMarks(preset: preset, position: position, values: values) { all(marks) })
    }
    func plain<Value: PageValue>(_ values: [Value]) -> AnyAxisContent {
        AnyAxisContent(AxisMarks(preset: preset, position: position, values: values, stroke: stroke))
    }
    func formatted<Format: FormatStyle>(_ format: Format, _ values: [Format.FormatInput]) -> AnyAxisContent
    where Format.FormatInput: Plottable, Format.FormatOutput == String {
        AnyAxisContent(AxisMarks(format: format, preset: preset, position: position, values: values, stroke: stroke))
    }
    func formatted<Format: FormatStyle>(_ format: Format, _ values: AxisMarkValues) -> AnyAxisContent
    where Format.FormatInput: Plottable, Format.FormatOutput == String {
        AnyAxisContent(AxisMarks(format: format, preset: preset, position: position, values: values, stroke: stroke))
    }

    if !marks.isEmpty {
        return switch values {
        case .marks(let values, _): AnyAxisContent(AxisMarks(preset: preset, position: position, values: values) { all(marks) })
        case .list(.texts(let texts)): content(texts)
        case .list(.wholes(let numbers)): content(numbers)
        case .list(.numbers(let numbers)): content(numbers)
        case .list(.dates(let dates)): content(dates)
        }
    }
    return switch (values, format) {
    case (.list(.wholes(let numbers)), .number(let format)): formatted(format, numbers.map(Double.init))
    case (.list(.wholes(let numbers)), .percent(let format)): formatted(format, numbers.map(Double.init))
    case (.list(.wholes(let numbers)), .currency(let format)): formatted(format, numbers.map(Double.init))
    case (.list(.wholes(let numbers)), nil): plain(numbers)
    case (.marks(let values, _), nil): AnyAxisContent(AxisMarks(preset: preset, position: position, values: values, stroke: stroke))
    case (.marks(let values, _), .number(let format)): formatted(format, values)
    case (.marks(let values, _), .percent(let format)): formatted(format, values)
    case (.marks(let values, _), .currency(let format)): formatted(format, values)
    case (.marks(let values, _), .date(let format)): formatted(format, values)
    case (.list(.numbers(let numbers)), .number(let format)): formatted(format, numbers)
    case (.list(.numbers(let numbers)), .percent(let format)): formatted(format, numbers)
    case (.list(.numbers(let numbers)), .currency(let format)): formatted(format, numbers)
    case (.list(.dates(let dates)), .date(let format)): formatted(format, dates)
    case (.list(.texts(let texts)), nil): plain(texts)
    case (.list(.numbers(let numbers)), nil): plain(numbers)
    case (.list(.dates(let dates)), nil): plain(dates)
    case (.list, _): throw ChartError("The 'format' is for another type than the 'values'.")
    }
}

/// All marks in one.
private func all(_ marks: [AnyAxisMark]) -> AnyAxisMark {
    // Swift Charts has no `ForEach` for them.
    func both(_ first: some AxisMark, _ second: some AxisMark) -> AnyAxisMark {
        @AxisMarkBuilder var both: some AxisMark {
            first
            second
        }
        return AnyAxisMark(both)
    }
    @AxisMarkBuilder var nothing: some AxisMark {}
    guard let first = marks.first else { return AnyAxisMark(nothing) }
    return marks.dropFirst().reduce(first, both)
}

@MainActor
private func axisValueLabel(_ attributes: FyreArguments, _ page: FyreRenderContext) throws -> AnyAxisMark {
    let centered: Bool? = try attributes.valueIfPresent("centered"), anchor: UnitPoint? = try attributes.valueIfPresent("anchor")
    let alignment: Alignment? = try attributes.valueIfPresent("multiLabelAlignment")
    let collisions: AxisValueLabelCollisionResolution = try attributes.valueIfPresent("collisionResolution") ?? .automatic
    let offsetsMarks: Bool? = try attributes.valueIfPresent("offsetsMarks")
    let orientation: AxisValueLabelOrientation = try attributes.valueIfPresent("orientation") ?? .automatic
    let horizontal: CGFloat? = try attributes.valueIfPresent("horizontalSpacing")
    let vertical: CGFloat? = try attributes.valueIfPresent("verticalSpacing")

    func formatted<Format: FormatStyle>(_ format: Format) -> AnyAxisMark where Format.FormatInput: Plottable, Format.FormatOutput == String {
        AnyAxisMark(AxisValueLabel(
            format: format, centered: centered, anchor: anchor, multiLabelAlignment: alignment, collisionResolution: collisions,
            offsetsMarks: offsetsMarks, orientation: orientation, horizontalSpacing: horizontal, verticalSpacing: vertical
        ))
    }

    if let node = page.node, node.hasViews {
        return AnyAxisMark(AxisValueLabel(
            centered: centered, anchor: anchor, multiLabelAlignment: alignment, collisionResolution: collisions,
            offsetsMarks: offsetsMarks, orientation: orientation, horizontalSpacing: horizontal, verticalSpacing: vertical
        ) { page.views(of: node) })
    }
    return switch try attributes.valueIfPresent("format", as: ChartFormat.self) {
    case .number(let format): formatted(format)
    case .percent(let format): formatted(format)
    case .currency(let format): formatted(format)
    case .date(let format): formatted(format)
    case nil:
        AnyAxisMark(AxisValueLabel(
            centered: centered, anchor: anchor, multiLabelAlignment: alignment, collisionResolution: collisions,
            offsetsMarks: offsetsMarks, orientation: orientation, horizontalSpacing: horizontal, verticalSpacing: vertical
        ))
    }
}

// MARK: - Types

/// The values that get a mark: `.automatic(desiredCount: 5)`, `.stride(by: .month)`, or a list such as `[0, 50, 100]`.
private enum AxisValues: AddOnValue {
    /// `step` is what lies between two of them, as a number or in seconds.
    case marks(AxisMarkValues, step: Double?), list(PlottedList)

    init?(_ syntax: FyreSyntax) throws {
        if let list = try PlottedList(syntax) {
            self = .list(list)
        } else if let values = try syntax.call("automatic", { try Self.automatic($0) }) ?? syntax.call("stride", { try Self.stride($0) }) {
            self = values
        } else {
            return nil
        }
    }

    @MainActor
    private static func automatic(_ arguments: FyreArguments) throws -> Self {
        let count: Int? = try arguments.valueIfPresent("desiredCount")
        guard Double(count ?? 0) <= AxisSetup.maxValues else { throw ChartError("An axis has \(Int(AxisSetup.maxValues)) values at most.") }
        let lower: Bool? = try arguments.valueIfPresent("roundLowerBound"), upper: Bool? = try arguments.valueIfPresent("roundUpperBound")
        guard let stride: Double = try arguments.valueIfPresent("minimumStride") else {
            return .marks(.automatic(desiredCount: count, roundLowerBound: lower, roundUpperBound: upper), step: nil)
        }
        return .marks(.automatic(minimumStride: stride, desiredCount: count, roundLowerBound: lower, roundUpperBound: upper), step: nil)
    }

    @MainActor
    private static func stride(_ arguments: FyreArguments) throws -> Self {
        let lower: Bool? = try arguments.valueIfPresent("roundLowerBound"), upper: Bool? = try arguments.valueIfPresent("roundUpperBound")
        switch try arguments.value("by", as: Step.self) {
        case .number(let step):
            return .marks(.stride(by: step, roundLowerBound: lower, roundUpperBound: upper), step: step)
        case .date(let unit, let seconds):
            let count: Int = try arguments.valueIfPresent("count") ?? 1
            guard count > 0 else { throw ChartError("The 'count' of a stride has to be above 0.") }
            return .marks(.stride(by: unit, count: count, roundLowerBound: lower, roundUpperBound: upper), step: seconds * Double(count))
        }
    }

    /// From one value to the next.
    private enum Step: AddOnValue {
        case number(Double), date(Calendar.Component, seconds: Double)

        /// Swift Charts ends the app if it is another part of a date.
        private static let lengths: [Calendar.Component: Double] = [
            .year: 31_536_000, .month: 2_592_000, .weekOfYear: 604_800, .day: 86_400, .hour: 3600, .minute: 60, .second: 1,
        ]

        init?(_ syntax: FyreSyntax) throws {
            if let number = syntax.number {
                guard number > 0 else { throw ChartError("A stride has to be above 0.") }
                self = .number(number)
            } else if let unit = CalendarUnit(syntax)?.component {
                guard let seconds = Self.lengths[unit] else {
                    throw ChartError("A stride goes by .year, .month, .weekOfYear, .day, .hour, .minute or .second.")
                }
                self = .date(unit, seconds: seconds)
            } else {
                return nil
            }
        }
    }
}

extension AxisMarkPreset: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "extended": self = .extended
        case "aligned": self = .aligned
        case "inset": self = .inset
        default: return nil
        }
    }
}

extension AxisMarkPosition: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "leading": self = .leading
        case "trailing": self = .trailing
        case "top": self = .top
        case "bottom": self = .bottom
        default: return nil
        }
    }
}

/// `length="8"`, or `length=".longestLabel"`
private enum TickLength: AddOnValue {
    case points(CGFloat), length(AxisTick.Length)

    init?(_ syntax: FyreSyntax) throws {
        if let points = syntax.number {
            self = .points(points)
        } else if let length = try AxisTick.Length(syntax) {
            self = .length(length)
        } else {
            return nil
        }
    }
}

extension AxisTick.Length: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        if let label: Self = try syntax.call("label", { .label(extendPastBy: try $0.valueIfPresent("extendPastBy") ?? 0) }) {
            self = label
        } else if let label: Self = try syntax.call("longestLabel", { .longestLabel(extendPastBy: try $0.valueIfPresent("extendPastBy") ?? 0) }) {
            self = label
        } else if syntax.member == "automatic" {
            self = .automatic
        } else {
            return nil
        }
    }
}

extension AxisValueLabelOrientation: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "horizontal": self = .horizontal
        case "vertical": self = .vertical
        case "verticalReversed": self = .verticalReversed
        default: return nil
        }
    }
}

extension AxisValueLabelCollisionResolution: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        let greedy: Self? = try syntax.call("greedy") {
            .greedy(priority: try $0.valueIfPresent("priority") ?? 0, minimumSpacing: try $0.valueIfPresent("minimumSpacing"))
        }
        switch syntax.member {
        case "automatic": self = .automatic
        case "truncate": self = .truncate
        case "disabled": self = .disabled
        default:
            guard let greedy else { return nil }
            self = greedy
        }
    }
}
