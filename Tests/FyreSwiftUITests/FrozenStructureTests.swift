#if os(macOS)
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A covered page is frozen. If a modifier or an element then builds another structure, SwiftUI throws away all that is
/// inside it, with its scroll position, its cursor and its animations.
@MainActor
@Suite("Structure of a frozen page", .oneAtATime)
struct FrozenStructureTests {
    /// The styles of two tables that other tests keep complete: every modifier that sends an event, and every one that
    /// reads an attribute. Then every other modifier in the first form that it takes.
    private static func styles(_ registry: FyreElementRegistry) -> [String] {
        func name(_ style: String) -> String { String(style.prefix { $0 != "(" }) }
        let talking = EventNameTests.styles.map { $0.replacingOccurrences(of: "§", with: "happened") }
            + DialectManifestBridgeIntegrationTests.stylesWithAttributes.values.sorted()
                .filter { registry.hasAnyModifier(named: name($0)) }
        let forms = [
            "(:slot)", "(content: :slot)", "(actions: :slot)", "(menuItems: :slot)", "('a', actions: :slot)",
            "('a', shouldPresent: false, actions: :slot)", "('a', preview: :slot)", "(edge: .top, content: :slot)",
            "()", "('a')", "(true)", "(4)", "(.automatic)", "(.red)",
        ]
        let parser = ModifierParser(registry: registry)
        let others = registry.registeredModifierNames.subtracting(talking.map(name)).sorted().compactMap { name in
            forms.map { name + $0 }.first { style in
                let parsed = parser.parse(style)
                return !parsed.hasIssues && !parsed.allAsViewModifiers.modifiers.isEmpty
            }
        }
        return talking + others
    }

    @Test("No modifier builds its content again")
    func modifiers() async throws {
        let page = try await ProbePage()
        let styles = Self.styles(page.engine.registry)
        #expect(styles.count > 200)
        var shown = 0
        for style in styles {
            let escaped = style.replacingOccurrences(of: "\"", with: "&quot;")
            let vml = #"""
            <VStack on="false" number="5" text="Ada" list="[]" shown="false" style="\#(escaped)">
                <Probe/><Text template="slot">Slot</Text>
            </VStack>
            """#
            guard let views = try await page.freeze(vml) else { continue }
            shown += 1
            #expect(views == 1, "\(style)")
        }
        #expect(shown > styles.count * 9 / 10, "Only \(shown) of \(styles.count) styles show their content.")
        await page.close()
    }

    @Test("No element builds what is in it again")
    func elements() async throws {
        let page = try await ProbePage()
        var shown = 0
        for tag in page.engine.registry.registeredElementNames.sorted() where tag != "Probe" {
            guard let views = try await page.freeze("<\(tag) title=\"a\"><Probe/></\(tag)>") else { continue }
            shown += 1
            #expect(views == 1, "\(tag)")
        }
        #expect(shown > 20, "Only \(shown) elements show what is in them.")
        await page.close()
    }
}

/// Shows an element that contains a `<Probe>`, and counts the views that SwiftUI makes for it.
@MainActor
private final class ProbePage {
    @Observable
    final class Model {
        var isFrozen = false
        @ObservationIgnored var probes: Set<UUID> = []
        /// What the probe and the text beside the element have last heard about the page.
        @ObservationIgnored var probeIsFrozen: Bool?
        @ObservationIgnored var textIsFrozen: Bool?
    }

    private struct Probe: View {
        let model: Model
        @State private var id = UUID()
        @Environment(\.fyreIsFrozenSnapshot) private var isFrozen

        var body: some View {
            SwiftUI.Text("Probe")
                .onAppear { model.probes.insert(id) }
                .onChange(of: isFrozen, initial: true) { model.probeIsFrozen = isFrozen }
        }
    }

    private struct Page: View {
        let model: Model
        let node: FyreNode
        let session: FyreTabSession

        var body: some View {
            SwiftUI.VStack {
                NodeView(node: node).modifier(FrozenPage(isFrozen: model.isFrozen))
                SwiftUI.Text("Beside").onChange(of: model.isFrozen, initial: true) { model.textIsFrozen = model.isFrozen }
            }
            .fyreSessionEnvironment(session)
        }
    }

    let engine: FyreEngine
    private let session: FyreTabSession
    private let model = Model()
    private var nextID: FyreNodeID = 1

    init() async throws {
        let registry = FyreElementRegistry.standard()
        engine = FyreEngine(host: ProgrammaticMockHost(), registry: registry)
        registry.registerView("Probe") { [model] _ in Probe(model: model) }
        session = try await engine.openTab()
    }

    /// Freezes the element and thaws it again. Returns how many views its probe has had, or `nil` if it never shows it.
    func freeze(_ vml: String) async throws -> Int? {
        model.isFrozen = false
        model.probes = []
        model.probeIsFrozen = nil
        model.textIsFrozen = nil
        let node = FyreNode(subtree: try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID))
        let window = HostedWindow(
            Page(model: model, node: node, session: session), size: CGSize(width: 300, height: 200)
        )
        defer { window.close() }
        #expect(await isShown(isFrozen: false, in: window), "\(vml)")
        guard model.probeIsFrozen != nil else { return nil }
        for isFrozen in [true, false] {
            model.isFrozen = isFrozen
            #expect(await isShown(isFrozen: isFrozen, in: window), "\(vml)")
            #expect(await waitUntil { self.model.probeIsFrozen == isFrozen }, "\(vml)")
        }
        return model.probes.count
    }

    private func isShown(isFrozen: Bool, in window: HostedWindow<Page>) async -> Bool {
        await waitUntil {
            window.layout()
            return self.model.textIsFrozen == isFrozen
        }
    }

    func close() async {
        await engine.shutdown()
    }
}
#endif
