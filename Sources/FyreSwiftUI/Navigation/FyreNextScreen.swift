import SwiftUI
import FyreBridge

/// The native page of a push, or a sheet or a cover, that is there before its page (client-spec 9.1). The history has no entry for it yet.
struct FyreNextScreen {
    /// When the page is there, it takes over this native page.
    let entry: NavigationCoordinator.StackEntry
    /// The ``FyreNode/viewID`` of the stack inside of the page in which it opens. `nil` if it covers everything.
    let stackID: FyreNodeID?
    /// The link that the user has tapped.
    let link: FyreNode?
    /// Why the page does not come.
    var failure: FyreNavigationFailure?
    /// Whether something newer has taken the place of the page. After a second tap on the link, that is the same page again.
    var isOver = false

    /// Whether it covers the whole page, and not only a stack inside of it.
    var coversPage: Bool { stackID == nil }
    var hint: FyrePresentationHint? { entry.presentationHint }
}

extension FyreTabSession {
    // MARK: - What the Engine Says

    /// The tab begins to load a page. After a push, the user already sees the next screen, as in SwiftUI.
    func receiveNavigationStart(_ start: FyreNavigationStart) {
        guard !isInvalidated else { return }
        (isLoading, hasLeftNextScreen) = (true, false)
        // A page of the history has a screen already, or gets back the one that it had.
        guard start.entryKey == nil, let hint = start.presentationHint, [.push, .sheet, .fullScreenCover].contains(hint), hasRenderedBody,
              navigation.activeEntryKey == navigation.activeCommittedEntryKey else { return }
        let link = start.sourceNodeID.flatMap(store.node(for:))
        if let next = navigation.nextScreen, next.failure != nil {
            clearNavigationError()
            if link == nil, next.hint == hint {
                // The user tries it again.
                navigation.nextScreen?.failure = nil
                return
            }
        }
        // The page of a link in a sidebar comes in the next column.
        guard hint != .push || link?.splitViewOfLink == nil else { return }
        navigation.openNextScreen(for: start.url, hint: hint, stackID: hint == .push ? stackForPush(from: link)?.viewID : nil, link: link)
    }

    /// The page does not come. If it has failed, the next screen says why.
    func receiveNavigationAbort(_ reason: FyreNavigationAbortReason) {
        (isLoading, hasLeftNextScreen) = (false, false)
        guard navigation.nextScreen?.failure == nil else { return }
        switch reason {
        case .superseded:
            navigation.nextScreen?.isOver = true
            Task { [weak self, sleep] in
                await sleep(.milliseconds(50))
                if let self, navigation.nextScreen?.isOver == true { navigation.nextScreen = nil }
            }
        case .file, .noPage, .otherWebsite:
            // What opens in place of the page comes in front of the one before.
            changesInPlace += 1
            navigation.nextScreen = nil
        case .stopped, .failure:
            navigation.nextScreen = nil
        }
    }

    // MARK: - What the User Does

    /// The user goes back from a screen that has no page yet. The history has no entry for it, so there is no step back.
    func leaveNextScreen() {
        guard let next = navigation.nextScreen else { return }
        navigation.nextScreen = nil
        guard next.failure == nil else { return clearNavigationError() }
        hasLeftNextScreen = true
        stopLoading()
    }

    // MARK: - Where It Is

    /// The screen of a push, if it is in this stack.
    func nextScreen(in stackID: FyreStackID) -> FyreNextScreen? {
        guard let next = navigation.nextScreen, next.hint == .push else { return nil }
        let isHere = switch stackID {
        case .element(let id): next.stackID == id
        case .client(let start): next.coversPage && layers.last == .stack(from: start)
        case .app: next.coversPage
        }
        return isHere ? next : nil
    }

    /// The sheet that the user sees. Its page can still be on its way.
    var shownSheet: NavigationCoordinator.StackEntry? {
        get {
            guard let next = navigation.nextScreen, next.coversPage, next.hint != .fullScreenCover else { return navigation.activeSheet }
            return next.hint == .sheet ? next.entry : nil
        }
        set { if newValue == nil, navigation.nextScreen?.hint == .sheet { leaveNextScreen() } else { navigation.activeSheet = newValue } }
    }

    /// The same for the cover.
    var shownCover: NavigationCoordinator.StackEntry? {
        get {
            guard let next = navigation.nextScreen, next.coversPage else { return navigation.activeFullScreenCover }
            return next.hint == .fullScreenCover ? next.entry : nil
        }
        set {
            if newValue == nil, navigation.nextScreen?.hint == .fullScreenCover {
                leaveNextScreen()
            } else {
                navigation.activeFullScreenCover = newValue
            }
        }
    }
}

