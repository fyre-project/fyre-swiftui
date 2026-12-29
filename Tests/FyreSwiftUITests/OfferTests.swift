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

    /// A row of a list that people can drag, in a page and in SwiftUI.
    enum Row: CaseIterable {
        case provider, text, address, picture, withPreview, label, stack, group, textInStack
        case innerProvider, innerText, innerNothing

        var vml: String {
            switch self {
            case .provider: #"<Text id="a" style='itemProvider("ada")'>Ada</Text>"#
            case .text: #"<Text id="a" style='draggable("ada")'>Ada</Text>"#
            case .address: #"<Text id="a" style='draggable(URL(string: "https://fyre.dev/a"))'>Ada</Text>"#
            case .picture: #"<Text id="a" style='draggable(Image(systemName: "star"))'>Ada</Text>"#
            case .withPreview: #"<Text id="a" style='draggable("ada", preview: :p)'>Ada<Text template="p">Preview</Text></Text>"#
            case .label: #"<Label id="a" title="Ada" style='draggable("ada")'/>"#
            case .stack: #"<HStack id="a" style='draggable("ada")'><Text>Ada</Text></HStack>"#
            case .group: #"<Group style='draggable("ada")'><Text id="a">Ada</Text></Group>"#
            case .textInStack: #"<HStack id="a"><Text style='draggable("ada")'>Ada</Text></HStack>"#
            case .innerProvider: #"<Text id="a" style='itemProvider("bob").draggable("ada")'>Ada</Text>"#
            case .innerText: #"<Text id="a" style='draggable("ada").itemProvider("bob")'>Ada</Text>"#
            case .innerNothing: #"<Text id="a" style='itemProvider(nil).draggable("ada")'>Ada</Text>"#
            }
        }

        @MainActor @ViewBuilder
        var view: some View {
            let text = SwiftUI.Text("Ada")
            switch self {
            case .provider: text.itemProvider { NSItemProvider(object: "ada" as NSString) }
            case .text: text.draggable("ada")
            case .address: text.draggable(URL(string: "https://fyre.dev/a")!)
            case .picture: text.draggable(SwiftUI.Image(systemName: "star"))
            case .withPreview: text.draggable("ada") { SwiftUI.Text("Preview") }
            case .label: SwiftUI.Label("Ada", systemImage: "").draggable("ada")
            case .stack: SwiftUI.HStack { text }.draggable("ada")
            case .group: SwiftUI.Group { text }.draggable("ada")
            case .textInStack: SwiftUI.HStack { text.draggable("ada") }
            case .innerProvider: text.itemProvider { NSItemProvider(object: "bob" as NSString) }.draggable("ada")
            case .innerText: text.draggable("ada").itemProvider { NSItemProvider(object: "bob" as NSString) }
            case .innerNothing: text.itemProvider(nil).draggable("ada")
            }
        }
    }

    @Test("A row of a list offers the same to a drag as in SwiftUI", arguments: Row.allCases, [false, true])
    func dragsRow(row: Row, isSelectable: Bool) async throws {
        let list = SwiftUI.Group {
            if isSelectable { SwiftUI.List(selection: .constant("a" as String?)) { row.view.tag("a") } } else { SwiftUI.List { row.view } }
        }
        let stock = HostedWindow(list, size: CGSize(width: 320, height: 240))
        #expect(await waitUntil { stock.offerOfFirstRow != nil })
        let expected = stock.offerOfFirstRow
        stock.close()

        let page = try await FilePage(isSelectable ? #"<List selection="a">\#(row.vml)</List>"# : "<List>\(row.vml)</List>")
        #expect(await waitUntil { page.window.offerOfFirstRow == expected }, "\(page.window.offerOfFirstRow ?? []), not \(expected ?? [])")
        await page.close()
    }

    /// How a row of a list says what is under the pointer while people drag it, in a page and in SwiftUI.
    enum Preview: CaseIterable {
        case none, card, onStack, onGroup, outsideOfProvider, outsideOfNothing, inside, outside, both, forNothing

        private static let redCard = #"<Color name="red" template="p" style="frame(width: 77, height: 33)"/>"#
        private static let blueCard = #"<Color name="blue" template="q" style="frame(width: 55, height: 22)"/>"#

        var vml: String {
            switch self {
            case .none: #"<Text style='draggable("ada")'>Ada</Text>"#
            case .card: #"<Text style='draggable("ada", preview: :p)'>Ada\#(Self.redCard)</Text>"#
            case .onStack: #"<HStack style='draggable("ada", preview: :p)'><Text>Ada</Text>\#(Self.redCard)</HStack>"#
            case .onGroup: #"<Group style='draggable("ada", preview: :p)'><Text>Ada</Text>\#(Self.redCard)</Group>"#
            case .outsideOfProvider: #"<Text style='itemProvider("bob").draggable("ada", preview: :p)'>Ada\#(Self.redCard)</Text>"#
            case .outsideOfNothing: #"<Text style='itemProvider(nil).draggable("ada", preview: :p)'>Ada\#(Self.redCard)</Text>"#
            case .inside: #"<Text style='draggable("ada", preview: :p).draggable("bob")'>Ada\#(Self.redCard)</Text>"#
            case .outside: #"<Text style='draggable("ada").draggable("bob", preview: :p)'>Ada\#(Self.redCard)</Text>"#
            case .both: #"<Text style='draggable("ada", preview: :p).draggable("bob", preview: :q)'>Ada\#(Self.redCard)\#(Self.blueCard)</Text>"#
            case .forNothing: "<Text>Ada</Text>"
            }
        }

        // On macOS 27.0, a `switch` inside a `reorderable()` `ForEach` stops SwiftUI from offering the row as an item.
        // So the `switch` stands outside the list.
        @MainActor @ViewBuilder
        func list(_ kind: ListOfRow) -> some View {
            let text = SwiftUI.Text("Ada"), card = SwiftUI.Color.red.frame(width: 77, height: 33)
            let other = SwiftUI.Color.blue.frame(width: 55, height: 22)
            switch self {
            case .none: kind.view(text.draggable("ada"))
            case .card: kind.view(text.draggable("ada") { card })
            case .onStack: kind.view(SwiftUI.HStack { text }.draggable("ada") { card })
            case .onGroup: kind.view(SwiftUI.Group { text }.draggable("ada") { card })
            case .outsideOfProvider: kind.view(text.itemProvider { NSItemProvider(object: "bob" as NSString) }.draggable("ada") { card })
            case .outsideOfNothing: kind.view(text.itemProvider(nil).draggable("ada") { card })
            case .inside: kind.view(text.draggable("ada") { card }.draggable("bob"))
            case .outside: kind.view(text.draggable("ada").draggable("bob") { card })
            case .both: kind.view(text.draggable("ada") { card }.draggable("bob") { other })
            case .forNothing: kind.view(text)
            }
        }
    }

    /// Rows that people can move are built in another way, and so are those of a long list.
    enum ListOfRow: CaseIterable {
        case short, reorderable, long

        static var allCases: [Self] { if #available(macOS 27, *) { [.short, .reorderable, .long] } else { [.short, .long] } }

        @MainActor @ViewBuilder
        func view(_ row: some View) -> some View {
            if self == .reorderable, #available(macOS 27, *) {
                SwiftUI.List { SwiftUI.ForEach([0], id: \.self) { _ in row }.reorderable() }.reorderContainer(for: Int.self, itemID: \.self) { _ in }
            } else {
                SwiftUI.List { row }
            }
        }

        func vml(_ row: String) -> String {
            switch self {
            case .short: "<List>\(row)</List>"
            case .reorderable: "<List style='reorderable().reorderContainer(move: moved)'>\(row)</List>"
            case .long: "<List>\(row)\(String(repeating: "<Text>Bob</Text>", count: 600))</List>"
            }
        }
    }

    @Test("While people drag a row of a list, they see the same as in SwiftUI", arguments: Preview.allCases, ListOfRow.allCases)
    func picturesOfRow(preview: Preview, list: ListOfRow) async throws {
        let size = CGSize(width: 320, height: 240)
        let stock = HostedWindow(preview.list(list), size: size)
        #expect(await waitUntil { stock.hasAppeared && stock.offerOfFirstRow != nil })
        let offer = stock.offerOfFirstRow
        let (expected, note) = stock.window.outlineView?.dragPicture(row: 0) ?? (nil, "no outline view")
        stock.close()
        // Without this, the test would prove nothing.
        if preview == .card, list != .reorderable {
            let rendered = expected == nil ? ImageRenderer(content: SwiftUI.Color.red.frame(width: 77, height: 33)).nsImage?.size : nil
            #expect(expected != nil, "\(note) renderer=\(rendered.map { "\($0)" } ?? "nil")")
        }

        // On macOS 27.0, a `reorderable()` `ForEach` with a branch only offers list reorder, and a `<Group>` can hold any number of rows.
        let expectedOffer = if #available(macOS 27.3, *) {
            offer
        } else if list == .reorderable, preview == .onGroup {
            ["com.apple.SwiftUI.listReorder"]
        } else {
            offer
        }
        let page = try await FilePage(list.vml(preview.vml))
        #expect(
            await waitUntil { page.window.hasAppeared && page.window.offerOfFirstRow == expectedOffer },
            "\(page.window.offerOfFirstRow ?? []), not \(expectedOffer ?? [])"
        )
        let actual = page.window.window.outlineView?.pictureOfDrag(row: 0)
        #expect((actual == nil) == (expected == nil), "\(actual.map { "\($0.width) x \($0.height)" } ?? "the row itself")")
        if let actual, let expected { expectMatch(actual, expected, "\(preview) \(list)") }
        await page.close()
    }

    @Test("If the preview is missing on the page, people see the row that they drag")
    func missingPreview() async throws {
        let page = try await FilePage(#"<List><Text style='draggable("ada", preview: :p)'>Ada</Text></List>"#)
        #expect(await waitUntil { page.window.offerOfFirstRow == ["public.utf8-plain-text: ada"] }, "\(page.window.offerOfFirstRow ?? [])")
        #expect(page.window.window.outlineView?.pictureOfDrag(row: 0) == nil)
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

extension HostedWindow {
    /// What the first row of a list offers to a drag: each type, with its text or its address. `nil` if there is no list yet.
    fileprivate var offerOfFirstRow: [String]? {
        layout()
        var views: [NSView] = [hosting]
        while let view = views.popLast() {
            if let list = view as? NSOutlineView, let item = list.item(atRow: 0) {
                guard let writer = list.dataSource?.outlineView?(list, pasteboardWriterForItem: item) else { return [] }
                let clipboard = Clipboard([writer])
                defer { clipboard.close() }
                return clipboard.items.flatMap { item in
                    item.types.map { [.string, .URL].contains($0) ? "\($0.rawValue): \(item.string(forType: $0) ?? "")" : $0.rawValue }
                }
            }
            views += view.subviews
        }
        return nil
    }
}
#endif
