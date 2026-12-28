#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The client keeps one native stack around every page, and a page can have others further inside.
@MainActor
@Suite("Stacks", .oneAtATime)
struct StackTests {
    // MARK: - Every Page

    @Test("From any page to any page there is a way back", arguments: [false, true], [false, true])
    func anyPage(firstHasStack: Bool, secondHasStack: Bool) async throws {
        func page(_ text: String, hasStack: Bool) -> String {
            let element = "<ScrollView style=\"navigationTitle('\(text) title')\"><Text>\(text)</Text></ScrollView>"
            return hasStack ? "<NavigationStack>\(element)</NavigationStack>" : element
        }
        let site = try await Site(["/": page("List", hasStack: firstHasStack), "/42": page("Order", hasStack: secondHasStack)])
        #expect(await waitUntil { site.texts == ["List"] })
        #expect(!site.hasBackButton)
        site.open("/42")
        #expect(await waitUntil { site.texts == ["Order"] && site.hasBackButton && site.title == "Order title" })
        site.session.setStackItems([], in: .client(from: 0))
        #expect(await waitUntil { site.texts == ["List"] && !site.hasBackButton && site.path == "/" })
        await site.close()
    }

    @Test("The window has the title of the page in front, unless something on the page has a navigationTitle")
    func windowTitle() async throws {
        func page(_ title: String, _ element: String) -> String {
            "<vml><head><title>\(title)</title></head><body>\(element)</body></vml>"
        }
        let site = try await Site([
            "/": page("Orders", "<Text>List</Text>"),
            "/42": page("Order 42", "<NavigationStack><Text>Order</Text></NavigationStack>"),
            "/help": page("Help", "<VStack><Text style=\"navigationTitle('Assistance')\">Help</Text></VStack>"),
            "/two": page("Two", "<Text>First</Text><Text style=\"navigationTitle('Second')\">Second</Text>"),
        ])
        #expect(await waitUntil { site.title == "Orders" })
        site.open("/42")
        #expect(await waitUntil { site.title == "Order 42" })
        site.open("/help")
        #expect(await waitUntil { site.title == "Assistance" })
        site.session.goBack()
        #expect(await waitUntil { site.title == "Order 42" })
        site.open("/two")
        #expect(await waitUntil { site.title == "Second" })
        await site.close()
    }

    @Test("The page behind a sheet stays, whether or not the pages have a stack", arguments: [false, true], [false, true])
    func sheet(firstHasStack: Bool, sheetHasStack: Bool) async throws {
        func page(_ text: String, hasStack: Bool) -> String {
            hasStack ? "<NavigationStack><Text>\(text)</Text></NavigationStack>" : "<VStack><Text>\(text)</Text></VStack>"
        }
        let site = try await Site(["/": page("Behind", hasStack: firstHasStack)])
        site.show(page("Sheet", hasStack: sheetHasStack), at: "/sheet", as: .sheet)
        #expect(await waitUntil { site.sheetTexts == ["Sheet"] })
        #expect(site.texts == ["Behind"])
        await site.close()
    }

    @Test("The style of a stack applies to its own page")
    func styleOfStack() async throws {
        let site = try await Site([
            "/": "<NavigationStack style='disabled(true)'><Button><Text>First</Text></Button></NavigationStack>",
            "/2": "<NavigationStack><Button><Text>Second</Text></Button></NavigationStack>",
        ])
        #expect(await waitUntil { site.isEnabled("First") == false })
        site.open("/2")
        #expect(await waitUntil { site.isEnabled("Second") == true })
        await site.close()
    }

    @Test("What shows nothing next to the outermost stack does not count")
    func invisibleElementsNextToStack() async throws {
        let site = try await Site(["/": """
        <body>
            <!-- Nothing --><style>Text { bold(); }</style><Text hidden="">Hidden</Text><template><Text>Later</Text></template>
            <Text template="message">For a modifier</Text>
            <NavigationStack><Text style="navigationTitle('Title')">First</Text></NavigationStack>
            <script>1</script>
        </body>
        """])
        #expect(await waitUntil { site.texts == ["First"] && site.title == "Title" })
        #expect(site.session.layers == [.stack(from: 0)])
        await site.close()
    }

    /// The app has no view for the last one, so its children are drawn in its place.
    @Test("What shows nothing itself can be around the stack of a page", arguments: [
        "Group id='root' style='background(.yellow)'", "WebForm action='/orders' method='post'", "NamespaceContext id='photos'",
        "order-page",
    ], [["/"], ["/2"], ["/", "/2"]])
    func invisibleElementsAroundStack(element: String, paths: [String]) async throws {
        func page(_ text: String, at path: String) -> String {
            let stack = "<NavigationStack>\(Self.screen(text))</NavigationStack>"
            return paths.contains(path) ? "<\(element)>\(stack)</\(element.prefix { $0 != " " })>" : stack
        }
        let site = try await Site(["/": page("First", at: "/"), "/2": page("Second", at: "/2")])
        #expect(await waitUntil { site.fields == ["First"] && site.title == "First" })
        let field = site.field
        site.open("/2")
        #expect(await waitUntil { site.fields == ["Second"] && site.title == "Second" && site.hasBackButton })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["First"] && !site.hasBackButton && site.path == "/" })
        // SwiftUI has not built the page again.
        #expect(site.field === field)
        await site.close()
    }

    @Test("A script can put the stack of a page into an element that is there before")
    func stackFromScript() async throws {
        let site = try await Site(["/": "<Group id='root'><Text>Loading</Text></Group>"])
        #expect(await waitUntil { site.texts == ["Loading"] })
        let root = try #require(site.session.store.root?.descendant(withID: "root"))
        let text = try #require(root.children.first)
        var id = try #require(site.host.allocateNodeIDs(count: 20, in: site.session.id))
        let page = "<NavigationStack>\(Self.screen("Form"))</NavigationStack>"
        let document = try LocalVMLParser.parse(page, manifest: .standard, startingNodeID: &id)
        let stack = try #require(document.children.first)
        site.host.emitOps(tabID: site.session.id, ops: [
            .removeNode(nodeID: text.id), .insertSubtree(parentID: root.id, previousSiblingID: nil, node: stack),
        ])
        #expect(await waitUntil { site.fields == ["Form"] && site.title == "Form" })
        #expect(site.session.layers == [.stack(from: 0)])
        await site.close()
    }

