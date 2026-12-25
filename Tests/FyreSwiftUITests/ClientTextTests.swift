#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// What the client says itself is in the language of the app, also on a page in another language.
@MainActor
@Suite("The words of the client", .oneAtATime)
struct ClientTextTests {
    @Test("A dialog of a script has the words of the system", arguments: [
        ("de", FyreDialogKind.alert(message: "Hello"), "Hinweis", ["OK"]),
        ("de", FyreDialogKind.confirm(message: "Hello"), "Bestätigung", ["OK", "Abbrechen"]),
        ("de", FyreDialogKind.prompt(message: "Hello", defaultText: ""), "Eingabe", ["OK", "Abbrechen"]),
        ("ar", FyreDialogKind.alert(message: "Hello"), "تنبيه", ["موافق"]),
        ("ar", FyreDialogKind.confirm(message: "Hello"), "تأكيد", ["موافق", "إلغاء"]),
        ("ar", FyreDialogKind.prompt(message: "Hello", defaultText: ""), "إدخال", ["موافق", "إلغاء"]),
    ])
    func dialog(language: String, kind: FyreDialogKind, title: String, buttons: [String]) async throws {
        let app = try await App(["/": "<Text>Home</Text>"], language: language)
        try await app.answer(kind, title: title, buttons: buttons)
        await app.close()
    }

    @Test("A dialog in a sheet of a page in another language has the words of the app", arguments: [
        ("en", "de", "Confirm", ["OK", "Cancel"]), ("de", "en", "Bestätigung", ["OK", "Abbrechen"]),
    ])
    func dialogInSheet(language: String, pageLanguage: String, title: String, buttons: [String]) async throws {
        let app = try await App(["/": """
        <body lang="\(pageLanguage)">
            <VStack style="sheet(isPresented: attr(open), content: :content)" open="true">
                <Text>Page</Text><Text template="content">Sheet</Text>
            </VStack>
        </body>
        """], language: language)
        #expect(await waitUntil { app.window.window.attachedSheet != nil })
        try await app.answer(.confirm(message: "Hello"), title: title, buttons: buttons)
        await app.close()
    }

    @Test("Without a connection, the banner is in the language of the app", arguments: [
        ("de", "Offline – Warten auf Verbindung", "Wiederholen"), ("ar", "غير متصل — في انتظار الاتصال", "إعادة المحاولة"),
    ])
    func banner(language: String, text: String, button: String) async throws {
        let network = FyreReachabilityMonitor(provider: NoNetwork(), initialSnapshot: .offline)
        let app = try await App(["/": "<Text>Home</Text>"], language: language) { AnyView($0.fyreReachabilityMonitor(network)) }
        await app.shows(text, button)
        await app.close()
    }

    @Test("The screen without a page is in the language of the app", arguments: [
        ("de", "Seite konnte nicht geladen werden", "Wiederholen"), ("ar", "تعذّر تحميل الصفحة", "إعادة المحاولة"),
    ])
    func noPage(language: String, title: String, button: String) async throws {
        let app = try await App([:], language: language)
        await app.shows(title, button)
        await app.close()
    }

    @Test("The message about a page that did not load is in the language of the app")
    func navigationError() async throws {
        let app = try await App(["/": "<Text>Home</Text>"], language: "de")
        app.host.registerFailingRoute("/broken", message: "No answer")
        app.session.navigate(to: App.address("/broken"))
        await app.shows("No answer", "Wiederholen", "Fehlermeldung schließen")
        await app.close()
    }

    @Test("The back button of a page with tabs is in the language of the app", arguments: [("de", "Zurück"), ("ar", "الخلف")])
    func back(language: String, title: String) async throws {
        let app = try await App(["/": "<Text>Home</Text>", "/tabs": Self.tabs("<Text>Inbox</Text>")], language: language)
        app.session.navigate(to: App.address("/tabs"))
        await app.shows(title)
        await app.close()
    }

    @Test("On a page in another language, the client speaks the language of the app", arguments: [
        ("en", "de", "Back", "The image could not be loaded.", "Collapsed"),
        ("de", "en", "Zurück", "Das Bild konnte nicht geladen werden.", "Eingeklappt"),
    ])
    func pageInOtherLanguage(language: String, pageLanguage: String, back: String, image: String, state: String) async throws {
        let content = """
        <VStack>
            <AsyncImage url="data:image/png;base64,AAAA"/>
            <Button aria-expanded="false"><Text>More</Text></Button>
        </VStack>
        """
        let page = "<body lang=\"\(pageLanguage)\">\(Self.tabs(content))</body>"
        let app = try await App(["/": "<Text>Home</Text>", "/tabs": page], language: language)
        app.session.navigate(to: App.address("/tabs"))
        await app.shows(back, image, state)
        await app.close()
    }

