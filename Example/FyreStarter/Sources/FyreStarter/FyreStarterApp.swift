import SwiftUI
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// A page with reviews, and a form to write one. The form has a view of this app in it, and each review a modifier of this app.
@main
struct FyreStarterApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var engine = FyreEngine(host: ReviewServer.make(), registry: Self.makeRegistry())

    var body: some Scene {
        WindowGroup {
            FyreView(url: URL(string: "https://reviews.example/")!, engine: engine)
        }
    }

    /// What a page can use besides the views and modifiers of SwiftUI.
    private static func makeRegistry() -> FyreElementRegistry {
        let registry = FyreElementRegistry.standard()
        registry.registerView(
            "StarRating",
            descriptor: FyreElementDescriptor(
                formRole: .control, controlStateSchema: .numeric, valueAttributes: ["value"], jsProperties: ["value"]
            )
        ) { node in StarRating(node: node) }
        registry.registerViewModifier("card") { arguments in
            Card(tint: try arguments.valueIfPresent("tint") ?? .blue)
        }
        return registry
    }
}

/// Five stars. The user taps on one of them.
struct StarRating: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    private var value: Double {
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

/// A modifier like any other. A page writes `card(tint: .yellow)`.
struct Card: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        content
            .padding()
            .frame(maxWidth: .infinity)
            .background(tint.opacity(0.3), in: .rect(cornerRadius: 12))
    }
}

/// Stands in for a server: it has the page, and takes the form. A real server answers in the same way.
enum ReviewServer {
    private struct Review {
        let name: String
        let stars: Int
    }

    private final class Reviews: Sendable {
        let list = Mutex([Review(name: "Ada", stars: 5), Review(name: "Grace", stars: 4)])
    }

    static func make() -> LocalVMLMockHost {
        let reviews = Reviews()
        let host = LocalVMLMockHost()
        host.registerDynamicRoute("/") { request in
            let written = reviews.list.withLock(\.self)
            guard request.method == "POST" else { return .vml(page(with: written)) }
            let form = Dictionary(request.formData.map { ($0.name, $0.value ?? "") }) { first, _ in first }
            guard let stars = Double(form["stars"] ?? ""), stars > 0 else {
                return .vml(page(with: written, problem: "Please give one star at least."), status: 422)
            }
            reviews.list.withLock { $0.append(Review(name: form["name"] ?? "", stars: Int(stars))) }
            // After a redirect, the user can load the page again without sending the form a second time.
            return .redirect(to: "/")
        }
        return host
    }

    private static func page(with reviews: [Review], problem: String? = nil) -> String {
        """
        <ScrollView>
            <VStack spacing="16" style="padding(20)">
                <Text style="font(.title).bold()">Reviews</Text>
                \(reviews.map { "<Text style='card(tint: .yellow)'>\(escaped($0.name)): \($0.stars) of 5 stars</Text>" }.joined())
                <WebForm method="post">
                    <TextField name="name" required="true" autocomplete="name">Your name</TextField>
                    <StarRating name="stars" value="0" />
                    \(problem.map { "<Text style='foregroundStyle(.red)'>\($0)</Text>" } ?? "")
                    <Button type="submit" style="buttonStyle(.borderedProminent)">Send</Button>
                </WebForm>
            </VStack>
        </ScrollView>
        """
    }

    /// So that nobody can write elements into the page.
    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;")
    }
}

#if os(macOS)
/// `swift run` starts the app without a bundle. So the app itself has to ask for a menu bar and the keyboard.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
}
#endif
