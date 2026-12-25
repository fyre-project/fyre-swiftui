#if os(macOS)
import Foundation
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The engine has one history, and the client shows it in several stacks. Here, users do whatever comes to their mind, and a
/// simple model says what they have to see. There is no window, so this is fast.
@MainActor
@Suite("Stacks and history", .oneAtATime)
struct StackHistoryTests {
    /// The last ones do something rare that once went wrong.
    private nonisolated static let seeds: [UInt64] = Array(1...100) + [121, 239, 350, 407, 1195, 1513, 1585, 1604]

    @Test("Every stack shows the right page, whatever the user and the page do", arguments: seeds)
    func randomSteps(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<25 {
            user.take(user.model.possibleSteps.randomElement(using: &random)!)
            try await check(user)
        }
        await user.engine.shutdown()
    }

    @Test("It is also right when a script does several things before the client hears of the first one", arguments: seeds.prefix(100))
    func severalAtOnce(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<12 {
            user.take(user.model.possibleSteps.randomElement(using: &random)!)
            try await check(user)
            await user.takeAtOnce(user.model.movesOfScript(using: &random))
            try await check(user)
        }
        await user.engine.shutdown()
    }

    private func check(_ user: User) async throws {
        let expected = user.model.screen
        let isRight = await waitUntil(timeout: .seconds(2)) { user.isAtRest && user.screen == expected }
        try #require(isRight, "\(user.steps)\nshows \(user.screen)\ninstead of \(expected)")
        try #require(user.hasOwnFiles(), "\(user.steps)\nhas the files of another page")
    }

