#if os(macOS)
import AppKit
import SwiftUI
import Testing
import UniformTypeIdentifiers
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// What a page offers to a drag, the clipboard and the Services menu.
@MainActor
@Suite("Dragging, copying and services", .oneAtATime)
struct OfferTests {
    private static func text(_ style: String) -> String {
        "<Text style='frame(width: 300, height: 200).focusable().\(style)'>Here</Text>"
    }

    @Test("Copy and Cut put a text, an address and a picture on the clipboard, and tell the page", arguments: [
        ("onCopyCommand", #selector(NSText.copy(_:))), ("onCutCommand", #selector(NSText.cut(_:))),
    ])
    func copies(modifier: String, command: Selector) async throws {
        let page = try await FilePage(Self.text(
            #"\#(modifier)(["Ada", URL(string: "https://fyre.dev/README.md"), Image(systemName: "star")], perform: taken)"#
        ))
        let clipboard = Clipboard()
        defer { clipboard.close() }
        #expect(await page.edit(command))

        try #require(clipboard.items.count == 3)
        #expect(clipboard.items[0].string(forType: .string) == "Ada")
        #expect(clipboard.items[1].string(forType: .URL) == "https://fyre.dev/README.md")
        #expect(clipboard.items[2].data(forType: .png).flatMap { NSImage(data: $0) } != nil)
        let event = try #require(await page.event("taken"))
        #expect(event.isFromUser)
        #expect(event.json == "{}")
        // Only the page can remove what was cut.
        #expect(page.session.store.root != nil)
        await page.close()
    }

    @Test("Without anything to copy, the menu item is grey")
    func copiesNothing() async throws {
        let page = try await FilePage(Self.text("onCopyCommand(nil).onPasteCommand(of: [.url])"))
        let clipboard = Clipboard([NSURL(string: "https://fyre.dev")!])
        defer { clipboard.close() }
        #expect(await page.edit(#selector(NSText.paste(_:))))
        #expect(await page.event("itemPaste") != nil)
        let canCopy = page.canEdit(#selector(NSText.copy(_:)))
        #expect(!canCopy)
        await page.close()
    }

    @Test("A service gets what the page offers, and the page gets what the service makes of it", arguments: [
        #"exportableToServices("ada", onEdit: edited)"#,
        #"exportsItemProviders([.utf8PlainText], onExport: "ada", onEdit: edited)"#,
    ])
    func exports(style: String) async throws {
        let page = try await FilePage(Self.text(style))
        #expect(await waitUntil { page.service(takes: .string, gives: .string) != nil })
        #expect(page.service(takes: .png, gives: nil) == nil)
        let clipboard = Clipboard()
        defer { clipboard.close() }
        let service = try #require(page.service(takes: .string, gives: .string))
        #expect(service.writeSelection?(to: .general, types: [.string]) == true)
        #expect(clipboard.text == ["ada"])

        clipboard.put(["ADA" as NSString])
        #expect(service.readSelection?(from: .general) == true)
        #expect(await page.event("edited")?.text == ["ADA"])
        await page.close()
    }

    @Test("A service cannot change what the page only offers")
    func exportsOnly() async throws {
        let page = try await FilePage(Self.text(#"exportableToServices(Image(systemName: "star"))"#))
        #expect(await waitUntil { page.service(takes: .png, gives: nil) != nil })
        #expect(page.service(takes: .png, gives: .png) == nil)
        #expect(page.service(takes: .string, gives: nil) == nil)
        await page.close()
    }

    @Test("A page gets files and texts from a service", arguments: [
        "importableFromServices(action: imported)",
        "importsItemProviders([.png, .url, .utf8PlainText], onImport: imported)",
    ])
    func imports(style: String) async throws {
        let page = try await FilePage(Self.text(style))
        #expect(await waitUntil { page.service(takes: nil, gives: .png) != nil })
        let link = "https://fyre.dev/logo.png"
        let clipboard = Clipboard([NSPasteboardItem([.png: Data("picture".utf8)]), "a text" as NSString, NSURL(string: link)!])
        defer { clipboard.close() }
        #expect(page.service(takes: nil, gives: .png)?.readSelection?(from: .general) == true)

        let event = try #require(await page.event("imported"))
        #expect(event.files.map(\.type) == ["image/png"])
        #expect(event.text == ["a text", link])
        #expect(event.isFromUser)
        #expect(await page.text(of: try #require(event.files.first)) == "picture")
        await page.close()
    }

    @Test("Without the file picker, a page gets only texts from a service")
    func importsWithoutFilePicker() async throws {
        let registry = FyreElementRegistry.standard()
        registry.unregisterCapability(id: FyreCapabilityID.filePicker)
        let page = try await FilePage(Self.text("importableFromServices(action: imported)"), registry: registry)
        #expect(await waitUntil { page.service(takes: nil, gives: .string) != nil })
        #expect(page.service(takes: nil, gives: .png) == nil)
        await page.close()
    }

    @Test("People can drag a row of a list", arguments: [
        #"<Text style='itemProvider("ada")'>Ada</Text>"#,
        #"<Label title="Ada" style='itemProvider("ada")'/>"#,
        #"<Group style='itemProvider("ada")'><Text>Ada</Text></Group>"#,
        #"<HStack style='itemProvider("ada")'><Text>Ada</Text></HStack>"#,
    ])
    func dragsRow(row: String) async throws {
        let page = try await FilePage("<List>\(row)</List>")
        var writer: (any NSPasteboardWriting)? {
            page.window.layout()
            var views: [NSView] = [page.window.hosting]
            while let view = views.popLast() {
                if let list = view as? NSOutlineView, let item = list.item(atRow: 0) {
                    return list.dataSource?.outlineView?(list, pasteboardWriterForItem: item)
                }
                views += view.subviews
            }
            return nil
        }
        #expect(await waitUntil { writer != nil })
        let clipboard = Clipboard([try #require(writer)])
        #expect(clipboard.text == ["ada"])
        clipboard.close()
        await page.close()
    }

    // A real drag would take the mouse of whoever works on this Mac.
    @Test("onDrag offers a text, an address or a picture", arguments: [
        (#""Ada""#, [UTType.utf8PlainText]),
        (#"URL(string: "https://fyre.dev")"#, [.url]),
        (#"Image(systemName: "star")"#, [.png]),
    ])
    func drags(payload: String, types: [UTType]) throws {
        let parsed = ModifierParser(registry: .standard()).parse("onDrag(\(payload), preview: :dragged)")
        #expect(parsed.issues.isEmpty)
        let modifier = try #require(parsed.modifiers.first?.viewModifier?.modifier as? SystemModifier<OnDragModifier>)
        guard case .onDrag(let payload, let preview) = modifier.modifier else { return }
        #expect(preview != nil)
        for type in types { #expect(payload.itemProvider(in: .detached)?.hasItemConformingToTypeIdentifier(type.identifier) == true) }
    }

    @Test("A page cannot offer a file of the user", arguments: [
        "draggable(§)", "onDrag(§)", "itemProvider(§)", "onCopyCommand(§)", "onCutCommand([§])", "exportableToServices(§)",
        "exportsItemProviders([.fileURL], onExport: §)",
    ])
    func refusesFiles(style: String) {
        for file in [#"URL(string: "file:///etc/hosts")"#, #"URL(fileURLWithPath: "/etc/hosts")"#] {
            let parsed = ModifierParser(registry: .standard()).parse(style.replacingOccurrences(of: "§", with: file))
            #expect(parsed.allAsViewModifiers.modifiers.isEmpty)
            #expect(parsed.issues.map(\.code) == ["FYRE-MOD-002"])
        }
    }
}
#endif
