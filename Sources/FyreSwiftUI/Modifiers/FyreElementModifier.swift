import SwiftUI

/// A modifier that an element without a view of its own takes itself, such as one of a toolbar item. The other
/// modifiers of such an element go to what it shows.
protocol FyreElementModifier: RuntimeViewModifier {
    /// The elements that take it.
    static var tagNames: [String] { get }

    /// Why SwiftUI cannot do this on such an element, such as to drag a table row with a preview.
    func problem(on tagName: String) -> (message: String, hint: String)?
}

extension FyreElementModifier {
    func problem(on tagName: String) -> (message: String, hint: String)? { nil }
}

extension FyreNode {
    /// The modifiers of the style that this element takes itself.
    @MainActor
    func elementModifiers(session: FyreTabSession?) -> [any FyreElementModifier] {
        guard hasEffectiveStyle else { return [] }
        let parsed = session?.engine.modifierParser.parse(for: self) ?? ModifierParser.parseStatic(for: self)
        // A `<TabSection>` shows nothing that would report them.
        if parsed.hasIssues {
            FyreDiagnostics.reportModifierIssues(parsed, style: effectiveStyleDescription, on: self, session: session)
        }
        let isLifecycleScreen = session?.isLifecycleScreen == true
        return parsed.allAsViewModifiers.modifiers
            // What talks to the system by itself does nothing on an offline, loading or error screen.
            .filter { !(isLifecycleScreen && $0.modifier is any FyreSystemModifier) }
            .compactMap { $0.elementModifier }
            .filter { type(of: $0).tagNames.contains(tagName) }
            .filter { modifier in
                guard let problem = modifier.problem(on: tagName) else { return true }
                FyreDiagnostics.emit(
                    code: .mod002,
                    message: problem.message,
                    hint: problem.hint,
                    node: self,
                    session: session,
                    dedupeKey: "mod-problem:\(id):\(problem.message)",
                    deferSessionRecord: true
                )
                return false
            }
    }
}

extension AnyRuntimeViewModifier {
    /// What an element without a view takes itself, also if a `SystemModifier` wraps it.
    @MainActor
    var elementModifier: (any FyreElementModifier)? {
        ((modifier as? any FyreSystemModifier)?.wrapped ?? modifier) as? any FyreElementModifier
    }
}

extension [any FyreElementModifier] {
    /// The one that is written last.
    func last<Modifier: FyreElementModifier>(_ type: Modifier.Type) -> Modifier? {
        compactMap { $0 as? Modifier }.last
    }
}

/// What the modifiers of an element without a view need from the view around it.
struct FyreElementContext {
    let session: FyreTabSession
    let namespace: Namespace.ID?
    /// Whether nobody can use the page now, because another one covers it.
    let isFrozen: Bool

    @MainActor
    func page(of node: FyreNode) -> FyreRenderContext {
        FyreRenderContext(session: session, node: node, namespace: namespace, isFrozenSnapshot: isFrozen)
    }

    /// What a template of `node` shows, such as its context menu.
    @MainActor
    func view(_ template: ViewReference, of node: FyreNode) -> some View {
        template
            .environment(\.fyreContext, page(of: node))
            .environment(node)
            .fyreSessionEnvironment(session, namespace: namespace)
            .environment(\.fyreIsFrozenSnapshot, isFrozen)
    }
}

/// What a `FyreElementModifier` does on any other element: nothing, with a warning.
struct FyreMisplacedModifier: ViewModifier {
    let name: String
    let tagNames: [String]

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    func body(content: Content) -> some View {
        content.onAppear {
            FyreDiagnostics.emit(
                code: .mod003,
                message: "Modifier '\(name)' only works on \(tagNames.map { "<\($0)>" }.joined(separator: " and ")).",
                hint: "Move it to the style of such an element.",
                node: node,
                session: session,
                dedupeKey: "mod-misplaced:\(name):\(node?.id ?? 0)"
            )
        }
    }
}
