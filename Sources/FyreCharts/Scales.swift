import Charts
import FyreSwiftUI
import SwiftUI

extension FyreElementRegistry {
    func registerScales() {
        registerChartSetup("chartXScale", \.x.scale) { try PositionScale(axis: .horizontal, $0) }
        registerChartSetup("chartYScale", \.y.scale) { try PositionScale(axis: .vertical, $0) }
        registerChartSetup("chartForegroundStyleScale", \.color) { try ForegroundStyleScale($0) }
        registerChartSetup("chartSymbolSizeScale", \.size) { try SymbolSizeScale($0) }
        registerViewModifier("chartLineStyleScale") { try LineStyleScale($0) }
        registerViewModifier("chartSymbolScale") { try SymbolScale($0) }
    }
}

/// `chartXScale` or `chartYScale`
struct PositionScale {
    let axis: Axis
    let domain: ScaleValues?
    let type: PageScaleType?
    private let range: PlotRange?

    @MainActor
    init(axis: Axis, _ arguments: FyreArguments) throws {
        self.axis = axis
        domain = try arguments.valueIfPresent("domain")
        range = try arguments.valueIfPresent("range")
        type = try arguments.valueIfPresent("type")
    }

    /// `type` is the one of the scale, or `nil` if the values cannot have it.
    @MainActor
    func body(content: AnyView, type: ScaleType?) -> AnyView {
        func both(_ domain: some ScaleDomain, _ range: some PositionScaleRange) -> AnyView {
            axis == .horizontal
                ? AnyView(content.chartXScale(domain: domain, range: range, type: type))
                : AnyView(content.chartYScale(domain: domain, range: range, type: type))
        }
        func values(_ domain: some ScaleDomain) -> AnyView {
            axis == .horizontal ? AnyView(content.chartXScale(domain: domain, type: type)) : AnyView(content.chartYScale(domain: domain, type: type))
        }
        func points(_ range: some PositionScaleRange) -> AnyView {
            axis == .horizontal ? AnyView(content.chartXScale(range: range, type: type)) : AnyView(content.chartYScale(range: range, type: type))
        }
        return switch (domain?.domain, range?.range) {
        case (let domain?, let range?): both(domain, range)
        case (let domain?, nil): values(domain)
        case (nil, let range?): points(range)
        case (nil, nil) where axis == .horizontal: AnyView(content.chartXScale(type: type))
        case (nil, nil): AnyView(content.chartYScale(type: type))
        }
    }
}

struct ForegroundStyleScale {
    let domain: ScaleValues?
    let type: PageScaleType?
    private let styles: [AnyShapeStyle]?
    private let gradient: Gradient?

    @MainActor
    init(_ arguments: FyreArguments) throws {
        domain = try arguments.domainWithoutDoubles()
        gradient = try? arguments.valueIfPresent("range")
        styles = gradient == nil ? try arguments.valueIfPresent("range") : nil
        guard styles?.isEmpty != true else { throw ChartError("The range has no color.") }
        type = try arguments.valueIfPresent("type")
    }

    @MainActor
    func body(content: AnyView, type: ScaleType?) -> AnyView {
        func values(_ domain: some ScaleDomain) -> AnyView { AnyView(content.chartForegroundStyleScale(domain: domain, type: type)) }
        func scale<Range: ScaleRange>(_ range: Range) -> AnyView where Range.VisualValue: ShapeStyle {
            func both(_ domain: some ScaleDomain) -> AnyView { AnyView(content.chartForegroundStyleScale(domain: domain, range: range, type: type)) }
            return if let domain = domain?.domain { both(domain) } else { AnyView(content.chartForegroundStyleScale(range: range, type: type)) }
        }
        if let gradient { return scale(gradient) }
        if let styles { return scale(styles) }
        return if let domain = domain?.domain { values(domain) } else { AnyView(content.chartForegroundStyleScale(type: type)) }
    }
}

struct SymbolSizeScale {
    let domain: ScaleValues?
    let type: PageScaleType?
    private let range: SizeRange?

    @MainActor
    init(_ arguments: FyreArguments) throws {
        domain = try arguments.domainWithoutDoubles()
        range = try arguments.valueIfPresent("range")
        type = try arguments.valueIfPresent("type")
    }

