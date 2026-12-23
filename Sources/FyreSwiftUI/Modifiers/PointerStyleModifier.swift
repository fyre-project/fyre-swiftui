import SwiftUI

#if os(macOS) || os(visionOS)

/// The shape of the pointer over an element: `pointerStyle(.link)`. `pointerStyle(nil)` leaves it as it is.
public enum PointerStyleModifier: Sendable {
    case pointerStyle(PointerStyle?)
}

extension PointerStyleModifier: RuntimeViewModifier {
    public static var baseName: String { "pointerStyle" }

    public init(syntax: ModifierCall) throws {
        let modifier = "PointerStyleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "style")
        }
        self = .pointerStyle(try syntax.parseOptionalUnlabeledArgument(at: 0, name: "style", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .pointerStyle(let style):
            content.pointerStyle(style)
        }
    }
}

extension PointerStyle: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if syntax.memberName(allowingBase: "PointerStyle") == "default" {
            self = .default
        } else if let style = Self.styleOfThisSystem(syntax) {
            self = style
        } else {
            return nil
        }
    }

    #if os(macOS)
    private static func styleOfThisSystem(_ syntax: ModifierExpr) -> PointerStyle? {
        if let name = syntax.memberName(allowingBase: "PointerStyle") {
            return switch name {
            case "horizontalText": .horizontalText
            case "verticalText": .verticalText
            case "rectSelection": .rectSelection
            case "grabIdle": .grabIdle
            case "grabActive": .grabActive
            case "link": .link
            case "zoomIn": .zoomIn
            case "zoomOut": .zoomOut
            case "columnResize": .columnResize
            case "rowResize": .rowResize
            default: nil
            }
        }
        guard case .call(let call) = syntax else { return nil }
        let labels = Set(call.arguments.compactMap(\.label))
        switch call.callee.memberName(allowingBase: "PointerStyle") {
        case "columnResize" where call.arguments.count == 1:
            return options(call.argument(named: "directions"), [
                "leading": HorizontalDirection.Set.leading, "trailing": .trailing, "all": .all,
            ]).map { .columnResize(directions: $0) }
        case "rowResize" where call.arguments.count == 1:
            return options(call.argument(named: "directions"), [
                "up": VerticalDirection.Set.up, "down": .down, "all": .all,
            ]).map { .rowResize(directions: $0) }
        case "frameResize" where labels.isSubset(of: ["position", "directions"]) && labels.count == call.arguments.count:
            guard let position = call.argument(named: "position").flatMap(framePosition) else { return nil }
            guard let argument = call.argument(named: "directions") else { return .frameResize(position: position) }
            return options(argument, [
                "inward": FrameResizeDirection.Set.inward, "outward": .outward, "all": .all,
            ]).map { .frameResize(position: position, directions: $0) }
        case "image" where call.arguments.count == 2:
            guard let image = call.unlabeledArgument(at: 0).flatMap({ Image(syntax: $0.expression) }),
                  let hotSpot = call.argument(named: "hotSpot").flatMap({ UnitPoint(syntax: $0.expression) }) else {
                return nil
            }
            return .image(image, hotSpot: hotSpot)
        default:
            return nil
        }
    }

    private static func framePosition(_ argument: ModifierArgument) -> FrameResizePosition? {
        switch argument.expression.memberName(allowingBase: "FrameResizePosition") {
        case "top": .top
        case "leading": .leading
        case "bottom": .bottom
        case "trailing": .trailing
        case "topLeading": .topLeading
        case "topTrailing": .topTrailing
        case "bottomLeading": .bottomLeading
        case "bottomTrailing": .bottomTrailing
        default: nil
        }
    }

    /// Reads a set of directions, written as `.up` or `[.up, .down]`.
    private static func options<Options: SetAlgebra>(
        _ argument: ModifierArgument?, _ values: [String: Options]
    ) -> Options? {
        guard let expression = argument?.expression else { return nil }
        let elements = if case .array(let elements) = expression { elements } else { [expression] }
        var options = Options()
        for element in elements {
            guard case .member(_, let name) = element, let value = values[name] else { return nil }
            options.formUnion(value)
        }
        return options
    }
    #else
    /// visionOS draws a shape of the page's choice.
    private static func styleOfThisSystem(_ syntax: ModifierExpr) -> PointerStyle? {
        guard case .call(let call) = syntax, call.callee.memberName(allowingBase: "PointerStyle") == "shape",
              let shape = call.unlabeledArgument(at: 0).flatMap({ AnyShape(syntax: $0.expression) }),
              let size = call.argument(named: "size").flatMap({ CGSize(syntax: $0.expression) }),
              size.width.isFinite, size.height.isFinite else {
            return nil
        }
        let eoFill = call.argument(named: "eoFill")
        guard call.arguments.count == (eoFill == nil ? 2 : 3),
              let isEvenOdd = eoFill.map({ Bool(syntax: $0.expression) }) ?? false else {
            return nil
        }
        return .shape(shape, eoFill: isEvenOdd, size: size)
    }
    #endif
}
#endif
