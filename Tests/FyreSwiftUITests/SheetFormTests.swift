#if os(macOS) || os(iOS)
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Popovers, bars and sheets with the forms of their modifiers, next to the same view written in SwiftUI.
@MainActor
@Suite("Forms of sheet and bar modifiers", .oneAtATime)
struct SheetFormTests {
    #if os(macOS)
    private static let size = CGSize(width: 400, height: 300)

    @Test("A popover hangs where the page says, as in SwiftUI", arguments: [false, true])
    func popover(atRect: Bool) async throws {
        let written = atRect
            ? "attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 10, height: 10))), arrowEdge: .bottom"
            : "attachmentAnchor: .point(.trailing), arrowEdge: .leading"
        let anchor: PopoverAttachmentAnchor = atRect ? .rect(.rect(CGRect(x: 0, y: 0, width: 10, height: 10))) : .point(.trailing)
        let edge: Edge = atRect ? .bottom : .leading
        let stock = HostedWindow(
            Color.blue.frame(width: 60, height: 60).popover(isPresented: .constant(true), attachmentAnchor: anchor, arrowEdge: edge) {
                Text("Tip").padding()
            },
            size: Self.size
        )
        let expected = try #require(await popoverPlace(next: stock.window))
        stock.close()

        let style = "frame(width: 60, height: 60).popover(isPresented: attr(shown), \(written), content: :tip)"
        let tip = FyreSubtreeNode(id: 3, kind: .element, tagName: "Text", attributes: ["template": "tip", "style": "padding()"], children: [
            FyreSubtreeNode(id: 4, kind: .text, textValue: "Tip"),
        ])
        let page = try await Page(FyreSubtreeNode(
            id: 2, kind: .element, tagName: "Color", attributes: ["name": "blue", "shown": "true", "style": style], children: [tip]
        ), size: Self.size)
        #expect(await popoverPlace(next: page.window.window) == expected)
        await page.close()
    }

    /// Where the popover is, seen from the window, once it has stopped moving.
    private func popoverPlace(next window: NSWindow) async -> CGRect? {
        await waitUntilStill {
            NSApp.windows.first { $0.isVisible && $0.parent === window && $0.className.contains("Popover") }.map {
                CGRect(origin: CGPoint(x: $0.frame.minX - window.frame.minX, y: $0.frame.minY - window.frame.minY), size: $0.frame.size)
            }
        }
    }

    @Test("The toolbar loses the button of the sidebar, as in SwiftUI", arguments: [false, true])
    func removedSidebarToggle(isRemoved: Bool) async throws {
        let stock = HostedWindow(
            SwiftUI.NavigationSplitView {
                SwiftUI.List { Text("a") }.toolbar(removing: isRemoved ? .sidebarToggle : nil)
            } detail: {
                // A button of its own, so that the window has a toolbar without the one of the sidebar.
                Text("b").toolbar { SwiftUI.Button("Mark") {} }
            },
            size: Self.size
        )
        let expected = await hasSidebarToggle(in: stock.window)
        stock.close()
        #expect(expected == !isRemoved)

        let style = isRemoved ? "toolbar(removing: .sidebarToggle)" : "toolbar(removing: nil)"
        let list = FyreSubtreeNode(id: 3, kind: .element, tagName: "List", attributes: ["template": "sidebar", "style": style], children: [
            FyreSubtreeNode(id: 4, kind: .element, tagName: "Text", children: [FyreSubtreeNode(id: 5, kind: .text, textValue: "a")]),
        ])
        let mark = FyreSubtreeNode(id: 8, kind: .element, tagName: "Button", attributes: ["template": "mark"], children: [
            FyreSubtreeNode(id: 9, kind: .text, textValue: "Mark"),
        ])
        let detail = FyreSubtreeNode(
            id: 6, kind: .element, tagName: "Text", attributes: ["template": "detail", "style": "toolbar(content: :mark)"],
            children: [FyreSubtreeNode(id: 7, kind: .text, textValue: "b"), mark]
        )
        let page = try await Page(
            FyreSubtreeNode(id: 2, kind: .element, tagName: "NavigationSplitView", children: [list, detail]), size: Self.size
        )
        #expect(await hasSidebarToggle(in: page.window.window) == expected)
        await page.close()
    }

    private func hasSidebarToggle(in window: NSWindow) async -> Bool? {
        #expect(await waitUntil { window.toolbar != nil })
        return await waitUntilStill {
            window.toolbar?.items.contains { $0.itemIdentifier.rawValue.localizedCaseInsensitiveContains("toggleSidebar") }
        }
    }
    #else
    private static let size = CGSize(width: 390, height: 700)