    @MainActor
    func body(content: AnyView, type: ScaleType?) -> AnyView {
        func values(_ domain: some ScaleDomain) -> AnyView { AnyView(content.chartSymbolSizeScale(domain: domain, type: type)) }
        func scale<Range: ScaleRange>(_ range: Range) -> AnyView where Range.VisualValue == CGFloat {
            func both(_ domain: some ScaleDomain) -> AnyView { AnyView(content.chartSymbolSizeScale(domain: domain, range: range, type: type)) }
            return if let domain = domain?.domain { both(domain) } else { AnyView(content.chartSymbolSizeScale(range: range, type: type)) }
        }
        return switch range {
        case .list(let sizes): scale(sizes)
        case .span(let sizes): scale(sizes)
        case nil: if let domain = domain?.domain { values(domain) } else { AnyView(content.chartSymbolSizeScale(type: type)) }
        }
    }
}

private struct LineStyleScale: ViewModifier {
    let domain: ScaleValues?
    let styles: [StrokeStyle]?

    init(_ arguments: FyreArguments) throws {
        domain = try arguments.domainWithoutDoubles()
        styles = domain == nil ? try arguments.value("range") : try arguments.valueIfPresent("range")
        guard styles?.isEmpty != true else { throw ChartError("The range has no line style.") }
    }

    func body(content: Content) -> some View {
        if let domain = domain?.domain { AnyView(values(content, domain)) } else { AnyView(content.chartLineStyleScale(range: styles ?? [])) }
    }

    private func values(_ content: Content, _ domain: some ScaleDomain) -> AnyView {
        if let styles { AnyView(content.chartLineStyleScale(domain: domain, range: styles)) } else { AnyView(content.chartLineStyleScale(domain: domain)) }
    }
}

private struct SymbolScale: ViewModifier {
    let domain: ScaleValues?
    let symbols: [any ChartSymbolShape]?

    init(_ arguments: FyreArguments) throws {
        domain = try arguments.domainWithoutDoubles()
        let symbols: [SymbolShape]? = domain == nil ? try arguments.value("range") : try arguments.valueIfPresent("range")
        self.symbols = symbols?.map(\.shape)
        guard symbols?.isEmpty != true else { throw ChartError("The range has no symbol.") }
    }

    func body(content: Content) -> some View {
        if let domain = domain?.domain { AnyView(values(content, domain)) } else { AnyView(content.chartSymbolScale(range: symbols ?? [])) }
    }

    private func values(_ content: Content, _ domain: some ScaleDomain) -> AnyView {
        if let symbols { AnyView(content.chartSymbolScale(domain: domain, range: symbols)) } else { AnyView(content.chartSymbolScale(domain: domain)) }
    }
}

// MARK: - Types

/// The values that a scale covers: `0...100`, `["Berlin", "Paris"]`, or `.automatic(includesZero: false)`.
struct ScaleValues: AddOnValue {
    let domain: any ScaleDomain
    /// The first and the last number, or date in seconds. There are none for texts, and if the chart finds them itself.
    let bounds: ClosedRange<Double>?
    /// The texts, if these are some.
    var texts: [String]?
    /// What an automatic domain says about 0.
    var includesZero: Bool?

    init?(_ syntax: FyreSyntax) throws {
        if let range = syntax.range {
            guard range.isClosed else { return nil }
            if let lower = range.lower.whole, let upper = range.upper.whole, lower <= upper {
                (domain, bounds) = (lower...upper, Double(lower)...Double(upper))
            } else if let lower = range.lower.number, let upper = range.upper.number, lower <= upper {
                (domain, bounds) = (lower...upper, lower...upper)
            } else if let lower = try PageDate(range.lower)?.date, let upper = try PageDate(range.upper)?.date, lower <= upper {
                (domain, bounds) = (lower...upper, lower.timeIntervalSinceReferenceDate...upper.timeIntervalSinceReferenceDate)
            } else {
                return nil
            }
        } else if let list = try PlottedList(syntax) {
            // Swift Charts ends the app if numbers or dates are more or less than two: they are the ends of a range.
            func ends(_ values: [Double]) throws -> ClosedRange<Double> {
                guard values.count == 2 else { throw ChartError("A domain of numbers or dates has two values: the first and the last one.") }
                return min(values[0], values[1])...max(values[0], values[1])
            }
            switch list {
            case .texts(let names):
                (domain, bounds) = (names, nil)
                texts = names
            case .wholes(let numbers): (domain, bounds) = (numbers, try ends(numbers.map(Double.init)))
            case .numbers(let numbers): (domain, bounds) = (numbers, try ends(numbers))
            case .dates(let dates): (domain, bounds) = (dates, try ends(dates.map(\.timeIntervalSinceReferenceDate)))
            }
        } else if let (zero, reversed): (Bool?, Bool?) = try syntax.call("automatic", {
            (try $0.valueIfPresent("includesZero"), try $0.valueIfPresent("reversed"))
        }) {
            (domain, bounds) = (AutomaticScaleDomain.automatic(includesZero: zero, reversed: reversed), nil)
            includesZero = zero
        } else {
            return nil
        }
    }
}

