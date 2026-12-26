#if os(macOS) || os(iOS)
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Moves a pointer over a page, and over the same views in SwiftUI. Only the window of the test hears of it.
@MainActor
@Suite("Pointer", .oneAtATime)
struct PointerTests {
    @Test("A row has the style of its :hover rule while the pointer is over it, and keeps it on the text in the row")
    func hoverRule() async throws {
        let page = try await StyledPage(".row:hover { background(.yellow); }", ["/": """
        <VStack>
            <HStack id="row" class="row" style="frame(width: 150)"><Text>Order</Text><Spacer /><Text>80</Text></HStack>
            <Text id="below" style="frame(height: 50)">Below</Text>
        </VStack>
        """])
        let row = try #require(page.node("row")), below = try #require(page.node("below"))
        let start = row.box
        page.window.movePointer(to: start.middle)
        #expect(await waitUntil { row.resolvedStyleStatements?.first == "background(.yellow)" })
        // The style has a new modifier, so SwiftUI has built the row anew below the pointer.
        for x in stride(from: start.minX + 2, to: start.maxX, by: 4) {
            page.window.movePointer(to: CGPoint(x: x, y: start.midY))
            for _ in 0..<3 { await Task.yield() }
        }
        page.window.movePointer(to: CGPoint(x: start.midX, y: below.box.midY))
        #expect(await waitUntil { row.resolvedStyleStatements?.count == 1 })
        #expect(page.changes(of: row) == [true, false])
        await page.close()
    }

    @Test("An element that hides under the pointer does not come and go forever while the pointer rests")
    func hidesUnderPointer() async throws {
        let page = try await StyledPage("#it:hover { hidden(); }", [
            "/": "<Text id='it' style='frame(width: 100, height: 100)'>Hint</Text>",
        ])
        let hint = try #require(page.node("it"))
        page.window.movePointer(to: hint.box.middle)
        #expect(await waitUntil { page.changes(of: hint).count >= 2 })
        for _ in 0..<10 {
            // Then SwiftUI has shown the last change, and the page looks again what is under the pointer.
            await page.session.measure()
            #expect(await waitUntil { hint.resolvedStyleStatements?.contains("hidden()") == false })
        }
        // It may come back once, because SwiftUI has built its view anew.
        #expect(page.changes(of: hint).count <= 4)
        await page.close()
    }

    @Test("The pointer rests while the user opens a page and comes back", arguments: [
        "<NavigationStack>_</NavigationStack>",
        "<TabView><Tab title='One' value='one'><NavigationStack>_</NavigationStack></Tab></TabView>",
    ])
    func returnToPage(containers: String) async throws {
        let box = "style='frame(maxWidth: .infinity, maxHeight: .infinity)'"
        let page = try await StyledPage("Text:hover { bold(); }", [
            "/": "<NavigationStack><Text id='home' \(box)>Home</Text></NavigationStack>",
            "/detail": containers.replacing("_", with: "<Text id='detail' \(box)>Detail</Text>"),
        ], size: CGSize(width: 300, height: 500))
        func isBold(_ id: String) -> Bool { page.node(id)?.resolvedStyleStatements?.contains("bold()") == true }
        let home = try #require(page.node("home"))
        page.window.movePointer(to: home.box.middle)
        #expect(await waitUntil { isBold("home") })

        page.session.navigate(to: URL(string: "https://fyre.local/detail")!, presentationHint: .push)
        #expect(await waitUntil { isBold("detail") })
        page.session.goBack()
        #expect(await waitUntil { isBold("home") })
        // The engine has kept the page, and forgets with each page where the pointer was. If the next page takes a moment, its screen is already
        // there without it, and then the pointer is not over this page any more.
        #expect(page.node("home") === home)
        #expect([[true, true], [true, false, true]].contains(page.changes(of: home)))
        await page.close()
    }

    @Test("Where the app has something in front of the page, the pointer is not over the page")
    func somethingInFront() async throws {
        let page = try await PointerPage("<Color id='it' />", inFront: Color.red.frame(width: 60))
        let middle = page.box("it").middle
        let points = [middle, CGPoint(x: middle.x + 40, y: middle.y), middle]
        #expect(await page.isOver("it", at: points) == [false, true, false])
        await page.close()
    }