    @Test("A sheet has the height that the page chooses, and the page hears what the user drags it to")
    func selectedDetent() async throws {
        let model = SheetModel()
        let stock = HostedWindow(StockSheet(model: model), size: Self.size)
        let stockHeights = await heights(in: stock.window) {
            model.selection = $0 == "large" ? .large : $0 == "medium" ? .medium : .height(10)
        } height: { model.height }
        stock.close()
        let writes = model.writes.map { $0 == .large ? "large" : $0 == .medium ? "medium" : "other" }
        // A phone has both detents.
        #expect(UIDevice.current.userInterfaceIdiom != .phone || writes == ["large"])

        let style = "presentationDetents([.medium, .large], selection: attr(detent))"
        let panel = FyreSubtreeNode(id: 3, kind: .element, tagName: "Color", attributes: ["template": "panel", "name": "blue", "style": style])
        let page = try await Page(FyreSubtreeNode(
            id: 2, kind: .element, tagName: "Color",
            attributes: ["name": "clear", "open": "true", "style": "sheet(isPresented: attr(open), content: :panel)"], children: [panel]
        ), size: Self.size)
        let pageHeights = await heights(in: page.window.window) {
            page.set("detent", $0, of: 3)
        } height: { page.session.geometry.layoutBox(for: 3).map { CGFloat($0.height) } }
        #expect(pageHeights == stockHeights)
        #expect(await page.changes() == writes)
        await page.close()
    }

    /// The height of the sheet at first, with each detent of the app, with a value that names none of its detents, and
    /// after the user has dragged it to the tallest one.
    private func heights(
        in window: UIWindow, choose: (String) -> Void, height: @MainActor () -> CGFloat?
    ) async -> [CGFloat?] {
        var heights = [await waitUntilStill(height)]
        for detent in ["large", "medium", "height(10)"] {
            choose(detent)
            heights.append(await waitUntilStill(height))
        }
        #expect(await waitUntil { window.rootViewController?.presentedViewController?.sheetPresentationController != nil })
        if let sheet = window.rootViewController?.presentedViewController?.sheetPresentationController {
            // By its name, because SwiftUI keeps the detents of a sheet in a set, so their order is random.
            sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
            sheet.delegate?.sheetPresentationControllerDidChangeSelectedDetentIdentifier?(sheet)
        }
        heights.append(await waitUntilStill(height))
        return heights
    }
    #endif

    /// A page with one element, in a window like the one of the SwiftUI view.
    @MainActor
    private final class Page {
        let window: HostedWindow<FyreView>
        let session: FyreTabSession
        private let host = ProgrammaticMockHost()
        private let engine: FyreEngine

        init(_ element: FyreSubtreeNode, size: CGSize) async throws {
            engine = FyreEngine(host: host)
            session = try await engine.openTab()
            host.emitMeasurement(tabID: session.id, mode: .untilStopped)
            host.emitOps(tabID: session.id, ops: [.resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [element]))])
            window = HostedWindow(FyreView(session: session), size: size)
            let window = window
            #expect(await waitUntil { window.hasAppeared })
        }

        func set(_ name: String, _ value: String, of nodeID: FyreNodeID) {
            host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: nodeID, name: name, value: value)])
        }

        /// The values of the `change` events, once everything that the user has done so far has arrived.
        func changes() async -> [String] {
            session.dispatchCustomEvent(1, name: "last")
            let last = FyreInputEvent.customEvent(nodeID: 1, name: "last", detailJSON: nil)
            #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
            return host.recordedInputs.compactMap { input in
                guard case .customEvent(_, "change", let detail?, _) = input.event,
                      let object = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any] else { return nil }
                return object["value"] as? String
            }
        }

        func close() async {
            window.close()
            await engine.shutdown()
        }
    }
}

#if os(iOS)
@MainActor @Observable
private final class SheetModel {
    var selection = PresentationDetent.height(10)
    var height: CGFloat?
    /// What SwiftUI has changed.
    private(set) var writes: [PresentationDetent] = []

    var binding: Binding<PresentationDetent> {
        Binding(
            get: { self.selection },
            set: { value in
                guard value != self.selection else { return }
                self.writes.append(value)
                self.selection = value
            }
        )
    }
}

private struct StockSheet: View {
    let model: SheetModel

    var body: some View {
        Color.clear.sheet(isPresented: .constant(true)) {
            Color.blue
                // As a page measures it: iOS 26 draws a low sheet a little smaller than it lays it out.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).height } action: { model.height = $0 }
                .presentationDetents([.medium, .large], selection: model.binding)
        }
    }
}
#endif
#endif
