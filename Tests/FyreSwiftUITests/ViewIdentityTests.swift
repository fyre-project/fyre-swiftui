#if os(macOS)
import AppKit
import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// Changes a page around a text field that somebody is typing in, inside a scroll view that somebody has scrolled.
@MainActor
@Suite("Changes around a focused field", .oneAtATime)
struct ViewIdentityTests {
    @Test("A modifier comes, changes and goes", arguments: [
        ("padding(4)", "padding(.horizontal, 6)"),
        ("frame(width: 200)", "frame(width: 220, alignment: .leading)"),
        ("background(.red)", "background(.blue, in: .capsule)"),
        ("border(.red)", "border(.blue, width: 2)"),
        ("overlay(.red.opacity(0.1))", "overlay(.blue.opacity(0.1), in: .capsule)"),
        ("cornerRadius(4)", "clipShape(.capsule)"),
        ("clipped()", "clipShape(.rect(cornerRadius: 8))"),
        ("foregroundStyle(.red)", "foregroundStyle(.blue.opacity(0.5))"),
        ("foregroundColor(.red)", "foregroundColor(.blue)"),
        ("tint(.red)", "tint(.blue)"),
        ("font(.title)", "font(.caption)"),
        ("bold()", "bold(false)"),
        ("italic()", "italic(false)"),
        ("fontWeight(.heavy)", "fontWeight(.light)"),
        ("fontWidth(.expanded)", "fontWidth(.condensed)"),
        ("fontDesign(.serif)", "fontDesign(.rounded)"),
        ("underline()", "underline(true, pattern: .dot, color: .red)"),
        ("strikethrough()", "strikethrough(true, pattern: .dash, color: .red)"),
        ("kerning(1)", "kerning(2)"),
        ("tracking(1)", "tracking(2)"),
        ("baselineOffset(1)", "baselineOffset(2)"),
        ("monospaced()", "monospaced(false)"),
        ("monospacedDigit()", "monospacedDigit().bold()"),
        ("textCase(.uppercase)", "textCase(.lowercase)"),
        ("textScale(.secondary)", "textScale(.default)"),
        ("lineLimit(1)", "lineLimit(2)"),
        ("controlSize(.large)", "controlSize(.small)"),
        ("scrollDisabled(false)", "scrollDisabled(true)"),
        ("disabled(false)", "disabled(false).padding(1)"),
        ("opacity(0.5)", "opacity(0.8).border(.red)"),
        ("blur(radius: 1)", "blur(radius: 2)"),
        ("offset(x: 2)", "offset(x: 4)"),
        ("offset(x: 2)", "blur(radius: 1).offset(x: 2)"),
        ("blur(radius: 1)", "offset(x: 2).blur(radius: 1)"),
        ("scaleEffect(1.1)", "scaleEffect(1.2)"),
        ("rotationEffect(.degrees(1))", "rotationEffect(.degrees(2))"),
    ])
    func keepsFieldWhenModifiersChange(first: String, second: String) async throws {
        let page = try await Page()
        for style in [first, second, nil, second, ""] {
            await page.set("style", to: style)
            #expect(page.losses.isEmpty, "After \(style ?? "no style")")
        }
        await page.close()
    }

    @Test("A shadow comes and goes around the field")
    func keepsFieldWhenShadowChanges() async throws {
        let page = try await Page()
        for style in ["shadow(radius: 2)", "background(.red).border(.red).shadow(color: .blue, radius: 4)", nil] {
            await page.set("style", to: style, of: [Page.innerID, Page.fieldID])
            #expect(page.losses.isEmpty, "After \(style ?? "no style")")
        }
        await page.close()
    }

    @Test("Modifiers come and go around those that stay")
    func keepsFieldWhenListGrows() async throws {
        let base = "padding(8).background(.yellow).bold()"
        let page = try await Page(style: base)
        for style in [
            "\(base).border(.red)",
            "\(base).font(.title).padding(4).background(.red).cornerRadius(4).border(.blue).opacity(0.5)",
            "\(base).frame(width: 200)",
            "\(base).scaleEffect(1.1).rotationEffect(.degrees(1)).border(.red)",
            base,
        ] {
            await page.set("style", to: style)
            #expect(page.losses.isEmpty, "After \(style)")
        }
        await page.close()
    }

    @Test("A flexible frame gets its place the first time, and keeps it")
    func keepsFlexibleFrame() async throws {
        let page = try await Page(style: "frame(maxWidth: .infinity)")
        for style in ["", "frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)", nil] {
            await page.set("style", to: style)
            #expect(page.losses.isEmpty, "After \(style ?? "no style")")
        }
        await page.close()
    }