    @Test("With a message next to it from the start, a stack is one of its own, until the page is loaded again")
    func messageInMarkup() async throws {
        let stack = "<NavigationStack>\(Self.screen("Form"))</NavigationStack>"
        let site = try await Site(["/": "<Text>Saved</Text>\(stack)"])
        #expect(await waitUntil { site.fields == ["Form"] && site.texts == ["Saved"] })
        #expect(site.session.layers == [.page(0), .stack(from: 1)])
        let field = try #require(site.field)
        site.window.window.makeFirstResponder(field)

        let message = try #require(site.session.store.root?.children.first)
        site.host.emitOps(tabID: site.session.id, ops: [.removeNode(nodeID: message.id)])
        #expect(await waitUntil { site.texts.isEmpty })
        #expect(site.field === field)
        #expect(field.currentEditor() != nil)

        site.host.registerRoute("/", vml: stack)
        site.session.reload()
        #expect(await waitUntil { site.session.layers == [.stack(from: 0)] && site.fields == ["Form"] })
        await site.close()
    }

    // MARK: - Stacks Inside of a Page

    @Test("Each stack shows its own children", arguments: [
        "<HStack><NavigationStack>One</NavigationStack><NavigationStack>Two</NavigationStack></HStack>",
        "<HStack><NavigationStack id='a'>One</NavigationStack><NavigationStack id='b'>Two</NavigationStack></HStack>",
        "<NavigationStack><VStack><Text>One</Text><NavigationStack><Text>Two</Text></NavigationStack></VStack></NavigationStack>",
        """
        <NavigationStack id='a'><VStack><Text>One</Text><NavigationStack id='b'><Text>Two</Text></NavigationStack></VStack>\
        </NavigationStack>
        """,
    ])
    func ownChildren(page: String) async throws {
        let page = page.replacing(">One</Nav", with: "><Text>One</Text></Nav").replacing(">Two</Nav", with: "><Text>Two</Text></Nav")
        let site = try await Site(["/": page])
        #expect(await waitUntil { site.texts == ["One", "Two"] })
        await site.close()
    }

    /// Two tabs with a stack in each of them, and what every page has in both.
    private nonisolated static func tabs(inbox: String, settings: String, attributes: String = "") -> String {
        """
        <TabView id="tabs" \(attributes)>
            <Tab title="Inbox" value="inbox"><NavigationStack>\(inbox)</NavigationStack></Tab>
            <Tab title="Settings" value="settings"><NavigationStack>\(settings)</NavigationStack></Tab>
        </TabView>
        """
    }

    private nonisolated static func screen(_ text: String, linkTo path: String? = nil) -> String {
        let link = path.map { "<NavigationLink id=\"\($0)\" destination=\"\($0)\"><Text>\($0)</Text></NavigationLink>" } ?? ""
        return "<VStack style=\"navigationTitle('\(text)')\"><TextField id=\"field-\(text)\" prompt=\"\(text)\"/>\(link)</VStack>"
    }

    private nonisolated static let linkWithDestination = """
    <NavigationLink id="link">
        <Text>Open</Text>
        <VStack template="destination">\(screen("Inside", linkTo: "/2"))</VStack>
    </NavigationLink>
    """

    private static let mail = [
        "/": tabs(inbox: screen("Messages", linkTo: "/42"), settings: screen("Options", linkTo: "/account")),
        "/42": tabs(inbox: screen("Mail 42", linkTo: "/compose"), settings: screen("Options", linkTo: "/account")),
        "/account": tabs(inbox: screen("Messages", linkTo: "/42"), settings: screen("Account")),
        "/compose": "<NavigationStack>\(screen("New mail"))</NavigationStack>",
    ]

