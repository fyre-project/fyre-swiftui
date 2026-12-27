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
        #expect(event.files.map(\.type) == ["image/png"])
        #expect(event.text == ["https://fyre.dev/about", "https://fyre.dev/logo.png"])
        let file = try #require(event.files.first)
        // The system invents a name in the language of the user.
        #expect(file.name.hasSuffix(".png") && !file.name.hasPrefix("."), "\(file.name)")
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

    /// As from Photos or Mail. The other ways that a file can take its time are in `DropLoadingTests`.
    @Test("A page gets files that another app still has to write, and hears if one of them does not come", arguments: drops, [true, false])
    func promisedFiles(style: String, allCome: Bool) async throws {
        let promises = FilePromises(["film.mp4", "photo.jpeg"])
        defer { promises.close() }
        let page = try await FilePage(#"<Text style="\#(Self.area).\#(style)">Here</Text>"#)
        #expect(await page.drop(promises.items))
        #expect(await waitUntil { promises.areAwaited })
        try promises.answer("photo.jpeg", with: Data("Photo".utf8))
        try promises.answer("film.mp4", with: allCome ? Data("Film".utf8) : nil)
        let event = try #require(await page.event("dropped"))
        #expect(event.files.map(\.name) == (allCome ? ["film.mp4", "photo.jpeg"] : ["photo.jpeg"]))
        #expect(event.fields["success"] as? Bool == allCome)
        #expect(await page.text(of: try #require(event.files.last)) == "Photo")
        await page.close()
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

    /// The system removes the copy of a picture very early if the client asks for the original.
    @Test("Of 100 pictures that people drop at once, all arrive")
    func manyPictures() async throws {
        let page = try await FilePage()
        let pictures = (1...100).map { number in
            let picture = NSItemProvider()
            picture.suggestedName = "\(number).png"
            picture.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { finish in
                finish(Data("Picture \(number)".utf8), nil)
                return nil
            }
            return [picture]
        }
        #expect(FyreTransferElement(node: try #require(page.session.store.root), session: page.session)
            .receive(pictures, as: "dropped"))
        let files = try #require(await page.event("dropped")).files
        #expect(files.map(\.name) == (1...100).map { "\($0).png" })
        #expect(await page.text(of: try #require(files.last)) == "Picture 100")
        await page.close()
    }

    nonisolated static let pastes = ["pasteDestination(action: pasted)", "onPasteCommand(of: [.data], perform: pasted)"]

    @Test("A page gets the files and texts that people paste", arguments: pastes)
    func pastesFiles(style: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).focusable().\#(style)">Here</Text>"#)
        let file = try page.file("notes.txt", "Hello")
        // The Finder also puts the name of the file on the clipboard.
        let copied = NSPasteboardItem([.fileURL: file.dataRepresentation, .utf8PlainText: Data("notes.txt".utf8)])
        let clipboard = Clipboard([copied, "a text" as NSString])
        defer { clipboard.close() }
        #expect(await page.edit(#selector(NSText.paste(_:))))

        let event = try #require(await page.event("pasted"))
        #expect(event.files.map(\.name) == ["notes.txt"])
        #expect(event.text == ["a text"])
        #expect(event.isFromUser)
        #expect(await page.text(of: try #require(event.files.first)) == "Hello")
        await page.close()
    }

    @Test("If something that people paste does not come, the page gets the rest, and hears that something is missing", arguments: pastes)
    func missingPaste(style: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).focusable().\#(style)">Here</Text>"#)
        let clipboard = Clipboard([LostItem.make(.png), "a text" as NSString])
        defer { clipboard.close() }
        #expect(await page.edit(#selector(NSText.paste(_:))))
        let event = try #require(await page.event("pasted"))
        #expect(event.files.isEmpty && event.text == ["a text"])
        #expect(event.fields["success"] as? Bool == false)
        await page.close()
    }

    @Test("If something has the address of a file and of a website, the page gets the file", arguments: drops + pastes)
    func fileWithWebsite(style: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).focusable().\#(style)">Here</Text>"#)
        let file = try page.file("a.webloc", "Link")
        func item() -> NSPasteboardItem {
            NSPasteboardItem([.fileURL: file.dataRepresentation, .url: Data("https://fyre.dev/".utf8)])
        }
        let clipboard = Clipboard([item()])
        defer { clipboard.close() }
        if Self.drops.contains(style) {
            #expect(await page.drop([item()]))
        } else {
            #expect(await page.edit(#selector(NSText.paste(_:))))
        }
        #expect(await waitUntil { !page.events.isEmpty })
        let event = try #require(page.events.first)
        #expect(event.files.map(\.name) == ["a.webloc"] && event.text.isEmpty)
        await page.close()
    }

    @Test("A form sends the files that people drop or paste on its file field, too", arguments: drops + pastes)
    func form(style: String) async throws {
        let page = try await FilePage("""
        <WebForm action="/send" method="post" enctype="multipart/form-data">
            <Text name="cv" style="fileImporter(isPresented: attr(open), allowedContentTypes: [.data]).\(Self.area).focusable().\(style)">Here</Text>
            <Button id="send" type="submit">Send</Button>
        </WebForm>
        """)
        let clipboard = Clipboard([try page.file("cv.txt", "Ada") as NSURL, "a text" as NSString])
        defer { clipboard.close() }
        if Self.drops.contains(style) {
            await page.drop([try page.file("cv.txt", "Ada") as NSURL, "a text" as NSString])
        } else {
            #expect(await page.edit(#selector(NSText.paste(_:))))
        }
        #expect(await waitUntil { !page.events.isEmpty })
        page.press("send")
        #expect(await waitUntil { page.requests.count == 1 })
        #expect(page.requests.first?.formParts == [
            FormPart(name: "cv", fileName: "cv.txt", type: "text/plain", content: Data("Ada".utf8)),
        ])
        await page.close()
    }

    @Test("A page gets every link that people paste", arguments: ["[.data]", "[.url, .plainText]"])
    func pastesLinks(types: String) async throws {
        let page = try await FilePage(#"<Text style="\#(Self.area).focusable().onPasteCommand(of: \#(types), perform: pasted)">Here</Text>"#)
        let clipboard = Clipboard(Self.links.compactMap { NSURL(string: $0) })
        defer { clipboard.close() }
        #expect(await page.edit(#selector(NSText.paste(_:))))
        #expect(await page.event("pasted")?.text == Self.links)
        await page.close()
    }

    @Test("Without the file picker, a page gets no pasted files")
    func pastesWithoutFilePicker() async throws {
        let registry = FyreElementRegistry.standard()
        registry.unregisterCapability(id: FyreCapabilityID.filePicker)
        let page = try await FilePage(
            #"<Text style="\#(Self.area).focusable().onPasteCommand(of: [.data], perform: pasted)">Here</Text>"#, registry: registry
        )
        let clipboard = Clipboard([try page.file("notes.txt", "Hello") as NSURL, "a text" as NSString])
        defer { clipboard.close() }
        #expect(await page.edit(#selector(NSText.paste(_:))))
        let event = try #require(await page.event("pasted"))
        #expect(event.files.isEmpty && event.text == ["a text"])
        await page.close()
    }

    @Test("A paste button gives the page files and texts")
    func pasteButton() async throws {
        let link = "https://fyre.dev/README.md"
        let page = try await FilePage()
        let clipboard = Clipboard([try page.file("notes.txt", "Hello") as NSURL, "a text" as NSString, NSURL(string: link)!])
        defer { clipboard.close() }
        // A button that is there already does not always notice a new clipboard.
        await page.show("<PasteButton/>")
        var button: AccessibilityElement? { page.window.accessibilityElements.flatMap(\.all).first { $0.role.hasPrefix("AXButton") } }
        #expect(await waitUntil { button?.isEnabled == true })
        page.window.click(content: page.window.hosting.bounds)

        let event = try #require(await page.event("paste"))
        #expect(event.files.map(\.name) == ["notes.txt"])
        #expect(event.text == ["a text", link])
        #expect(event.isFromUser)
        await page.close()
    }

    @Test("A paste button only takes the types that the page names")
    func pasteButtonForSomeTypes() async throws {
        let page = try await FilePage()
        let clipboard = Clipboard(["a text" as NSString])
        defer { clipboard.close() }
        var button: AccessibilityElement? { page.window.accessibilityElements.flatMap(\.all).first { $0.role.hasPrefix("AXButton") } }
        await page.show("<PasteButton id='texts' supportedContentTypes='[.png]'/>")
        #expect(await waitUntil { button?.isEnabled == false })

        clipboard.put([NSPasteboardItem([.png: Data("picture".utf8)])])
        await page.show("<PasteButton id='pictures' supportedContentTypes='[.png]'/>")
        #expect(await waitUntil { button?.isEnabled == true })
        page.window.click(content: page.window.hosting.bounds)
        #expect(await page.event("paste")?.files.map(\.type) == ["image/png"])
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
}
#endif