/// How a native page has opened. SwiftUI chooses its transition at that moment, and what comes into it later cannot change it.
@MainActor
final class FyreOpening {
    /// Whether it was there before its page.
    var isEarly = false
    /// Whether what it has shown until then has named a transition.
    var hasTransition = false
}

extension EnvironmentValues {
    @Entry var fyreOpening: FyreOpening?
}

/// Remembers how a native page has opened, from its next screen to its page.
struct RemembersOpening: ViewModifier {
    @State private var opening = FyreOpening()

    func body(content: Content) -> some View { content.environment(\.fyreOpening, opening) }
}

/// What a native page shows without a page: what the link has for that, or else the `connecting` screen of the site. If the page does not
/// come, it is the `error` screen. A page of the history that only loads now, for example after a restart, has the `connecting` screen, too.
struct NextScreenView: View {
    let session: FyreTabSession
    let entry: NavigationCoordinator.StackEntry?

    @State private var last = Last()
    @Environment(\.fyreOpening) private var opening

    private final class Last {
        var screen: FyreNextScreen?
    }

    /// While the screen goes away, it looks as before.
    private var screen: FyreNextScreen? {
        if let next = session.navigation.nextScreen, next.entry == entry { last.screen = next }
        return last.screen
    }

    var body: some View {
        if let next = screen {
            SwiftUI.Group {
                if let failure = next.failure {
                    failed(failure, hint: next.hint).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let link = next.link, link.hasTemplate("destination") {
                    // It is only as large as it needs, as the page will be. On macOS 26, a stack puts a small page somewhere else than one
                    // that fills it.
                    ViewOfElement(view: FyreOpenedView(
                        id: .init(of: link, template: "destination"), stackID: next.stackID.map(FyreStackID.element) ?? .client(from: 0),
                        node: link, isPresented: nil, destination: ViewReference(reference: "destination")
                    ), session: session, isFrozen: true)
                } else {
                    waiting(for: next.entry.url).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onAppear { opening?.isEarly = true }
        } else {
            SwiftUI.ZStack {
                if let title = entry?.title {
                    // The back button of the page in front names it.
                    SwiftUI.Color.clear.navigationTitle(title)
                } else {
                    SwiftUI.Color.clear
                }
                if session.isLoading, let entry, entry == session.navigation.topEntry { waiting(for: entry.url) }
            }
        }
    }

    @ViewBuilder
    private func waiting(for url: URL) -> some View {
        if let template = template(.connecting, for: url) {
            screen(template, FyreLifecycleRenderContext(url: url))
        } else {
            LateSpinner()
        }
    }

    private func template(_ kind: FyreLifecycleTemplateKind, for url: URL) -> FyreLifecycleTemplate? {
        let templates = session.engine.lifecycleTemplates
        _ = templates.revision
        return templates.template(for: kind, origin: FyreLifecycleTemplateStore.originKey(for: url))
    }

    private func screen(_ template: FyreLifecycleTemplate, _ context: FyreLifecycleRenderContext) -> some View {
        FyreLifecycleTemplateView(
            template: template, engine: session.engine, session: session, hasRenderedBody: false, context: context
        ) { action in
            switch action {
            case .retry, .reload: session.retry()
            case .back: session.leaveNextScreen()
            }
        }
    }

    @ViewBuilder
    private func failed(_ failure: FyreNavigationFailure, hint: FyrePresentationHint?) -> some View {
        if let template = template(failure.isOffline ? .disconnected : .error, for: failure.url) {
            screen(template, FyreLifecycleRenderContext(errorMessage: failure.message, statusCode: failure.statusCode, url: failure.url))
        } else {
            // A stack has a back button of its own.
            FailedPageView(
                message: failure.message, appLocale: session.appLocale, retry: { session.retry() },
                goBack: hint == .push ? nil : { session.leaveNextScreen() }
            )
        }
    }
}

/// A spinner that only comes if the page takes longer, so that nothing flashes.
private struct LateSpinner: View {
    @State private var isLate = false

    var body: some View {
        SwiftUI.ProgressView().opacity(isLate ? 1 : 0).task {
            try? await Task.sleep(for: .milliseconds(150))
            isLate = true
        }
    }
}

/// What the client shows itself if a page does not come. It can stand in a stack of another page, which can have a language of its own.
struct FailedPageView: View {
    let message: String
    let appLocale: Locale
    let retry: () -> Void
    let goBack: (() -> Void)?

    var body: some View {
        SwiftUI.ContentUnavailableView {
            SwiftUI.Label(String(.ofClient("Unable to Load Page"), in: appLocale), systemImage: "wifi.exclamationmark")
        } description: {
            SwiftUI.Text(message)
        } actions: {
            SwiftUI.Button(String(.ofClient("Retry"), in: appLocale), action: retry)
            if let goBack { SwiftUI.Button(String(.ofClient("Go Back"), in: appLocale), action: goBack) }
        }
    }
}