    @Test("A page with the same tabs appears in the stack of the link, and the tabs stay")
    func pageInTab() async throws {
        let site = try await Site(Self.mail)
        #expect(await waitUntil { site.fields == ["Messages"] })
        try site.tap("/42")
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.hasBackButton && site.tabs == ["Inbox", "Settings"] })

        // The other tab stays as it is, and can be used.
        try await site.choose(tab: "Settings")
        #expect(await waitUntil { site.fields == ["Options"] && !site.hasBackButton })
        try site.tap("/account")
        #expect(await waitUntil { site.fields == ["Account"] && site.hasBackButton && site.path == "/account" })
        #expect(site.selectedTab == "Settings")

        // The user goes on with the mail that is still there. Only this page can be used now.
        try await site.choose(tab: "Inbox")
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.path == "/42" && !site.isFrozen("/compose") })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Messages"] && !site.hasBackButton && site.path == "/" && !site.isFrozen("/42") })
        try await site.choose(tab: "Settings")
        #expect(await waitUntil { site.fields == ["Account"] && site.path == "/account" })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Options"] && !site.hasBackButton && !site.isFrozen("/account") })
        await site.close()
    }

    @Test("A page without the tabs covers them, and they are as before when the user comes back")
    func pageOverTabs() async throws {
        let site = try await Site(Self.mail)
        try site.tap("/42")
        #expect(await waitUntil { site.fields == ["Mail 42"] })
        try site.tap("/compose")
        #expect(await waitUntil { site.fields == ["New mail"] && site.tabs.isEmpty && site.hasBackButton && site.title == "New mail" })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.selectedTab == "Inbox" && site.path == "/42" })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Messages"] && site.path == "/" })
        await site.close()
    }

    @Test("A tab without a value is at the same place on the next page, also if that has a <style> in front of it")
    func tabWithoutValue() async throws {
        func page(_ text: String, before tabs: String = "") -> String {
            """
            <TabView>\(tabs)
                <Tab title="Inbox"><NavigationStack>\(Self.screen(text))</NavigationStack></Tab>
                <Tab title="Settings"><Text>Options</Text></Tab>
            </TabView>
            """
        }
        let site = try await Site(["/": page("Messages"), "/42": page("Mail 42", before: "<style>Label { bold(); }</style>")])
        #expect(await waitUntil { site.fields == ["Messages"] })
        site.open("/42")
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.hasBackButton })
        #expect(site.session.navigation.path.isEmpty)
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Messages"] && !site.hasBackButton && site.path == "/" })
        await site.close()
    }

    @Test("What is around a stack keeps its views if the next page has a stack at the same place", arguments: [
        ("<TabView><Tab><NavigationStack /></Tab></TabView>", "<TabView><Tab><NavigationStack /></Tab></TabView>", true),
        ("<VStack><NavigationStack id='a' /></VStack>", "<VStack><NavigationStack id='a' /></VStack>", true),
        ("<VStack><NavigationStack id='a' /></VStack>", "<VStack><NavigationStack id='b' /></VStack>", false),
        ("<VStack><NavigationStack /></VStack>", "<HStack><NavigationStack /></HStack>", false),
        ("<VStack><NavigationStack /></VStack>", "<VStack><ScrollView /></VStack>", false),
    ])
    func viewsAroundStack(first: String, second: String, keepsViews: Bool) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: first)
        host.registerRoute("/2", vml: second)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: Site.url("/"))
        #expect(await waitUntil { session.navigation.activeURL == Site.url("/") && session.store.root != nil })
        let view = try #require(session.store.root?.children.first?.viewID)
        session.navigate(to: Site.url("/2"), presentationHint: .push)
        #expect(await waitUntil { session.navigation.activeURL == Site.url("/2") && session.pageURL == Site.url("/2") })
        #expect((session.store.root?.children.first?.viewID == view) == keepsViews)
        await engine.shutdown()
    }

    @Test("What is around a stack has the style of the page that has been opened last", arguments: [
        ["disabled=''", ""], ["style='disabled(true)'", ""], ["", "disabled=''"], ["", "style='disabled(true)'"],
    ])
    func styleInTab(ofBodyAndStack attributes: [String]) async throws {
        func page(_ button: String, _ attributes: [String]) -> String {
            """
            <vml><body \(attributes[0])><TabView><Tab title="Inbox" value="inbox"><NavigationStack \(attributes[1])>
                <Button><Text>\(button)</Text></Button>
            </NavigationStack></Tab></TabView></body></vml>
            """
        }
        let site = try await Site(["/": page("First", ["", ""]), "/2": page("Second", attributes)])
        #expect(await waitUntil { site.isEnabled("First") == true })
        site.open("/2")
        #expect(await waitUntil { site.isEnabled("Second") == false && site.hasBackButton })
        site.session.goBack()
        #expect(await waitUntil { site.isEnabled("First") == true })
        await site.close()
    }

    @Test("The user stays in a tab, unless the next page asks for another one", arguments: ["", "selection='inbox'"], [false, true])
    func selectedTab(attributes: String, asksForAnother: Bool) async throws {
        let next = asksForAnother ? "selection='inbox'" : attributes
        let site = try await Site([
            "/": Self.tabs(inbox: Self.screen("Messages"), settings: Self.screen("Options", linkTo: "/a"), attributes: attributes),
            "/a": Self.tabs(inbox: Self.screen("Messages"), settings: Self.screen("Account"), attributes: next),
        ])
        try await site.choose(tab: "Settings")
        #expect(await waitUntil { site.fields == ["Options"] })
        try site.tap("/a")
        // It only asks for another tab if the page before has not said the same.
        let stays = next == attributes
        #expect(await waitUntil { site.path == "/a" && site.fields == [stays ? "Account" : "Messages"] })
        #expect(site.selectedTab == (stays ? "Settings" : "Inbox"))
        await site.close()
    }

    @Test("A stack with the same id is the same one, wherever it is")
    func stackWithID() async throws {
        let site = try await Site([
            "/": "<VStack><NavigationStack id='main'>\(Self.screen("One", linkTo: "/2"))</NavigationStack></VStack>",
            "/2": "<HStack><VStack><NavigationStack id='main'>\(Self.screen("Two"))</NavigationStack></VStack></HStack>",
        ])
        try site.tap("/2")
        #expect(await waitUntil { site.fields == ["Two"] && site.hasBackButton })
        #expect(site.session.navigation.path.isEmpty)
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["One"] && site.path == "/" })
        await site.close()
    }

    /// Two stacks next to each other, and what every page has in both.
    private static func columns(_ left: String, _ right: String) -> String {
        "<HStack><NavigationStack id='l'>\(left)</NavigationStack><NavigationStack id='r'>\(right)</NavigationStack></HStack>"
    }

    @Test("A page that another stack has left comes back when it is touched")
    func stacksSideBySide() async throws {
        let site = try await Site([
            "/": Self.columns(Self.screen("L", linkTo: "/l1"), Self.screen("R", linkTo: "/r1")),
            "/l1": Self.columns(Self.screen("L1", linkTo: "/l2"), Self.screen("R", linkTo: "/r1")),
            "/r1": Self.columns(Self.screen("L", linkTo: "/l1"), Self.screen("R1")),
        ])
        try site.tap("/l1")
        #expect(await waitUntil { site.path == "/l1" && site.texts(in: "l") == ["L1"] })
        let left = try #require(site.stack("l"))
        try site.tap("/r1")
        #expect(await waitUntil { site.path == "/r1" && site.texts(in: "l") == ["L1"] && site.texts(in: "r") == ["R1"] })
        site.session.navigation.use(innerStack: left)
        #expect(await waitUntil { site.path == "/l1" && site.texts(in: "l") == ["L1"] && site.texts(in: "r") == ["R1"] })
        #expect(!site.isFrozen("/l2"))
        await site.close()
    }

    /// SwiftUI ends the app when two columns of a window have a back button.
    @Test("Each column can have a page, and only the one that the user is in has a back button")
    func pagesInColumns() async throws {
        func page(_ content: String, _ detail: String) -> String {
            """
            <NavigationSplitView>
                <Text template="sidebar">Boxes</Text>
                <NavigationStack template="content">\(content)</NavigationStack>
                <NavigationStack template="detail">\(detail)</NavigationStack>
            </NavigationSplitView>
            """
        }
        let site = try await Site([
            "/": page(Self.screen("List", linkTo: "/list"), Self.screen("Letter", linkTo: "/letter")),
            "/list": page(Self.screen("Next List"), Self.screen("Letter", linkTo: "/letter")),
            "/letter": page(Self.screen("List", linkTo: "/list"), Self.screen("Next Letter")),
        ])
        #expect(await waitUntil { Set(site.fields) == ["List", "Letter"] })
        try site.tap("/list")
        #expect(await waitUntil { Set(site.fields) == ["Next List", "Letter"] && site.hasBackButton })
        try site.tap("/letter")
        #expect(await waitUntil { Set(site.fields) == ["Next List", "Next Letter"] && site.path == "/letter" })
        try await site.goBack()
        #expect(await waitUntil { Set(site.fields) == ["Next List", "Letter"] })
        site.session.navigation.use(innerStack: try #require(site.session.navigation.innerStacks.first?.id))
        #expect(await waitUntil { site.path == "/list" && site.hasBackButton && !site.isFrozen })
        try await site.goBack()
        #expect(await waitUntil { Set(site.fields) == ["List", "Letter"] && !site.hasBackButton })
        await site.close()
    }

    @Test("A page that the history has lost is still there when the user goes on with it")
    func lostPage() async throws {
        let site = try await Site(Self.mail)
        try site.tap("/42")
        #expect(await waitUntil { site.fields == ["Mail 42"] })
        try await site.choose(tab: "Settings")
        #expect(await waitUntil { site.fields == ["Options"] })
        try site.tap("/account")
        #expect(await waitUntil { site.fields == ["Account"] && site.path == "/account" })
        try await site.choose(tab: "Inbox")
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.path == "/42" })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Messages"] && site.path == "/" && !site.isFrozen })
        // With a new page, everything after this place in the history is gone. The server could not send the account again.
        site.host.registerFailingRoute("/account", statusCode: 500, message: "Broken")
        try site.tap("/42")
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.path == "/42" && !site.isFrozen })
        try await site.choose(tab: "Settings")
        #expect(await waitUntil { site.fields == ["Account"] && site.path == "/account" && !site.isFrozen })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Options"] && site.path == "/42" && !site.isFrozen })
        await site.close()
    }

    @Test("A link opens its own view in the stack, and a page in front of it does not close it")
    func linkWithDestination() async throws {
        let site = try await Site([
            "/": "<NavigationStack>\(Self.linkWithDestination)</NavigationStack>",
            "/2": "<NavigationStack>\(Self.screen("Second"))</NavigationStack>",
        ])
        try site.press("Open")
        #expect(await waitUntil { site.fields == ["Inside"] && site.hasBackButton })
        try site.tap("/2")
        #expect(await waitUntil { site.fields == ["Second"] })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Inside"] && site.path == "/" })
        try await site.goBack()
        #expect(await waitUntil { site.fields.isEmpty && !site.hasBackButton })
        // The engine has not moved, and the link works again.
        try site.press("Open")
        #expect(await waitUntil { site.fields == ["Inside"] })
        await site.close()
    }

    @Test("A link opens its own view in front of the tabs, if the tab has no stack")
    func linkInTab() async throws {
        let site = try await Site(["/": """
        <TabView>
            <Tab title="Inbox" value="a"><VStack><TextField prompt="Messages"/>\(Self.linkWithDestination)</VStack></Tab>
        </TabView>
        """])
        #expect(await waitUntil { site.fields == ["Messages"] })
        try site.press("Open")
        #expect(await waitUntil { site.fields == ["Inside"] && site.hasBackButton })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Messages"] && !site.hasBackButton })
        await site.close()
    }

    @Test("A link in a column opens its own view in the next column, as in SwiftUI")
    func linkInColumn() async throws {
        let site = try await Site(["/": """
        <NavigationSplitView>
            <VStack template="sidebar"><TextField prompt="Boxes"/>\(Self.linkWithDestination)</VStack>
            <TextField template="detail" prompt="Letter"/>
        </NavigationSplitView>
        """])
        #expect(await waitUntil { Set(site.fields) == ["Boxes", "Letter"] })
        try site.press("Open")
        #expect(await waitUntil { Set(site.fields) == ["Boxes", "Inside"] })
        #expect(!site.hasBackButton)
        await site.close()
    }

    @Test("A stack in something that the page opens is not one of the page")
    func stackInSheetOfStyle() async throws {
        let site = try await Site(["/": """
        <NavigationStack>
            <VStack open="true" style="sheet(isPresented: attr(open), content: :form).navigationTitle('Page')">
                <TextField prompt="Page"/>
                <NavigationStack template="form">\(Self.screen("Form"))</NavigationStack>
            </VStack>
        </NavigationStack>
        """])
        #expect(await waitUntil { site.sheetFields == ["Form"] && site.title == "Page" })
        #expect(site.session.layers == [.stack(from: 0)])
        await site.close()
    }

    // MARK: - Pages with Stacks of Their Own

    @Test("A page with tabs has a back button, too, if it is not the first one")
    func tabsAfterAnotherPage() async throws {
        let site = try await Site([
            "/": Self.screen("Login", linkTo: "/home"),
            "/home": Self.tabs(inbox: Self.screen("Messages", linkTo: "/42"), settings: Self.screen("Options")),
            "/42": Self.tabs(inbox: Self.screen("Mail 42"), settings: Self.screen("Options")),
        ])
        try site.tap("/home")
        #expect(await waitUntil { site.fields == ["Messages"] && site.tabs.count == 2 && site.ownBackButton != nil })
        #expect(site.session.layers == [.stack(from: 0), .page(1), .stack(from: 2)])
        try site.tap("/42")
        #expect(await waitUntil { site.fields == ["Mail 42"] && site.hasBackButton && site.ownBackButton == nil })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["Messages"] && site.path == "/home" && site.ownBackButton != nil })
        #expect(try #require(site.ownBackButton).press())
        #expect(await waitUntil { site.fields == ["Login"] && site.path == "/" && site.tabs.isEmpty })
        // On an iPhone the layers slide out, and SwiftUI still asks for what is in them.
        #expect(site.session.stackItems(in: .client(from: 2)).isEmpty)
        await site.close()
    }

    @Test("Several elements at the top of a stack in a tab have one back button together")
    func backButtonOfSeveralElements() async throws {
        let site = try await Site([
            "/": Self.screen("Login"),
            "/home": Self.tabs(inbox: "<TextField prompt='One'/><TextField prompt='Two'/>", settings: Self.screen("Options")),
        ])
        site.open("/home")
        #expect(await waitUntil { site.fields == ["One", "Two"] && site.ownBackButton != nil })
        let buttons = site.window.toolbarAccessibilityElements.flatMap(\.all).filter { $0.role.hasPrefix("AXButton") }
        #expect(buttons.filter { $0.label == "Back" }.count == 1)
        await site.close()
    }

    // MARK: - Pages That Leave Memory

    enum Loss: CaseIterable { case memoryIsShort, tooManyPages }

    @Test("When the first page leaves memory, the page in front keeps its views and the keyboard", arguments: [
        tabs(inbox: screen("Inbox"), settings: screen("Settings")),
        "<TabView><Tab title='Inbox' value='inbox'>\(screen("Inbox"))</Tab></TabView>",
        "<NavigationSplitView>\(screen("Boxes"))\(screen("Letter"))</NavigationSplitView>",
        "<Text>Saved</Text><NavigationStack>\(screen("Form"))</NavigationStack>",
        "<NavigationStack>\(screen("List"))</NavigationStack>",
    ])
    func firstPageLeavesMemory(page: String) async throws {
        try await expectNoteStays(in: Site(["/": page]), after: .memoryIsShort)
    }

    @Test("The same with a page of tabs that is not the first one", arguments: Loss.allCases)
    func tabsLeaveMemory(loss: Loss) async throws {
        let site = try await Site([
            "/": Self.screen("Login"), "/home": Self.tabs(inbox: Self.screen("Inbox"), settings: Self.screen("Settings")),
        ])
        site.open("/home")
        #expect(await waitUntil { site.fields == ["Inbox"] && site.ownBackButton != nil })
        try await expectNoteStays(in: site, after: loss)
    }

    /// The view is in the stack only as long as the client has the page of the link.
    @Test("The same with the view of a link between them, which is still there when the user comes back", arguments: Loss.allCases)
    func viewOfLinkLeavesMemory(loss: Loss) async throws {
        let site = try await Site(["/": "<VStack>\(Self.screen("List"))\(Self.linkWithDestination)</VStack>"])
        try site.press("Open")
        #expect(await waitUntil { site.fields == ["Inside"] })
        try await expectNoteStays(in: site, after: loss)
    }

    /// Opens another page, takes away what is behind it, and goes back.
    private func expectNoteStays(in site: Site, after loss: Loss) async throws {
        let (path, fields) = (site.path, await waitUntilStill { site.fields })
        site.show(Self.screen("Note"), at: "/note", as: .push)
        #expect(await waitUntil { site.fields == ["Note"] && site.hasBackButton })
        let field = try #require(site.field)
        site.window.window.makeFirstResponder(field)

        switch loss {
        case .memoryIsShort: site.session.handleMemoryPressure()
        case .tooManyPages: site.session.navigation.maxCoveredPages = 0
        }
        _ = await waitUntilStill {
            site.window.layout()
            return site.field.map(ObjectIdentifier.init)
        }
        #expect(site.field === field)
        #expect(field.currentEditor() != nil)

        try await site.goBack()
        #expect(await waitUntil { site.path == path && site.fields == fields })
        await site.close()
    }

    // MARK: - Sheets

    @Test("A page opens in the stack of a sheet, and closing the sheet leaves both")
    func pageInSheet() async throws {
        let site = try await Site(["/": Self.screen("Behind")])
        site.show("<NavigationStack>\(Self.screen("Sheet", linkTo: "/2"))</NavigationStack>", at: "/sheet", as: .sheet)
        #expect(await waitUntil { site.sheetFields == ["Sheet"] })
        site.host.registerRoute("/2", vml: "<NavigationStack>\(Self.screen("Second"))</NavigationStack>")
        try site.tap("/2")
        #expect(await waitUntil { site.sheetFields == ["Second"] && site.path == "/2" })
        site.session.navigation.modals.removeLast()
        #expect(await waitUntil { site.window.window.sheets.isEmpty && site.path == "/" && !site.isFrozen })
        #expect(site.fields == ["Behind"])
        await site.close()
    }

    @Test("A dialog that comes while a sheet is closing appears in what is below")
    func dialogWhileSheetCloses() async throws {
        let site = try await Site(["/": Self.screen("Behind")])
        site.show(Self.screen("Sheet"), at: "/sheet", as: .sheet)
        #expect(await waitUntil { site.sheetFields == ["Sheet"] })
        await site.host.goBack(tabID: site.session.id)
        site.host.emitDialog(FyreDialogRequest(
            id: 1, tabID: site.session.id, origin: "https://fyre.local", kind: .alert(message: "Saved")
        ))
        #expect(await waitUntil { site.sheetTexts.contains("Saved") && site.sheetFields.isEmpty })
        site.session.respondToDialog(requestID: 1, response: .accepted(text: nil))
        #expect(await waitUntil { site.window.window.sheets.isEmpty })
        await site.close()
    }

    // MARK: - Inside of an App

    @Test("In a stack of the app, a link opens its own view there")
    func linkInStackOfApp() async throws {
        let app = App()
        let site = try await Site(["/": "<NavigationStack><VStack><TextField prompt='First'/>\(Self.linkWithDestination)</VStack></NavigationStack>"]) {
            AnyView(AppScreens(app: app, place: .stack, page: $0))
        }
        app.path = ["fyre"]
        #expect(await waitUntil { site.fields == ["First"] })
        try site.press("Open")
        #expect(await waitUntil { site.fields == ["Inside"] })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["First"] })
        #expect(app.path == ["fyre"])
        await site.close()
    }

    @Test("In a stack of the app, all pages go into that one")
    func stackOfApp() async throws {
        let app = App()
        let site = try await Site([
            "/": "<NavigationStack>\(Self.screen("First", linkTo: "/tabs"))</NavigationStack>",
            "/tabs": Self.tabs(inbox: Self.screen("Messages"), settings: Self.screen("Options")),
        ]) { AnyView(AppScreens(app: app, place: .stack, page: $0)) }
        #expect(await waitUntil { site.fields == ["App"] })
        app.path = ["fyre"]
        #expect(await waitUntil { site.fields == ["First"] && site.title == "First" && site.hasBackButton })
        try site.tap("/tabs")
        #expect(await waitUntil { site.fields == ["Messages"] && site.path == "/tabs" })
        try await site.goBack()
        #expect(await waitUntil { site.fields == ["First"] && site.path == "/" && !site.isFrozen })
        #expect(app.path == ["fyre"])
        try await site.goBack()
        #expect(await waitUntil { app.path.isEmpty && site.fields == ["App"] })
        await site.close()
    }

    @Test("In a stack or a column of the app, every page opens websites the way that the app has set", arguments: PlaceInApp.allCases)
    func websiteInApp(place: PlaceInApp) async throws {
        let app = App()
        let site = try await Site([
            "/": "<NavigationStack>\(Self.screen("First", linkTo: "/2"))</NavigationStack>",
            "/2": "<Link destination='https://other.example/'><Text>Website</Text></Link>",
        ]) { page in
            let page = page.environment(\.openURL, OpenURLAction { url in
                app.websites.append(url)
                return .handled
            })
            // Without the action around the stack, a mistake would open the browser of whoever works on this Mac.
            return AnyView(AppScreens(app: app, place: place, page: page).environment(\.openURL, OpenURLAction { _ in .handled }))
        }
        app.path = ["fyre"]
        #expect(await waitUntil { site.fields == ["First"] })
        try site.tap("/2")
        #expect(await waitUntil { site.path == "/2" && site.isEnabled("Website") == true })
        try site.press("Website")
        #expect(await waitUntil { app.websites == [URL(string: "https://other.example/")] })
        await site.close()
    }

    @Test("The developer hears of it when the stack of the app does not show a page")
    func pageThatStackDoesNotShow() async throws {
        let host = LocalVMLMockHost()
        for path in ["/", "/2"] { host.registerRoute(path, vml: "<Text>\(path)</Text>") }
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: Site.url("/"))
        #expect(await waitUntil { session.navigation.activeURL == Site.url("/") })
        session.presentationWatchdogDelay = .milliseconds(40)
        session.placeInApp = .stack
        session.noteFyreViewMounted(true)
        session.navigate(to: Site.url("/2"), presentationHint: .push)
        #expect(await waitUntil { session.debugDiagnostics.map(\.code) == ["FYRE-NAV-001"] })
        session.noteFyreViewMounted(false)
        await engine.shutdown()
    }

    enum PlaceInApp: CaseIterable { case stack, column, stackInColumn }

    @Test("A page that covers the whole FyreView has all that a page needs", arguments: PlaceInApp.allCases)
    func pageAboveFyreView(place: PlaceInApp) async throws {
        let app = App()
        app.path = ["fyre"]
        let tab = try await TestTab(.stack("<TextField prompt='Home'/>")) {
            AnyView(AppScreens(app: app, place: place, page: $0).environment(\.scenePhase, .active))
        }
        func fields() -> [String?] { tab.window.all(NSTextField.self).filter(\.isEditable).map(\.placeholder) }
        #expect(await waitUntil { fields() == ["Home"] })
        try tab.show(.plain("<TextField prompt='Detail'/>"), key: "detail", index: 1)
        #expect(await waitUntil { fields() == ["Detail"] && tab.isTopOfStack("detail") })
        await tab.settle()
        #expect(await waitUntil { tab.host.visibility(for: tab.session.id) == true })

        tab.window.window.makeFirstResponder(nil)
        tab.window.send(.keyDown, typing: "a", keyCode: 0)
        #expect(await waitUntil {
            tab.host.recordedInputs.contains { if case .key(_, "a", _, _, _) = $0.event { true } else { false } }
        })

        tab.host.emitDialog(FyreDialogRequest(
            id: 1, tabID: tab.session.id, origin: "https://fyre.local", kind: .alert(message: "Saved")
        ))
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        tab.session.respondToDialog(requestID: 1, response: .accepted(text: nil))
        #expect(await waitUntil { tab.window.window.sheets.isEmpty })

        try tab.show(.plain("<Text>Sheet</Text>"), key: "sheet", index: 2, hint: .sheet)
        #expect(await waitUntil { tab.window.window.sheets.count == 1 })
        tab.session.navigation.modals.removeLast()
        try tab.show(.plain("<TextField prompt='Detail'/>"), key: "detail", index: 1)
        #expect(await waitUntil { tab.window.window.sheets.isEmpty && fields() == ["Detail"] })

        tab.session.navigation.path = []
        try tab.show(.stack("<TextField prompt='Home'/>"), key: "home", index: 0)
        #expect(await waitUntil { fields() == ["Home"] && tab.isTopOfStack("home") })
        #expect(await waitUntil { tab.host.visibility(for: tab.session.id) == true })
        await tab.close()
    }

    @Test("In an app, a page that opens as soon as the user has left the last one is there", arguments: PlaceInApp.allCases)
    func nextPageInApp(place: PlaceInApp) async throws {
        let app = App()
        app.path = ["fyre"]
        let site = try await Site([
            "/": "<NavigationStack>\(Self.screen("First"))</NavigationStack>",
            "/2": Self.screen("Second"),
            "/3": Self.screen("Third"),
        ]) { AnyView(AppScreens(app: app, place: place, page: $0)) }
        #expect(await waitUntil { site.fields == ["First"] })
        for _ in 1...2 {
            for (path, title) in [("/2", "Second"), ("/3", "Third")] {
                site.session.setStackItems([], in: .app)
                site.open(path)
                #expect(await waitUntil { site.path == path && site.fields == [title] }, "\(site.path ?? "") \(site.fields)")
            }
        }
        await site.close()
    }

    @Test("A sheet that opens together with its page opens only once", arguments: PlaceInApp.allCases)
    func sheetWithItsPage(place: PlaceInApp) async throws {
        let app = App()
        app.path = ["fyre"]
        let tab = try await TestTab(.stack("<Text>Home</Text>")) { AnyView(AppScreens(app: app, place: place, page: $0)) }
        let count = Mutex(0)
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willBeginSheetNotification, object: tab.window.window, queue: nil
        ) { _ in count.withLock { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }

        try tab.show(.plain("<Text>Detail</Text>"), key: "detail", index: 1)
        try tab.show(.plain("<Text>Sheet</Text>"), key: "sheet", index: 2, hint: .sheet)
        #expect(await waitUntil { tab.session.isDestinationMounted("detail") && tab.window.window.sheets.count == 1 })
        await tab.settle()
        #expect(count.withLock { $0 } == 1)
        await tab.close()
    }

    /// `HoldTests` and `PagesAtOnceTests` have the reasons: SwiftUI and UIKit on an iPhone, an iPad or an Apple TV.
    @Test("What opens in a stack waits until what closes there has gone")
    func oneChangeAfterTheOther() async {
        @MainActor
        final class Page {
            var isFirstOpen = true
            var isSecondOpen = false
        }
        let (page, stack) = (Page(), NativeStack())
        let first = ShownPath(Binding(get: { page.isFirstOpen }, set: { page.isFirstOpen = $0 }), in: stack) { 0 }
        let second = ShownPath(Binding(get: { page.isSecondOpen }, set: { page.isSecondOpen = $0 }), in: stack) { 0 }
        #expect(first.path)
        #expect(await waitUntil { stack.canChange(for: first) })

        // Nobody knows which of the two SwiftUI asks first.
        for isFirstAskedFirst in [true, false] {
            (page.isFirstOpen, page.isSecondOpen) = (false, true)
            if isFirstAskedFirst { #expect(!first.path && !second.path) } else { #expect(!second.path && !first.path) }
            // SwiftUI can also write again that there is nothing. That is no step of the user.
            second.path = false
            #expect(page.isSecondOpen)
            #expect(await waitUntil { second.path })

            second.path = false
            #expect(!page.isSecondOpen)
            page.isFirstOpen = true
            #expect(await waitUntil { first.path })
            #expect(await waitUntil { stack.canChange(for: first) })
        }
    }

    /// Why a path changes, and whether it is a whole one or what a `navigationDestination` opens.
    enum Reason: CaseIterable { case push, inPlace, inPlaceInDestination }

    @Test("A path that has to wait for the stack slides in after a push, and not if a page has come in place of another one", arguments: Reason.allCases)
    func latePath(reason: Reason) async throws {
        let session = try await FyreEngine(host: ProgrammaticMockHost()).openTab()
        let (wanted, stack) = (WantedPath(), NativeStack())
        let follower = PathFollower(wanted: wanted, session: session, stack: stack, isWhole: reason != .inPlaceInDestination)
        let window = HostedWindow(follower, size: CGSize(width: 100, height: 100))
        #expect(await waitUntil { window.hasAppeared })
        func change(to page: Int) {
            wanted.path = [page]
            if reason != .push { session.changesInPlace += 1 }
            window.layout()
        }
        wanted.path = [1]
        window.layout()
        #expect(wanted.shown.map(\.path) == [[1]])
        // The stack still has to do that, so this one waits.
        change(to: 2)
        #expect(wanted.shown.map(\.path) == [[1]])
        #expect(await waitUntil { wanted.shown.last?.path == [2] })

        let other = ShownPath(.constant([0]), in: stack) { 0 }
        #expect(await waitUntil { stack.canChange(for: other) })
        change(to: 3)
        #expect(wanted.shown.last?.path == [3])
        // Without a slide, a whole path has nothing to wait for. SwiftUI could still lose what a `navigationDestination` opens.
        change(to: 4)
        #expect(wanted.shown.last?.path == (reason == .inPlace ? [4] : [3]))
        #expect(await waitUntil { wanted.shown.last?.path == [4] })
        #expect(wanted.shown.map(\.isAnimated) == [true] + Array(repeating: reason == .push, count: 3))
        window.close()
        await session.engine.shutdown()
    }
}

