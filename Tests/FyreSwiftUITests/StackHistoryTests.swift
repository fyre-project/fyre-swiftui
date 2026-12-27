#if os(macOS)
import Foundation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine has one history, and the client shows it in several stacks. Here, users do whatever comes to their mind, and a
/// simple model says what they have to see, and which pages a script sees. There is no window, so this is fast.
@MainActor
@Suite("Stacks and history", .oneAtATime)
struct StackHistoryTests {
    /// The last ones do something rare that once went wrong.
    private nonisolated static let seeds: [UInt64] = Array(1...100) + [1628, 2822, 3684]

    @Test("Every stack shows the right page, whatever the user and the page do", arguments: seeds)
    func randomSteps(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<25 {
            user.take(user.possibleSteps.randomElement(using: &random)!)
            try await check(user)
        }
        await user.engine.shutdown()
    }

    @Test("It is also right when the user is faster than the engine", arguments: seeds.prefix(100))
    func fastUser(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<12 {
            user.take(user.possibleSteps.randomElement(using: &random)!)
            try await check(user)
            for _ in 0..<Int.random(in: 1...3, using: &random) {
                guard let step = user.possibleSteps.filter(\.isAtOnce).randomElement(using: &random) else { break }
                user.take(step)
                // The engine hears of this before it hears of the step.
                if .random(using: &random) { user.pageChangesAddress() }
            }
            try await check(user)
        }
        await user.engine.shutdown()
    }

    @Test("It is also right when a script does several things before the client hears of the first one", arguments: seeds.prefix(100) + [258])
    func severalAtOnce(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<12 {
            user.take(user.possibleSteps.randomElement(using: &random)!)
            try await check(user)
            user.takeAtOnce(user.model.movesOfScript(using: &random))
            try await check(user)
        }
        await user.engine.shutdown()
    }

    /// As with the router of a framework: all pages are one document with the same tabs, and a script changes what is in them.
    @Test("It is also right when a script opens all pages itself, and sometimes says only later that one is a push", arguments: seeds.prefix(50))
    func router(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User(hasRouter: true)
        for _ in 0..<15 {
            user.take(user.possibleSteps.randomElement(using: &random)!)
            try await check(user)
            guard .random(using: &random), let step = user.possibleSteps.filter(\.isAtOnce).randomElement(using: &random) else { continue }
            user.take(step)
            if .random(using: &random) { user.pageChangesAddress() }
            try await check(user)
        }
        await user.engine.shutdown()
    }

    private func check(_ user: User) async throws {
        await user.settle()
        let expected = user.model.screen
        let isRight = await waitUntil(timeout: .seconds(2)) { user.isAtRest && user.screen == expected }
        try #require(isRight, "\(user.steps)\nshows \(user.screen)\ninstead of \(expected)")
        try #require(user.model.showsFront, "\(user.steps)\nhides page \(user.model.front), where the engine is: \(expected)")
        let wrongFiles = user.wrongFiles()
        try #require(wrongFiles == nil, "\(user.steps)\n\(wrongFiles ?? "")")
        try #require(user.history == user.model.history, "\(user.steps)\nleads through \(user.history)\ninstead of \(user.model.history)")
    }

    @Test("A user who stays on a page that asks finds every stack as it was", arguments: 1...60 as ClosedRange<UInt64>)
    func pagesThatAsk(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<25 {
            let before = user.model
            let changes = [Step.change(isKnown: true), .change(isKnown: false), .change(isKnown: false)]
            let step = (user.possibleSteps + changes).randomElement(using: &random)!
            user.take(step)
            if case .change(isKnown: true) = step {
                #expect(await waitUntil { user.session.navigation.entryThatCanAsk != nil })
            }
            // Only the engine knows whether somebody has to be asked.
            _ = await waitUntil(timeout: .seconds(2)) {
                user.session.activeDialog != nil || user.isAtRest && user.screen == user.model.screen
            }
            if user.session.activeDialog != nil {
                await user.answer(isLeaving: .random(using: &random), before: before)
            }
            try await check(user)
        }
        await user.engine.shutdown()
    }

    @Test("A page that comes back has the tab that the user has chosen on another page in place of it")
    func tabFromNextPage() async throws {
        let user = try await User()
        let steps: [Step] = [
            .choose(tab: 1), .show(hasTabs: true), .choose(tab: 0), .go(steps: -1), .open(hasTabs: false), .back, .choose(tab: 1), .open(hasTabs: false),
            .back,
        ]
        for step in steps {
            user.take(step)
            try await check(user)
        }
        await user.engine.shutdown()
    }

