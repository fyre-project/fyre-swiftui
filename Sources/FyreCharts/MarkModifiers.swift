import Charts
import FyreSwiftUI
import SwiftUI

extension FyreElementRegistry {
    func registerMarkModifiers() {
        registerLooks()
        registerPlaces()
        registerScaledStyles()
        registerAccessibility()
    }

    // MARK: - Looks

    private func registerLooks() {
        registerContentModifier("alignsMarkStylesWithPlotArea") { arguments in
            let aligns: Bool = try arguments.valueIfPresent(at: 0) ?? true
            return { (mark: AnyChartContent) in AnyChartContent(mark.alignsMarkStylesWithPlotArea(aligns)) }
        }
        registerContentModifier("blur") { arguments in
            let radius: CGFloat = try arguments.value("radius")
            return { (mark: AnyChartContent) in AnyChartContent(mark.blur(radius: radius)) }
        }
        registerContentModifier("clipShape") { arguments in
            let shape: AnyShape = try arguments.value(at: 0), style: FillStyle = try arguments.valueIfPresent("style") ?? FillStyle()
            return { (mark: AnyChartContent) in AnyChartContent(mark.clipShape(shape, style: style)) }
        }
        registerContentModifier("compositingLayer") { _ in { (mark: AnyChartContent) in AnyChartContent(mark.compositingLayer()) } }
        registerContentModifier("cornerRadius") { arguments in
            let radius: CGFloat = try arguments.value(at: 0), style: RoundedCornerStyle = try arguments.valueIfPresent("style") ?? .continuous
            return { (mark: AnyChartContent) in AnyChartContent(mark.cornerRadius(radius, style: style)) }
        }
        registerContentModifier("interpolationMethod") { arguments in
            let method: InterpolationMethod = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.interpolationMethod(method)) }
        }
        registerContentModifier("mask") { arguments, page in
            let template: FyreTemplate = try arguments.value("content")
            return { (mark: AnyChartContent) in
                let marks = template.content(in: page, as: AnyChartContent.self)
                return AnyChartContent(mark.mask { ForEach(marks) { $0.content } })
            }
        }
        registerContentModifier("opacity") { arguments in
            let opacity: Double = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.opacity(opacity)) }
        }
        registerContentModifier("shadow") { arguments in
            let color: Color = try arguments.valueIfPresent("color") ?? Color(.sRGBLinear, white: 0, opacity: 0.33)
            let radius: CGFloat = try arguments.value("radius")
            let x: CGFloat = try arguments.valueIfPresent("x") ?? 0, y: CGFloat = try arguments.valueIfPresent("y") ?? 0
            return { (mark: AnyChartContent) in AnyChartContent(mark.shadow(color: color, radius: radius, x: x, y: y)) }
        }
        registerContentModifier("annotation") { arguments, page in
            let position: AnnotationPosition = try arguments.valueIfPresent("position") ?? .automatic
            let alignment: Alignment = try arguments.valueIfPresent("alignment") ?? .center
            let spacing: CGFloat? = try arguments.valueIfPresent("spacing")
            let overflow: AnnotationOverflowResolution? = try arguments.valueIfPresent("overflowResolution")
            let content: FyreTemplate = try arguments.value("content")
            return { (mark: AnyChartContent) in
                if let overflow {
                    AnyChartContent(mark.annotation(
                        position: position, alignment: alignment, spacing: spacing, overflowResolution: overflow
                    ) { content.views(in: page) })
                } else {
                    AnyChartContent(mark.annotation(position: position, alignment: alignment, spacing: spacing) { content.views(in: page) })
                }
            }
        }
    }

    // MARK: - Places

    private func registerPlaces() {
        registerContentModifier("offset") { arguments in
            if let size: CGSize = try arguments.valueIfPresent(at: 0) {
                return { (mark: AnyChartContent) in AnyChartContent(mark.offset(size)) }
            }
            // `x` stands for both of its ends.
            let x: CGFloat = try arguments.valueIfPresent("x") ?? 0, y: CGFloat = try arguments.valueIfPresent("y") ?? 0
            let xStart: CGFloat = try arguments.valueIfPresent("xStart") ?? x, xEnd: CGFloat = try arguments.valueIfPresent("xEnd") ?? x
            let yStart: CGFloat = try arguments.valueIfPresent("yStart") ?? y, yEnd: CGFloat = try arguments.valueIfPresent("yEnd") ?? y
            return { (mark: AnyChartContent) in
                AnyChartContent(mark.offset(xStart: xStart, xEnd: xEnd, yStart: yStart, yEnd: yEnd))
            }
        }
        registerContentModifier("position") { arguments in
            let value: ChartValue = try arguments.value("by"), axis: Axis? = try arguments.valueIfPresent("axis")
            let span: MarkDimension = try arguments.valueIfPresent("span") ?? .automatic
            func position(_ mark: AnyChartContent, _ value: some PlottableBox) -> AnyChartContent {
                AnyChartContent(mark.position(by: value.plottable, axis: axis, span: span))
            }
            return { (mark: AnyChartContent) in position(mark, value.box) }
        }
        registerContentModifier("zIndex") { arguments in
            let index: Double = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.zIndex(index)) }
        }
    }

    // MARK: - Styles by a Value

    private func registerScaledStyles() {
        registerContentModifier("foregroundStyle") { arguments in
            func by(_ mark: AnyChartContent, _ value: some PlottableBox) -> AnyChartContent {
                AnyChartContent(mark.foregroundStyle(by: value.plottable))
            }
            if let value: ChartValue = try arguments.valueIfPresent("by") {
                return { (mark: AnyChartContent) in by(mark, value.box) }
            }
            let style: AnyShapeStyle = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.foregroundStyle(style)) }
        }
        registerContentModifier("lineStyle") { arguments in
            func by(_ mark: AnyChartContent, _ value: some PlottableBox) -> AnyChartContent {
                AnyChartContent(mark.lineStyle(by: value.plottable))
            }
            if let value: ChartValue = try arguments.valueIfPresent("by") {
                return { (mark: AnyChartContent) in by(mark, value.box) }
            }
            let style: StrokeStyle = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.lineStyle(style)) }
        }
        registerContentModifier("symbol") { arguments, page in
            func by(_ mark: AnyChartContent, _ value: some PlottableBox) -> AnyChartContent {
                AnyChartContent(mark.symbol(by: value.plottable))
            }
            if let value: ChartValue = try arguments.valueIfPresent("by") {
                return { (mark: AnyChartContent) in by(mark, value.box) }
            }
            if let content: FyreTemplate = try arguments.valueIfPresent("symbol") {
                return { (mark: AnyChartContent) in AnyChartContent(mark.symbol { content.views(in: page) }) }
            }
            // Not as an `AnyChartSymbolShape`: a line only gets hollow symbols from the shapes that Swift Charts knows.
            func symbol(_ mark: AnyChartContent, _ shape: some ChartSymbolShape) -> AnyChartContent { AnyChartContent(mark.symbol(shape)) }
            let shape = try arguments.value(at: 0, as: SymbolShape.self).shape
            return { (mark: AnyChartContent) in symbol(mark, shape) }
        }
        registerContentModifier("symbolSize") { arguments in
            func by(_ mark: AnyChartContent, _ value: some PlottableBox) -> AnyChartContent {
                AnyChartContent(mark.symbolSize(by: value.plottable))
            }
            if let value: ChartValue = try arguments.valueIfPresent("by") {
                return { (mark: AnyChartContent) in by(mark, value.box) }
            }
            let size: SymbolSize = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in
                switch size {
                case .area(let area): AnyChartContent(mark.symbolSize(area))
                case .size(let size): AnyChartContent(mark.symbolSize(size))
                }
            }
        }
    }

    // MARK: - Accessibility

    private func registerAccessibility() {
        registerContentModifier("accessibilityHidden") { arguments in
            let isHidden: Bool = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.accessibilityHidden(isHidden)) }
        }
        registerContentModifier("accessibilityIdentifier") { arguments in
            let identifier: String = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.accessibilityIdentifier(identifier)) }
        }
        registerContentModifier("accessibilityLabel") { arguments in
            let label: Text = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.accessibilityLabel(label)) }
        }
        registerContentModifier("accessibilityValue") { arguments in
            let value: Text = try arguments.value(at: 0)
            return { (mark: AnyChartContent) in AnyChartContent(mark.accessibilityValue(value)) }
        }
    }
}