    @Test("An ARIA attribute of the field and its scroll view comes, changes and goes", arguments: attributes)
    func keepsFieldWhenAttributeChanges(name: String, first: String, second: String) async throws {
        let page = try await Page()
        for value in [first, second, nil] {
            await page.set(name, to: value, of: [Page.scrollViewID, Page.fieldID])
            #expect(page.losses.isEmpty, "After \(value ?? "no value")")
        }
        await page.close()
    }

    @Test("An ARIA attribute of a stack around the field changes, goes and comes back", arguments: attributes)
    func keepsFieldWhenAttributeOfStackChanges(name: String, first: String, second: String) async throws {
        let page = try await Page(attributes: [name: first])
        for value in [second, nil, first] {
            await page.set(name, to: value, of: [Page.outerID, Page.innerID])
            #expect(page.losses.isEmpty, "After \(value ?? "no value")")
        }
        await page.close()
    }

    private nonisolated static let attributes = [
        ("aria-label", "Name", "Full name"),
        ("aria-description", "As in your passport", "As on your card"),
        ("aria-hidden", "true", "false"),
        ("aria-selected", "true", "false"),
        ("aria-expanded", "true", "false"),
        ("aria-checked", "true", "mixed"),
        ("aria-valuetext", "One", "Two"),
        ("aria-valuenow", "1", "2"),
        ("aria-level", "1", "2"),
        ("aria-live", "polite", "assertive"),
        ("role", "alert", "heading"),
    ]

    @Test("aria-disabled only takes away the keyboard, as in an app")
    func keepsFieldWhenDisabled() async throws {
        let page = try await Page()
        for value in ["true", "false", nil] {
            await page.set("aria-disabled", to: value)
            #expect(page.losses == ["cursor", "keyboard"], "After \(value ?? "no value")")
        }
        await page.close()
    }

    @Test("The page begins to follow the pointer, and stops again")
    func keepsFieldWhenPageFollowsPointer() async throws {
        let page = try await Page()
        for isWanted in [true, false, true] {
            #expect(await page.followPointer(isWanted) == isWanted)
            #expect(page.losses.isEmpty)
        }
        await page.close()
    }

    @Test("The page follows its window from light to dark, and back")
    func followsColorScheme() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/form", vml: "<VStack><Text>Name</Text><TextField value='Ada' /></VStack>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/form"))
        #expect(await waitUntil { session.hasRenderedBody })

        for (start, end, appearance) in [
            (ColorScheme.light, ColorScheme.dark, NSAppearance.Name.darkAqua),
            (.dark, .light, .aqua),
        ] {
            let size = CGSize(width: 200, height: 100)
            let other = HostedWindow(FyreView(session: session), size: size, colorScheme: end)
            let expected = try #require(await settledDrawing { other.draw() })
            other.close()

            let window = HostedWindow(FyreView(session: session), size: size, colorScheme: start)
            _ = await settledDrawing { window.draw() }
            window.window.appearance = NSAppearance(named: appearance)
            let actual = await settledDrawing(expected: expected) { window.draw() }
            #expect(actual?.looksLike(expected) == true, "From \(start) to \(end)")
            window.close()
        }
        await engine.shutdown()
    }

    @Test("A style for the focused field leaves it focused")
    func keepsFocusWithFocusStyle() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/form", vml: """
        <!doctype swiftui+vml>
        <vml>
        <head><style type="text/swiftui+vss">
            .input:focus { border(.blue); shadow(color: .blue, radius: 4); }
        </style></head>
        <body><VStack><TextField id="name" class="input" /></VStack></body>
        </vml>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/form"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { window.find(NSTextField.self) != nil })
        let field = try #require(window.find(NSTextField.self))

        var nodes = [try #require(session.store.root)]
        while let node = nodes.first, node.tagName != "TextField" { nodes = nodes.dropFirst() + node.children }
        let node = try #require(nodes.first)
        #expect(node.resolvedStyleStatements == [])

        window.window.makeFirstResponder(field)
        #expect(await waitUntil { node.resolvedStyleStatements?.count == 2 })
        // The style shows one turn later.
        for _ in 0..<20 { await Task.yield() }
        window.layout()

        #expect(window.find(NSTextField.self) === field)
        #expect(field.currentEditor() === window.window.firstResponder)
        window.close()
        await engine.shutdown()
    }
}

/// A scroll view inside a stack, and in it a text field inside a stack, with the cursor between two letters.
@MainActor
private final class Page {
    static let outerID: FyreNodeID = 2
    static let scrollViewID: FyreNodeID = 3
    static let innerID: FyreNodeID = 4
    static let fieldID: FyreNodeID = 5
    private static let markerID: FyreNodeID = 6