    @Test("A script goes to a page that has others in front of it in another tab. They go off its stack until the history leads to them again")
    func pageBelowOthers() async throws {
        let user = try await User()
        let steps: [Step] = [
            .open(hasTabs: true), .choose(tab: 1), .open(hasTabs: true), .open(hasTabs: true), .open(hasTabs: true), .choose(tab: 0),
            .go(steps: 1), .go(steps: 2), .back, .choose(tab: 0), .go(steps: 1), .choose(tab: 0), .open(hasTabs: true), .choose(tab: 1), .back,
        ]
        for step in steps {
            user.take(step)
            try await check(user)
        }
        await user.engine.shutdown()
    }

    @Test("A page that comes forward has its own tab, although the one before it was there for no more than a moment")
    func tabAfterShortPage() async throws {
        let user = try await User()
        user.takeAtOnce([.open(hasTabs: true), .go(steps: -1)])
        try await check(user)
        user.take(.choose(tab: 1))
        try await check(user)
        user.takeAtOnce([.replace(hasTabs: false), .go(steps: 1), .open(hasTabs: false)])
        try await check(user)
        user.take(.back)
        try await check(user)
        #expect(user.screen.tab == 0)
        await user.engine.shutdown()
    }

    @Test("The tabs stay when the user goes back to a page that the client no longer keeps")
    func pageThatIsNotKept() async throws {
        let user = try await User()
        user.session.navigation.maxCoveredPages = 3
        user.take(.choose(tab: 1))
        for step in Array(repeating: Step.open(hasTabs: true), count: 6) + Array(repeating: .back, count: 6) {
            user.take(step)
            let expected = user.model.screen
            let isRight = await waitUntil { user.isAtRest && user.screen == expected }
            try #require(isRight, "\(user.steps)\nshows \(user.screen)\ninstead of \(expected)")
        }
        await user.engine.shutdown()
    }

    /// A page with an inbox and with settings, each with a stack.
    private static func tabs(_ path: String) -> String {
        """
        <TabView>
            <Tab value="inbox"><NavigationStack><Text>\(path)</Text></NavigationStack></Tab>
            <Tab value="settings"><NavigationStack><TextField id="name" /></NavigationStack></Tab>
        </TabView>
        """
    }