    #if os(macOS)
    @Test("VoiceOver finds the element under the pointer")
    func voiceOver() async throws {
        let page = try await PointerPage("<Text id='it' style='frame(width: 100, height: 100)'>Hello</Text>")
        #expect(page.window.accessibilityElement(at: page.box("it").middle)?.value == "Hello")
        await page.close()
    }

    @Test("When another window comes in front, the pointer is no longer over the page, also after a change of the page")
    func coveredWindow() async throws {
        let page = try await PointerPage("<Text id='it' style='frame(width: 100, height: 100)'>A</Text>")
        let middle = page.box("it").middle
        #expect(await page.isOver("it", at: [middle]) == [true])
        page.window.movePointer(to: middle, isCovered: true)
        #expect(await waitUntil { page.elementsBelowPointer == [] })
        try page.show("<Text id='next' style='frame(width: 100, height: 100)'>B</Text>")
        page.host.emitHover(tabID: page.session.id, isWanted: true)
        #expect(await waitUntil { page.isShown("next") })
        for _ in 0..<10 { await page.session.measure() }
        #expect(page.elementsBelowPointer == [])
        #expect(await page.isOver("next", at: [middle]) == [true])
        await page.close()
    }

    @Test("A page that appears below a resting pointer knows that at once, as a view in SwiftUI does")
    func appearsBelowPointer() async throws {
        var isOver = false
        let stock = HostedWindow(AnyView(EmptyView()), size: PointerPage.size)
        stock.movePointer(to: CGPoint(x: 100, y: 100))
        stock.hosting.rootView = HostedRoot(content: AnyView(Color.red.onHover { isOver = $0 }))
        #expect(await waitUntil { isOver })
        stock.close()

        let page = try await PointerPage("<Text id='it' style='frame(width: 100, height: 100)'>A</Text>", needsPointer: false)
        let content = page.window.hosting.rootView, middle = page.box("it").middle
        page.window.hosting.rootView = HostedRoot(content: AnyView(EmptyView()))
        #expect(await waitUntil { !page.isShown("it") })
        page.window.movePointer(to: middle)
        page.host.emitHover(tabID: page.session.id, isWanted: true)
        #expect(await waitUntil { page.session.isPointerWanted })
        page.window.hosting.rootView = content
        #expect(await waitUntil { page.elementsBelowPointer.contains(page.id("it")) })
        await page.close()
    }

    @Test("SwiftUI itself does not follow the pointer in a page, because it would look through all views at every move")
    func swiftUIDoesNotFollow() async throws {
        let page = try await PointerPage("<Text id='it'>A</Text>")
        let stock = HostedWindow(Text("A"), size: PointerPage.size)
        #expect(await waitUntil { stock.hasAppeared })
        #expect(page.window.hosting.trackingAreas.count == stock.hosting.trackingAreas.count)
        stock.close()
        await page.close()
    }
    #endif

    // MARK: - The same as in SwiftUI

    /// An element with the id "it", and the same view with an `onHover`.
    struct Example: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let vml: String
        let view: @MainActor @Sendable (@escaping (Bool) -> Void) -> AnyView

        init<V: View>(
            _ name: String,
            _ vml: String,
            @ViewBuilder view: @escaping @MainActor @Sendable (@escaping (Bool) -> Void) -> V
        ) {
            testDescription = name
            self.vml = vml
            self.view = { AnyView(view($0)) }
        }

