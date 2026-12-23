#if os(macOS)
import AppKit
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// Files and texts that people drop on a page or paste into it.
@MainActor
@Suite("Dropping and pasting", .oneAtATime)
struct FileTransferTests {
    private static let area = "frame(width: 300, height: 200).contentShape(.rect)"
    nonisolated static let drops = ["dropDestination(action: dropped)", "onDrop(of: [.item], perform: dropped)"]

    @Test("A page gets the dropped files and texts, reads them, and never learns where they are", arguments: drops)
    func dropsFiles(style: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).\#(style)">Here</Text>"#)
        let photo = try page.file("a photo.png", "picture")
        let notes = try page.file("notes..txt", "Hello")
        #expect(await page.drop([photo as NSURL, notes as NSURL, "a text" as NSString, page.folder as NSURL]))

        let event = try #require(await page.event("dropped"))
        try #require(event.files.map(\.name) == ["a photo.png", "notes..txt"])
        #expect(event.files.map(\.type) == ["image/png", "text/plain"])
        #expect(event.files.map(\.size) == [7, 5])
        #expect(event.text == ["a text"])
        #expect(event.fields["location"] is [String: Any])
        #expect(event.isFromUser)
        #expect(Set(event.files.map(\.id)).count == 2)
        #expect(!event.json.contains("secret-project") && !event.json.contains("file:"), "\(event.json)")

