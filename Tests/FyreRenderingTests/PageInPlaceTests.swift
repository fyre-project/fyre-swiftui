#if !os(watchOS)
import FyreBridge
import FyreCraneMock
import FyreSwiftUI
import Synchronization
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The next page comes in place of the last one (client-spec 9.1). Nobody sees more than that: nothing slides, fades or flashes.
@MainActor
@Suite("A page in place of another one", .oneAtATime)
struct PageInPlaceTests {
    enum Content: String, CaseIterable {
        case plain = "<VStack>_</VStack>"
        case scrollView = "<ScrollView><VStack>_</VStack></ScrollView>"
        case list = "<List>_</List>"
        case form = "<Form>_</Form>"
        case stack = #"<NavigationStack><List style='navigationTitle("§")'>_</List></NavigationStack>"#
        case tabs = """
        <TabView><Tab title="Tab" systemImage="house" value="a">
            <NavigationStack><List style='navigationTitle("§")'>_</List></NavigationStack>
        </Tab></TabView>
        """
        case scrollViewAtEnd = """
        <ScrollView style="defaultScrollAnchor(.bottom, for: .initialOffset)"><VStack>_</VStack></ScrollView>
        """
        case stackAtEnd = """
        <NavigationStack style='navigationTitle("§")'>
            <ScrollView style="defaultScrollAnchor(.bottom, for: .initialOffset)"><VStack>_</VStack></ScrollView>
        </NavigationStack>
        """

        var startsAtEnd: Bool { [.scrollViewAtEnd, .stackAtEnd].contains(self) }

        /// The bar gets wider and changes its color with an animation, but only if the page itself changes it.
        func page(_ name: String, barWidth: Int) -> String {
            let bar = """
            <Color name="\(barWidth < 100 ? "red" : "blue")" width="\(barWidth)" \
            style="frame(width: attr(width), height: 20).animation(.linear(duration: 2), value: attr(width))" />
            """
            // Longer than the window on every system.
            let rows = (0..<(startsAtEnd ? 60 : 30)).map { "<Text>\(name) \($0)</Text>" }.joined()
            return rawValue.replacing("_", with: "\(bar)\(rows)").replacing("§", with: name)
        }
    }

    enum Place: CaseIterable { case firstPage, pushedPage }

    private static func url(_ name: String) -> URL { URL(string: "https://fyre.local/\(name)")! }

    /// What both pages have. Between the last ones, another native stack is in front.
    nonisolated static let contents = Content.allCases.filter { !$0.startsAtEnd }.map { [$0, $0] }
        + [[.tabs, .plain], [.plain, .tabs], [.stack, .plain], [.list, .stack]]