        /// `front` is in front of a yellow box, which is "it".
        static func behind<V: View>(
            _ name: String, _ front: String, @ViewBuilder view: @escaping @MainActor @Sendable () -> V
        ) -> Example {
            Example(name, "<ZStack><Rectangle id='it' style='fill(.yellow).frame(width: 140, height: 100)' />\(front)</ZStack>") { log in
                ZStack {
                    Rectangle().fill(.yellow).frame(width: 140, height: 100).onHover(perform: log)
                    view()
                }
            }
        }
    }

    @Test("The pointer is over an element where it is over the same view in SwiftUI", arguments: [
        Example("A gap in a row", "<HStack id='it' style='frame(width: 150)'><Text>A</Text><Spacer /><Text>B</Text></HStack>") { log in
            HStack { Text("A"); Spacer(); Text("B") }.frame(width: 150).onHover(perform: log)
        },
        Example("An element without a view of its own", "<VStack><Group id='it'><Text>A</Text><Text>B</Text></Group><Text>C</Text></VStack>") { log in
            VStack { Group { Text("A"); Text("B") }.onHover(perform: log); Text("C") }
        },
        Example("Larger than its place", "<Rectangle id='it' style='fill(.yellow).frame(width: 60, height: 60).scaleEffect(2)' />") { log in
            Rectangle().fill(.yellow).frame(width: 60, height: 60).scaleEffect(2).onHover(perform: log)
        },
        Example("Smaller than its place", "<Rectangle id='it' style='fill(.yellow).frame(width: 120, height: 120).scaleEffect(0.5)' />") { log in
            Rectangle().fill(.yellow).frame(width: 120, height: 120).scaleEffect(0.5).onHover(perform: log)
        },
        Example("Next to its place", "<Rectangle id='it' style='fill(.yellow).frame(width: 60, height: 60).offset(x: 50, y: 20)' />") { log in
            Rectangle().fill(.yellow).frame(width: 60, height: 60).offset(x: 50, y: 20).onHover(perform: log)
        },
        Example("In front with a zIndex", """
        <ZStack><Rectangle id='it' style='fill(.yellow).frame(width: 60, height: 60).zIndex(1)' />\
        <Rectangle style='fill(.red).frame(width: 100, height: 40)' /></ZStack>
        """) { log in
            ZStack {
                Rectangle().fill(.yellow).frame(width: 60, height: 60).onHover(perform: log).zIndex(1)
                Rectangle().fill(.red).frame(width: 100, height: 40)
            }
        },
        Example("In front of the background of its stack, with a zIndex below it", """
        <VStack style='frame(width: 150, height: 150).background(.white)'>\
        <Rectangle id='it' style='fill(.yellow).frame(width: 60, height: 60).zIndex(-1)' /></VStack>
        """) { log in
            VStack { Rectangle().fill(.yellow).frame(width: 60, height: 60).onHover(perform: log).zIndex(-1) }
                .frame(width: 150, height: 150).background(.white)
        },
        Example("In front of an element that is the background", """
        <VStack style='frame(width: 150, height: 150).background(content: :back)'>\
        <Rectangle id='it' style='fill(.yellow).frame(width: 60, height: 60)' /><Rectangle template='back' /></VStack>
        """) { log in
            VStack { Rectangle().fill(.yellow).frame(width: 60, height: 60).onHover(perform: log) }
                .frame(width: 150, height: 150).background { Rectangle() }
        },
        .behind("Behind the empty space of a stack", "<VStack><Spacer /><Text>Front</Text><Spacer /></VStack>") {
            VStack { Spacer(); Text("Front"); Spacer() }
        },
        .behind("Behind a text without an element", "<VStack style='frame(width: 80, height: 60)'>Front</VStack>") {
            VStack { Text("Front") }.frame(width: 80, height: 60)
        },
        .behind("Behind a background", "<VStack style='frame(width: 80, height: 60).background(.white)'><Text>Front</Text></VStack>") {
            VStack { Text("Front") }.frame(width: 80, height: 60).background(.white)
        },
        .behind("Behind something invisible", "<Rectangle style='fill(.red).frame(width: 80, height: 60).opacity(0)' />") {
            Rectangle().fill(.red).frame(width: 80, height: 60).opacity(0)
        },
        .behind("Behind something hidden", "<Rectangle style='fill(.red).frame(width: 80, height: 60).hidden()' />") {
            Rectangle().fill(.red).frame(width: 80, height: 60).hidden()
        },
        .behind("Behind a group that lets clicks through", """
        <Group style='allowsHitTesting(false)'><Rectangle style='fill(.red).frame(width: 80, height: 60)' /></Group>
        """) {
            Group { Rectangle().fill(.red).frame(width: 80, height: 60) }.allowsHitTesting(false)
        },
        .behind("Behind something that has moved", """
        <VStack style='frame(width: 80, height: 60).background(.white).offset(x: 70)'><Text>Front</Text></VStack>
        """) {
            VStack { Text("Front") }.frame(width: 80, height: 60).background(.white).offset(x: 70)
        },
    ])
    func sameAsSwiftUI(example: Example) async throws {
        let points = stride(from: 40.0, to: 230, by: 11).flatMap { y in
            stride(from: 4.0, to: 200, by: 11).map { CGPoint(x: $0, y: y) }
        }
        var isOver = false
        let stock = HostedWindow(
            ZStack { example.view { isOver = $0 } }.frame(maxWidth: .infinity, maxHeight: .infinity), size: PointerPage.size
        )
        #expect(await waitUntil { stock.hasAppeared })
        let expected = points.map { point in
            stock.movePointer(to: point)
            return isOver
        }
        stock.close()
        // Otherwise the example shows nothing.
        #expect(Set(expected) == [true, false])

        let page = try await PointerPage(example.vml)
        let actual = await page.isOver("it", at: points)
        let wrongPoints = zip(points, zip(expected, actual)).filter { $1.0 != $1.1 }.map { "\($0): \($1.1)" }
        #expect(wrongPoints == [])
        await page.close()
    }

    // MARK: - Everywhere in a page

    @Test("The pointer is not over a row that has been scrolled out of sight", arguments: [
        "ScrollView", "List", "Section with a header that stays",
    ])
    func scrolledAway(container: String) async throws {
        let rows = (1...30).map { "<Text id='row\($0)' style='frame(height: 40)'>Row \($0)</Text>" }.joined()
        let title = "style='frame(width: 200, height: 60)'>Header</Text>"
        let vml = switch container {
        case "ScrollView":
            "<VStack spacing='0'><Text id='header' \(title)<ScrollView><VStack spacing='0'>\(rows)</VStack></ScrollView></VStack>"
        case "List":
            "<VStack spacing='0'><Text id='header' \(title)<List>\(rows)</List></VStack>"
        default:
            """
            <ScrollView><LazyVStack spacing='0' pinnedViews='sectionHeaders'>\
            <Section><Text id='header' template='header' \(title)\(rows)</Section></LazyVStack></ScrollView>
            """
        }
        let page = try await PointerPage(size: CGSize(width: 200, height: 300), vml)
        let header = page.box("header"), first = page.box("row1")
        #expect(await page.isOver("row1", at: [first.middle]) == [true])

        page.window.scroll(by: first.minY - header.maxY + 30)
        #expect(await waitUntil { page.box("row1").minY < header.maxY - 29 })
        let hidden = CGPoint(x: first.midX, y: page.box("row1").minY + 5)
        #expect(header.contains(hidden) && page.box("row1").contains(hidden))
        #expect(await page.isOver("row1", at: [hidden]) == [false])
        #expect(await page.isOver("header", at: [hidden]) == [true])
        await page.close()
    }

    @Test("The pointer is over what a page shows in its toolbar, and in a sheet or a popover until that closes", arguments: [
        "sheet(isPresented: attr(open), content: :more)", "popover(isPresented: attr(open), content: :more)", "toolbar(content: :more)",
    ])
    func otherPlaces(style: String) async throws {
        let isToolbar = style.contains("toolbar")
        let item = "<Text id='it' style='frame(width: 60, height: 20)'>More</Text>"
        // The toolbar of a smaller window has no room for the item.
        let page = try await PointerPage(size: CGSize(width: 400, height: 200), """
        <NavigationStack>
            <VStack id="opener" style="\(style)">
                <Text>Page</Text>
                \(isToolbar ? "<ToolbarItem template='more'>\(item)</ToolbarItem>" : "<VStack template='more' style='padding(20)'>\(item)</VStack>")
            </VStack>
        </NavigationStack>
        """)
        if !isToolbar { page.set("open", to: "true", of: "opener") }
        #expect(await waitUntil { page.isShown("it") })
        // The element that has opened it is around it in the page.
        #expect(await waitUntil {
            page.window.movePointerInFront(to: page.box("it").middle)
            return page.elementsBelowPointer.isSuperset(of: [page.id("it"), page.id("opener")])
        })
        if !isToolbar {
            page.set("open", to: "false", of: "opener")
            #expect(await waitUntil { !page.elementsBelowPointer.contains(page.id("it")) })
        }
        await page.close()
    }

    #if os(macOS)
    @Test("The pointer is over what a split view shows in its columns")
    func columns() async throws {
        let page = try await PointerPage(size: CGSize(width: 500, height: 200), """
        <NavigationSplitView><Text id='side' template='sidebar'>Side</Text><Text id='main'>Main</Text></NavigationSplitView>
        """)
        for column in ["side", "main", "side"] {
            #expect(await waitUntil { page.isShown(column) })
            #expect(await page.isOver(column, at: [page.box(column).middle]) == [true])
        }
        await page.close()
    }

    @Test("In a table, the pointer is only over the row that is there now")
    func table() async throws {
        // AppKit keeps the views of such rows when they leave the screen.
        let rows = (0..<200).map { "<TableRow><Text id='row\($0)'>Number \($0)</Text></TableRow>" }.joined()
        let page = try await PointerPage("<Table><TableColumn title='A' />\(rows)</Table>")
        let ids = (0..<200).map { page.id("row\($0)") }
        let table = try #require(page.window.first(NSTableView.self))
        for target in [0, 199, 100, 0, 30] {
            table.scrollRowToVisible(target)
            let visible = table.rows(in: table.visibleRect)
            for row in visible.location + 2 ..< visible.location + visible.length - 1 {
                let place = table.convert(NSPoint(x: 40, y: table.rect(ofRow: row).midY), to: nil)
                let point = CGPoint(x: place.x, y: page.window.window.frame.height - place.y)
                func rowsBelowPointer() -> [Int] { ids.indices.filter { page.elementsBelowPointer.contains(ids[$0]) } }
                #expect(await waitUntil {
                    page.window.movePointer(to: point)
                    return rowsBelowPointer() == [row]
                }, "\(rowsBelowPointer()), not \(row)")
            }
        }
        await page.close()
    }
    #endif

    @Test("The pointer is already there when a page needs it")
    func alreadyThere() async throws {
        // Before the first layout, the elements are not at their places. So this page follows the pointer at first, which only works
        // once they are.
        let page = try await PointerPage("<Text id='it' style='frame(width: 100, height: 100)'>A</Text>")
        page.host.emitHover(tabID: page.session.id, isWanted: false)
        #expect(await waitUntil { !page.session.isPointerWanted })
        #expect(await page.isOver("it", at: [page.box("it").middle]) == [false])
        page.host.emitHover(tabID: page.session.id, isWanted: true)
        #expect(await waitUntil { page.elementsBelowPointer.contains(page.id("it")) })
        await page.close()
    }

    @Test("The pointer has not moved when the next page comes")
    func nextPage() async throws {
        let page = try await PointerPage("<Text id='it' style='frame(width: 100, height: 100)'>A</Text>")
        #expect(await page.isOver("it", at: [page.box("it").middle]) == [true])
        try page.show("<Text id='next' style='frame(width: 100, height: 100)'>B</Text>")
        page.host.emitHover(tabID: page.session.id, isWanted: true)
        #expect(await waitUntil { page.elementsBelowPointer.contains(page.id("next")) })
        await page.close()
    }

    @Test("The pointer rests while the element in front goes away")
    func elementGoes() async throws {
        let page = try await PointerPage("<Color id='it' style='foregroundStyle(.yellow)' /><Color id='front' />")
        #expect(await page.isOver("it", at: [page.box("it").middle]) == [false])
        page.host.emitOps(tabID: page.session.id, ops: [.removeNode(nodeID: page.id("front"))])
        #expect(await waitUntil { page.elementsBelowPointer.contains(page.id("it")) })
        await page.close()
    }

    @Test("Under an offline screen, the pointer is over nothing")
    func offlineScreen() async throws {
        let page = try await PointerPage("<Text id='it' style='frame(width: 100, height: 100)'>A</Text>")
        let middle = page.box("it").middle
        #expect(await page.isOver("it", at: [middle]) == [true])
        page.host.emitConnectionState(tabID: page.session.id, state: .disconnected(reason: nil))
        #expect(await waitUntil { !page.elementsBelowPointer.contains(page.id("it")) })
        #expect(await page.isOver("it", at: [CGPoint(x: middle.x + 5, y: middle.y)]) == [false])
        page.host.emitConnectionState(tabID: page.session.id, state: .connected)
        #expect(await waitUntil {
            page.window.movePointer(to: middle)
            return page.elementsBelowPointer.contains(page.id("it"))
        })
        await page.close()
    }

    @Test("While a page waits for the engine, the pointer is over nothing in it")
    func frozenPage() async throws {
        let page = try await PointerPage("""
        <NavigationStack><Text id='it' style='frame(maxWidth: .infinity, maxHeight: .infinity)'>A</Text></NavigationStack>
        """)
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        page.session.sleep = { _ in for await _ in stream { break } }
        page.navigate(.committed, to: "home", index: 0)
        page.navigate(.sameDocumentPush, to: "detail", index: 1)
        page.navigate(.sameDocumentTraverse, to: "home", index: 0)
        #expect(await waitUntil { page.session.navigation.topEntry?.id == "home" && page.isFrozen })
        let middle = CGPoint(x: 100, y: 140)
        #expect(await page.isOver("it", at: [middle]) == [false])

        continuation.yield()
        #expect(await waitUntil { !page.isFrozen })
        #expect(await waitUntil {
            page.window.movePointer(to: middle)
            return page.elementsBelowPointer.contains(page.id("it"))
        })
        await page.close()
    }

    @Test("What a modifier of the element says itself also counts where the page finds no element")
    func ownModifier() async throws {
        let page = try await PointerPage("<Text id='it' style='frame(width: 60, height: 60).onHover().padding(30)'>A</Text>")
        let box = page.box("it")
        let edge = CGPoint(x: box.minX + 5, y: box.midY)
        #expect(await page.isOver("it", at: [edge, box.middle, edge]) == [true, true, true])
        let changes = page.host.recordedInputs.filter { $0.event == .hover(nodeID: page.id("it"), isHovering: false) }
        #expect(changes.isEmpty)
        await page.close()
    }
}