    @Test("A user who stays on a page that asks finds every stack as it was", arguments: 1...60 as ClosedRange<UInt64>)
    func pagesThatAsk(seed: UInt64) async throws {
        var random = SplitMix64(state: seed)
        let user = try await User()
        for _ in 0..<25 {
            let before = user.model
            let changes = [Step.change(isKnown: true), .change(isKnown: false), .change(isKnown: false)]
            let step = (before.possibleSteps + changes).randomElement(using: &random)!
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
        case .open, .replace, .popToRoot, .go(steps: -1): true
        case .back, .choose, .go, .change, .answer: false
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
    private(set) var history = [0]
    private var index = 0
    private var nextNumber = 1

    private var top: Place {
        get { places[places.count - 1] }
        set { places[places.count - 1] = newValue }
    }
    var front: Int { top.front }
    private var hasTabs: Bool { pages[front]!.hasTabs }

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
        for distance in [-2, -1, 1, 2] where history.indices.contains(index + distance) { steps.append(.go(steps: distance)) }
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
            if hasTabs {
                top.stacks[top.tab].removeLast()
                let shown = top.stacks[top.tab].last!
                forgetStacksWithOnePage()
                visit(shown)
            } else {
                places.removeLast()
                visit(front)
            }
            return nil
        case .choose(let tab):
            pages[front]!.tab = tab
            top.tab = tab
            if let last = top.stacks[tab].last { visit(last) }
            return nil
        case .go(let steps):
            index += steps
            goThroughHistory(to: history[index])
            return nil
        case .replace(let hasTabs):
            let number = newPage(hasTabs: hasTabs)
            replace(front, with: number)
            history[index] = number
            return number
        case .popToRoot:
            let number = newPage(hasTabs: true)
            places = [Place(number: number, front: number, tab: hasTabs ? top.tab : 0)]
            history = [number]
            index = 0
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

    /// The history forgets what came after this place.
    private mutating func push(_ number: Int) {
        history.removeSubrange((index + 1)...)
        history.append(number)
        index += 1
    }

    /// The user goes on with a page that is still there. If the history has lost it, the client opens it again.
    private mutating func visit(_ number: Int) {
        guard number != front || history[index] != number else { return }
        top.front = number
        guard let known = history.firstIndex(of: number) else { return push(number) }
        index = known
        // It is again in the stack in which it was, if the user has left that.
        if let stack = pages[number]!.stack, stack.place == top.number, top.stacks[stack.tab].isEmpty { restore(number, in: stack) }
    }

    private mutating func restore(_ number: Int, in stack: (place: Int, tab: Int, below: [Int])) {
        top.stacks[stack.tab] = Array(stack.below.prefix(1)) + stack.below.dropFirst().filter(history.contains) + [number]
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

    private mutating func cover(with number: Int, tab: Int) {
        pages[number]!.stack = nil
        places.append(Place(number: number, front: number, tab: tab))
    }

    /// A stack with nothing in front of its first page shows what the page in front has there.
    private mutating func forgetStacksWithOnePage() {
        for tab in [0, 1] where top.stacks[tab].count == 1 { top.stacks[tab] = [] }
    }

    /// A page that comes back appears where it was. Everything that comes later in the history goes away.
    private mutating func goThroughHistory(to number: Int) {
        let later = Set(history[(index + 1)...])
        while places.count > 1, later.contains(top.number) { places.removeLast() }
        let tab = top.tab
        for index in places.indices { leave(later, in: &places[index]) }
        let stack = pages[number]!.stack
        if number != top.number, stack?.place != top.number { return cover(with: number, tab: pages[number]!.tab) }
        // The user stays in the same tab.
        top.tab = tab
        if let tab = [0, 1].first(where: { top.stacks[$0].dropFirst().contains(number) }) {
            top.stacks[tab].removeSubrange((top.stacks[tab].lastIndex(of: number)! + 1)...)
        } else if let stack, number != top.number {
            restore(number, in: stack)
        }
        top.front = number
    }

    /// Without them, each stack shows the page before.
    private func leave(_ later: Set<Int>, in place: inout Place) {
        place.stacks = place.stacks.map { Array($0.prefix(1)) + $0.dropFirst().filter { !later.contains($0) } }
        while later.contains(place.front), let stack = pages[place.front]!.stack {
            place.front = place.stacks[stack.tab].last ?? stack.below[0]
            place.tab = pages[place.front]!.tab
        }
        place.stacks = place.stacks.map { $0.count == 1 ? [] : $0 }
    }

    private mutating func replace(_ old: Int, with new: Int) {
        let keepsTabs = hasTabs && pages[new]!.hasTabs
        if hasTabs, !keepsTabs, old != top.number {
            // It cannot be in the stack of a tab, so it covers the tabs.
            leave([old], in: &top)
            return cover(with: new, tab: 0)
        }
        func renamed(_ number: Int) -> Int { number == old ? new : number }
        pages[new]!.stack = pages[old]!.stack
        for number in pages.keys {
            guard let stack = pages[number]!.stack else { continue }
            // Without tabs, there is nothing left to come back to.
            pages[number]!.stack = (stack.place == old && !keepsTabs ? -1 : renamed(stack.place), stack.tab, stack.below.map(renamed))
        }
        top.number = renamed(top.number)
        top.front = new
        top.stacks = keepsTabs ? top.stacks.map { $0.map(renamed) } : [[], []]
        if !keepsTabs { top.tab = 0 }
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

    init() async throws {
        engine = FyreEngine(host: host)
        host.registerRoute(Self.url(of: 0).path(), vml: Self.markup(of: 0, hasTabs: true))
        session = try await engine.openTab(url: Self.url(of: 0))
        session.navigation.maxCoveredPages = 100
        #expect(await waitUntil { self.isAtRest })
    }

    private static func url(of number: Int) -> URL { URL(string: "https://fyre.local/\(number)")! }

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
        session.pageURL == Self.url(of: model.front) && session.navigation.activeURL == session.pageURL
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
            host.registerRoute(Self.url(of: number).path(), vml: Self.markup(of: number, hasTabs: hasTabs))
        }
        return number
    }

    /// The engine does all this and does not wait for the client.
    func takeAtOnce(_ moves: [Step]) async {
        steps.append("at once \(moves)")
        useStack()
        for move in moves {
            let number = takeInModel(move)
            switch move {
            case .open(let hasTabs): load(number!, hasTabs: hasTabs, as: nil)
            case .replace(let hasTabs): load(number!, hasTabs: hasTabs, as: .replace)
            case .popToRoot: load(number!, hasTabs: true, as: .popToRoot)
            case .go: await host.goBack(tabID: session.id)
            // No script does these.
            case .back, .choose, .change, .answer: break
            }
        }
    }

    func take(_ step: Step) {
        steps.append("\(step)")
        let navigation = session.navigation
        let stack = stack
        useStack()
        let number = takeInModel(step)
        switch step {
        case .open:
            session.navigate(to: Self.url(of: number!))
        case .back:
            if let stack, let count = navigation.innerStack(stack.viewID)?.path.count {
                session.perform(navigation.goBack(inInnerStack: stack.viewID, to: count - 1))
            } else {
                session.goBack(from: navigation.path.last!)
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
        _ = host.loadVML(Self.markup(of: number, hasTabs: hasTabs), into: session.id, url: Self.url(of: number), presentationHint: hint)
    }
}
#endif
