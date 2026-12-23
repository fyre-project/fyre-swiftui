import SwiftUI

/// A modifier that an element without a view of its own takes itself, such as one of a toolbar item. The other
/// modifiers of such an element go to what it shows.
protocol FyreElementModifier: RuntimeViewModifier {
    /// The elements that take it.
    static var tagNames: [String] { get }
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
        return parsed.allAsViewModifiers.modifiers
            .compactMap { $0.modifier as? any FyreElementModifier }
            .filter { type(of: $0).tagNames.contains(tagName) }
    }
}

extension [any FyreElementModifier] {
    /// The one that is written last.
    func last<Modifier: FyreElementModifier>(_ type: Modifier.Type) -> Modifier? {
        compactMap { $0 as? Modifier }.last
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
                severity: .warning,
                category: .modifier,
                code: "FYRE-MOD-003",
                message: "Modifier '\(name)' only works on \(tagNames.map { "<\($0)>" }.joined(separator: " and ")).",
                hint: "Move it to the style of such an element.",
                node: node,
                session: session,
                dedupeKey: "mod-misplaced:\(name):\(node?.id ?? 0)"
            )
        }
    }
}
