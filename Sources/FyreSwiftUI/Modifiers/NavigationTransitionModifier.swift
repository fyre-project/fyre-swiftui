import SwiftUI

/// Chooses how a view comes in when it is pushed or presented. It belongs on the outermost view.
///
/// ```vml
/// <NamespaceContext id="photos">
///     <NavigationLink destination="/photos/1">
///         <Image systemName="photo" style="matchedTransitionSource(id: 'p1', in: photos)" />
///         <ProgressView template="destination" style="navigationTransition(.zoom(sourceID: 'p1', in: photos))" />
///     </NavigationLink>
/// </NamespaceContext>
/// ```
///
/// - `.zoom` grows out of the view with `matchedTransitionSource(id: "p1", in: photos)`, which can be on the page before.
/// - `.crossFade` needs version 27 of the system. SwiftUI only uses it for sheets and covers.
///
/// SwiftUI chooses the transition when a screen opens. Behind a `<NavigationLink destination="…">`, that is before the server has sent the page. So
/// it belongs on what the link shows until then, the view with `template="destination"`.
///
/// macOS has only `.automatic`.
enum NavigationTransitionModifier: Sendable {
    case navigationTransition(AnyNavigationTransition)
}

extension NavigationTransitionModifier: RuntimeViewModifier {
    static var baseName: String { "navigationTransition" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "NavigationTransitionModifier")
        let transition = syntax.unlabeledArgument(at: 0).flatMap { AnyNavigationTransition(syntax: $0.expression) }
        guard let transition, transition.unavailableReason == nil else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "NavigationTransitionModifier",
                argument: "style",
                reason: transition?.unavailableReason ?? "expected .automatic, .zoom(sourceID:in:) or .crossFade"
            )
        }
        self = .navigationTransition(transition)
    }

    func body(content _content: Content) -> some View {
        switch self {
        case .navigationTransition(let transition):
            NavigationTransitionBody(transition: transition, content: _content)
        }
    }
}

private struct NavigationTransitionBody<Content: View>: View {
    let transition: AnyNavigationTransition
    let content: Content

    @Environment(\.navigationTransitionNamespace) private var tabNamespace
    @Environment(\.fyreOpening) private var opening
    @Environment(\.fyreOpener) private var opener
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        #if os(macOS)
        shown
        #else
        shown.onAppear(perform: checkOpening)
        #endif
    }

    @ViewBuilder
    private var shown: some View {
        switch transition {
        case .automatic:
            content.navigationTransition(.automatic)
        #if os(macOS)
        case .zoom, .crossFade:
            content
        #else
        case .zoom(let sourceID, let namespace):
            if let tabNamespace {
                let id = NavigationTransitionID(namespace: namespace, id: sourceID.value)
                content.navigationTransition(.zoom(sourceID: id, in: tabNamespace))
            } else {
                content
            }
        case .crossFade:
            if #available(iOS 27.0, tvOS 27.0, visionOS 27.0, watchOS 27.0, *) {
                content.navigationTransition(.crossFade)
            } else {
                content
            }
        #endif
        }
    }

    #if !os(macOS)
    /// Tells the developer if SwiftUI has chosen another transition before the page was there.
    private func checkOpening() {
        if case .automatic = transition { return }
        guard let opening else { return }
        // This is on what the link or the site shows until the page is there, or on something else that the page has opened.
        if opener != nil || fyreContext.session?.isLifecycleScreen == true {
            opening.hasTransition = true
            return
        }
        guard opening.isEarly, !opening.hasTransition else { return }
        FyreDiagnostics.emit(
            code: .mod002,
            message: "navigationTransition: The page has come too late for this, because its screen was already open.",
            hint: "Put it on the view with template=\"destination\" inside of the <NavigationLink>.",
            node: fyreContext.node,
            session: fyreContext.session,
            dedupeKey: "late-transition:\(fyreContext.session?.pageURL?.path() ?? "")",
            deferSessionRecord: true
        )
    }
    #endif
}
