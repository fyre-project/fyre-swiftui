#if !os(watchOS)
import SwiftUI
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI

/// What the tests with pictures need from the inside of the client.
///
/// With `@testable` in a test itself, a name such as `VStack` could mean the element of a page or the view of SwiftUI.
extension FyreTabSession {
    /// Whether SwiftUI has another page in front of the first one.
    var showsNextPage: Bool { hasMountedDestination }

    /// Where the elements of the page are.
    var places: GeometrySnapshot { geometry }

    /// Goes back to the first page as the back button of the stack does it.
    func pressBackButton() { navigation.path = [] }

    /// Opens the view of a `<NavigationLink>` on the first page, as a tap on it does.
    func openLink(_ id: String) {
        guard let link = store.root?.descendant(withID: id) else { return }
        openLink(.init(of: link, template: "destination"), in: .client(from: 0))
    }

    /// Whether a script waits for the answer to its dialog.
    var hasDialog: Bool { activeDialog != nil }

    /// The user presses the first button of the dialog.
    func acceptDialog() { respondToDialog(.accepted(text: nil)) }

    /// Forgets the pages behind the one in front, as when memory is short.
    func loseCoveredPages() { navigation.dropCoveredPages() }

    /// Whether the client has done everything that belongs to the way back.
    var isBackOnFirstPage: Bool { navigation.rootEntry?.entryKey == navigation.activeCommittedEntryKey }

    /// The page without the messages for its author, which ``FyreView`` draws over it.
    @ViewBuilder
    var pageAlone: some View {
        if let root = store.root {
            NodeView(node: root).environment(self).environment(\.fyreContext, FyreRenderContext(session: self))
        }
    }

    /// What the author of the page reads about it.
    var reports: [String] { debugDiagnostics.map { "\($0.code ?? "Without a code:") \($0.message)" } }
}

extension LocalVMLMockHost {
    /// `heard` runs in the middle of each click. If `areStopped`, a script of the page stops them.
    func onClicks(areStopped: Bool, _ heard: @escaping @Sendable (FyreTabID) -> Void) {
        onPageEvent { tabID, name in
            if name == "click" { heard(tabID) }
            return areStopped && name == "click"
        }
    }
}

/// What is wrong with a `style`, as the author of the page reads it.
@MainActor
func problems(in style: String) -> [String] { ModifierParser.parseStatic(style).issues.map(\.message) }

extension FyreNode {
    /// The styles that the engine has found for this element.
    var styles: [String]? { resolvedStyleStatements }
}

extension Image {
    /// This image as an element with `style`.
    @MainActor
    func styled(_ style: String) -> Image { ModifierParser.parseStatic(style).applyToImage(self).image }
}

extension View {
    /// This view as an element with `style`.
    @MainActor
    func styled(_ style: String) -> some View {
        modifier(ModifierParser(registry: .standard()).parse(style).allAsViewModifiers)
    }
}
#endif
