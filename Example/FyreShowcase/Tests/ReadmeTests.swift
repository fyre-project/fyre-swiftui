import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// The Swift code of the README, in one app. These tests are outside of the package, so they only see what an app sees. If something
/// here does not compile any more, the README is wrong, too.
@MainActor
@Suite("The code in the README", .oneAtATime)
struct ReadmeTests {
    /// What the server has got from the form.
    private final class Reviews: Sendable {
        let stars = Mutex<[String]>([])
    }

    @Test("An app with a server, a view, a modifier and a function of its own")
    func app() async throws {
        let reviews = Reviews()
        let host = LocalVMLMockHost()
        host.registerStylesheet("/styles/app.vss", vss: "@supports (card()) { .rated { padding(8); } }")
        host.registerRoute("/review", vml: """
        <!doctype swiftui+vml>
        <vml>
            <head><link rel="stylesheet" type="text/swiftui+vss" href="/styles/app.vss" /></head>
            <body>
                <WebForm action="/reviews" method="post">
                    <StarRating class="rated" name="stars" value="4" style='card("Your review", tint: .orange)' />
                    <Button type="submit">Send</Button>
                </WebForm>
            </body>
        </vml>
        """)
        host.registerDynamicRoute("/reviews") { request in
            let stars = request.formData.first { $0.name == "stars" }?.value ?? ""
            guard stars != "0" else { return .vml("<Text>Give one star at least.</Text>", status: 422) }
            reviews.stars.withLock { $0.append(stars) }
            return .redirect(to: "/thanks")
        }
        host.registerRoute("/thanks", vml: "<Text>Thank you</Text>")

        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                formRole: .control, controlStateSchema: .numeric, valueAttributes: ["value"], jsProperties: ["value"]
            )
        ) { node in StarRating(node: node) }
        registry.registerViewModifier("card") { arguments in
            Card(title: try arguments.value(at: 0), tint: try arguments.valueIfPresent("tint") ?? .blue)
        }
        let engine = FyreEngine(host: host, registry: registry)
        engine.additionalSites = ["https://shop.example"]
        engine.registry.unregisterCapability(id: FyreCapabilityID.clipboard)
        engine.registry.registerFunction("deleteDraft") { call in
            guard call.hasUserActivation else { throw FyreCallError(.notAllowed, "Tap Delete first.") }
            return try call.argument(as: Int.self)
        }
        engine.onFile = { file in
            guard file.mimeType == "application/pdf" else { return .show }
            return .take { address in try? FileManager.default.removeItem(at: address) }
        }

        let session = try await engine.openTab(url: URL(string: "https://app.example/review"))
        #expect(await waitUntil { element("StarRating", in: session) != nil })
        let rating = try #require(element("StarRating", in: session)), button = try #require(element("Button", in: session))
        #expect(StarRating(node: rating).value == 4)
        session.editControl(rating.id, state: .numeric(value: 5), isFinal: true)
        #expect(await waitUntil { StarRating(node: rating).value == 5 })
        session.activate(button.id)
        #expect(await waitUntil { session.url?.path() == "/thanks" })
        #expect(reviews.stars.withLock(\.self) == ["5"])
        await engine.shutdown()
    }

    private func element(_ name: String, in session: FyreTabSession) -> FyreNode? {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if node.tagName == name { return node }
            nodes += node.children
        }
        return nil
    }
}

private struct DemoView: View {
    @State private var engine = FyreEngine(host: LocalVMLMockHost())

    var body: some View {
        FyreView(url: URL(string: "https://app.example/hello")!, engine: engine)
    }
}

private struct StarRating: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    var value: Double {
        if case .numeric(let value, _, _, _) = node.controlState { value } else { 0 }
    }

    var body: some View {
        HStack {
            ForEach(1...5, id: \.self) { star in
                Button("\(star) of 5 stars", systemImage: Double(star) <= value ? "star.fill" : "star") {
                    page.editControl(node.id, state: .numeric(value: Double(star)), isFinal: true)
                }
            }
        }
        .labelStyle(.iconOnly)
    }
}

private struct Card: ViewModifier {
    let title: String
    let tint: Color

    func body(content: Content) -> some View {
        VStack {
            Text(title)
            content
        }
        .padding()
        .background(tint)
    }
}
