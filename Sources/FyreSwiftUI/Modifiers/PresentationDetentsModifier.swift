import SwiftUI
import FyreBridge

/// The heights of a sheet. With `selection`, the attribute says which one the sheet has, as `medium`, `large`,
/// `fraction(0.5)` or `height(200)`, and the page hears a `change` when the user drags the sheet to another one.
///
/// ## Usage
/// ```html
/// <VStack template="sheet" style="presentationDetents([.medium, .large], selection: attr(detent))" />
/// ```
@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
enum PresentationDetentsModifier: @unchecked Sendable {
    case presentationDetents(Set<PresentationDetent>)
    /// `names` has how the style writes each detent, for the values of the attribute.
    case selected(Set<PresentationDetent>, names: [PresentationDetent: String], selection: NodeAttributeReference<String>)
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
extension PresentationDetentsModifier: RuntimeViewModifier {
    static var baseName: String { "presentationDetents" }
    static var attributeReferences: [String] { ["selection"] }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["selection"], maxUnlabeled: 1, modifier: "PresentationDetentsModifier")
        let selectionArgument = syntax.argument(named: "selection")
        let unlabeled = syntax.arguments.count - (selectionArgument == nil ? 0 : 1)
        guard unlabeled == 1 else {
            throw ModifierParseError.unexpectedArgumentCount(modifier: "PresentationDetentsModifier", expected: [1], found: unlabeled)
        }
        guard let written = syntax.unlabeledArgument(at: 0)?.expression, let detents = Set<PresentationDetent>(syntax: written) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "PresentationDetentsModifier", argument: "detents")
        }
        guard !detents.isEmpty else {
            throw ModifierParseError.invalidArgumentValue(modifier: "PresentationDetentsModifier", argument: "detents", reason: "detents set must not be empty")
        }
        guard let selectionArgument else {
            self = .presentationDetents(detents)
            return
        }
        guard let selection = NodeAttributeReference<String>(syntax: selectionArgument.expression) else {
            throw ModifierParseError.invalidArgumentValue(modifier: "PresentationDetentsModifier", argument: "selection", reason: "expected attr(name)")
        }
        let elements = if case .array(let elements) = written { elements } else { [written] }
        var names: [PresentationDetent: String] = [:]
        for element in elements {
            guard let detent = PresentationDetent(syntax: element), let name = PresentationDetent.name(of: element) else { continue }
            names[detent] = name
        }
        self = .selected(detents, names: names, selection: selection)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .presentationDetents(let detents):
            _content.presentationDetents(detents)
        case .selected(let detents, let names, let selection):
            SelectedDetent(detents: detents, names: names, attribute: selection, content: _content)
        }
    }
}

/// Gives the sheet the detent of the attribute. What the user drags it to shows at once, and the page hears about it.
@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
private struct SelectedDetent<Content: View>: View {
    let detents: Set<PresentationDetent>
    let names: [PresentationDetent: String]
    let attribute: NodeAttributeReference<String>
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    /// What the user has chosen, until the page asks for something else.
    @State private var chosen: PresentationDetent?

    private var activeNode: FyreNode? {
        node ?? fyreContext.node
    }

    /// The detent in the attribute, if it is one of the sheet.
    private var requested: PresentationDetent? {
        let text = activeNode.flatMap { attribute.text(on: $0) }
        return text.flatMap(PresentationDetent.init(attribute:)).flatMap { detents.contains($0) ? $0 : nil }
    }

    private var selection: Binding<PresentationDetent> {
        Binding(
            // Without one, SwiftUI gets a detent that the sheet lacks: it shows the smallest one, or stays where it is.
            get: { chosen ?? requested ?? .height(0) },
            set: { newValue in
                guard newValue != chosen ?? requested else { return }
                chosen = newValue
                guard let activeNode, let session = session ?? fyreContext.session, let name = names[newValue],
                      !isFrozenSnapshot, !fyreContext.isFrozenSnapshot else { return }
                attribute.report(
                    name, insteadOf: requested.flatMap { names[$0] }, to: activeNode, in: session, isFromUser: true
                )
            }
        )
    }

    var body: some View {
        content
            .presentationDetents(detents, selection: selection)
            .onEveryChange(of: activeNode.flatMap { attribute.text(on: $0) }) { chosen = nil }
            .onEveryChange(of: activeNode?.instanceID) { chosen = nil }
    }
}

// MARK: - PresentationDetent SyntaxConvertible

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
extension PresentationDetent: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        // Handle member access like .medium, .large
        if let name = syntax.memberName(allowingBase: "PresentationDetent") {
            switch name {
            case "medium":
                self = .medium
            case "large":
                self = .large
            default:
                return nil
            }
            return
        }

        // Handle function calls like .fraction(0.5), .height(200)
        if case .call(let functionCall) = syntax,
           let name = functionCall.callee.memberName(allowingBase: "PresentationDetent"),
           functionCall.arguments.count == 1,
           let arg = functionCall.unlabeledArgument(at: 0) {
            switch name {
            case "fraction":
                if let value = Double(positiveFiniteSyntax: arg.expression),
                   value <= 1 {
                    self = .fraction(value)
                    return
                }
            case "height":
                if let value = CGFloat(positiveFiniteSyntax: arg.expression) {
                    self = .height(value)
                    return
                }
            default:
                break
            }
        }

        return nil
    }

    /// What an attribute holds, such as `medium` or `height(200)`. The dot may be left out.
    init?(attribute text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let written = text.hasPrefix(".") || text.hasPrefix("PresentationDetent.") ? text : ".\(text)"
        guard let syntax = ModifierSyntaxParser.parseExpression(written) else { return nil }
        self.init(syntax: syntax)
    }

    /// The name of a detent that `syntax` writes, without a dot.
    static func name(of syntax: ModifierExpr) -> String? {
        if let name = syntax.memberName(allowingBase: "PresentationDetent") { return name }
        guard case .call(let call) = syntax, let kind = call.callee.memberName(allowingBase: "PresentationDetent"),
              let value = call.unlabeledArgument(at: 0).flatMap({ Double(syntax: $0.expression) }) else { return nil }
        let number = value == value.rounded() && abs(value) < 1e15 ? "\(Int(value))" : "\(value)"
        return "\(kind)(\(number))"
    }
}
