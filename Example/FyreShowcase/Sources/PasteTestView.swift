#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// A text that takes what people paste, and buttons that copy something, for `PasteUITests`. The server says what has come.
///
/// The title of a button names the things that it puts onto the pasteboard: a `text` comes, and a `lost` one does not.
struct PasteTestView: View {
    static let launchArgument = "--paste-test"
    private static let things = ["text text", "text text lost", "lost", "text", "text lost text"]
    /// A pasteboard of this app alone, so nothing changes what somebody has copied.
    private static let pasteboard = UIPasteboard.withUniqueName()

    @State private var session: FyreTabSession?

    var body: some View {
        ZStack {
            if let session { FyreView(session: session) }
        }
        .task {
            Self.useOwnPasteboard()
            session = try? await Self.open()
        }
    }

    /// Gives everybody who asks for the general pasteboard the one of this app.
    private static func useOwnPasteboard() {
        let own = pasteboard
        let answer: @convention(block) (AnyObject) -> UIPasteboard = { _ in own }
        guard let general = class_getClassMethod(UIPasteboard.self, #selector(getter: UIPasteboard.general)) else { return }
        method_setImplementation(general, imp_implementationWithBlock(answer))
    }

    private static func copy(_ things: String) {
        pasteboard.setItemProviders(things.split(separator: " ").map { provider(isLost: $0 == "lost") }, localOnly: true, expirationDate: nil)
    }

    private static func provider(isLost: Bool) -> NSItemProvider {
        guard isLost else { return NSItemProvider(object: "tea" as NSString) }
        let provider = NSItemProvider()
        provider.registerDataRepresentation(for: .png, visibility: .all) { finish in
            finish(nil, URLError(.networkConnectionLost))
            return nil
        }
        return provider
    }

    private static func open() async throws -> FyreTabSession {
        let host = LocalVMLMockHost()
        let style = "frame(width: 300, height: 80).focusable().focused(attr(focus)).pasteDestination(action: pasted)"
        let buttons = things.map { "<Button>\($0)</Button>" }.joined()
        host.registerRoute("/", vml: #"<VStack><Text id="report" focus="true" style="\#(style)">Nothing yet</Text>\#(buttons)</VStack>"#)
        // The script of a page would do this. What an element shows is in the text inside of it.
        host.onInput { host, tabID, event in
            guard let page = host.currentRoot(for: tabID),
                  let report = page.first(where: { $0.attributes["id"] == "report" })?.children.first else { return }
            switch event {
            case .activate(let button):
                guard let things = page.first(where: { $0.id == button })?.children.first?.textValue else { return }
                Task { @MainActor in
                    copy(things)
                    host.emitOps(tabID: tabID, ops: [.setText(nodeID: report.id, text: "Copied: \(things).")])
                }
            case .customEvent(_, "pasted", let json?, _):
                guard let pasted = try? JSONDecoder().decode(Pasted.self, from: Data(json.utf8)) else { return }
                let came = pasted.text.isEmpty ? "nothing" : pasted.text.joined(separator: ", ")
                let text = "Came: \(came)." + (pasted.success ? "" : " Something is missing.")
                host.emitOps(tabID: tabID, ops: [.setText(nodeID: report.id, text: text)])
            default:
                break
            }
        }
        return try await FyreEngine(host: host).openTab(url: URL(string: "https://fyre.local/"))
    }
}

/// What the page hears of a paste.
private struct Pasted: Decodable {
    let text: [String]
    let success: Bool
}

private extension FyreSubtreeNode {
    /// This node, or the first one further down, that fits.
    func first(where fits: (FyreSubtreeNode) -> Bool) -> FyreSubtreeNode? {
        var waiting = [self]
        while let node = waiting.popLast() {
            if fits(node) { return node }
            waiting += node.children.reversed()
        }
        return nil
    }
}
#endif
