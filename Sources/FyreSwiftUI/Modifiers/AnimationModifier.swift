import SwiftUI
import FyreBridge

/// Modifier for applying animations to views.
/// Supports:
/// - `.animation(.easeInOut)` - animates whenever the enclosing `FyreNode`'s style/attributes/text change,
///   and when its children come, go or change places
/// - `.animation(.spring, value: identifier)` - animates when the attribute named `identifier` changes
/// - `.animation(.spring, value: <literal>)` - animates with a literal Equatable value
public enum AnimationModifier: @unchecked Sendable {
    case animation(Animation?)
    case animationWithValue(Animation?, attributeName: String)
    case animationWithLiteralValue(Animation?, literalValue: String)
}

extension AnimationModifier: RuntimeViewModifier {
    public static var baseName: String { "animation" }

    private static func parseLiteralValueToken(_ expr: ModifierExpr) -> String? {
        if expr.isNil {
            return "nil"
        }
        if let intVal = Int(syntax: expr) {
            return "int:\(intVal)"
        }
        if let doubleVal = Double(finiteSyntax: expr) {
            return "double:\(doubleVal)"
        }
        if let boolVal = Bool(syntax: expr) {
            return "bool:\(boolVal)"
        }
        if let stringVal = String(syntax: expr) {
            return "string:\(stringVal)"
        }
        return nil
    }

    public init(syntax: ModifierCall) throws {
        var errors: [Error] = []

        // Try to parse .animation(anim, value: identifierOrLiteral)
        if let valueArg = syntax.argument(named: "value") {
            do {
                try syntax.validateArguments(allowedLabels: ["value"], maxUnlabeled: 1, modifier: "AnimationModifier")
                guard let firstArg = syntax.unlabeledArgument(at: 0) else {
                    throw ModifierParseError.missingRequiredArgument(modifier: "AnimationModifier", argument: "animation")
                }

                let animation: Animation?
                if firstArg.expression.isNil {
                    animation = nil
                } else if let parsed = Animation(syntax: firstArg.expression) {
                    animation = parsed
                } else {
                    throw ModifierParseError.invalidArgumentValue(
                        modifier: "AnimationModifier",
                        argument: "animation",
                        reason: "could not parse '\(firstArg.expression.trimmedDescription)' as Animation"
                    )
                }

                if let rawName = valueArg.expression.identifierName {
                    let attributeName = rawName.hasPrefix("$") && rawName.count > 1
                        ? String(rawName.dropFirst())
                        : rawName
                    self = .animationWithValue(animation, attributeName: attributeName)
                    return
                }

                if let literalToken = Self.parseLiteralValueToken(valueArg.expression) {
                    self = .animationWithLiteralValue(animation, literalValue: literalToken)
                    return
                }

                throw ModifierParseError.invalidArgumentValue(
                    modifier: "AnimationModifier",
                    argument: "value",
                    reason: "value must be an attribute identifier or literal"
                )
            } catch {
                errors.append(error)
                throw ModifierParseError.noMatchingVariant(modifier: "AnimationModifier", errors: errors)
            }
        }

        // Parse .animation() or .animation(.easeInOut) or .animation(nil)
        do {
            try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "AnimationModifier")

            if syntax.arguments.isEmpty {
                self = .animation(.default)
                return
            }

            let animation: Animation? = try syntax.parseOptionalUnlabeledArgument(
                at: 0,
                name: "animation",
                modifier: "AnimationModifier"
            )
            self = .animation(animation)
            return
        } catch {
            errors.append(error)
        }

        throw ModifierParseError.noMatchingVariant(modifier: "AnimationModifier", errors: errors)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .animation(let animation):
            if let animation {
                AnimationNodeChangeBody(animation: animation, content: _content)
            } else {
                _content.transaction { $0.animation = nil }
            }
        case .animationWithValue(let animation, let attributeName):
            AnimationModifierBody(animation: animation, attributeName: attributeName, content: _content)
        case .animationWithLiteralValue(let animation, let literalValue):
            AnimationBody(animation: animation, value: literalValue, content: _content)
        }
    }
}

/// Lightweight Equatable fingerprint of a `FyreNode`'s visual state and of the list of its children
/// for 1-arg `.animation(_:)`. Avoids copying or retaining `node.attributes` (preserving CoW).
private struct NodeAnimationToken: Equatable {
    let style: String?
    let resolvedStyleStatements: [String]?
    let textValue: String
    let controlState: FyreControlState
    let interactionStates: FyreInteractionStates
    let childIDs: [FyreNodeID]
    let attributeCount: Int
    let attributeDigestSum: UInt64
    let attributeDigestXor: UInt64

    @MainActor
    init(node: FyreNode) {
        self.style = node.style
        self.resolvedStyleStatements = node.resolvedStyleStatements
        self.textValue = node.textValue
        self.controlState = node.controlState
        self.interactionStates = node.interactionStates
        self.childIDs = node.children.map(\.id)
        let attrs = node.attributes
        self.attributeCount = attrs.count
        var sum: UInt64 = 0
        var xor: UInt64 = 0
        for (key, value) in attrs {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in key.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x0000_0100_0000_01b3
            }
            hash ^= 0xff
            hash &*= 0x0000_0100_0000_01b3
            for byte in value.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x0000_0100_0000_01b3
            }
            sum &+= hash
            xor ^= (hash &* 0x9e37_79b9_7f4a_7c15) ^ (hash >> 27)
        }
        self.attributeDigestSum = sum
        self.attributeDigestXor = xor
    }
}

/// Helper view for 1-arg `.animation(_:)` that observes changes to the enclosing `FyreNode`.
private struct AnimationNodeChangeBody<Content: View>: View {
    let animation: Animation
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    private var activeNode: FyreNode? { node ?? fyreContext.node }

    var body: some View {
        if let activeNode {
            let token = NodeAnimationToken(node: activeNode)
            AnimationBody(animation: animation, value: token, content: content)
        } else {
            content
        }
    }
}

/// Helper view that reads the attribute value (`String?`) from the node environment
/// so `nil` and empty string `""` remain distinct.
private struct AnimationModifierBody<Content: View>: View {
    let animation: Animation?
    let attributeName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    private var activeNode: FyreNode? { node ?? fyreContext.node }

    var body: some View {
        if let activeNode {
            let value: String? = activeNode.attributes[attributeName]
            AnimationBody(animation: animation, value: value, content: content)
        } else {
            content
        }
    }
}

/// Animates `content` when `value` changes. With Reduce Motion the change shows at once, because SwiftUI itself
/// would still animate it.
private struct AnimationBody<Content: View, Value: Equatable>: View {
    let animation: Animation?
    let value: Value
    let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
