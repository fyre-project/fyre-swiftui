#if os(macOS)
import Foundation
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Prepared Modifiers

    @Test("An element that a rule can scale or rotate is ready for that, and all others keep their views")
    @MainActor
    func preparedModifierScenarios() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("vss/prepared_modifiers.json"))
        #expect(FyreDialectManifest.standard.preparedModifiers == (try fixture.strings("prepared_modifiers")))
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 7)
        for scenario in scenarios {
            let log = ViewLog()
            let page = try await PageInWindow(registry: log.registry)
            for (index, step) in try scenario.objects("steps").enumerated() {
                let place: Comment = "\(try scenario.string("id")), step \(index + 1)"
                let views = log.views
                let commit = RenderCommit(
                    tabID: page.session.id,
                    sequence: UInt64(index + 1),
                    ops: try step.objects("ops").map { try $0.renderOp() },
                    styleTable: try step.strings("style_table")
                )
                page.session.receiveCommit(commit)
                await page.settle()

                let expected = try step.object("expected")
                for id in try expected.numbers("must_keep_their_view") {
                    #expect(log.views[id] != nil && log.views[id] == views[id], "\(place), element \(id)")
                }
                for (id, names) in try expected.get("prepared_for", as: [String: [String]].self) {
                    let node = try #require(page.session.store.node(for: FyreNodeID(id) ?? 0), place)
                    let style = page.engine.modifierParser.parse(for: node).allAsViewModifiers.on(node)
                    // An element that must never be built anew is always ready.
                    #expect(style.hasEffect == (!names.isEmpty || !node.stateToKeep.isEmpty), "\(place), element \(id)")
                }
            }
            await page.close()
        }
    }
}

/// Remembers which view shows an element.
@MainActor
private final class ViewLog {
    var views: [FyreNodeID: UUID] = [:]

    /// The elements of the scenarios, each as a view with a state.
    var registry: FyreElementRegistry {
        let registry = FyreElementRegistry.standard()
        for tagName in ["VStack", "Image", "TextField"] {
            registry.registerView(tagName) { LoggedView(node: $0, log: self) }
        }
        return registry
    }
}

private struct LoggedView: View {
    let node: FyreNode
    let log: ViewLog
    /// SwiftUI only takes another one for a view that it builds anew.
    @State private var id = UUID()

    var body: some View {
        let _ = log.views[node.id] = id
        SwiftUI.VStack {
            SwiftUI.Text("\(node.id)")
            node.childrenViews()
        }
    }
}
#endif