// MARK: - Types

/// `.circle`, or only its line: `.circle.strokeBorder(lineWidth: 2)`.
struct SymbolShape: AddOnValue {
    private static let shapes: [String: BasicChartSymbolShape] = [
        "circle": .circle, "square": .square, "triangle": .triangle, "diamond": .diamond, "pentagon": .pentagon, "plus": .plus, "cross": .cross,
        "asterisk": .asterisk,
    ]

    let shape: any ChartSymbolShape

    init?(_ syntax: FyreSyntax) throws {
        let chain = syntax.chain
        guard let basic = chain.first?.member.flatMap({ Self.shapes[$0] }), chain.count <= 2 else { return nil }
        guard chain.count == 2 else {
            shape = basic
            return
        }
        guard let border: any ChartSymbolShape = try chain[1].call("strokeBorder", {
            basic.strokeBorder(lineWidth: try $0.valueIfPresent("lineWidth") ?? 1)
        }) else { return nil }
        shape = border
    }
}

/// `symbolSize(120)` is an area, and `symbolSize(CGSize(width: 12, height: 8))` a size.
private enum SymbolSize: AddOnValue {
    case area(CGFloat), size(CGSize)

    init?(_ syntax: FyreSyntax) {
        if let area = syntax.number {
            self = .area(area)
        } else if let size = syntax.value(as: CGSize.self) {
            self = .size(size)
        } else {
            return nil
        }
    }
}

