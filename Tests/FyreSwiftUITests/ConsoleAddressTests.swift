#if os(macOS)
import Foundation
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Whoever reads the console sees no password of an address (client-spec 5.3).
@MainActor
@Suite("Passwords in addresses on the console", .oneAtATime)
struct ConsoleAddressTests {
    @Test("A text has no user names and passwords of the addresses in it", arguments: [
        ("https://me:secret@bank.example/a@b?c@d", "https://…@bank.example/a@b?c@d"),
        ("//secret@bank.example", "//…@bank.example"),
        ("\\\\me:secret@bank.example", "\\\\…@bank.example"),
        ("HTTPS:me:secret@bank.example", "HTTPS:…@bank.example"),
        ("http:/me:secret@bank.example", "http:/…@bank.example"),
        ("https:/\t/me:sec\nret@bank.example", "https:/\t/…@bank.example"),
        ("https:///\u{338}me:secret@bank.example", "https:///…@bank.example"),
        ("ftp://me:secret@x@bank.example#e@f", "ftp://…@bank.example#e@f"),
        (#"Invalid 'a(URL(string: "https://me:it"s secret@bank.example"))' and 'https://secret@b.example/'"#,
         #"Invalid 'a(URL(string: "https://…@bank.example"))' and 'https://…@b.example/'"#),
        ("mailto:me@example.com or @media, https://bank.example/@me", "mailto:me@example.com or @media, https://bank.example/@me"),
        ("https://bank.example", "https://bank.example"), ("@", "@"), ("", ""),
    ])
    func text(text: String, shown: String) { #expect(text.withoutCredentials == shown) }

    @Test("The beginning of a text does not end in the middle of a password", arguments: [
        (0, ""), (3, "a('"), (11, "a('https://…"), (20, "a('https://…"), (25, "a('https://…"), (34, "a('https://…@bank.example/"), (100, "a('https://…@bank.example/a')"),
    ])
    func excerpt(length: Int, shown: String) { #expect("a('https://me:secret@bank.example/a')".excerpt(length) == shown) }

    @Test("A very long text takes no longer than its length", arguments: ["/", "a", "https:", "//a", "@", "/@", "\t"])
    func longText(part: String) {
        let text = String(repeating: part, count: 1_000_000 / part.count) + "@"
        #expect(processorTime { _ = text.withoutCredentials } < .seconds(5))
    }

    /// What a page can write so that the client says something about it. With the long password, a message ends in the middle of it.
    @Test("No message of the client shows the password of an address", arguments: [
        "<AsyncImage url='§'/>", "<VideoPlayer url='§'/>", "<ShareLink item='§'/>", "<ProgressView value='§'/>", "<Button disabled='§'/>",
        "<Text style=\"draggable(URL(string: '§'))\">A</Text>", "<Text style=\"navigationDocument('§')\">A</Text>", "<Text style=\"font('§')\">A</Text>",
        "<Text style=\"glow('§')\">A</Text>", "<Text style=\"glow(at: URL(string: '§'), 5)\">A</Text>", "<Text style=\"onOpenURL('§')\">A</Text>",
        "<Text style=\"padding(['§' 4])\">A</Text>", "<Text style=\"padding(4) '§'\">A</Text>", "<Text style=\"padding(attr(size type(<number>)))\" size='§'>A</Text>",
        "<Text style=\"padding($a, '§')\">A</Text>", "<Circle style=\"fill('§')\"/>", "<Image systemName='star' style=\"resizable('§')\"/>",
        "<Table><TableColumn title='A'/><TableRow style=\"draggable(URL(string: '§'))\"><Text>A</Text></TableRow></Table>",
    ], ["secret", String(repeating: "secret", count: 60)])
    func messages(element: String, password: String) async throws {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { event in if event.category != .console { events.append(event) } }
        defer { FyreDiagnostics.removeObserver(observer) }
        let page = try await FilePage(element.replacing("§", with: "https://me:\(password)@bank.example/"))
        #expect(await waitUntil { !events.isEmpty })
        _ = await waitUntilStill { events.count }
        #expect(events.allSatisfy { !"\($0)".contains("secret") }, "\(events.map(\.compactDescription))")
        // The app's overlay for developers shows these.
        for message in page.session.debugDiagnostics where message.category != "console" {
            #expect(!"\(message.message) \(message.hint ?? "")".contains("secret"), "\(message)")
        }
        await page.close()
    }

    @Test("Nor when the app or a script has the address")
    func addressesFromElsewhere() async throws {
        let events = try await captureDiagnostics {
            let page = try await FilePage()
            let context = FyreRenderContext(session: page.session, node: page.session.store.root)
            context.navigate(to: try #require(URL(string: "https://me:secret@bank.example/")))
            context.report("There is nothing at https://me:secret@bank.example/.", hint: "Take another place than https://me:secret@bank.example/.")
            FyreRenderContext.detached.navigate(to: try #require(URL(string: "https://me:secret@bank.example/")))
            _ = await page.script.call("fyre.share", "share", #"{"url":"https://me:secret@bank.example/"}"#)
            _ = await waitUntilStill { page.session.debugDiagnostics.count }
            await page.close()
        }
        #expect(events.count >= 3, "\(events)")
        #expect(events.allSatisfy { !"\($0)".contains("secret") }, "\(events.map(\.compactDescription))")
    }
}
#endif