    @Test("Messages about another website are in the language of the app")
    func otherWebsite() async throws {
        let app = try await App([:], language: "de") { AnyView($0.environment(\.fyreHasBrowser, false)) }
        let news = try #require(URL(string: "https://news.example/today"))
        app.host.emitOpenURL(FyreOpenURLRequest(tabID: app.session.id, url: news, target: .browser, hasUserActivation: true))
        let message = "Diese Adresse lässt sich auf einem anderen Gerät öffnen:\n\(news.absoluteString)"
        #expect(await waitUntil { app.dialog(saying: message) != nil })
        app.session.respondToDialog(.accepted(text: nil))
        #expect(await waitUntil { app.dialog(saying: message) == nil })
        await app.shows("Diese Seite führt zu einer anderen Website: news.example")
        await app.close()
    }

    /// Stacks inside tabs have no back button of their own, so the client adds one.
    private static func tabs(_ content: String) -> String {
        "<TabView><Tab title=\"Inbox\" value=\"inbox\"><NavigationStack>\(content)</NavigationStack></Tab></TabView>"
    }
}

/// An app in one language, with a page in a window.
@MainActor
private final class App {
    let host = LocalVMLMockHost()
    let engine: FyreEngine
    let session: FyreTabSession
    let window: HostedWindow<AnyView>

    /// Without a page at `/`, the first address does not load.
    init(_ pages: [String: String], language: String, around: (FyreView) -> AnyView = { AnyView($0) }) async throws {
        for (path, page) in pages { host.registerRoute(path, vml: page) }
        if pages["/"] == nil { host.registerFailingRoute("/", message: "No answer") }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: Self.address("/"))
        let session = session
        #expect(await waitUntil { session.hasRenderedBody || session.lastNavigationError != nil })
        window = HostedWindow(
            AnyView(around(FyreView(session: session)).environment(\.locale, Locale(identifier: language))),
            size: CGSize(width: 600, height: 400)
        )
        let window = window
        #expect(await waitUntil { window.hasAppeared })
    }

    static func address(_ path: String) -> URL { URL(string: "https://app.example\(path)")! }

    /// What VoiceOver finds in the window and in its toolbar.
    private var words: [String] {
        (window.accessibilityElements + window.toolbarAccessibilityElements).flatMap(\.all)
            .flatMap { [$0.label, $0.value].compactMap(\.self) }
    }

    func shows(_ texts: String..., sourceLocation: SourceLocation = #_sourceLocation) async {
        let areShown = await waitUntil { Set(self.words).isSuperset(of: texts) }
        #expect(areShown, "\(words)", sourceLocation: sourceLocation)
    }

    /// The texts and the buttons of the alert that says `message`.
    func dialog(saying message: String) -> (texts: [String], buttons: [String])? {
        for window in NSApp.windows where window.isVisible && window.sheetParent != nil {
            var views = [window.contentView].compactMap(\.self)
            var texts: [String] = []
            var buttons: [String] = []
            while let view = views.popLast() {
                if view.isHidden { continue }
                if let field = view as? NSTextField { texts.append(field.stringValue) }
                if let button = view as? NSButton, !button.title.isEmpty { buttons.append(button.title) }
                views += view.subviews
            }
            if texts.contains(message) { return (texts, buttons) }
        }
        return nil
    }

    /// Shows a dialog of a script that says "Hello", reads it, and closes it.
    func answer(
        _ kind: FyreDialogKind, title: String, buttons: [String], sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        host.emitDialog(FyreDialogRequest(id: 1, tabID: session.id, kind: kind))
        #expect(await waitUntil { self.dialog(saying: "Hello") != nil }, sourceLocation: sourceLocation)
        let shown = try #require(dialog(saying: "Hello"), sourceLocation: sourceLocation)
        #expect(shown.texts.contains(title), "\(shown.texts)", sourceLocation: sourceLocation)
        #expect(Set(shown.buttons) == Set(buttons), "\(shown.buttons)", sourceLocation: sourceLocation)
        session.respondToDialog(.dismissed)
        #expect(await waitUntil { self.dialog(saying: "Hello") == nil }, sourceLocation: sourceLocation)
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }
}

/// A network that reports nothing, so a monitor stays as it has started.
private final class NoNetwork: FyreReachabilityProviding {
    func start(onUpdate: @escaping @Sendable (FyreReachabilitySnapshot) -> Void) {}
    func stop() {}
}
#endif