/// A page of the engine, with a style sheet.
@MainActor
private final class StyledPage {
    let session: FyreTabSession
    let window: HostedWindow<FyreView>
    private let engine: FyreEngine
    private let inputs = Mutex<[FyreInputEvent]>([])

    /// `pages` has the body of each page under its path. The first one has the path "/".
    init(_ style: String, _ pages: [String: String], size: CGSize = PointerPage.size) async throws {
        let host = LocalVMLMockHost()
        for (path, body) in pages {
            host.registerRoute(path, vml: """
            <vml><head><style type="text/swiftui+vss">\(style)</style></head><body>\(body)</body></vml>
            """)
        }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        window = HostedWindow(FyreView(session: session), size: size)
        host.onInput { [weak self] _, _, event in self?.inputs.withLock { $0.append(event) } }
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        // In a stack, SwiftUI first offers no space to a page.
        #expect(await waitUntil { self.session.find { $0.tagName == "Text" }?.box.isEmpty == false })
    }

    func node(_ id: String) -> FyreNode? {
        session.find { $0.explicitID == id }
    }

    /// Each time that the engine has heard whether the pointer is over the element.
    func changes(of node: FyreNode) -> [Bool] {
        inputs.withLock { $0 }.compactMap { event in
            if case .hover(node.id, let isHovering) = event { isHovering } else { nil }
        }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

/// A page that needs the pointer.
@MainActor
private final class PointerPage {
    static let size = CGSize(width: 200, height: 200)

    let host = ProgrammaticMockHost()
    let session: FyreTabSession
    let window: HostedWindow<AnyView>
    private let engine: FyreEngine
    private var questions = 0
    /// Every page has nodes with other numbers.
    private var nextID: FyreNodeID = 1

    init(size: CGSize = size, _ vml: String, needsPointer: Bool = true, inFront: some View = EmptyView()) async throws {
        let offline = "<Text template=\"disconnected\" presentation=\"replace\">Offline</Text>"
        engine = FyreEngine(host: host, lifecycleTemplateStore: FyreLifecycleTemplateStore(
            bundledTemplates: try FyreLifecycleTemplateSet(vml: offline, host: host, registry: .standard()), cacheDirectory: nil
        ))
        session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        window = HostedWindow(AnyView(FyreView(session: session).overlay { inFront }), size: size)
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        try show(vml)
        #expect(await waitUntil { self.isShown("page") && !self.box("page").isEmpty })
        guard needsPointer else { return }
        host.emitHover(tabID: session.id, isWanted: true)
        let isFollowed = await waitUntil {
            let page = self.box("page")
            self.window.movePointer(to: CGPoint(x: page.minX + 1, y: page.minY + 1))
            return self.elementsBelowPointer.contains(self.id("page"))
        }
        #expect(isFollowed)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    func show(_ vml: String) throws {
        let page = "<ZStack id='page' style='frame(maxWidth: .infinity, maxHeight: .infinity)'>\(vml)</ZStack>"
        let root = try LocalVMLParser.parse(page, manifest: .standard, startingNodeID: &nextID)
        host.emitOps(tabID: session.id, ops: [.resetDocument(root: root)])
    }

    func id(_ name: String) -> FyreNodeID {
        session.find { $0.explicitID == name }?.id ?? 0
    }

    func isShown(_ name: String) -> Bool {
        session.geometry.isRendered(id(name))
    }

    func box(_ name: String) -> CGRect {
        session.find { $0.explicitID == name }?.box ?? .null
    }

    var isFrozen: Bool {
        session.pageBelowSheets.isFrozen
    }

    /// The engine says where the user is now.
    func navigate(_ kind: FyreNavigationKind, to key: String, index: Int) {
        host.emitNavigation(FyreNavigationEvent(
            tabID: session.id, kind: kind, url: URL(string: "https://fyre.local/\(key)")!, entryIndex: index, entryKey: key,
            presentationHint: .push
        ))
    }

    func set(_ attribute: String, to value: String, of name: String) {
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: id(name), name: attribute, value: value)])
    }

    /// What the engine has heard until now.
    var elementsBelowPointer: Set<FyreNodeID> {
        host.recordedInputs.reduce(into: []) { elements, input in
            guard case .hover(let id, let isHovering) = input.event else { return }
            if isHovering { elements.insert(id) } else { elements.remove(id) }
        }
    }

    /// Moves the pointer from one point to the next, and says where the engine takes it to be over the element.
    func isOver(_ name: String, at points: [CGPoint]) async -> [Bool] {
        let start = host.recordedInputs.count
        var isOver = elementsBelowPointer.contains(id(name))
        for point in points {
            window.movePointer(to: point)
            session.dispatchCustomEvent(1, name: "next")
        }
        questions += 1
        let last = FyreInputEvent.customEvent(nodeID: 1, name: "last \(questions)", detailJSON: nil)
        session.dispatchCustomEvent(1, name: "last \(questions)")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        var results: [Bool] = []
        for input in host.recordedInputs.dropFirst(start) {
            switch input.event {
            case .hover(id(name), let isHovering): isOver = isHovering
            case .customEvent(_, "next", _, _): results.append(isOver)
            default: break
            }
        }
        return results
    }
}

