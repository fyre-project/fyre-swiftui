#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Compares the toolbar that AppKit gets from a page with the one it gets from the same toolbar in SwiftUI.
@MainActor
@Suite("Toolbar items", .oneAtATime)
struct ToolbarItemTests {
    @Test("Spacers, shared backgrounds and priorities are those of SwiftUI")
    func items() async throws {
        guard #available(macOS 27, *) else { return }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <NavigationStack>
            <Text style="toolbar(content: actions)">Body
                <ToolbarItem template="actions" placement="primaryAction"><Button>Plain</Button></ToolbarItem>
                <ToolbarSpacer template="actions" sizing="fixed" placement="primaryAction" />
                <ToolbarItem template="actions" placement="primaryAction" style="sharedBackgroundVisibility(.hidden)">
                    <Button>No background</Button>
                </ToolbarItem>
                <ToolbarSpacer template="actions" />
                <ToolbarItem template="actions" placement="primaryAction" style="visibilityPriority(.high)">
                    <Button>High</Button>
                </ToolbarItem>
                <ToolbarItem template="actions" placement="primaryAction" style="visibilityPriority(.low)">
                    <Button>Low</Button>
                </ToolbarItem>
                <ToolbarItemGroup template="actions" placement="primaryAction" style="contentMarginsRemoved()">
                    <Button>M</Button><Button>N</Button>
                </ToolbarItemGroup>
            </Text>
        </NavigationStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let size = CGSize(width: 600, height: 300)
        let page = HostedWindow(FyreView(session: session), size: size)
        let expected = HostedWindow(SameToolbar(), size: size)

        let isSame = await waitUntil {
            let items = describe(expected.window)
            return items.count == 8 && describe(page.window) == items
        }
        #expect(isSame, "The page has\n\(describe(page.window))\nSwiftUI has\n\(describe(expected.window))")

        page.close()
        expected.close()
        await engine.shutdown()
    }

    @Test("Items of an accessory bar are in a bar of their own, which a style can hide", arguments: [false, true])
    func accessoryBars(isHidden: Bool) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <NavigationStack>
            <Text style="toolbar(content: :bars)\(isHidden ? ".toolbar(.hidden, for: .accessoryBar(id: 'filter'))" : "")">Body
                <ToolbarItem template="bars" placement="accessoryBar" placement:id="filter"><Button>Unread</Button></ToolbarItem>
                <ToolbarItemGroup template="bars" placement="accessoryBar" placement:id="filter"><Button>Flagged</Button></ToolbarItemGroup>
                <ToolbarItem template="bars" placement="accessoryBar" placement:id="time"><Button>Today and tomorrow</Button></ToolbarItem>
            </Text>
        </NavigationStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let size = CGSize(width: 600, height: 300)
        let page = HostedWindow(FyreView(session: session), size: size)
        let expected = HostedWindow(SameBars(isHidden: isHidden), size: size)
        func bars(_ window: NSWindow) -> [String] {
            window.titlebarAccessoryViewControllers.map { "\($0.layoutAttribute.rawValue) isHidden=\($0.isHidden) \($0.view.fittingSize)" }
        }