    private let host = ProgrammaticMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let window: HostedWindow<FyreView>
    private let field: NSTextField?
    private var changes = 0

    /// The attributes are those of the two stacks.
    init(style: String = "", attributes: [String: String] = [:]) async throws {
        engine = FyreEngine(host: host)
        session = try await engine.openTab()
        host.emitMeasurement(tabID: session.id, mode: .untilStopped)
        func element(
            _ id: FyreNodeID,
            _ tagName: String,
            state: FyreControlState = .none,
            _ children: [FyreSubtreeNode] = []
        ) -> FyreSubtreeNode {
            FyreSubtreeNode(
                id: id,
                kind: .element,
                tagName: tagName,
                attributes: (tagName == "VStack" ? attributes : [:]).merging(["style": style]) { $1 },
                controlState: state,
                children: children
            )
        }
        func text(_ id: FyreNodeID, _ value: String) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: "Text", children: [
                FyreSubtreeNode(id: id + 1_000, kind: .text, textValue: value)
            ])
        }
        let rows = (100..<200).map { text($0, "Row \($0)") }
        let inner = element(
            Self.innerID,
            "VStack",
            rows.prefix(50) + [element(Self.fieldID, "TextField", state: .text(value: "ab"))] + rows.suffix(50)
        )
        let outer = element(Self.outerID, "VStack", [element(Self.scrollViewID, "ScrollView", [inner])])
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: [
                FyreSubtreeNode(id: 7, kind: .element, tagName: "VStack", children: [text(Self.markerID, "0"), outer])
            ]))
        ])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 300))
        self.window = window
        #expect(await waitUntil { window.find(NSTextField.self) != nil })

        field = window.find(NSTextField.self)
        window.window.makeFirstResponder(field)
        field?.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
        window.find(NSScrollView.self)?.contentView.scroll(to: NSPoint(x: 0, y: 700))
        await settle()
        #expect(losses.isEmpty)
    }

    /// What is no longer as it was at the start.
    var losses: [String] {
        let editor = field?.currentEditor()
        let isKept = [
            "text field": field != nil && window.find(NSTextField.self) === field,
            "keyboard": editor != nil && editor === window.window.firstResponder,
            "cursor": editor?.selectedRange == NSRange(location: 1, length: 0),
            // A scroll view that has become larger puts its content on whole pixels again.
            "scroll position": window.find(NSScrollView.self).map { abs($0.contentView.bounds.minY - 700) < 1 } == true,
        ]
        return isKept.filter { !$0.value }.keys.sorted()
    }

    /// Gives an attribute to the elements, or takes it away.
    func set(
        _ name: String,
        to value: String?,
        of ids: [FyreNodeID] = [outerID, scrollViewID, innerID, fieldID]
    ) async {
        change(ids.map { id in
            if let value {
                .setAttribute(nodeID: id, name: name, value: value)
            } else {
                .removeAttribute(nodeID: id, name: name)
            }
        })
        await settle()
    }

    /// Whether the page needs the pointer. Returns whether the engine then hears of it.
    func followPointer(_ isWanted: Bool) async -> Bool {
        window.movePointer(to: nil)
        host.emitHover(tabID: session.id, isWanted: isWanted)
        await settle()
        let start = host.recordedInputs.count
        window.movePointer(to: CGPoint(x: 150, y: 200))
        await settle()
        let last = FyreInputEvent.customEvent(nodeID: 1, name: "last \(changes)", detailJSON: nil)
        session.dispatchCustomEvent(1, name: "last \(changes)")
        #expect(await waitUntil { self.host.recordedInputs.last?.event == last })
        return host.recordedInputs.dropFirst(start).contains { $0.event == .hover(nodeID: Self.scrollViewID, isHovering: true) }
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    private func change(_ ops: [RenderOp]) {
        host.emitOps(tabID: session.id, ops: ops)
    }

    /// Waits until everything that has happened so far shows.
    private func settle() async {
        // What the first change sets off on screen is done before the second one shows.
        for _ in 0..<2 {
            changes += 1
            let text = "\(changes)"
            change([.setText(nodeID: Self.markerID + 1_000, text: text)])
            #expect(await waitUntil { self.session.geometry.renderedText(for: Self.markerID) == text })
        }
    }
}

extension HostedWindow {
    /// The first AppKit view of this type.
    fileprivate func find<V: NSView>(_ type: V.Type) -> V? {
        var views = [hosting as NSView]
        while let view = views.popLast() {
            if let match = view as? V { return match }
            views += view.subviews
        }
        return nil
    }
}
#endif