        let texts = [await page.text(of: event.files[0]), await page.text(of: event.files[1])]
        #expect(texts == ["picture", "Hello"])
        #expect(await page.read(event.files[1].id, offset: 1, length: 3) == .bytes(Data("ell".utf8)))
        await page.close()
    }

    @Test("A page gets a dropped picture as a file, and a link as a text", arguments: drops)
    func dropsData(style: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).\#(style)">Here</Text>"#)
        let address = try #require(URL(string: "https://fyre.dev/about"))
        let picture = NSPasteboardItem([.png: Data("picture".utf8), .url: address.dataRepresentation])
        let link = try #require(URL(string: "https://fyre.dev/logo.png"))
        #expect(await page.drop([picture, address as NSURL, link as NSURL]))

        let event = try #require(await page.event("dropped"))
        #expect(event.files.map(\.name) == ["file.png"])
        #expect(event.files.map(\.type) == ["image/png"])
        #expect(event.text == ["https://fyre.dev/about", "https://fyre.dev/logo.png"])
        let file = try #require(event.files.first)
        #expect(await page.text(of: file) == "picture")
        await page.close()
    }

    /// SwiftUI takes each of them for a file, because of its end.
    private static let links = ["README.md", "logo.png", "page.html", "Fyre.app", "a"].map { "https://fyre.dev/\($0)" }
        + ["https://fyre.pl/"]

    @Test("A page gets every link as a text", arguments: drops + ["onDrop(of: [.url, .plainText], perform: dropped)"])
    func dropsLinks(style: String) async throws {
        for link in Self.links {
            let page = try await FilePage(#"<Text style="\#(Self.area).\#(style)">Here</Text>"#)
            #expect(await page.drop([NSURL(string: link)!]), "\(link)")
            #expect(await page.event("dropped")?.text == [link])
            await page.close()
        }
    }

    @Test("A list gets every link that people drop between its rows", arguments: ["[.data]", "[.url, .plainText]", "[.url]"])
    func insertsLinks(types: String) async throws {
        for link in Self.links {
            let page = try await FilePage("""
            <List style="onInsert(of: \(types), perform: inserted)"><Text>One</Text><Text>Two</Text></List>
            """)
            await page.drop([NSURL(string: link)!])
            #expect(await page.event("inserted")?.text == [link])
            await page.close()
        }
    }

    @Test("A page hears nothing of a folder", arguments: drops)
    func dropsFolder(style: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).\#(style)">Here</Text>"#)
        #expect(!(await page.drop([page.folder as NSURL])))
        await page.drop(["later" as NSString])
        #expect(try #require(await page.event("dropped")).text == ["later"])
        await page.close()
    }

    @Test("Without the file picker, a page gets texts only", arguments: drops)
    func withoutFilePicker(style: String) async throws {
        let registry = FyreElementRegistry.standard()
        registry.unregisterCapability(id: FyreCapabilityID.filePicker)
        let page = try await FilePage(#"<Text style="\#(Self.area).\#(style)">Here</Text>"#, registry: registry)
        #expect(!(await page.drop([try page.file("notes.txt", "Hello") as NSURL])))
        await page.drop(["later" as NSString])
        let event = try #require(await page.event("dropped"))
        #expect(event.files.isEmpty && event.text == ["later"])
        await page.close()
    }

    @Test("The next page cannot read the files of this one")
    func forgetsFiles() async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).dropDestination(action: dropped)">Here</Text>"#)
        await page.drop([try page.file("notes.txt", "Hello") as NSURL])
        let file = try #require(await page.event("dropped")?.files.first)
        #expect(await page.text(of: file) == "Hello")

        await page.show("<Text>Next</Text>")
        guard case .error(let error) = await page.read(file.id) else { Issue.record("The file is still there"); return }
        #expect(error.name == .notFound)
        await page.close()
    }

    @Test("The next page does not hear of a drop on this one")
    func lateDrop() async throws {
        let page = try await FilePage()
        let loading = Mutex<(@Sendable (Data?, (any Error)?) -> Void)?>(nil)
        let picture = NSItemProvider()
        picture.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { finish in
            loading.withLock { $0 = finish }
            return nil
        }
        #expect(FyreTransferElement(node: try #require(page.session.store.root), session: page.session)
            .receive([[picture]], as: "dropped"))
        #expect(await waitUntil { loading.withLock { $0 != nil } })
        await page.show("<Text>Next</Text>")
        loading.withLock { $0 }?(Data("picture".utf8), nil)

        let text = NSItemProvider(object: "later" as NSString)
        FyreTransferElement(node: try #require(page.session.store.root), session: page.session)
            .receive([[text]], as: "dropped")
        #expect(try #require(await page.event("dropped")).text == ["later"])
        await page.close()
    }

    @Test("A page gets the files and texts that people paste")
    func pastes() async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).focusable().pasteDestination(action: pasted)">Here</Text>"#)
        let file = try page.file("notes.txt", "Hello")
        // The Finder also puts the name of the file on the clipboard.
        let copied = NSPasteboardItem([.fileURL: file.dataRepresentation, .utf8PlainText: Data("notes.txt".utf8)])
        try await paste([copied, "a text" as NSString], into: page)

        let event = try #require(await page.event("pasted"))
        #expect(event.files.map(\.name) == ["notes.txt"])
        #expect(event.text == ["a text"])
        #expect(event.isFromUser)
        #expect(await page.text(of: try #require(event.files.first)) == "Hello")
        await page.close()
    }

    @Test("A list gets the files that people drop between its rows")
    func inserts() async throws {
        let page = try await FilePage("""
        <List style="onInsert(of: [.data], perform: inserted)"><Text>One</Text><Text>Two</Text></List>
        """)
        await page.drop([try page.file("notes.txt", "Hello") as NSURL])
        let event = try #require(await page.event("inserted"))
        #expect(event.files.map(\.name) == ["notes.txt"])
        #expect(event.fields["index"] is Int)
        await page.close()
    }

    /// Pastes `items` from a pasteboard of their own. The clipboard of this Mac stays as it is.
    private func paste(_ items: [any NSPasteboardWriting], into page: FilePage) async throws {
        let clipboard = NSPasteboard(name: .init("fyre-test-\(UUID())"))
        defer { clipboard.releaseGlobally() }
        clipboard.writeObjects(items)
        let getter = try #require(class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)))
        let answer: @convention(block) (AnyObject) -> NSPasteboard = { _ in clipboard }
        let real = method_setImplementation(getter, imp_implementationWithBlock(answer))
        defer { method_setImplementation(getter, real) }

        let paste = #selector(NSText.paste(_:))
        let window = page.window.window
        let canPaste = await waitUntil {
            if window.firstResponder === window { window.selectNextKeyView(nil) }
            return window.firstResponder !== window && page.window.hosting.responds(to: paste)
        }
        #expect(canPaste)
        page.window.hosting.perform(paste, with: nil)
        #expect(await page.event("pasted") != nil)
    }
}
#endif