/// What a tab wants to show, and what a native stack gets of that.
@MainActor
@Observable
private final class WantedPath {
    var path: [Int] = []
    @ObservationIgnored var shown: [(path: [Int], isAnimated: Bool)] = []
}

private struct PathFollower: View {
    let wanted: WantedPath
    let session: FyreTabSession
    let stack: NativeStack
    let isWhole: Bool

    var body: some View {
        @Bindable var wanted = wanted
        let follower = FollowsTab($wanted.path, of: session, in: stack, changesAtOnce: isWhole) { path, _ in
            PathReader(path: path, wanted: wanted, isWhole: isWhole)
        }
        if isWhole { follower.modifier(ChangesInPlace(session: session)) } else { follower }
    }
}

/// Notes each path, and whether it slides. For that, a `NavigationStack` asks the update that brings its path, and a `navigationDestination` its
/// binding.
private struct PathReader: NSViewRepresentable {
    let path: Binding<[Int]>
    let wanted: WantedPath
    let isWhole: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let page = path.wrappedValue
        guard page != wanted.shown.last?.path ?? [] else { return }
        let transaction = isWhole ? context.transaction : path.transaction
        wanted.shown.append((page, !transaction.disablesAnimations))
    }
}

/// An app that shows Fyre on a screen that it has pushed, or next to a sidebar.
@Observable
private final class App {
    var path: [String] = []
    var websites: [URL] = []
}

