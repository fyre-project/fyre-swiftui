import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// The native stack around a page. It takes only one change at a time. While a page or an alert still moves, UIKit drops a new path,
/// SwiftUI takes the next page for the one that goes away, or the app hangs, as on iPadOS 26.
///
/// Only UIKit says what a stack does. On a Mac and a watch, a change counts as done in the next turn of the main thread.
@MainActor
final class NativeStack {
    /// The same stack for the page below. In a stack of the app, each page opens the next one.
    private let below: NativeStack?
    /// Those who can open a page in this stack. In a column without a stack, that is each element with a `navigationDestination`.
    private let users = NSHashTable<AnyObject>.weakObjects()
    /// The changes that the stack does not show yet. The user can also make one, with the back button or a swipe.
    private var changes = 0
    /// Those of them that can slide.
    private var slides = 0

    /// Whether only one user of this stack may show pages at a time, because all of them share one toolbar on a Mac (#504).
    let sharesToolbar: Bool

    init(above below: NativeStack? = nil, sharesToolbar: Bool = false) {
        self.below = below
        self.sharesToolbar = sharesToolbar
    }

    #if canImport(UIKit) && !os(watchOS)
    /// The controller of the page in front of which the others open.
    fileprivate weak var page: UIViewController?

    /// The controller of the stack. `nil` if nobody can see it, for example in a hidden tab: there, SwiftUI and UIKit move nothing.
    private var controller: UINavigationController? {
        guard let page else { return below?.controller }
        return page.navigationController.flatMap { $0.viewIfLoaded?.window == nil ? nil : $0 }
    }

    /// Whether this page is not there yet, or something further down opens or closes, or has to. That goes first, because it can take this
    /// page away, too.
    private var isBelowChanging: Bool {
        guard let below else { return false }
        let isThere = page.map { controller?.viewControllers.contains($0) == true } == true
        return !isThere || below.changes > 0 || below.isBelowChanging || below.allUsers.contains { $0.wantsChange }
    }

    /// Whether a page of the stack moves, or something in front of it: a sheet, an alert or an active search.
    private var isMoving: Bool {
        guard let stack = controller else { return false }
        let around = Array(sequence(first: stack as UIViewController, next: \.parent))
        // A page can also present a search by itself.
        let inFront = (stack.topViewController ?? stack).presentedViewController
        return stack.transitionCoordinator != nil
            || (around + [inFront].compactMap(\.self)).contains { $0.isBeingPresented || $0.isBeingDismissed }
    }

    /// Whether a page of the stack slides. A controller also names the transition of what is around it, such as an alert that closes.
    private var isSliding: Bool {
        guard let stack = controller, let transition = stack.transitionCoordinator else { return false }
        return transition.containerView.isDescendant(of: stack.view)
    }

    /// `nil` if nobody can say it. On an iPhone, all columns of a split view are in one stack.
    private var pagesInFront: Int? {
        guard let page, let stack = controller, stack.splitViewController == nil,
              let position = stack.viewControllers.firstIndex(of: page) else { return nil }
        return stack.viewControllers.count - position - 1
    }
    #else
    private var isBelowChanging: Bool { false }
    private var isMoving: Bool { false }
    private var isSliding: Bool { false }
    private var pagesInFront: Int? { nil }
    #endif

    private var allUsers: [any StackUser] { users.allObjects.compactMap { $0 as? any StackUser } }

    func add(_ user: some StackUser) { users.add(user) }

    func remove(_ user: some StackUser) { users.remove(user) }

    /// Whether another stack that shares this toolbar shows a page now. On a Mac, a second back button in the same toolbar ends the app (#504).
    func hasOtherPage(for user: some StackUser) -> Bool {
        sharesToolbar && allUsers.contains { $0 !== user && $0.hasPages }
    }

    /// Whether `user` can change the stack now. What goes away does so before something new comes.
    ///
    /// If a sheet closes in the same update, nothing moves yet. Then UIKit changes the page below it at once, and nobody sees the old one.
    ///
    /// A path that comes `atOnce`, without a slide, only waits for the slides of the stack itself: neither for an alert that closes, nor for
    /// another path that has come like that.
    func canChange(for user: some StackUser, opening: Bool = false, atOnce: Bool = false) -> Bool {
        if opening, hasOtherPage(for: user) { return false }
        let isResting = atOnce ? slides == 0 && !isSliding : changes == 0 && !isMoving
        return isResting && !isBelowChanging && !allUsers.contains { $0 !== user && $0.closesPage }
    }

