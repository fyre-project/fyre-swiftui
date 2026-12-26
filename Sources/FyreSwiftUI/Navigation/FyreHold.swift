import SwiftUI
import FyreBridge
#if os(iOS) || os(visionOS)
import UIKit
#endif

extension FyreTabSession {
    /// Whether a page can ask before the user goes back from an item of a native stack. What a page has opened itself is no
    /// step in the history.
    func isHeld(_ item: FyreStackItem, in stackID: FyreStackID) -> Bool {
        guard navigation.entryThatCanAsk != nil, case .page(let entry) = item, entry != navigation.nextScreen?.entry else { return false }
        guard case .element(let id) = stackID else { return navigation.canAsk(beforeLeaving: entry) }
        return navigation.canAsk(beforeLeaving: entry, inInnerStack: id)
    }

    /// Whether a finger moves a page in a native stack, or has just let go of it.
    var isPageAtFinger: Bool {
        #if os(iOS) || os(visionOS)
        hasController {
            guard $0 is UINavigationController, let step = $0.transitionCoordinator else { return false }
            return step.isInteractive || step.initiallyInteractive
        }
        #else
        false
        #endif
    }

    /// Whether a search field has just been tapped, and the search is not open yet.
    var isSearchOpening: Bool {
        #if os(iOS) || os(visionOS)
        hasController { $0 is UISearchController && $0.isBeingPresented }
        #else
        false
        #endif
    }

    #if os(iOS) || os(visionOS)
    private func hasController(where isIt: (UIViewController) -> Bool) -> Bool {
        var controllers = [window?.rootViewController].compactMap(\.self)
        while let controller = controllers.popLast() {
            if isIt(controller) { return true }
            controllers += controller.children + [controller.presentedViewController].compactMap(\.self)
        }
        return false
    }
    #endif

    /// Whether "back" leads out of the tab.
    var isOnFirstPage: Bool {
        navigation.nextScreen == nil && navigation.places.count < 2 && navigation.innerStacks.allSatisfy(\.path.isEmpty) && navigation.openedViews.isEmpty
    }

    /// The user wants to go back from an item.
    func goBack(from item: FyreStackItem, in stackID: FyreStackID) {
        setStackItems(Array(stackItems(in: stackID).prefix { $0 != item }), in: stackID)
    }
}

/// Keeps an item in its native stack while a page can ask before the user leaves it.
///
/// Whatever this does not hold, SwiftUI takes away, and gets it back at once from the binding of the stack.
struct HoldsItem: ViewModifier {
    let session: FyreTabSession
    let item: FyreStackItem
    let stackID: FyreStackID

    func body(content: Content) -> some View {
        content.holdsPage(needsHold && session.isHeld(item, in: stackID), of: session) { session.goBack(from: item, in: stackID) }
    }

    private var needsHold: Bool {
        #if os(macOS)
        // In the stack of the client, SwiftUI then does not even touch the page. In one of the app, it builds the page again.
        stackID == .app
        #elseif os(watchOS)
        // Without the native back button, the swipe would do nothing.
        false
        #else
        true
        #endif
    }
}

extension View {
    /// While `isHeld`, the way back from this page of a native stack looks as always, but it only runs `goBack`.
    @ViewBuilder
    func holdsPage(_ isHeld: Bool, of session: FyreTabSession, goBack: @escaping () -> Void) -> some View {
        #if os(iOS) || os(visionOS)
        background { PageHolder(isHeld: isHeld, goBack: goBack) }
        #elseif os(tvOS)
        // The back button is on the remote.
        onExitCommand(perform: isHeld ? goBack : nil)
        #else
        // Nobody can ask the native button first, so another one stands in for it.
        background {
            if isHeld {
                SwiftUI.Color.clear.navigationBarBackButtonHidden().toolbar {
                    SwiftUI.ToolbarItem(placement: FyreBackButton.placement) {
                        SwiftUI.Button(
                            String(.ofClient("Back"), in: session.appLocale), systemImage: "chevron.backward", action: goBack
                        )
                    }
                }
            }
        }
        #endif
    }

    /// While `isHeld`, a sheet around this view springs back when the user wants to close it, and only runs `close`.
    @ViewBuilder
    func holdsSheet(_ isHeld: Bool, close: @escaping () -> Void) -> some View {
        #if os(iOS)
        background { SheetHolder(isHeld: isHeld, close: close) }
        #elseif os(tvOS)
        onExitCommand(perform: isHeld ? close : nil)
        #else
        self
        #endif
    }
}

#if os(iOS) || os(visionOS)
/// SwiftUI can only hide the back button, and that also takes away the swipes and changes how the bar looks. So this asks the
/// controller of the stack.
struct PageHolder: UIViewRepresentable {
    let isHeld: Bool
    let goBack: () -> Void

    func makeUIView(context: Context) -> HolderView {
        let view = HolderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: HolderView, context: Context) {
        view.goBack = goBack
        view.isHeld = isHeld
    }