private struct AppScreens<Page: View>: View {
    @Bindable var app: App
    let place: StackTests.PlaceInApp
    let page: Page

    var body: some View {
        switch place {
        case .stack: stack(around: page)
        case .column: split(page)
        case .stackInColumn: split(stack(around: page))
        }
    }

    private func split(_ detail: some View) -> some View {
        SwiftUI.NavigationSplitView { SwiftUI.Text("Sidebar") } detail: { detail }
    }

    private func stack(around page: some View) -> some View {
        SwiftUI.NavigationStack(path: $app.path) {
            SwiftUI.TextField("App", text: .constant("")).navigationDestination(for: String.self) { _ in page }
        }
    }
}

/// An app in a window, and its server.
@MainActor
private final class Site {
    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<AnyView>

    init(_ pages: [String: String], around: (FyreView) -> AnyView = { AnyView($0) }) async throws {
        for (path, page) in pages { host.registerRoute(path, vml: page) }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Site.url("/"))
        window = HostedWindow(around(FyreView(session: session)), size: CGSize(width: 600, height: 400))
        _ = await waitUntil(timeout: .seconds(3)) { !self.texts.isEmpty }
    }

    static func url(_ path: String) -> URL { URL(string: "https://fyre.local\(path)")! }

    func open(_ path: String) { session.navigate(to: Self.url(path), presentationHint: .push) }

    func show(_ page: String, at path: String, as hint: FyrePresentationHint) {
        _ = host.loadVML(page, into: session.id, url: Self.url(path), presentationHint: hint)
    }

    /// The address of the page that the engine has now.
    var path: String? { session.pageURL?.path() }
    var texts: [String] { texts(in: window.accessibilityElements) }
    var sheetTexts: [String] { texts(in: window.sheetAccessibilityElements) }
    var title: String { window.window.title }
    var fields: [String] { fields(in: [window.window.contentView]) }
    var field: NSTextField? { window.all(NSTextField.self).first(where: \.isEditable) }
    var sheetFields: [String] { fields(in: window.window.sheets.map(\.contentView)) }

    private func fields(in views: [NSView?]) -> [String] {
        var found: [String] = []
        var views = views.compactMap(\.self)
        while let view = views.popLast() {
            if let field = view as? NSTextField, field.isEditable, let placeholder = field.placeholder { found.append(placeholder) }
            views += view.subviews.reversed()
        }
        return found
    }

    /// The texts of the page in front of a stack.
    func texts(in stackID: String) -> [String] {
        guard let id = stack(stackID) else { return [] }
        let entry = session.navigation.innerStack(id)?.path.last
        let page = session.page(for: entry ?? session.navigation.topPlace.map(session.navigation.frontEntry))
        return page.innerStack(id).map { $0.renderableChildren.compactMap { $0.children.first?.attributes["prompt"] } } ?? []
    }

    func stack(_ id: String) -> FyreNodeID? { session.store.navigationContainers.first { $0.explicitID == id }?.viewID }

    /// Whether nobody can use the page that the engine has now.
    var isFrozen: Bool { session.store.root.map(session.isFrozen(pageWith:)) != false }

    /// The back button of a page that no native stack has.
    var ownBackButton: AccessibilityElement? {
        window.toolbarAccessibilityElements.flatMap(\.all).first { $0.role.hasPrefix("AXButton") && $0.label == "Back" && !hasBackButton }
    }

    private var tabBar: NSSegmentedControl? {
        var views = (window.window.toolbar?.items ?? []).compactMap(\.view)
        while let view = views.popLast() {
            // The back button can be one, too, but it has no text.
            if let tabBar = view as? NSSegmentedControl, tabBar.segmentCount > 1 { return tabBar }
            views += view.subviews
        }
        return nil
    }
    var tabs: [String] { tabBar.map { bar in (0..<bar.segmentCount).compactMap(bar.label) } ?? [] }
    var selectedTab: String? { tabBar.flatMap { $0.label(forSegment: $0.selectedSegment) } }

    /// The page takes the choice only when SwiftUI has drawn what the engine has sent last.
    func choose(tab: String) async throws {
        let index = try #require(tabs.firstIndex(of: tab))
        #expect(await waitUntil {
            guard let tabBar else { return false }
            tabBar.selectedSegment = index
            tabBar.sendAction(tabBar.action, to: tabBar.target)
            return session.store.navigationContainers.first { $0.tagName == "TabView" }?.shownTab == tab.lowercased()
        })
    }

    func tap(_ path: String) throws {
        let link = try #require(node(path))
        #expect(!isFrozen(path))
        FyreControlHelpers.activate(link, session: session, isFrozenSnapshot: false)
    }

    /// Presses the button or the link with this text.
    func press(_ label: String) throws { #expect(try #require(button(label)).press()) }

    func isEnabled(_ label: String) -> Bool? { button(label)?.isEnabled }

    private func button(_ label: String) -> AccessibilityElement? {
        window.accessibilityElements.flatMap(\.all).first { ["AXButton", "AXLink"].contains($0.role) && $0.label == label }
    }

    /// Whether nobody can use the link to `path` now.
    func isFrozen(_ path: String) -> Bool { node(path).map(session.isFrozen(pageWith:)) != false }

    private func node(_ id: String) -> FyreNode? {
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast() {
            if node.explicitID == id { return node }
            stack += node.children
        }
        return nil
    }

    func goBack() async throws { try await window.pressBack() }

    var hasBackButton: Bool { window.backItem != nil }

    private func texts(in elements: [AccessibilityElement]) -> [String] {
        elements.flatMap(\.all).filter { $0.role == "AXStaticText" }.compactMap { $0.value ?? $0.label }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

extension NSTextField {
    fileprivate var placeholder: String? { placeholderString ?? placeholderAttributedString?.string }
}
#endif