    /// `user` has just given the stack something else to show. ``finishChange(slides:where:)`` has to follow.
    func beginChange(by user: some StackUser, slides canSlide: Bool) {
        users.add(user)
        changes += 1
        if canSlide { slides += 1 }
    }

    /// Waits until the stack shows it. `isRight` says that of the number of pages in front of the first one.
    func finishChange(slides canSlide: Bool, where isRight: (_ pagesInFront: Int) -> Bool) async {
        _ = await rest { pagesInFront.map(isRight) != false }
        changes -= 1
        if canSlide { slides -= 1 }
    }

    /// Whether the pages in front of `path` have to go before its first page can become another one.
    func closesFirst<Path: NativePath>(_ path: Path) -> Bool { !Path.canReplacePages && (pagesInFront ?? 0) > 1 }

    /// Waits until nothing moves, and it `isRight`. Returns `false` if it still is not a second after the last movement. Then something is
    /// in the way that nobody can see, for example in a hidden column, and nobody waits for that for ever.
    func rest(until isRight: () -> Bool) async -> Bool {
        #if canImport(UIKit) && !os(watchOS)
        // UIKit can also begin a moment later, for example when an alert has gone.
        let neededChecks = 3
        #else
        let neededChecks = 1
        #endif
        var (rightChecks, wrongChecks) = (0, 0)
        while wrongChecks < 60 {
            if isMoving {
                (rightChecks, wrongChecks) = (0, 0)
            } else if isRight() {
                rightChecks += 1
                if rightChecks == neededChecks { return true }
            } else {
                (rightChecks, wrongChecks) = (0, wrongChecks + 1)
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        return false
    }
}

/// What SwiftUI takes as the path of a native stack: all pages in front of the first one, the next page, or whether there is one.
protocol NativePath: Equatable {
    static var withoutPages: Self { get }
    /// Whether SwiftUI can take another first page while there are others in front of it.
    static var canReplacePages: Bool { get }
    /// Whether so many pages are in front of the first one when the stack shows this path.
    func leads(to pagesInFront: Int) -> Bool
}

extension Array: NativePath where Element: Equatable {
    static var withoutPages: [Element] { [] }
    static var canReplacePages: Bool { true }
    func leads(to pagesInFront: Int) -> Bool { count == pagesInFront }
}

extension Optional: NativePath where Wrapped: Equatable {
    static var withoutPages: Wrapped? { nil }
    /// With `navigationDestination(item:)`, the pages in front stay there on an Apple TV.
    static var canReplacePages: Bool { false }
    /// The next page can open others.
    func leads(to pagesInFront: Int) -> Bool { (self != nil) == (pagesInFront > 0) }
}

extension Bool: NativePath {
    static var withoutPages: Bool { false }
    static var canReplacePages: Bool { true }
    func leads(to pagesInFront: Int) -> Bool { self == (pagesInFront > 0) }
}

/// Somebody who can open a page in a ``NativeStack``.
@MainActor
protocol StackUser: AnyObject {
    /// Whether the stack has not heard yet of what it wants.
    var wantsChange: Bool { get }
    /// Whether that is to take its page away.
    var closesPage: Bool { get }
    /// Whether it shows a page now.
    var hasPages: Bool { get }
}

/// Lets a ``NativeStack`` find its controller. This belongs on the page in front of which the others open.
struct FindsStack: ViewModifier {
    let stack: NativeStack

    func body(content: Content) -> some View {
        #if canImport(UIKit) && !os(watchOS)
        content.background { Finder(stack: stack) }
        #else
        content
        #endif
    }
}

#if canImport(UIKit) && !os(watchOS)
private struct Finder: UIViewRepresentable {
    let stack: NativeStack

    final class FinderView: UIView {
        var stack: NativeStack?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let controllers = sequence(first: self as UIResponder, next: \.next).compactMap { $0 as? UIViewController }
            guard window != nil, let stack = controllers.lazy.compactMap({ $0 as? UINavigationController }).first else { return }
            self.stack?.page = stack.viewControllers.first(where: controllers.contains)
        }
    }

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) { view.stack = stack }
}
#endif
