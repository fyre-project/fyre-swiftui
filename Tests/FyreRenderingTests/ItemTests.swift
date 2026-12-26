#if os(iOS)
import SwiftUI
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// SwiftUI makes items of its own from what is in a menu, a dialog or a swipe action. It leaves out one that is connected with
/// the focus of VoiceOver (#264). The text field of an alert is in `FormDataTests`.
@MainActor
@Suite("Items of menus and dialogs", .oneAtATime)
struct ItemTests {
    enum Place: CaseIterable {
        case dialog, menu, contextMenu, titleMenu, swipeActions

        /// A page that has `items` there.
        func page(with items: String) -> String {
            switch self {
            case .dialog:
                """
                <VStack open="true" style="confirmationDialog('File', isPresented: attr(open), actions: :items)">
                    <Text>File</Text><Group template="items">\(items)</Group>
                </VStack>
                """
            case .menu:
                "<Menu title='File'>\(items)</Menu>"
            case .contextMenu:
                """
                <VStack style="frame(width: 400, height: 400).contentShape(.rect).contextMenu(menuItems: :items)">
                    <Text>File</Text><Group template="items">\(items)</Group>
                </VStack>
                """
            case .titleMenu:
                """
                <NavigationStack>
                    <VStack style="navigationTitle('File').navigationBarTitleDisplayMode(.inline).toolbarTitleMenu(content: :items)">
                        <Text>File</Text><Group template="items">\(items)</Group>
                    </VStack>
                </NavigationStack>
                """
            case .swipeActions:
                """
                <List>
                    <VStack style="swipeActions(content: :items)">
                        <Text>File</Text><Group template="items">\(items)</Group>
                    </VStack>
                </List>
                """
            }
        }

        /// What the user finds there.
        @MainActor
        func items(in window: HostedWindow<FyreView>) async -> [String] {
            var items: [String] = []
            if self == .menu { items = await window.openMenu() }
            _ = await waitUntil {
                switch self {
                case .dialog: items = window.buttonsOfDialog
                case .menu: break
                case .contextMenu: items = window.contextMenu
                case .titleMenu: items = window.titleMenu
                case .swipeActions: items = window.swipeActions
                }
                return !items.isEmpty
            }
            return items
        }
    }

    @Test("A script or a style moves the focus to a button, and it stays where it is", arguments: Place.allCases)
    func button(place: Place) async throws {
        let page = try await Page(place.page(with: """
        <Button>Open</Button><Button isFocused="false" style="accessibilityFocused(attr(isFocused))">Delete</Button>
        """))
        try await page.focusButton()
        let window = await page.show()
        // A dialog on an iPad has one more button, to close it.
        let items = await place.items(in: window).filter { $0 != "Cancel" }
        #expect(items == ["Open", "Delete"])
        await page.close(window)
    }

    @Test("A script moves the focus to a button in a control group, which looks as before")
    func controlGroup() async throws {
        let page = try await Page("<ControlGroup><Button>Open</Button><Button>Delete</Button></ControlGroup>")
        let window = await page.show()
        let before = try #require(await settledDrawing { window.draw() })
        try await page.focusButton()
        let after = try #require(await settledDrawing(expected: before) { window.draw() })
        #expect(after.looksLike(before))
        await page.close(window)
    }

    @Test("A style can move the focus to the message of an alert or a dialog", arguments: ["alert", "confirmationDialog"])
    func message(style: String) async throws {
        let page = try await Page("""
        <VStack open="true" style="\(style)('File', isPresented: attr(open), actions: :items, message: :message)">
            <Text>File</Text><Button template="items">Delete</Button>
            <Text template="message" isFocused="false" style="accessibilityFocused(attr(isFocused))">Nobody can bring it back.</Text>
        </VStack>
        """)
        let window = await page.show()
        #expect(await waitUntil { !window.buttonsOfDialog.isEmpty })
        #expect(window.messageOfDialog == "Nobody can bring it back.")
        await page.close(window)
    }
}

@MainActor
private final class Page {
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession

    init(_ vml: String) async throws {
        FyreScreenReader.isOnInTest = true
        host.registerRoute("/", vml: vml)
        engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        self.session = session
        #expect(await waitUntil { session.hasRenderedBody })
    }

    func show() async -> HostedWindow<FyreView> {
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 600))
        #expect(await waitUntil { window.hasAppeared })
        return window
    }

    /// Moves the focus to the first button, as a script does.
    func focusButton() async throws {
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.last, node.tagName != "Button" {
            nodes.removeLast()
            nodes += node.children.reversed()
        }
        let button = try #require(nodes.last)
        host.emitOps(tabID: session.id, ops: [.setFocus(nodeID: button.id)])
        let session = session
        #expect(await waitUntil { session.store.focusedNodeID == button.id })
    }

    func close(_ window: HostedWindow<FyreView>) async {
        window.close()
        FyreScreenReader.isOnInTest = nil
        await engine.shutdown()
    }
}
#endif