        let isSame = await waitUntil {
            page.layout()
            expected.layout()
            return bars(expected.window).count == 2 && bars(page.window) == bars(expected.window)
        }
        #expect(isSame, "The page has\n\(bars(page.window))\nSwiftUI has\n\(bars(expected.window))")
        #expect(session.debugDiagnostics.isEmpty, "\(session.debugDiagnostics)")
        page.close()
        expected.close()
        await engine.shutdown()
    }

    @Test("An accessory bar without an id is told to the author")
    func accessoryBarWithoutID() async {
        var messages: [String] = []
        let observer = FyreDiagnostics.addObserver { messages.append($0.message) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let node = FyreNode(id: 1, kind: .element, tagName: "ToolbarItem", attributes: ["placement": "accessoryBar", "placement:id": " "])
        _ = FyreSwiftUI.ToolbarItem(node: node).placement
        #expect(await waitUntil { messages.contains { $0.contains("needs placement:id") } }, "\(messages)")
    }

    // A text control in a toolbar is in a container. In a form or an alert, that would change how it looks.
    @Test("An element knows whether it is in a toolbar, and what a toolbar opens is not")
    func placesInToolbar() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <NavigationStack>
            <VStack style="toolbar(content: tools)">
                <Place id="page" />
                <Place id="plain" template="tools" />
                <ToolbarItem template="tools">
                    <Button id="item" open="true" style="sheet(isPresented: attr(open), content: :more)">
                        <Place id="label" />
                        <Place id="sheet" template="more" />
                    </Button>
                </ToolbarItem>
            </VStack>
        </NavigationStack>
        """)
        let registry = FyreElementRegistry.standard()
        var places: [String: Bool] = [:]
        registry.registerView("Place") { node in Place { places[node.explicitID ?? ""] = $0 } }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let page = HostedWindow(FyreView(session: session), size: CGSize(width: 600, height: 300))
        let expected = ["page": false, "plain": true, "label": true, "sheet": false]
        #expect(await waitUntil { places == expected }, "\(places)")
        page.close()
        await engine.shutdown()
    }

    @Test("A view says that a modifier of a toolbar item does nothing there")
    func onAView() async throws {
        guard #available(macOS 27, *) else { return }
        var messages: [String] = []
        let observer = FyreDiagnostics.addObserver { messages.append($0.message) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: #"<Text style="sharedBackgroundVisibility(.hidden)">A</Text>"#)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let page = HostedWindow(FyreView(session: session), size: CGSize(width: 100, height: 100))
        let isWarned = await waitUntil {
            _ = page.draw()
            return messages.contains { $0.contains("sharedBackgroundVisibility") && $0.contains("<ToolbarItem>") }
        }
        #expect(isWarned, "\(messages)")
        page.close()
        await engine.shutdown()
    }

    private func describe(_ window: NSWindow) -> [String] {
        (window.toolbar?.items ?? []).map { item in
            let kind = item.view == nil ? item.itemIdentifier.rawValue : "item"
            return "\(kind) bordered=\(item.isBordered) priority=\(item.visibilityPriority.rawValue)"
        }
    }
}

/// Tells whether it is in a toolbar.
private struct Place: View {
    let tell: (Bool) -> Void

    @Environment(\.fyreIsInToolbar) private var isInToolbar

    var body: some View {
        SwiftUI.Text("Place").onAppear { tell(isInToolbar) }
    }
}

private struct SameBars: View {
    let isHidden: Bool

    var body: some View {
        SwiftUI.NavigationStack {
            SwiftUI.Text("Body").toolbar {
                SwiftUI.ToolbarItem(placement: .accessoryBar(id: "filter")) { SwiftUI.Button("Unread") {} }
                SwiftUI.ToolbarItemGroup(placement: .accessoryBar(id: "filter")) { SwiftUI.Button("Flagged") {} }
                SwiftUI.ToolbarItem(placement: .accessoryBar(id: "time")) { SwiftUI.Button("Today and tomorrow") {} }
            }
            .toolbar(isHidden ? .hidden : .automatic, for: .accessoryBar(id: "filter"))
        }
    }
}

private struct SameToolbar: View {
    var body: some View {
        if #available(macOS 27, *) {
            SwiftUI.NavigationStack {
                SwiftUI.Text("Body").toolbar {
                    SwiftUI.ToolbarItem(placement: .primaryAction) { SwiftUI.Button("Plain") {} }
                    SwiftUI.ToolbarSpacer(.fixed, placement: .primaryAction)
                    SwiftUI.ToolbarItem(placement: .primaryAction) { SwiftUI.Button("No background") {} }
                        .sharedBackgroundVisibility(.hidden)
                    SwiftUI.ToolbarSpacer()
                    SwiftUI.ToolbarItem(placement: .primaryAction) { SwiftUI.Button("High") {} }
                        .visibilityPriority(.high)
                    SwiftUI.ToolbarItem(placement: .primaryAction) { SwiftUI.Button("Low") {} }
                        .visibilityPriority(.low)
                    SwiftUI.ToolbarItemGroup(placement: .primaryAction) {
                        SwiftUI.Button("M") {}
                        SwiftUI.Button("N") {}
                    }
                    .contentMarginsRemoved()
                }
            }
        }
    }
}
#endif
