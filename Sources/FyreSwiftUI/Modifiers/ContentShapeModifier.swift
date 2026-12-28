import SwiftUI

/// Says where an element can be hit. The first argument can also name something else that gets this shape, such as `.dragPreview`,
/// `.contextMenuPreview`, `.hoverEffect` or, on a Mac and an Apple Watch, `.focusEffect`.
///
/// ```vml
/// <HStack style="contentShape(.rect).onTapGesture(perform: chosen)"><Text>Milk</Text><Spacer /></HStack>
/// ```
enum ContentShapeModifier: @unchecked Sendable {
    case contentShapeWithAnyShapeSwiftBool(AnyShape, eoFill: Swift.Bool)
    case contentShapeWithSwiftUICoreContentShapeKindsAnyShapeSwiftBool(SwiftUICore.ContentShapeKinds, AnyShape, eoFill: Swift.Bool)
}

extension ContentShapeModifier: RuntimeViewModifier {
    static var baseName: String { "contentShape" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["eoFill"], maxUnlabeled: 2, modifier: "ContentShapeModifier")
        let eoFill: Swift.Bool = try syntax.parseDefaultArgument(named: "eoFill", default: false, modifier: "ContentShapeModifier")

        if let arg1 = syntax.unlabeledArgument(at: 1) {
            guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ SwiftUICore.ContentShapeKinds(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ContentShapeModifier", argument: "kind")
            }
            guard let value1 = AnyShape(syntax: arg1.expression) else {
                throw ModifierParseError.invalidArgumentValue(modifier: "ContentShapeModifier", argument: "shape", reason: "expected Shape")
            }
            self = .contentShapeWithSwiftUICoreContentShapeKindsAnyShapeSwiftBool(value0, value1, eoFill: eoFill)
            return
        }

        guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ AnyShape(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContentShapeModifier", argument: "shape")
        }
        self = .contentShapeWithAnyShapeSwiftBool(value0, eoFill: eoFill)
    }
    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .contentShapeWithAnyShapeSwiftBool(let value0, eoFill: let eoFill):
            _content.contentShape(value0, eoFill: eoFill)
        case .contentShapeWithSwiftUICoreContentShapeKindsAnyShapeSwiftBool(let value0, let value1, eoFill: let eoFill):
            _content.contentShape(value0, value1, eoFill: eoFill)
        }
    }
}