    final class HolderView: UIView, UIGestureRecognizerDelegate {
        var goBack: () -> Void = {}
        var isHeld = false {
            didSet { if isHeld != oldValue { update() } }
        }
        private weak var page: UIViewController?
        /// What would move the page: a swipe from the edge, and from iOS 26 on also one anywhere on the page.
        private var swipes: [UIGestureRecognizer] = []
        /// Follows the finger after such a swipe has begun, because the page does not.
        private let finger = UIPanGestureRecognizer()
        private var isSwiping = false

        init() {
            super.init(frame: .zero)
            finger.addTarget(self, action: #selector(moved))
            finger.delegate = self
            finger.cancelsTouchesInView = false
            finger.delaysTouchesEnded = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        private func update() {
            for swipe in swipes { swipe.removeTarget(self, action: nil) }
            swipes = []
            finger.view?.removeGestureRecognizer(finger)
            page?.navigationItem.backAction = nil
            guard isHeld, window != nil else { return }
            let controllers = sequence(first: self as UIResponder, next: \.next).compactMap { $0 as? UIViewController }
            guard let stack = controllers.lazy.compactMap({ $0 as? UINavigationController }).first,
                  let page = stack.viewControllers.first(where: controllers.contains), page != stack.viewControllers.first
            else { return }
            self.page = page
            page.navigationItem.backAction = UIAction { [weak self] _ in self?.goBack() }
            swipes = [stack.interactivePopGestureRecognizer].compactMap(\.self)
            if #available(iOS 26, visionOS 26, *), let swipe = stack.interactiveContentPopGestureRecognizer { swipes.append(swipe) }
            for swipe in swipes { swipe.addTarget(self, action: #selector(swiped)) }
            stack.view.addGestureRecognizer(finger)
        }

        @objc private func swiped(_ swipe: UIGestureRecognizer) {
            // UIKit has already begun to go back. A page that is not in front is in no window, so this one is the right one.
            guard swipe.state == .began else { return }
            // The page lets go of the finger.
            swipe.isEnabled = false
            swipe.isEnabled = true
            isSwiping = true
        }

        @objc private func moved(_ finger: UIPanGestureRecognizer) {
            guard [.ended, .cancelled, .failed].contains(finger.state) else { return }
            defer { isSwiping = false }
            guard isSwiping, finger.state == .ended, let view = finger.view else { return }
            // Where a native stack goes back, too: the finger was fast, or has come far enough.
            let distance = finger.translation(in: view).x + finger.velocity(in: view).x / 4
            let isBack = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? distance < 0 : distance > 0
            if isBack, abs(distance) > view.bounds.width / 2 { goBack() }
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}
#endif

#if os(iOS)
/// SwiftUI can keep a sheet open, but does not say when somebody tries to close it. So this stands in front of the delegate that
/// SwiftUI has for it.
private struct SheetHolder: UIViewRepresentable {
    let isHeld: Bool
    let close: () -> Void

    func makeUIView(context: Context) -> HolderView {
        let view = HolderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: HolderView, context: Context) {
        view.sheet.close = close
        view.isHeld = isHeld
    }

    static func dismantleUIView(_ view: HolderView, coordinator: ()) { view.isHeld = false }

    final class HolderView: UIView {
        let sheet = Delegate()
        var isHeld = false {
            didSet { if isHeld != oldValue { update() } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        private func update() {
            let controllers = sequence(first: self as UIResponder, next: \.next).compactMap { $0 as? UIViewController }
            let presented = controllers.first { $0.parent == nil && $0.presentingViewController != nil }
            sheet.stand(in: isHeld && window != nil ? presented?.presentationController : nil)
        }
    }

    final class Delegate: NSObject, UIAdaptivePresentationControllerDelegate {
        var close: () -> Void = {}
        private weak var controller: UIPresentationController?
        private nonisolated(unsafe) weak var original: (any UIAdaptivePresentationControllerDelegate)?

        /// Goes in front of the delegate of this controller, and gives the last one its own back.
        func stand(in controller: UIPresentationController?) {
            guard controller !== self.controller else { return }
            if self.controller?.delegate === self { self.controller?.delegate = original }
            self.controller = controller
            // The page before this one can still stand there.
            original = if let other = controller?.delegate as? Delegate { other.original } else { controller?.delegate }
            controller?.delegate = self
        }

        func presentationControllerShouldDismiss(_ controller: UIPresentationController) -> Bool { false }

        func presentationControllerDidAttemptToDismiss(_ controller: UIPresentationController) {
            // A page can also keep its sheet open itself, with `interactiveDismissDisabled`.
            let isKept = controller.presentedViewController.isModalInPresentation
                || original?.presentationControllerShouldDismiss?(controller) == false
            if isKept { original?.presentationControllerDidAttemptToDismiss?(controller) } else { close() }
        }

        // SwiftUI still hears of everything else.
        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { original }
    }
}
#endif