    @Test("A script that goes back in one tab takes nothing from another one")
    func scriptGoesBack() async throws {
        let host = LocalVMLMockHost()
        for path in ["/", "/mail", "/profile"] { host.registerRoute(path, vml: Self.tabs(path)) }
        let engine = FyreEngine(host: host)
        func url(_ path: String) -> URL { URL(string: "https://fyre.local\(path)")! }
        let session = try await engine.openTab(url: url("/"))
        func isAt(_ path: String) async -> Bool {
            await waitUntil { session.pageURL == url(path) && session.navigation.activeURL == session.pageURL }
        }
        func choose(_ tab: String) throws {
            let page = session.shownPage(at: session.navigation.topPlace)
            let tabView = try #require(page.containers.first { $0.tagName == "TabView" })
            session.editControl(tabView.id, state: .selection(values: [tab]))
            session.userHasChosen(tab: tab, of: tabView)
        }
        func name() -> FyreNode? {
            var elements = [session.store.root].compactMap(\.self)
            while let element = elements.popLast() {
                if element.explicitID == "name" { return element }
                elements += element.children
            }
            return nil
        }
        #expect(await isAt("/"))
        session.navigate(to: url("/mail"), presentationHint: .push)
        #expect(await isAt("/mail"))
        try choose("settings")
        session.navigate(to: url("/profile"), presentationHint: .push)
        #expect(await isAt("/profile"))
        session.editControl(try #require(name()).id, state: .text(value: "Ad"))
        try choose("inbox")
        #expect(await isAt("/mail"))

        host.runScript("history.back", in: session.id)
        #expect(await isAt("/"))
        try choose("settings")
        #expect(await isAt("/profile"))
        #expect(name()?.controlState == .text(value: "Ad"))
        await engine.shutdown()
    }

    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

private enum Step: CustomStringConvertible {
    /// The user taps a link that pushes. The new page has tabs or not.
    case open(hasTabs: Bool)
    /// The next page comes in place, for example after a form.
    case show(hasTabs: Bool)
    /// The user goes back in the stack of the chosen tab, or leaves a page without tabs.
    case back
    case choose(tab: Int)
    /// A script or the app goes through the history.
    case go(steps: Int)
    /// The server answers with another page in place of this one, which leaves the history.
    case replace(hasTabs: Bool)
    case popToRoot
    /// The user types something, and from now on the page asks before the user leaves it. The client can still have to hear that.
    case change(isKnown: Bool)
    case answer(isLeaving: Bool)

    /// Whether a page without tabs comes.
    var showsPlainPage: Bool {
        switch self {
        case .open(false), .show(false), .replace(false): true
        default: false
        }
    }

    /// Whether the engine can do it without the client.
    var isOfScript: Bool {
        switch self {
        case .open, .show, .replace, .popToRoot, .go: true
        case .back, .choose, .change, .answer: false
        }
    }

    /// Whether the user sees the result before the engine hears of it.
    var isAtOnce: Bool {
        switch self {
        case .back, .choose: true
        case .open, .show, .go, .replace, .popToRoot, .change, .answer: false
        }
    }

    var description: String {
        switch self {
        case .open(let hasTabs): hasTabs ? "open" : "openPlain"
        case .show(let hasTabs): hasTabs ? "show" : "showPlain"
        case .back: "back"
        case .choose(let tab): "tab\(tab)"
        case .go(let steps): "go(\(steps))"
        case .replace(let hasTabs): hasTabs ? "replace" : "replacePlain"
        case .popToRoot: "popToRoot"
        case .change(let isKnown): isKnown ? "change" : "changeNow"
        case .answer(let isLeaving): isLeaving ? "leave" : "stay"
        }
    }
}

/// What the user sees.
private struct Screen: Equatable, CustomStringConvertible {
    /// The chosen tab, or `nil` on a page without tabs.
    var tab: Int?
    /// What each tab shows, or the only text of the page.
    var texts: [String]
    /// How often the user can go back in each tab.
    var depths: [Int] = []
    /// What the user would see of each page that this one covers.
    var below: [String]

    var description: String { "\(texts), tab \(tab.map(String.init) ?? "none"), back \(depths), below \(below)" }
}

/// What the user has to see. A page is known by its number.
private struct Model {
    struct Page {
        let hasTabs: Bool
        /// The native page that shows it, by the number of the page with which that has been opened.
        let native: Int
        /// Where that was last: in the stack of a tab of the native page `place`, with these pages below. `nil` if it covers everything.
        var stack: (place: Int, tab: Int, below: [Int])?
        /// The tab that was chosen when the user has left the page.
        var tab = 0
        /// What was on the screen when a page without tabs came in its place.
        var hidden: Place?
    }

    /// A native page that covers everything below it, and what the user has opened in its tabs.
    struct Place {
        let native: Int
        /// The page that it shows itself.
        var number: Int
        /// The page that the engine had there last.
        var front: Int
        var tab: Int
        /// The pages in the stack of each tab. The first one is what the stack has shown before the user has opened others.
        var stacks: [[Int]] = [[], []]

        var isEmpty: Bool { stacks.allSatisfy(\.isEmpty) }
    }

    private var pages = [0: Page(hasTabs: true, native: 0)]
    private var places = [Place(native: 0, number: 0, front: 0, tab: 0)]
    /// What a script sees: the pages one after the other, and the place of the one in front.
    private(set) var history = History()
    /// The pages from which the user has gone back, as long as the history still has them.
    private var left: Set<Int> = []
    private var nextNumber = 1

    struct History: Equatable, CustomStringConvertible {
        var pages = [0]
        var index = 0

        var description: String { pages.enumerated().map { $0 == index ? "[\($1)]" : "\($1)" }.joined(separator: " ") }
    }

    private var top: Place {
        get { places[places.count - 1] }
        set { places[places.count - 1] = newValue }
    }
    var front: Int { top.front }
    private var hasTabs: Bool { pages[front]!.hasTabs }

    /// Every page that a stack shows, or to which it goes back.
    private var shown: Set<Int> { Set(places.flatMap { [$0.number, $0.front] + $0.stacks.joined() }) }

    /// Every page to which somebody can still come back.
    private var known: Set<Int> {
        let hidden = history.pages.compactMap { pages[$0]!.hidden }
        return shown.union(history.pages).union(hidden.flatMap { $0.stacks.joined() })
    }

    static func text(of number: Int, tab: Int?) -> String { tab.map { "tab \($0) of \(number)" } ?? "plain \(number)" }

    var screen: Screen {
        let below = places.dropLast().map { place in
            let isPlain = !pages[place.front]!.hasTabs
            return isPlain ? Self.text(of: place.front, tab: nil) : text(inTab: place.tab, of: place)
        }
        guard hasTabs else { return Screen(texts: [Self.text(of: front, tab: nil)], below: below) }
        return Screen(
            tab: top.tab,
            texts: [0, 1].map { text(inTab: $0, of: top) },
            depths: top.stacks.map { max(0, $0.count - 1) },
            below: below
        )
    }

    /// Whether the user sees the page that the engine has.
    var showsFront: Bool { !hasTabs || (top.stacks[top.tab].last ?? front) == front }

    private func text(inTab tab: Int, of place: Place) -> String {
        Self.text(of: place.stacks[tab].last ?? place.front, tab: tab)
    }

    var possibleSteps: [Step] {
        var steps: [Step] = [
            .open(hasTabs: true), .open(hasTabs: false), .show(hasTabs: true), .show(hasTabs: false), .replace(hasTabs: true),
            .replace(hasTabs: false), .popToRoot,
        ]
        if hasTabs {
            steps += [.open(hasTabs: true), .show(hasTabs: true), .open(hasTabs: true), .choose(tab: 1 - top.tab), .choose(tab: 1 - top.tab)]
        }
        if hasTabs ? !top.stacks[top.tab].isEmpty : places.count > 1 { steps += [.back, .back, .back] }
        for distance in [-3, -2, -1, 1, 2, 3] where history.pages.indices.contains(history.index + distance) {
            steps.append(.go(steps: distance))
        }
        return steps
    }

    /// What a script can do next, one after the other.
    func movesOfScript(using random: inout some RandomNumberGenerator) -> [Step] {
        var model = self
        return (0..<Int.random(in: 2...4, using: &random)).map { _ in
            let move = model.possibleSteps.filter(\.isOfScript).randomElement(using: &random)!
            _ = model.take(move)
            return move
        }
    }

    /// Returns the number of the new page, if there is one.
    mutating func take(_ step: Step) -> Int? {
        pages[front]!.tab = top.tab
        switch step {
        case .open(let hasTabs):
            let number = newPage(hasTabs: hasTabs)
            show(newPage: number)
            push(number)
            return number
        case .show(let hasTabs):
            let number = newPage(hasTabs: hasTabs, isInPlace: true)
            showInPlace(number)
            push(number)
            return number
        case .back:
            let before = shown
            if hasTabs {
                top.stacks[top.tab].removeLast()
                top.front = top.stacks[top.tab].last!
                forgetStacksWithOnePage()
            } else {
                places.removeLast()
            }
            visitFront(goingBackFrom: before.subtracting(shown))
            return nil
        case .choose(let tab):
            pages[front]!.tab = tab
            top.tab = tab
            if let last = top.stacks[tab].last {
                top.front = last
                visitFront()
            }
            return nil
        case .go(let steps):
            let target = history.index + steps
            let pagesInBetween = steps < 0 ? Set(history.pages[(target + 1)...history.index]) : []
            history.index = target
            goThroughHistory(over: pagesInBetween)
            return nil
        case .replace(let hasTabs):
            let (old, number) = (front, newPage(hasTabs: hasTabs, isInPlace: true))
            showInPlace(number)
            history.pages[history.index] = number
            pages[old]!.hidden = nil
            for page in pages.keys {
                guard let stack = pages[page]!.stack, stack.below.contains(old) else { continue }
                if pages[old]!.native == pages[number]!.native, pages[number]!.hasTabs {
                    pages[page]!.stack = (stack.place, stack.tab, stack.below.map { $0 == old ? number : $0 })
                } else {
                    // Its stack is gone, so it covers everything when somebody comes back.
                    pages[page]!.stack = nil
                }
            }
            return number
        case .popToRoot:
            let number = newPage(hasTabs: true)
            places = [Place(native: number, number: number, front: number, tab: hasTabs ? top.tab : 0)]
            history = History(pages: [number], index: 0)
            return number
        case .change, .answer:
            return nil
        }
    }

    private mutating func newPage(hasTabs: Bool, isInPlace: Bool = false) -> Int {
        let number = nextNumber
        nextNumber += 1
        // It stays in the stack of a tab only if it has tabs, too.
        let isInStack = top.stacks.contains { $0.dropFirst().contains(front) }
        let native = isInPlace ? (hasTabs || !isInStack ? pages[front]!.native : top.native) : number
        pages[number] = Page(hasTabs: hasTabs, native: native)
        return number
    }

    /// As in a browser, the history forgets what came after this place. Another stack can still show it.
    private mutating func push(_ number: Int) {
        history.pages.removeSubrange((history.index + 1)...)
        history.pages.append(number)
        history.index += 1
    }

    /// The user goes to the page that is in front now, which a stack has shown all the time. `gone` are the pages that no stack
    /// shows any more, if that is a way back.
    private mutating func visitFront(goingBackFrom gone: Set<Int>? = nil) {
        if let gone {
            // A native page is left with everything that it has shown before.
            for page in gone {
                left.insert(page)
                guard let last = history.pages.firstIndex(of: page) else { continue }
                left.formUnion(history.pages[..<last].filter { pages[$0]!.native == pages[page]!.native })
            }
        }
        if let known = history.pages.firstIndex(of: front) {
            // The way back can also lead over a page that no stack has shown.
            if gone != nil, known < history.index {
                let natives = Set(shown.map { pages[$0]!.native })
                left.formUnion(history.pages[(known + 1)...history.index].filter { !natives.contains(pages[$0]!.native) })
            }
            history.index = known
        } else {
            // It comes after the last page that the user has not left.
            history.index = history.pages[...history.index].lastIndex { !left.contains($0) } ?? -1
            push(front)
        }
        left.subtract(history.pages[...history.index])
        pages[front]!.hidden = nil
        // It is again in the stack in which it was, if the user has left that.
        if let stack = pages[front]!.stack, stack.place == top.native, top.stacks[stack.tab].isEmpty { restore(front, in: stack) }
    }

    /// The stack as it was, but without the pages that are gone for good.
    private mutating func restore(_ number: Int, in stack: (place: Int, tab: Int, below: [Int])) {
        let known = known
        let below = stack.below.filter { known.contains($0) }
        top.stacks[stack.tab] = below.isEmpty ? [] : below + [number]
        // The native page shows again what was in the stack at first.
        if let first = below.first, pages[first]!.native == top.native { top.number = first }
    }

    /// A page with the same tabs appears in the stack of the chosen tab. Every other page covers everything.
    private mutating func show(newPage number: Int) {
        if hasTabs, pages[number]!.hasTabs {
            let below = top.stacks[top.tab].isEmpty ? [front] : top.stacks[top.tab]
            pages[number]!.stack = (top.native, top.tab, below)
            top.stacks[top.tab] = below + [number]
            top.front = number
        } else {
            cover(with: number, tab: 0)
        }
    }

    /// The page in front makes room for another one on the same native page. Without tabs, that takes up the whole screen.
    private mutating func showInPlace(_ number: Int) {
        let old = front
        if hasTabs, pages[number]!.hasTabs {
            pages[number]!.stack = pages[old]!.stack
            rename(old, to: number)
        } else {
            showAlone(number, tab: 0)
        }
    }

    /// The whole native page shows this page, and nothing is in its tabs.
    private mutating func showAlone(_ number: Int, tab: Int) {
        if hasTabs, !top.isEmpty { pages[front]!.hidden = top }
        top = Place(native: top.native, number: pages[number]!.native == top.native ? number : top.number, front: number, tab: tab)
    }

    /// A native page shows another page now, wherever it is.
    private mutating func rename(_ old: Int, to new: Int) {
        func renamed(_ number: Int) -> Int { number == old ? new : number }
        for index in places.indices {
            places[index].number = renamed(places[index].number)
            places[index].front = renamed(places[index].front)
            places[index].stacks = places[index].stacks.map { $0.map(renamed) }
        }
    }

    /// Nothing shows a page at two places. So it leaves the stack in which it was, further below.
    private mutating func cover(with number: Int, tab: Int) {
        leave([number])
        replaceFirstPages(in: [number])
        pages[number]!.stack = nil
        places.append(Place(native: pages[number]!.native, number: number, front: number, tab: tab))
    }

    /// A stack with nothing in front of its first page shows what the page in front has there.
    private mutating func forgetStacksWithOnePage() {
        for tab in [0, 1] where top.stacks[tab].count == 1 { top.stacks[tab] = [] }
    }

    /// A script or the app goes to another page, which appears where it was. The pages that this goes back over go off all stacks, and so do
    /// those in front of this page in its stack. The others stay, wherever they are in the history.
    private mutating func goThroughHistory(over gone: Set<Int>) {
        let number = history.pages[history.index]
        let page = pages[number]!
        left.formUnion(gone)
        left.subtract(history.pages[...history.index])
        for page in gone { pages[page]!.hidden = nil }
        let home = places.last { $0.native == page.native || pages[$0.front]!.native == page.native }?.native
            ?? page.hidden?.native ?? page.stack?.place
        // What is in front of its place closes, and so does everything that this goes back over.
        if let position = places.lastIndex(where: { $0.native == home }) { places.removeSubrange((position + 1)...) }
        places = places.prefix(1) + places.dropFirst().filter { $0.native == home || !gone.contains($0.front) }
        let last = front
        defer { showTab(with: number) }
        // The user stays in the same tab, or finds the one that they have left.
        let tab = pages[last]!.hasTabs ? top.tab : page.tab
        // The native page can still be on the screen, with another page.
        if top.native != page.native, let old = shown.first(where: { pages[$0]!.native == page.native }) { rename(old, to: number) }
        leave(gone.filter { pages[$0]!.native != page.native })
        defer { replaceFirstPages(in: gone.filter { pages[$0]!.native != page.native }) }
        if let hidden = page.hidden, hidden.native == top.native {
            pages[number]!.hidden = nil
            top = hidden
            top.front = number
        } else if top.native == page.native {
            // If this page comes later than the one in the stack of a tab, one without tabs has hidden the stacks in between.
            let isPastStacks = last != top.number && history.pages[..<history.index].contains(last)
            if pages[last]!.hasTabs, page.hasTabs, !isPastStacks {
                rename(top.number, to: number)
                (top.front, top.tab) = (number, tab)
            } else {
                showAlone(number, tab: tab)
            }
        } else if let stack = page.stack, stack.place == top.native {
            top.tab = tab
            if let place = top.stacks.firstIndex(where: { $0.dropFirst().contains(number) }), let position = top.stacks[place].firstIndex(of: number) {
                top.stacks[place].removeSubrange((position + 1)...)
            } else {
                restore(number, in: stack)
            }
            top.front = number
        } else if top.front != number {
            cover(with: number, tab: page.tab)
        }
    }

    /// The tab with this page comes if the chosen one shows another page.
    private mutating func showTab(with number: Int) {
        guard let shown = top.stacks[top.tab].last, shown != number else { return }
        top.tab = [0, 1].first { top.stacks[$0].last == number } ?? top.tab
    }

    /// Without these pages, each stack shows the one before, unless that is gone for good.
    private mutating func leave(_ gone: Set<Int>) {
        let known = known
        for index in places.indices {
            var place = places[index]
            place.stacks = place.stacks.map { Array($0.prefix(1)) + $0.dropFirst().filter { !gone.contains($0) } }
            var seen: Set<Int> = []
            while gone.contains(place.front), place.front != place.number {
                let stack = seen.insert(place.front).inserted ? pages[place.front]!.stack : nil
                let next = stack.map { place.stacks[$0.tab].last ?? $0.below[0] }
                place.front = next.flatMap { known.contains($0) ? $0 : nil } ?? place.number
                place.tab = pages[place.front]!.tab
            }
            place.stacks = place.stacks.map { $0.count < 2 ? [] : $0 }
            places[index] = place
        }
    }

    /// The page in front of the tabs takes the place of the first one of a stack, if that is gone.
    private mutating func replaceFirstPages(in gone: Set<Int>) {
        for index in places.indices {
            let front = places[index].front
            places[index].stacks = places[index].stacks.map { stack in
                stack.first.map(gone.contains) == true ? [front] + stack.dropFirst() : stack
            }
        }
    }
}

/// A tab without a window, and what a user does in it.
@MainActor
private final class User {
    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    private(set) var model = Model()
    private(set) var steps: [String] = []
    /// The files and fonts of each page, by its number.
    private var files: [Int: FyrePageFiles] = [:]
    /// The addresses of the pages that have changed them.
    private var newAddresses: [Int: URL] = [:]
    /// The page that the engine had in front before the user went on.
    private var frontOfEngine = 0
    private let router: Router?

    /// The script of a page that opens all others itself. Its tabs stay, and it changes the text in each of them.
    private final class Router: Sendable {
        let texts = Mutex<[FyreNodeID]>([])

        func show(_ number: Int, on host: LocalVMLMockHost, in tabID: FyreTabID) {
            _ = host.emitOps(tabID: tabID, ops: texts.withLock(\.self).enumerated().map { tab, id in
                .setText(nodeID: id, text: Model.text(of: number, tab: tab))
            })
        }
    }

    init(hasRouter: Bool = false) async throws {
        engine = FyreEngine(host: host)
        router = hasRouter ? Router() : nil
        let start = URL(string: "https://fyre.local/0")!
        host.registerRoute(start.path(), vml: Self.markup(of: 0, hasTabs: true))
        session = try await engine.openTab(url: start)
        session.navigation.maxCoveredPages = 100
        #expect(await waitUntil { self.isAtRest })
        guard let router, let root = session.store.root else { return }
        router.texts.withLock { $0 = root.nodesOfPage.values.filter { $0.kind == .text }.map(\.id).sorted() }
        host.onPageEvent { [host] tabID, name in
            guard name == "popstate", let history = host.queryTabHistory(tabID: tabID),
                  let number = URL(string: history.urls[Int(history.currentIndex)]).flatMap({ Int($0.lastPathComponent) }) else { return false }
            router.show(number, on: host, in: tabID)
            return false
        }
    }

    private func url(of number: Int) -> URL { newAddresses[number] ?? URL(string: "https://fyre.local/\(number)")! }

    /// What a script sees.
    var history: Model.History {
        let history = host.queryTabHistory(tabID: session.id)
        let pages = (history?.urls ?? []).compactMap { URL(string: $0).flatMap { Int($0.lastPathComponent) } }
        return Model.History(pages: pages, index: Int(history?.currentIndex ?? -1))
    }

    /// The page that is still in front for the engine writes something into its address, as many scripts do all the time.
    func pageChangesAddress() {
        steps.append("changes address")
        let address = url(of: frontOfEngine).appending(queryItems: [URLQueryItem(name: "seen", value: "\(steps.count)")])
        newAddresses[frontOfEngine] = address
        host.runScript("history.replaceState", [address.absoluteString], in: session.id)
    }

    private static func markup(of number: Int, hasTabs: Bool) -> String {
        func screen(_ tab: Int?) -> String { "<VStack><Text>\(Model.text(of: number, tab: tab))</Text></VStack>" }
        guard hasTabs else {
            let stack = "<NavigationStack>\(screen(nil))</NavigationStack>"
            return number.isMultiple(of: 2) ? screen(nil) : number % 4 == 1 ? stack : "<WebForm>\(stack)</WebForm>"
        }
        let tabs = [0, 1].map { "<Tab value='\($0)'><NavigationStack>\(screen($0))</NavigationStack></Tab>" }
        return "<TabView>\(tabs.joined())</TabView>"
    }

    private var page: FyreShownPage { session.shownPage(at: session.navigation.topPlace) }
    private var tabView: FyreNode? { tabView(of: page) }
    private var chosenTab: Int? { chosenTab(of: page) }

    private func tabView(of page: FyreShownPage) -> FyreNode? { page.containers.first { $0.tagName == "TabView" } }

    private func chosenTab(of page: FyreShownPage) -> Int? {
        tabView(of: page).flatMap(TabView.shownTab(of:)).flatMap(Int.init)
    }

    /// Whether the engine and the client have the page that the user should see, and the engine has answered the choice of the tab.
    /// Otherwise the answer comes when the page is there again, and brings the tab along.
    var isAtRest: Bool {
        session.pageURL == url(of: model.front) && session.navigation.activeURL == session.pageURL
            && session.store.root.map(session.isFrozen(pageWith:)) == false
            && tabView.map { $0.acknowledgedEditRevision >= $0.outboundEditRevision } != false
    }

    /// Waits until the client has heard of everything. After a script has gone to other pages and back, the screen is right before that.
    func settle() async {
        await host.catchUp(with: session)
        session.clearDiagnostics()
        host.emitConsole(tabID: session.id, level: .warning, message: "settled")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message.contains("settled") } })
    }

    /// The page in front has to have the same files as the last time, and no other page has them. Returns what is wrong, or `nil`.
    func wrongFiles() -> String? {
        if router != nil { return nil }
        if let known = files.updateValue(session.pageFiles, forKey: model.front), known !== session.pageFiles {
            return "has lost the files of page \(model.front)"
        }
        let others = files.filter { $0.key != model.front && $0.value === session.pageFiles }.keys.sorted()
        return others.isEmpty ? nil : "has the files of page \(others[0]) on page \(model.front), too"
    }

    var screen: Screen {
        let below = session.pages.dropLast().map { entry in
            let page = session.shownPage(at: entry)
            let text = chosenTab(of: page).map { shown(in: page.innerStacks()[$0]) } ?? page.root
            return text?.textContent ?? "nothing"
        }
        guard let chosenTab else { return Screen(texts: [page.root?.textContent ?? "nothing"], below: below) }
        let stacks = page.innerStacks()
        return Screen(
            tab: chosenTab,
            texts: stacks.map { shown(in: $0)?.textContent ?? "nothing" },
            depths: stacks.map { session.navigation.innerStack($0.viewID)?.path.count ?? 0 },
            below: below
        )
    }

    private func shown(in stack: FyreNode) -> FyreNode? {
        let inner = session.navigation.innerStack(stack.viewID)
        guard let entry = inner?.path.last ?? inner?.first else { return stack }
        return session.page(for: entry).innerStack(stack.viewID)
    }

    /// The stack in the chosen tab.
    private var stack: FyreNode? { chosenTab.map { page.innerStacks()[$0] } }

    private func useStack() {
        session.lastUsedNode = stack.flatMap(shown)?.children.first ?? page.root?.children.first
    }

    /// Takes the step in the model. Returns the number of the new page, if there is one, which the server then has, too.
    private func takeInModel(_ step: Step) -> Int? {
        let number = model.take(step)
        if let number {
            let hasTabs = switch step {
            case .open(let hasTabs), .show(let hasTabs), .replace(let hasTabs): hasTabs
            default: true
            }
            host.registerRoute(url(of: number).path(), vml: Self.markup(of: number, hasTabs: hasTabs))
        }
        return number
    }

    /// The engine does all this and does not wait for the client.
    func takeAtOnce(_ moves: [Step]) {
        steps.append("at once \(moves)")
        useStack()
        for move in moves {
            let number = takeInModel(move)
            switch move {
            case .open(let hasTabs): load(number!, hasTabs: hasTabs, as: .push)
            case .show(let hasTabs): load(number!, hasTabs: hasTabs, as: nil)
            case .replace(let hasTabs): load(number!, hasTabs: hasTabs, as: .replace)
            case .popToRoot: load(number!, hasTabs: true, as: .popToRoot)
            case .go(let steps): host.runScript("history.go", ["\(steps)"], in: session.id)
            // No script does these.
            case .back, .choose, .change, .answer: break
            }
        }
    }

    /// What the client offers the user right now. Until the engine has followed the user, the back button is all that works, and a stack
    /// that the user has left is not there again yet. On a Mac, a stack with another page than the one in front has no back button.
    var possibleSteps: [Step] {
        model.possibleSteps.filter { step in
            guard case .back = step else { return !page.isFrozen && !(router != nil && step.showsPlainPage) }
            return stack.map { !session.stackItems(in: .element($0.viewID)).isEmpty } != false
        }
    }

    func take(_ step: Step) {
        steps.append("\(step)")
        // Until it has heard of the first of several steps, the engine has the same page as before.
        if isAtRest { frontOfEngine = model.front }
        let stack = stack
        useStack()
        let number = takeInModel(step)
        switch step {
        case .open(let hasTabs) where router != nil:
            load(number!, hasTabs: hasTabs, as: .push)
        case .show(let hasTabs) where router != nil:
            load(number!, hasTabs: hasTabs, as: nil)
        case .open:
            session.navigate(to: url(of: number!), presentationHint: .push)
        case .show:
            session.navigate(to: url(of: number!))
        case .back:
            if let stack {
                let id = FyreStackID.element(stack.viewID)
                session.setStackItems(session.stackItems(in: id).dropLast(), in: id)
            } else {
                session.goBack(from: session.navigation.path.last!)
            }
        case .choose(let tab):
            session.editControl(tabView!.id, state: .selection(values: ["\(tab)"]))
            session.userHasChosen(tab: "\(tab)", of: tabView!)
        case .go(let steps):
            session.goHistory(delta: steps)
        case .replace(let hasTabs):
            load(number!, hasTabs: hasTabs, as: .replace)
        case .popToRoot:
            load(number!, hasTabs: true, as: .popToRoot)
        case .change:
            host.runScript("addEventListener", ["beforeunload", "preventDefault"], in: session.id)
            session.dispatchCustomEvent(session.store.root!.id, name: "typed", isFromUser: true)
        case .answer(let isLeaving):
            session.respondToDialog(isLeaving ? .accepted(text: nil) : .dismissed)
        }
    }

    /// Answers the question of a page. A user who stays has to see what was there `before`, and types on. Until then, a server or a
    /// script could not lead out of the page, and nobody would be asked.
    func answer(isLeaving: Bool, before: Model) async {
        if !isLeaving { model = before }
        take(.answer(isLeaving: isLeaving))
        guard !isLeaving, let page = session.store.root else { return }
        session.dispatchCustomEvent(page.id, name: "typed", isFromUser: true)
        await host.catchUp(with: session)
    }

    private func load(_ number: Int, hasTabs: Bool, as hint: FyrePresentationHint?) {
        if let router { return open(number, as: hint, with: router) }
        _ = host.loadVML(Self.markup(of: number, hasTabs: hasTabs), into: session.id, url: url(of: number), presentationHint: hint)
    }

    /// Every second page makes its entry first, as some routers do.
    private func open(_ number: Int, as hint: FyrePresentationHint?, with router: Router) {
        func run(_ method: String, _ arguments: [String]) -> FyreCallResponse? { host.runScript(method, arguments, in: session.id) }
        let url = url(of: number).absoluteString, isLate = number.isMultiple(of: 2)
        if hint == .replace {
            _ = run("history.replaceState", [url])
            return router.show(number, on: host, in: session.id)
        }
        if isLate { _ = run("history.pushState", [url]) }
        let transition = run("document.startViewTransition", [hint?.rawValue].compactMap(\.self))
        if !isLate { _ = run("history.pushState", [url]) }
        router.show(number, on: host, in: session.id)
        if case .value(let transition) = transition { _ = run("transition.updateCallbackDone", [transition]) }
    }
}
#endif