extension FyreArguments {
    /// The domain of a scale that gives each value something, such as a color. Version 26 ends the app if a text is in there twice.
    @MainActor
    fileprivate func domainWithoutDoubles() throws -> ScaleValues? {
        let domain: ScaleValues? = try valueIfPresent("domain")
        var known: Set<String> = []
        if let double = domain?.texts?.first(where: { !known.insert($0).inserted }) { throw ChartError("'\(double)' is in the domain twice.") }
        return domain
    }
}

/// Where the values lie in the plot: `.plotDimension(padding: 20)`, `20...300` or `[20, 300]`, in points.
private struct PlotRange: AddOnValue {
    let range: any PositionScaleRange

    init?(_ syntax: FyreSyntax) throws {
        if let ends = syntax.range, ends.isClosed, let lower = ends.lower.number, let upper = ends.upper.number, lower <= upper {
            range = CGFloat(lower)...CGFloat(upper)
        } else if let points = syntax.value(as: [CGFloat].self) {
            // With any other number, Swift Charts ends the app.
            guard points.count == 2 else { throw ChartError("A range of points has two of them: the first and the last one.") }
            range = points
        } else if let plot: PlotDimensionScaleRange = try syntax.call("plotDimension", { arguments in
            if let padding: CGFloat = try arguments.valueIfPresent("padding") { return .plotDimension(padding: padding) }
            return .plotDimension(
                startPadding: try arguments.valueIfPresent("startPadding") ?? 0, endPadding: try arguments.valueIfPresent("endPadding") ?? 0
            )
        }) {
            range = plot
        } else {
            return nil
        }
    }
}

private enum SizeRange: AddOnValue {
    case list([CGFloat]), span(ClosedRange<CGFloat>)

    init?(_ syntax: FyreSyntax) {
        if let ends = syntax.range, ends.isClosed, let lower = ends.lower.number, let upper = ends.upper.number, lower <= upper {
            self = .span(CGFloat(lower)...CGFloat(upper))
        } else if let sizes = syntax.value(as: [CGFloat].self), !sizes.isEmpty {
            self = .list(sizes)
        } else {
            return nil
        }
    }
}

/// `.linear`, `.log` and so on, with what they do to a number.
struct PageScaleType: AddOnValue {
    enum Kind {
        case linear, log, squareRoot, power(Double), symmetricLog(Double), date, category
    }

    let kind: Kind
    let type: ScaleType

    init?(_ syntax: FyreSyntax) throws {
        switch syntax.member {
        case "linear": (kind, type) = (.linear, .linear)
        case "log": (kind, type) = (.log, .log)
        case "date": (kind, type) = (.date, .date)
        case "category": (kind, type) = (.category, .category)
        case "squareRoot": (kind, type) = (.squareRoot, .squareRoot)
        case "symmetricLog": (kind, type) = (.symmetricLog(1), .symmetricLog)
        default:
            if let exponent: Double = try syntax.call("power", { try $0.value("exponent") }) {
                (kind, type) = (.power(exponent), .power(exponent: exponent))
            } else if let slope: Double = try syntax.call("symmetricLog", { try $0.value("slopeAtZero") }) {
                (kind, type) = (.symmetricLog(slope), .symmetricLog(slopeAtZero: slope))
            } else {
                return nil
            }
        }
    }
}