    /// Shows one of the two pages at this place, where no other one was before.
    private func open(
        _ name: String, _ contents: [Content], at place: Place
    ) async throws -> (HostedWindow<FyreView>, FyreTabSession, Drawing) {
        let host = LocalVMLMockHost()
        host.registerRoute("/start", vml: "<NavigationStack><Text>Start</Text></NavigationStack>")
        host.registerRoute("/one", vml: contents[0].page("One", barWidth: 40))
        host.registerRoute("/two", vml: contents[1].page("Two", barWidth: 200))
        let session = try await FyreEngine(host: host).openTab(url: Self.url(place == .firstPage ? name : "start"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 400, height: 600))
        #if os(tvOS)
        // Otherwise a button or the tab gets the focus, and grows.
        window.window.isUserInteractionEnabled = false
        #endif
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        if place == .pushedPage {
            _ = await settledDrawing { shown(in: window) }
            session.navigate(to: Self.url(name), presentationHint: .push)
            #expect(await waitUntil { session.url == Self.url(name) })
        }
        let drawing = await settledDrawing(patience: .seconds(1)) {
            #if os(tvOS)
            // UIKit locks the focus until then, and for good if the next page comes before that (#385).
            if window.isMoving { return nil }
            #endif
            return shown(in: window)
        }
        return (window, session, try #require(drawing))
    }

    private func shown(in window: HostedWindow<FyreView>) -> Drawing? {
        #if os(macOS)
        // A bar that comes makes the window larger.
        window.window.setContentSize(CGSize(width: 400, height: 600))
        #elseif os(tvOS)
        // What has got the focus before the window was closed to it keeps it until UIKit looks again.
        window.window.setNeedsFocusUpdate()
        window.window.updateFocusIfNeeded()
        #endif
        return window.draw()
    }

    private func knownIssue(_ contents: [Content], place: Place, difference: Int) -> Comment? {
        #if os(tvOS)
        guard place == .pushedPage else { return nil }
        // Each time SwiftUI updates a tab view, the selected tab takes the accent color of the app, and keeps it until something scrolls.
        if contents == [.tabs, .tabs], difference < 700_000 { return "A mistake of SwiftUI (#390)" }
        // The white of the whole window is 249 in place of 255 in one of the pictures. Nobody sees that.
        return contents == [.plain, .tabs] && difference < 1_000 ? "Another white" : nil
        #else
        return nil
        #endif
    }

    @Test("It is there in one step, and looks as if nothing had been there before", arguments: contents, Place.allCases)
    func oneStep(contents: [Content], place: Place) async throws {
        let (other, otherSession, expected) = try await open("two", contents, at: place)
        other.close()
        await otherSession.engine.shutdown()
        let (window, session, before) = try await open("one", contents, at: place)

        // SwiftUI shows and hides the bar of a window on a Mac with the tabs one moment after the page.
        var isBarLate = false
        #if os(macOS)
        isBarLate = place == .firstPage && [[.plain, .tabs], [.tabs, .plain]].contains(contents)
        #endif
        // On an iPhone, the glass of the back button takes on the color of what is behind it. If something draws the window before the system has
        // shown a frame with the new page, the glass keeps the grey of the last list for 400 ms, in SwiftUI alone, too (#387). No user sees that.
        var hasLateGlass = false
        #if os(iOS)
        hasLateGlass = place == .pushedPage && [[.tabs, .plain], [.stack, .plain]].contains(contents)
        #endif
        let name = "\(contents.map { "\($0)" }.joined(separator: "-"))-\(place)"
        await expectOneStep(from: before, to: expected, in: window, named: name, isBarLate: isBarLate, hasLateGlass: hasLateGlass) {
            session.navigate(to: Self.url("two"))
        } isDone: {
            session.url == Self.url("two")
        } knownIssue: {
            knownIssue(contents, place: place, difference: $0)
        }
        window.close()
        await session.engine.shutdown()
    }

    #if os(iOS)
    /// What the native stack behind a page with tabs still does when the next page comes.
    enum Busy: CaseIterable {
        /// The screen of a push is in the stack before its page. That one has tabs and stands in front of the stack, which goes back behind it.
        case goesBack
        /// The user has just answered a question of the page.
        case alertCloses
    }

    @Test("A page in place of one with tabs does not slide in, also while the stack behind is busy", arguments: Busy.allCases)
    func busyStack(busy: Busy) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/start", vml: "<NavigationStack><Text>Start</Text></NavigationStack>")
        host.registerRoute("/one", vml: Content.tabs.page("One", barWidth: 40))
        host.registerRoute("/two", vml: Content.plain.page("Two", barWidth: 200))
        let session = try await FyreEngine(host: host).openTab(url: Self.url("start"))
        let window = await openWindow(with: session, size: CGSize(width: 400, height: 600))
        session.navigate(to: Self.url("one"), presentationHint: .push)
        #expect(await waitUntil { session.url == Self.url("one") && window.pagesInStack == 2 })
        #expect(await waitUntil { window.pagesInStack == 1 })
        if busy == .alertCloses {
            #expect(await waitUntil { !window.isMoving })
            host.emitDialog(FyreDialogRequest(id: 1, tabID: session.id, kind: .confirm(message: "Go on?")))
            #expect(await waitUntil { window.hosting.presentedViewController != nil && !window.isMoving })
            session.agree()
            #expect(await waitUntil { window.hosting.presentedViewController?.isBeingDismissed == true })
        }
        session.navigate(to: Self.url("two"))
        var hasSlid = false, hasShownStart = false
        let hasCome = await waitUntil {
            guard session.url == Self.url("two") else { return false }
            hasSlid = hasSlid || window.isSliding
            hasShownStart = hasShownStart || window.pagesInStack == 1 && !window.hasTabs
            return window.pagesInStack == 2 && !window.isMoving
        }
        #expect(hasCome && !hasSlid && !hasShownStart)
        window.close()
        await session.engine.shutdown()
    }

