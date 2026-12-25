#if os(macOS)
import Foundation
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

    @Test("It is also right when a script does several things before the client hears of the first one", arguments: seeds.prefix(100))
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

    private func check(_ user: User) async throws {
        let expected = user.model.screen
        let isRight = await waitUntil(timeout: .seconds(2)) { user.isAtRest && user.screen == expected }
        try #require(isRight, "\(user.steps)\nshows \(user.screen)\ninstead of \(expected)")
        try #require(user.hasOwnFiles(), "\(user.steps)\nhas the files of another page")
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
        session.navigate(to: url("/mail"))
        #expect(await isAt("/mail"))
        try choose("settings")
        session.navigate(to: url("/profile"))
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
    /// The user taps a link, or the server answers a form. The new page has tabs or not.
    case open(hasTabs: Bool)
    /// The user goes back in the stack of the chosen tab, or leaves a page without tabs.
    case back
    case choose(tab: Int)
    /// A script or the app goes through the history.
    case go(steps: Int)
    /// The server answers with another page in place of this one.
    case replace(hasTabs: Bool)
    case popToRoot
    /// The user types something, and from now on the page asks before the user leaves it. The client can still have to hear that.
    case change(isKnown: Bool)
    case answer(isLeaving: Bool)

    /// Whether the engine can do it without the client.
    var isOfScript: Bool {
        switch self {
        case .open, .replace, .popToRoot, .go: true
        case .back, .choose, .change, .answer: false
        }
    }

    /// Whether the user sees the result before the engine hears of it.
    var isAtOnce: Bool {
        switch self {
        case .back, .choose: true
        case .open, .go, .replace, .popToRoot, .change, .answer: false
        }
    }

    var description: String {
        switch self {
        case .open(let hasTabs): hasTabs ? "open" : "openPlain"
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
        /// Where it was: in the stack of a tab on the page `place`, with these pages below. `nil` if it covers everything.
        var stack: (place: Int, tab: Int, below: [Int])?
        /// The tab that was chosen when the user has left the page.
        var tab = 0
    }

    /// A page that covers everything below it, and what the user has opened in its tabs.
    struct Place {
        var number: Int
        /// The page that the engine had there last.
        var front: Int
        var tab: Int
        /// The pages in the stack of each tab. The first one is what the stack has shown before the user has opened others.
        var stacks: [[Int]] = [[], []]
    }

    private var pages = [0: Page(hasTabs: true)]
    private var places = [Place(number: 0, front: 0, tab: 0)]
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

    private func text(inTab tab: Int, of place: Place) -> String {
        Self.text(of: place.stacks[tab].last ?? place.front, tab: tab)
    }

    var possibleSteps: [Step] {
        var steps: [Step] = [
            .open(hasTabs: true), .open(hasTabs: false), .replace(hasTabs: true), .replace(hasTabs: false), .popToRoot,
        ]
        if hasTabs {
            steps += [.open(hasTabs: true), .open(hasTabs: true), .choose(tab: 1 - top.tab), .choose(tab: 1 - top.tab)]
        }
        if hasTabs ? !top.stacks[top.tab].isEmpty : places.count > 1 { steps += [.back, .back, .back] }
        for distance in [-2, -1, 1, 2] where history.pages.indices.contains(history.index + distance) {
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
            let number = newPage(hasTabs: hasTabs)
            replace(front, with: number)
            history.pages[history.index] = number
            return number
        case .popToRoot:
            let number = newPage(hasTabs: true)
            places = [Place(number: number, front: number, tab: hasTabs ? top.tab : 0)]
            history = History(pages: [number], index: 0)
            return number
        case .change, .answer:
            return nil
        }
    }

    private mutating func newPage(hasTabs: Bool) -> Int {
        pages[nextNumber] = Page(hasTabs: hasTabs)
        defer { nextNumber += 1 }
        return nextNumber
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
        left.formUnion(gone ?? [])
        if let known = history.pages.firstIndex(of: front) {
            // The way back can also lead over a page that no stack has shown.
            if gone != nil, known < history.index { left.formUnion(Set(history.pages[(known + 1)...history.index]).subtracting(shown)) }
            history.index = known
        } else {
            // It comes after the last page that the user has not left.
            history.index = history.pages[...history.index].lastIndex { !left.contains($0) } ?? -1
            push(front)
        }
        left.subtract(history.pages[...history.index])
        // It is again in the stack in which it was, if the user has left that.
        if let stack = pages[front]!.stack, stack.place == top.number, top.stacks[stack.tab].isEmpty { restore(front, in: stack) }
    }

    /// The stack as it was, but without the pages that are gone for good.
    private mutating func restore(_ number: Int, in stack: (place: Int, tab: Int, below: [Int])) {
        let below = stack.below.filter { history.pages.contains($0) || shown.contains($0) }
        top.stacks[stack.tab] = below.isEmpty ? [] : below + [number]
    }

    /// A page with the same tabs appears in the stack of the chosen tab. Every other page covers everything.
    private mutating func show(newPage number: Int) {
        if hasTabs, pages[number]!.hasTabs {
            let below = top.stacks[top.tab].isEmpty ? [front] : top.stacks[top.tab]
            pages[number]!.stack = (top.number, top.tab, below)
            top.stacks[top.tab] = below + [number]
            top.front = number
        } else {
            cover(with: number, tab: 0)
        }
    }

    /// Nothing shows a page at two places. So it leaves the stack in which it was, further below.
    private mutating func cover(with number: Int, tab: Int) {
        leave([number])
        replaceFirstPages(in: [number])
        pages[number]!.stack = nil
        places.append(Place(number: number, front: number, tab: tab))
    }

    /// A stack with nothing in front of its first page shows what the page in front has there.
    private mutating func forgetStacksWithOnePage() {
        for tab in [0, 1] where top.stacks[tab].count == 1 { top.stacks[tab] = [] }
    }

    /// A script or the app goes to another page, which appears where it was. The pages that this goes back over go off all stacks. The
    /// others stay, wherever they are in the history.
    private mutating func goThroughHistory(over gone: Set<Int>) {
        let number = history.pages[history.index]
        left.formUnion(gone)
        left.subtract(history.pages[...history.index])
        while places.count > 1, gone.contains(top.number) { places.removeLast() }
        let tab = top.tab
        leave(gone)
        defer { replaceFirstPages(in: gone) }
        let stack = pages[number]!.stack
        guard number == top.number || stack?.place == top.number else { return cover(with: number, tab: pages[number]!.tab) }
        // The user stays in the same tab.
        top.tab = tab
        if let stack, number != top.number, !top.stacks.contains(where: { $0.dropFirst().contains(number) }) { restore(number, in: stack) }
        top.front = number
    }

    /// Without these pages, each stack shows the one before, unless that is gone for good.
    private mutating func leave(_ gone: Set<Int>) {
        let known = shown.union(history.pages)
        for index in places.indices {
            var place = places[index]
            place.stacks = place.stacks.map { Array($0.prefix(1)) + $0.dropFirst().filter { !gone.contains($0) } }
            var seen: Set<Int> = []
            while gone.contains(place.front) {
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

    private mutating func replace(_ old: Int, with new: Int) {
        let keepsTabs = hasTabs && pages[new]!.hasTabs
        if hasTabs, !keepsTabs, old != top.number {
            // It cannot be in the stack of a tab, so it covers the tabs.
            leave([old])
            replaceFirstPages(in: [old])
            return cover(with: new, tab: 0)
        }
        func renamed(_ number: Int) -> Int { number == old ? new : number }
        pages[new]!.stack = pages[old]!.stack
        for number in pages.keys {
            guard let stack = pages[number]!.stack else { continue }
            // Without tabs, there is nothing left to come back to.
            pages[number]!.stack = (stack.place == old && !keepsTabs ? -1 : renamed(stack.place), stack.tab, stack.below.map(renamed))
        }
        guard keepsTabs else {
            top = Place(number: new, front: new, tab: 0)
            return
        }
        // A page that covers everything can also still be in a stack below.
        for index in places.indices {
            places[index].number = renamed(places[index].number)
            places[index].front = renamed(places[index].front)
            places[index].stacks = places[index].stacks.map { $0.map(renamed) }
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

    init() async throws {
        engine = FyreEngine(host: host)
        let start = URL(string: "https://fyre.local/0")!
        host.registerRoute(start.path(), vml: Self.markup(of: 0, hasTabs: true))
        session = try await engine.openTab(url: start)
        session.navigation.maxCoveredPages = 100
        #expect(await waitUntil { self.isAtRest })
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

    /// Whether the engine and the client have the page that the user should see.
    var isAtRest: Bool {
        session.pageURL == url(of: model.front) && session.navigation.activeURL == session.pageURL
            && session.store.root.map(session.isFrozen(pageWith:)) == false
    }

    /// Whether the page in front has the same files as the last time, and no other page has them.
    func hasOwnFiles() -> Bool {
        let known = files.updateValue(session.pageFiles, forKey: model.front)
        return known.map { $0 === session.pageFiles } != false && files.count { $0.value === session.pageFiles } == 1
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
            case .open(let hasTabs), .replace(let hasTabs): hasTabs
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
            case .open(let hasTabs): load(number!, hasTabs: hasTabs, as: nil)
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
            guard case .back = step else { return !page.isFrozen }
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
        case .open:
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
        // The answer does not wait in the queue of the client, so the next event could be faster.
        #expect(await waitUntil { self.session.dialogAnswers.isEmpty })
        session.dispatchCustomEvent(page.id, name: "typed", isFromUser: true)
        await host.catchUp(with: session)
    }

    private func load(_ number: Int, hasTabs: Bool, as hint: FyrePresentationHint?) {
        _ = host.loadVML(Self.markup(of: number, hasTabs: hasTabs), into: session.id, url: url(of: number), presentationHint: hint)
    }
}
#endif
