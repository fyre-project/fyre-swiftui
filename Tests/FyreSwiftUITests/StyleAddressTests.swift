#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// The addresses that a page writes into a style. As everywhere else, they are relative to the page, which is `https://app.example/` here.
@MainActor
@Suite("Addresses in a style", .oneAtATime)
struct StyleAddressTests {
    private nonisolated static let list = #"[URL(string: "/report?year=2026"), URL(string: "help"), URL(string: "//cdn.example/a.png")]"#
    private static let complete = ["https://app.example/report?year=2026", "https://app.example/help", "https://cdn.example/a.png"]

    private static func text(_ style: String) -> String { "<Text style='frame(width: 300, height: 200).focusable().\(style)'>Here</Text>" }

    @Test("Copy and Cut put the whole address on the clipboard", arguments: [
        ("onCopyCommand", #selector(NSText.copy(_:))), ("onCutCommand", #selector(NSText.cut(_:))),
    ])
    func copies(modifier: String, command: Selector) async throws {
        let page = try await FilePage(Self.text("\(modifier)(\(Self.list), perform: taken)"))
        let clipboard = Clipboard()
        defer { clipboard.close() }
        #expect(await page.edit(command))
        #expect(clipboard.items.map { $0.string(forType: .URL) } == Self.complete)
        await page.close()
    }

    @Test("A service gets the whole address", arguments: ["exportableToServices(\(list))", "exportsItemProviders([.url], onExport: \(list))"])
    func services(style: String) async throws {
        let page = try await FilePage(Self.text(style))
        #expect(await waitUntil { page.service(takes: .URL, gives: nil) != nil })
        let clipboard = Clipboard()
        defer { clipboard.close() }
        #expect(page.service(takes: .URL, gives: nil)?.writeSelection?(to: .general, types: [.URL]) == true)
        #expect(clipboard.items.map { $0.string(forType: .URL) } == Self.complete)
        await page.close()
    }

    @Test("Who drags a row of a list drags the whole address, as in SwiftUI")
    func row() async throws {
        let address = try #require(URL(string: "https://app.example/report"))
        let stock = HostedWindow(
            SwiftUI.List { SwiftUI.Text("Report").itemProvider { NSItemProvider(object: address as NSURL) } }, size: CGSize(width: 320, height: 240)
        )
        let page = try await FilePage(#"<List><Text style='itemProvider(URL(string: "/report"))'>Report</Text></List>"#)
        for window in [stock.window, page.window.window] {
            #expect(await waitUntil { window.outlineView?.numberOfRows == 1 })
            #expect(await waitUntil { window.outlineView?.dragged(row: 0, as: .URL) == address.absoluteString })
        }
        stock.close()
        await page.close()
    }

    /// A real drag would take the mouse of whoever works on this Mac.
    @Test("onDrag offers the whole address")
    func onDrag() async throws {
        let page = try await FilePage()
        let context = FyreRenderContext(session: page.session, node: page.session.store.root)
        let parsed = ModifierParser(registry: .standard()).parse(#"onDrag(URL(string: "/report"))"#)
        let modifier = try #require(parsed.modifiers.first?.viewModifier?.modifier as? SystemModifier<OnDragModifier>)
        guard case .onDrag(let payload, _) = modifier.modifier else { return }
        let provider = try #require(payload.itemProvider(in: context))
        let address = await withCheckedContinuation { done in
            _ = provider.loadTransferable(type: URL.self) { done.resume(returning: try? $0.get()) }
        }
        #expect(address?.absoluteString == "https://app.example/report")
        await page.close()
    }

    @Test("The document of a screen has the whole address, as in SwiftUI", arguments: [
        "navigationDocument(URL(string: \"/report\"))", "navigationDocument(\"report\")",
    ])
    func document(style: String) async throws {
        let address = try #require(URL(string: "https://app.example/report"))
        let stock = HostedWindow(
            SwiftUI.NavigationStack { SwiftUI.Text("Report").navigationTitle("Report").navigationDocument(address) }, size: CGSize(width: 320, height: 240)
        )
        let page = try await FilePage(#"<NavigationStack><Text style='navigationTitle("Report"); \#(style)'>Report</Text></NavigationStack>"#)
        stock.hosting.sceneBridgingOptions = .all
        page.window.hosting.sceneBridgingOptions = .all
        for window in [stock.window, page.window.window] {
            #expect(await waitUntil { window.representedURL == address }, "\(window.title): \(window.representedURL?.absoluteString ?? "no address")")
        }
        stock.close()
        await page.close()
    }

    @Test("An address that no page may use takes its modifier away, and the author reads why", arguments: [
        "navigationDocument(§)", "draggable(§)", "onDrag(§)", "itemProvider(§)", "onCopyCommand(§)", "exportableToServices(§)",
    ])
    func refused(style: String) {
        for address in ["javascript:alert()", "file:///etc/hosts", "https://me:secret@app.example/", " "] {
            let parsed = ModifierParser(registry: .standard()).parse(style.replacing("§", with: #"URL(string: "\#(address)")"#))
            #expect(parsed.allAsViewModifiers.modifiers.isEmpty)
            #expect(parsed.issues.map(\.code) == ["FYRE-MOD-002"])
        }
    }
}
#endif