extension FyreTabSession {
    fileprivate func find(_ matches: (FyreNode) -> Bool) -> FyreNode? {
        var nodes = [store.root].compactMap(\.self)
        while let node = nodes.popLast() {
            if matches(node) { return node }
            nodes += node.children.reversed()
        }
        return nil
    }
}

extension FyreNode {
    /// Where the element is in its window, title bar and all.
    fileprivate var box: CGRect {
        lastReportedFrame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? .null
    }
}

extension HostedWindow {
    #if os(macOS)
    /// Moves the pointer in the sheet or the popover above the window, if there is one.
    fileprivate func movePointerInFront(to point: CGPoint) {
        movePointer(to: point, in: window.attachedSheet ?? window.childWindows?.first)
    }

    fileprivate func first<V: NSView>(_ type: V.Type) -> V? {
        var views = [hosting as NSView]
        while let view = views.popLast() {
            if let match = view as? V { return match }
            views += view.subviews
        }
        return nil
    }

    /// Scrolls the first scroll view.
    fileprivate func scroll(by distance: CGFloat) {
        guard let scrollView = first(NSScrollView.self) else { return }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollView.contentView.bounds.minY + distance))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
    #else
    /// A sheet and a popover are in the same window.
    fileprivate func movePointerInFront(to point: CGPoint) {
        movePointer(to: point)
    }

    /// Scrolls the first scroll view.
    fileprivate func scroll(by distance: CGFloat) {
        var views: [UIView] = [hosting.view]
        while let view = views.popLast() {
            views += view.subviews
            guard let scrollView = view as? UIScrollView else { continue }
            return scrollView.contentOffset.y += distance
        }
    }
    #endif
}

extension CGRect {
    fileprivate var middle: CGPoint { CGPoint(x: midX, y: midY) }
}
#endif
