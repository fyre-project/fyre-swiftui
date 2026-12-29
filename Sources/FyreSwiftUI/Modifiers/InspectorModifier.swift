import SwiftUI
import FyreBridge

/// Inspector presentation modifier using unidirectional `attr(name)` reads and upward `"dismiss"` events.
@MainActor
enum InspectorModifier: @unchecked Sendable {
    case isPresented(isPresented: NodeAttributeReference<Bool>, content: ViewReference)
}

extension InspectorModifier: RuntimeViewModifier {
    static var baseName: String { "inspector" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS)
        try syntax.validateArguments(allowedLabels: ["isPresented", "content"], maxUnlabeled: 0, modifier: "InspectorModifier")
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "InspectorModifier", argument: "isPresented")
        }
        guard let content = syntax.argument(named: "content").flatMap({ ViewReference(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "InspectorModifier", argument: "content")
        }
        self = .isPresented(isPresented: isPresented, content: content)
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "InspectorModifier", errors: [])
        #endif
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if os(iOS) || os(macOS)
        InspectorModifierBody(modifier: self, content: _content)
        #else
        _content
        #endif
    }
}

#if os(iOS) || os(macOS)
private struct InspectorModifierBody: View {
    let modifier: InspectorModifier
    let content: InspectorModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreNamespace) private var fyreNamespace
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var activeNamespace: Namespace.ID? { fyreNamespace ?? fyreContext.namespace }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        if let activeNode, let activeSession {
            let resolvedContext = fyreContext.isAttached
                ? fyreContext.withNode(activeNode).withFrozenSnapshot(effectiveFrozen)
                : FyreRenderContext(session: activeSession, node: activeNode, namespace: activeNamespace, isFrozenSnapshot: effectiveFrozen)
            switch modifier {
            case .isPresented(let isPresented, let inspectorContent):
                let binding = isPresented.presentationBinding(node: activeNode, session: activeSession)
                // As a part of the page, it stays open behind another page. As a sheet, it makes room for it.
                let isSheet = horizontalSizeClass == .compact
                FyreStylePresentation(
                    isPresented: isSheet && effectiveFrozen ? .constant(false) : binding.readOnly(effectiveFrozen),
                    kind: isSheet ? .modal : .partOfPage,
                    formsInside: FyreStyleContent(
                        opener: activeNode, session: activeSession, isPresented: isPresented, slots: [inspectorContent],
                        isSheet: isSheet
                    )
                ) { binding, state in
                    ClosesWhenOpen(isPresented: binding) { binding in
                        content.inspector(isPresented: binding) {
                            let opened = inspectorContent
                                .environment(activeNode)
                                .fyreSessionEnvironment(activeSession, namespace: activeNamespace)
                                .environment(\.fyreContext, resolvedContext)
                                .environment(\.fyreIsFrozenSnapshot, effectiveFrozen)
                            // A narrow window shows the inspector as a sheet. A wide one shows it as a part of the page.
                            if isSheet {
                                opened.modifier(FyreDialogPresenter(
                                    session: activeSession,
                                    openedBy: activeNode,
                                    isOpen: { isPresented.value(on: activeNode) && !state.isClosedByUser }
                                ))
                            } else {
                                opened
                            }
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}

/// Keeps inspector presentation state on an `@Observable` object so `.inspector(isPresented:)`
/// receives a stable key-path `Binding` comparable by object identity rather than a fresh
/// closure-backed `Binding(get:set:)` on every parent evaluation (#516).
///
/// On macOS, this also holds the inspector open until SwiftUI finishes presenting it (#305).
@MainActor
@Observable
private final class InspectorPresentationGate {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    @ObservationIgnored var source: Binding<Bool> = .constant(false)
    #if os(macOS)
    var isOpening = false
    #endif

    var isShown: Bool {
        #if os(macOS)
        source.wrappedValue || isOpening
        #else
        source.wrappedValue
        #endif
    }

    subscript(shown: Bool) -> Bool {
        get { isShown }
        set {
            #if os(macOS)
            if isOpening {
                isOpening = false
                if newValue { return }
            }
            #endif
            source.wrappedValue = newValue
        }
    }
}

/// Stabilizes the `Binding<Bool>` passed to `.inspector(isPresented:)` (#516), and on macOS tells
/// SwiftUI only then that the page has closed an inspector when it is fully open (#305).
///
/// On a Mac, SwiftUI writes `true` into the binding when an inspector is fully open. If an app has closed it in the meantime, it stays open.
private struct ClosesWhenOpen<Content: View>: View {
    let isPresented: Binding<Bool>
    @ViewBuilder let content: (Binding<Bool>) -> Content

    @State private var gate = InspectorPresentationGate()
    #if os(macOS)
    /// Ends the opening if SwiftUI does not say that it is over.
    @State private var end: Task<Void, Never>?
    #endif

    var body: some View {
        let _ = gate.source = isPresented
        let shown = gate.isShown
        @Bindable var bindableGate = gate
        content($bindableGate[shown])
        #if os(macOS)
        .onEveryChange(of: isPresented.wrappedValue, initial: true) { _, isPresented in
            guard isPresented else { return }
            gate.isOpening = true
            end?.cancel()
            end = Task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { gate.isOpening = false }
            }
        }
        #endif
    }
}
#endif