    /// Where an app shows its `FyreView`. The stack around the pages is then one of the app.
    enum StackOfApp: CaseIterable { case column, stack }

    /// The first page has opened a view in front of itself, which goes with it. So the stack goes back.
    @Test("In a stack of the app, nothing slides when a page comes in place, also while an alert closes", arguments: StackOfApp.allCases, [false, true])
    func stackOfApp(place: StackOfApp, hasAlert: Bool) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/one", vml: """
        <VStack open="true" style="navigationDestination(isPresented: attr(open), destination: :detail)">
            <Text>One</Text><Text template="detail">Detail</Text>
        </VStack>
        """)
        for name in ["two", "three"] { host.registerRoute("/\(name)", vml: "<Text>\(name)</Text>") }
        let session = try await FyreEngine(host: host).openTab(url: Self.url("one"))
        let window = HostedWindow(ScreenOfApp(place: place, session: session), size: CGSize(width: 900, height: 600))
        #expect(await waitUntil { window.hasAppeared && session.showsNextPage && !window.isMoving })
        // The stack has to be at rest. Otherwise the page waits for that.
        _ = await settledDrawing { window.draw() }
        var alert: UIViewController? { window.hosting.presentedViewController }
        if hasAlert {
            host.emitDialog(FyreDialogRequest(id: 1, tabID: session.id, kind: .confirm(message: "Go on?")))
            #expect(await waitUntil { alert != nil && !window.isMoving })
            _ = await settledDrawing { window.draw() }
            // The alert takes some seconds then, so the page also comes in time on a slow computer.
            window.window.layer.speed = 0.1
            session.agree()
            #expect(await waitUntil { alert?.isBeingDismissed == true })
        }
        session.navigate(to: Self.url("two"))
        #expect(await waitUntil { session.url == Self.url("two") })
        #expect(hasAlert == (alert?.isBeingDismissed == true))
        var hasSlid = false
        let hasCome = await waitUntil {
            hasSlid = hasSlid || window.isSliding
            return !session.showsNextPage && !window.isMoving
        }
        #expect(hasCome && !hasSlid)
        window.window.layer.speed = 1
        // SwiftUI and the client still agree on what is in the stack, and a push still slides.
        session.navigate(to: Self.url("three"), presentationHint: .push)
        let slides = await waitUntil { window.isSliding }
        #expect(slides)
        #expect(await waitUntil { session.url == Self.url("three") && session.showsNextPage && !window.isMoving })
        window.close()
        await session.engine.shutdown()
    }

    private struct ScreenOfApp: View {
        let place: StackOfApp
        let session: FyreTabSession

        var body: some View {
            switch place {
            case .column: NavigationSplitView(preferredCompactColumn: .constant(.detail)) { Text("App") } detail: { FyreView(session: session) }
            case .stack: NavigationStack { FyreView(session: session) }
            }
        }
    }
    #endif

    #if os(macOS)
    /// Two pages that both have a bar. A first page only has one if it has tabs.
    enum Step: CaseIterable { case tabsToPlain, plainToTabs, inFrontOfTabs }

    @MainActor
    private final class Heights {
        var all: [CGFloat] = []
    }

    /// If no page has a bar for a moment, SwiftUI takes it away and brings a new one. Then the window gets smaller and larger again, or
    /// only larger, and stays like that.
    @Test("On a Mac, the window keeps its size between two pages that both have a bar, also on the way back", arguments: Step.allCases)
    func heightOfWindow(step: Step) async throws {
        let contents: [Content] = step == .plainToTabs ? [.plain, .tabs] : [.tabs, .plain]
        let (window, session, _) = try await open("one", contents, at: step == .inFrontOfTabs ? .firstPage : .pushedPage)
        let height = window.window.frame.height, heights = Heights()
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window.window, queue: nil) { _ in
            MainActor.assumeIsolated { heights.all.append(window.window.frame.height) }
        }
        func arrive(at name: String) async {
            // This only happens if something lays the window out before SwiftUI does.
            let hasArrived: @MainActor () -> Bool = { session.url == Self.url(name) }
            #expect(await react(to: hasArrived) { window.layout() })
            _ = await settledDrawing { window.draw() }
            #expect(heights.all.isEmpty, "At \(name). Before, it was \(height) points high")
            heights.all = []
        }
        session.navigate(to: Self.url("two"), presentationHint: step == .inFrontOfTabs ? .push : nil)
        await arrive(at: "two")
        session.goBack()
        await arrive(at: "one")
        NotificationCenter.default.removeObserver(observer)
        window.close()
        await session.engine.shutdown()
    }
    #endif

    /// Lets something happen after which the window shows `expected`, and nothing in between.
    private func expectOneStep(
        from before: Drawing, to expected: Drawing, in window: HostedWindow<FyreView>, named name: String, isBarLate: Bool = false,
        hasLateGlass: Bool = false, _ change: () -> Void, isDone: @MainActor () -> Bool, knownIssue: (_ difference: Int) -> Comment? = { _ in nil }
    ) async {
        #expect(!before.looksLike(expected))
        var isBarLate = isBarLate
        var last: Drawing?
        var wrong: Drawing?
        /// Stops at the first picture that shows neither page. An animation could have hundreds of them, and to compare one can take seconds.
        func draw() -> Drawing? {
            guard wrong == nil, let drawing = shown(in: window), drawing != last else { return last }
            last = drawing
            guard !drawing.looksLike(before), !drawing.looksLike(expected) else { return drawing }
            if isBarLate { isBarLate = false } else { wrong = drawing }
            return drawing
        }
        change()
        let hasCome = await waitUntil {
            if hasLateGlass, isDone() { return true }
            _ = draw()
            return isDone()
        }
        #expect(hasCome)
        #if os(iOS)
        if hasLateGlass { await waitForFrame() }
        #endif
        _ = await settledDrawing(expected: expected, draw: draw)
        if wrong == nil, last?.looksLike(expected) != true { wrong = last }
        if let wrong {
            let difference = wrong.difference(from: expected)
            let known = knownIssue(difference)
            withKnownIssue(known, isIntermittent: true) {
                Issue.record("A picture shows neither page. It differs from the second one by \(difference)")
            } when: {
                known != nil
            }
            for (drawing, part) in [(before, "before"), (wrong, "wrong"), (expected, "expected")] {
                if let png = drawing.png { Attachment.record(png, named: "\(name)-\(part).png") }
            }
        }
    }

    /// The numbers of the requests that wait for an answer.
    private final class Requests: Sendable {
        let numbers = Mutex<[UInt64]>([])
    }

    @Test("After a tap on a link, the next screen is there before its page, which then comes in one step")
    func slowPage() async throws {
        let size = CGSize(width: 400, height: 600)
        let host = LocalVMLMockHost(), requests = Requests()
        func page(_ text: String) -> String { "<NavigationStack><VStack style='navigationTitle(\"Two\")'><Text>\(text)</Text></VStack></NavigationStack>" }
        host.registerRoute("/start", vml: """
        <NavigationStack><NavigationLink destination="/two">Open
            <VStack template="destination" style='navigationTitle("Two")'><Text>Almost there</Text></VStack>
        </NavigationLink></NavigationStack>
        """)
        host.registerRoute("/almost", vml: page("Almost there"))
        host.registerRoute("/fast", vml: page("It is here"))
        host.registerDynamicRoute("/two") { request in
            requests.numbers.withLock { $0.append(request.id) }
            return .later
        }
        let engine = FyreEngine(host: host)
        /// What a push looks like if the page is there right away.
        func pushed(_ name: String) async throws -> Drawing {
            let session = try await engine.openTab(url: Self.url("start"))
            let window = await openWindow(with: session, size: size)
            session.navigate(to: Self.url(name), presentationHint: .push)
            #expect(await waitUntil { session.url == Self.url(name) })
            defer { window.close() }
            return try #require(await settledDrawing(patience: .seconds(1)) { shown(in: window) })
        }
        let (almost, fast) = (try await pushed("almost"), try await pushed("fast"))
        let session = try await engine.openTab(url: Self.url("start"))
        let window = await openWindow(with: session, size: size)
        let start = try #require(await settledDrawing { shown(in: window) })
        let link = try #require(session.store.root?.first("NavigationLink"))

        for isLeft in [true, false] {
            session.activate(link.id)
            #expect(await waitUntil { session.isLoading && session.url == Self.url("start") })
            let screen = try #require(await settledDrawing(expected: almost, patience: .seconds(1)) { shown(in: window) })
            compare(screen, with: almost, named: "waiting")
            guard isLeft else { continue }
            session.goBack()
            #expect(await waitUntil { !session.isLoading })
            #if !os(macOS)
            // The screen can already look right while it still slides in, and the way back only begins after that. On an Apple TV, both together
            // take longer than a drawing has to stay the same.
            #expect(await waitUntil { window.pagesInStack == 1 && !window.isMoving })
            #endif
            let back = try #require(await settledDrawing(expected: start, patience: .seconds(1)) { shown(in: window) })
            compare(back, with: start, named: "back")
        }
        let waiting = requests.numbers.withLock(\.self), request = try #require(waiting.last)
        await expectOneStep(from: almost, to: fast, in: window, named: "page") {
            host.sendAnswer(.vml(page("It is here")), to: request)
        } isDone: {
            session.url == Self.url("two")
        }
        window.close()
        await engine.shutdown()
    }

    private func openWindow(with session: FyreTabSession, size: CGSize) async -> HostedWindow<FyreView> {
        let window = HostedWindow(FyreView(session: session), size: size)
        #if os(tvOS)
        window.window.isUserInteractionEnabled = false
        #endif
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        _ = await settledDrawing { shown(in: window) }
        return window
    }

    private func compare(_ drawing: Drawing, with expected: Drawing, named name: String) {
        guard !drawing.looksLike(expected) else { return }
        Issue.record("The picture '\(name)' differs by \(drawing.difference(from: expected))")
        for (drawing, part) in [(drawing, "actual"), (expected, "expected")] {
            if let png = drawing.png { Attachment.record(png, named: "\(name)-\(part).png") }
        }
    }

    /// In SwiftUI, such a scroll view stays where the first layout has put it, also if the bar comes or goes after that.
    @Test("The same for a page that starts at its end, if only one of the two has a bar", arguments: [
        [Content.stack, .scrollViewAtEnd], [.list, .stackAtEnd],
    ])
    func startsAtEnd(contents: [Content]) async throws { try await oneStep(contents: contents, place: .firstPage) }

    #if os(macOS)
    /// SwiftUI alone first lays such a page out as if it had no scroll bar. In a test, it moves the page to the side only in the next turn of the run
    /// loop. In an app, that happens in about one of eight cases.
    @Test(
        "On a Mac, a page that is longer than the window has room for its scroll bar from the start",
        arguments: Place.allCases, [NSScroller.Style.legacy, .overlay]
    )
    func roomForScrollBar(place: Place, scrollBars: NSScroller.Style) async throws {
        for contents in [[Content.stack, .scrollViewAtEnd], [.list, .stackAtEnd]] {
            try await withScrollBars(scrollBars) {
                let (window, session, _) = try await open("one", contents, at: place)
                let places = PlacesOfPage(in: window.hosting)
                session.navigate(to: Self.url("two"))
                #expect(await waitUntil { !places.all.isEmpty })
                _ = await waitUntilStill { places.all.count }
                places.stop()
                #expect(places.all.count == 1, "\(contents[1]): \(places.all)")

                let scrollView = try #require(places.scrollView), page = try #require(scrollView.documentView)
                let visible = scrollView.contentView.bounds
                #expect(page.frame.width <= visible.width, "The scroll bar covers a part of \(contents[1])")
                #expect(abs(page.frame.height - visible.maxY) < 1, "\(contents[1]) is not at its end")
                window.close()
                await session.engine.shutdown()
            }
        }
    }

    /// Where the page in the next scroll view stands in the window, at the end of each turn of the run loop. That is what the user sees.
    ///
    /// This only looks. A drawing would lay out the window, and so bring forward what SwiftUI does in the next turn.
    @MainActor
    private final class PlacesOfPage {
        private(set) var all: [NSRect] = []
        private let window: NSView
        private var old: NSScrollView?
        private var observer: CFRunLoopObserver?

        init(in window: NSView) {
            self.window = window
            old = scrollView
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.look() }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        var scrollView: NSScrollView? {
            var views = [window]
            while let view = views.popLast() {
                if let scrollView = view as? NSScrollView, scrollView !== old { return scrollView }
                views += view.subviews
            }
            return nil
        }

        private func look() {
            guard let page = scrollView?.documentView else { return }
            let place = page.convert(page.bounds, to: nil)
            if place != all.last { all.append(place) }
        }

        func stop() { observer.map(CFRunLoopObserverInvalidate) }
    }
    #endif

    #if os(visionOS)
    /// What the bar has on the first page, and how it goes, or comes.
    enum ChangeOfBar: CaseIterable {
        case titleGoes, titleGoesWithList, titleGoesByScript, buttonGoes, titleComes, buttonComes

        /// The second page is also what a script leaves of the first one.
        var pages: (first: String, second: String) {
            func stack(_ content: String) -> String { "<NavigationStack>\(content)</NavigationStack>" }
            let empty = stack("<VStack><Text>Text</Text></VStack>")
            let title = "<ZStack style='navigationTitle(\"Title\")'><Text>Text</Text></ZStack>"
            let list = "<List style='navigationTitle(\"Title\")'>\((0..<30).map { "<Text>\($0)</Text>" }.joined())</List>"
            let button = """
            <ZStack style='toolbar(content: :tools)'>
                <Text>Text</Text><ToolbarItem template='tools' placement='primaryAction'><Button>Add</Button></ToolbarItem>
            </ZStack>
            """
            return switch self {
            case .titleGoes: (stack(title), empty)
            // Without a stack of its own
            case .titleGoesWithList: (stack(list), "<VStack><Text>Text</Text></VStack>")
            case .titleGoesByScript: (stack("<VStack><Text>Text</Text>\(title)</VStack>"), empty)
            case .buttonGoes: (stack(button), empty)
            case .titleComes: (empty, stack(title))
            case .buttonComes: (empty, stack(button))
            }
        }
    }

    /// The stack with the page.
    enum StackOfBar: CaseIterable { case firstPage, pushedPage, tab, app }

    private struct PageInStackOfApp: View {
        let session: FyreTabSession
        @State private var path = [1]

        var body: some View {
            NavigationStack(path: $path) {
                Text("App").navigationDestination(for: Int.self) { _ in FyreView(session: session) }
            }
        }
    }

    /// This only looks at the views. The system can crash while a test takes pictures of a page that opens (#397).
    @Test("On a Vision Pro, the bar gets and loses its blur at the same time as a title or a button", arguments: ChangeOfBar.allCases, StackOfBar.allCases)
    func blurOfBar(change: ChangeOfBar, stack: StackOfBar) async throws {
        let host = LocalVMLMockHost()
        let start = "<NavigationStack><Text>Start</Text></NavigationStack>"
        host.registerRoute("/start", vml: stack == .tab ? "<TabView><Tab title='Tab' systemImage='house' value='a'>\(start)</Tab></TabView>" : start)
        host.registerRoute("/one", vml: change.pages.first)
        host.registerRoute("/two", vml: change.pages.second)
        func open(_ name: String) async throws -> (HostedWindow<AnyView>, FyreTabSession, BlurOfBar) {
            let isPushed = [.pushedPage, .tab].contains(stack)
            let session = try await FyreEngine(host: host).openTab(url: Self.url(isPushed ? "start" : name))
            let view = stack == .app ? AnyView(PageInStackOfApp(session: session)) : AnyView(FyreView(session: session))
            let window = HostedWindow(view, size: CGSize(width: 400, height: 600))
            #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
            if isPushed {
                #expect(await waitUntil { !window.isMoving })
                session.navigate(to: Self.url(name), presentationHint: .push)
            }
            let bar = BlurOfBar(in: window.window)
            #expect(await waitUntil { session.url == Self.url(name) && !window.isMoving })
            _ = await waitUntilStill { "\(bar.content) \(bar.strength)" }
            return (window, session, bar)
        }
        // How it is on the second page alone
        let (other, otherSession, otherBar) = try await open("two")
        let (expected, content) = (otherBar.strength, otherBar.content)
        other.close()
        await otherSession.engine.shutdown()

        let (window, session, bar) = try await open("one")
        // Otherwise, this could not show the difference.
        #expect(bar.strength != expected && bar.content != content)
        bar.start(expecting: expected, with: content)
        if change == .titleGoesByScript {
            let old = try #require(session.store.root?.first("ZStack"))
            host.emitOps(tabID: session.id, ops: [.removeNode(nodeID: old.id)])
        } else {
            session.navigate(to: Self.url("two"))
        }
        #expect(await waitUntil { bar.content == content })
        _ = await waitUntilStill { bar.strength }
        bar.stop()
        #expect(bar.strength == expected)
        #expect(bar.wrongTurns == 0)
        window.close()
        await session.engine.shutdown()
    }

    /// How much of its blur the bar of a window has, at the end of each turn of the run loop. That is what the user sees.
    @MainActor
    private final class BlurOfBar {
        /// How many turns had what is in the bar of the second page, but not its blur.
        private(set) var wrongTurns = 0
        private let window: UIWindow
        private var observer: CFRunLoopObserver?

        init(in window: UIWindow) { self.window = window }

        private var views: [UIView] {
            var all: [UIView] = [window], index = 0
            while index < all.count {
                all += all[index].subviews
                index += 1
            }
            return all
        }

        /// Its title, and how many groups of buttons it has.
        var content: String {
            let item = views.lazy.compactMap { ($0 as? UINavigationBar)?.topItem }.first
            return "\(item?.title ?? "") \(item?.trailingItemGroups.count ?? 0)"
        }

        /// From 0 to 1. Only UIKit has a name for the view with the blur, and there is none without a bar.
        var strength: CGFloat { views.first { String(describing: type(of: $0)).contains("NavigationBarBackground") }?.alpha ?? 0 }

        func start(expecting expected: CGFloat, with content: String) {
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, self.content == content, self.strength != expected else { return }
                    self.wrongTurns += 1
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        func stop() { observer.map(CFRunLoopObserverInvalidate) }
    }
    #endif

    @Test("A page that starts at its end stands exactly there when it is opened alone", arguments: [
        Content.scrollViewAtEnd, .stackAtEnd,
    ], Place.allCases)
    func opensAtEnd(content: Content, place: Place) async throws {
        let (window, session, _) = try await open("two", [.plain, content], at: place)
        var nodes = [session.store.root].compactMap(\.self)
        while let node = nodes.last, node.tagName != "ScrollView" { nodes = nodes.dropLast() + node.children }
        let metrics = try #require(nodes.last.flatMap { session.places.scrollPosition(for: $0.id) })
        #expect(metrics.contentHeight > metrics.viewportHeight)
        #expect(abs(metrics.contentHeight - metrics.viewportHeight - metrics.offsetY) < 1, "\(metrics)")
        window.close()
        await session.engine.shutdown()
    }

    @Test("After a tap on a link in a sidebar, an iPhone shows the next column, as in SwiftUI. It only has room for one")
    func nextColumn() async throws {
        let size = CGSize(width: 900, height: 600)
        let host = LocalVMLMockHost()
        for name in ["start", "one"] {
            host.registerRoute("/\(name)", vml: """
            <NavigationSplitView>
                <List template="sidebar" style='navigationTitle("Inbox")'><NavigationLink destination="/one">Ada</NavigationLink></List>
                <NavigationStack template="detail"><Text style='navigationTitle("Letter")'>This is \(name)</Text></NavigationStack>
            </NavigationSplitView>
            """)
        }
        func columns(_ name: String, _ column: NavigationSplitViewColumn) -> some View {
            NavigationSplitView(columnVisibility: .constant(.automatic), preferredCompactColumn: .constant(column)) {
                List { NavigationLink("Ada", value: 1) }.navigationTitle("Inbox")
            } detail: {
                NavigationStack { Text("This is \(name)").navigationTitle("Letter") }
            }
        }
        let session = try await FyreEngine(host: host).openTab(url: Self.url("start"))
        #expect(await waitUntil { session.hasRenderedBody })
        await expectMatch(FyreView(session: session), size: size, patience: .seconds(1)) { columns("start", .sidebar) }
        let window = HostedWindow(FyreView(session: session), size: size)
        #expect(await waitUntil { window.hasAppeared })
        let link = try #require(session.store.root?.first("NavigationLink"))
        session.activate(link.id)
        #expect(await waitUntil { session.url == Self.url("one") })
        window.close()
        await expectMatch(FyreView(session: session), size: size, patience: .seconds(1)) { columns("one", .detail) }
        await session.engine.shutdown()
    }
}

private extension FyreNode {
    func first(_ tagName: String) -> FyreNode? { self.tagName == tagName ? self : children.lazy.compactMap { $0.first(tagName) }.first }
}
#endif