extension InterpolationMethod: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        if let cardinal: Self = try syntax.call("cardinal", { .cardinal(tension: try $0.valueIfPresent("tension") ?? 0) }) {
            self = cardinal
        } else if let catmullRom: Self = try syntax.call("catmullRom", { .catmullRom(alpha: try $0.valueIfPresent("alpha") ?? 0.5) }) {
            self = catmullRom
        } else {
            switch syntax.member {
            case "linear": self = .linear
            case "monotone": self = .monotone
            case "stepStart": self = .stepStart
            case "stepCenter": self = .stepCenter
            case "stepEnd": self = .stepEnd
            default: return nil
            }
        }
    }
}

extension AnnotationPosition: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "overlay": self = .overlay
        case "top": self = .top
        case "bottom": self = .bottom
        case "leading": self = .leading
        case "trailing": self = .trailing
        case "topLeading": self = .topLeading
        case "topTrailing": self = .topTrailing
        case "bottomLeading": self = .bottomLeading
        case "bottomTrailing": self = .bottomTrailing
        default: return nil
        }
    }
}

extension AnnotationOverflowResolution: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        func make(_ arguments: FyreArguments) throws -> Self {
            Self(x: try arguments.valueIfPresent("x") ?? .automatic, y: try arguments.valueIfPresent("y") ?? .automatic)
        }
        if syntax.member == "automatic" {
            self = .automatic
        } else if let resolution = try syntax.call("init", make) ?? syntax.call("AnnotationOverflowResolution", make) {
            self = resolution
        } else {
            return nil
        }
    }
}

extension AnnotationOverflowResolution.Strategy: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        switch syntax.member {
        case "automatic": self = .automatic
        case "fit": self = .fit
        case "padScale": self = .padScale
        case "disabled": self = .disabled
        default:
            guard let fit: Self = try syntax.call("fit", { .fit(to: try $0.value("to")) }) else { return nil }
            self = fit
        }
    }
}

extension AnnotationOverflowResolution.Boundary: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "plot": self = .plot
        case "chart": self = .chart
        default: return nil
        }
    }
}
