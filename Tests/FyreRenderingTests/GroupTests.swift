#if !os(tvOS)
import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Groups", .oneAtATime)
struct GroupTests {
    @Test(arguments: [
        """
        <GroupBox>
            <Text template="label">Label</Text>
            <Text template="content">Content</Text>
        </GroupBox>
        """,
        """
        <GroupBox>
            <Text template="label">Label</Text>
            <Text>Content</Text>
        </GroupBox>
        """,
        #"<GroupBox title="Label">Content</GroupBox>"#,
    ])
    func groupBox(vml: String) async throws {
        try await expectMatch(vml) {
            GroupBox {
                Text("Content")
            } label: {
                Text("Label")
            }
        }
    }

    @Test func controlGroup() async throws {
        try await expectMatch("""
        <ControlGroup>
            <Button>Action #1</Button>
            <Button>Action #2</Button>
            <Button>Action #3</Button>
        </ControlGroup>
        """) {
            ControlGroup {
                Button("Action #1") {}
                Button("Action #2") {}
                Button("Action #3") {}
            }
        }
    }

    @Test func controlGroupWithLabel() async throws {
        try await expectMatch("""
        <ControlGroup>
            <Text template="label">Label</Text>
            <Group template="content">
                <Button>Action #1</Button>
                <Button>Action #2</Button>
                <Button>Action #3</Button>
            </Group>
        </ControlGroup>
        """) {
            ControlGroup {
                Button("Action #1") {}
                Button("Action #2") {}
                Button("Action #3") {}
            } label: {
                Text("Label")
            }
        }
    }

    /// The page changes something about each control that nobody can see. SwiftUI must not build the group again for that,
    /// because on Vision Pro its text would then get another color.
    @Test func controlGroupThatChanges() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <ControlGroup>
            <Button>Action</Button>
            <Toggle isOn="true">Choice</Toggle>
            <Menu><Text template="label">More</Text><Button>Item</Button></Menu>
            <Menu title="Other"><Button>Item</Button></Menu>
        </ControlGroup>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        var group = try #require(session.store.root)
        while group.tagName != "ControlGroup" { group = try #require(group.children.first) }
        let controls = group.children.filter { $0.kind == .element }

        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        defer { window.close() }
        let before = try #require(await settledDrawing { window.hasAppeared ? window.draw() : nil })
        host.emitOps(tabID: session.id, ops: controls.map { .setAttribute(nodeID: $0.id, name: "data-count", value: "1") })
        #expect(await waitUntil { controls.allSatisfy { $0.attributes["data-count"] == "1" } })
        let after = try #require(await settledDrawing(expected: before) { window.draw() })
        #expect(after.looksLike(before), "The drawings differ by \(after.difference(from: before))")
        await engine.shutdown()
    }

    /// The automatic style does not show the label.
    @Test func controlGroupAsMenu() async throws {
        try await expectMatch("""
        <ControlGroup style="controlGroupStyle(.menu)">
            <Text template="label">Label</Text>
            <Button>Action</Button>
        </ControlGroup>
        """) {
            ControlGroup {
                Button("Action") {}
            } label: {
                Text("Label")
            }
            .controlGroupStyle(.menu)
        }
    }

    @Test(arguments: ["<Text>Content</Text>", #"<Text template="content">Content</Text>"#], [false, true])
    func disclosureGroup(content: String, isExpanded: Bool) async throws {
        try await expectMatch("""
        <DisclosureGroup isExpanded="\(isExpanded)">
            <Text template="label">Expandable Section</Text>
            \(content)
        </DisclosureGroup>
        """) {
            DisclosureGroup(isExpanded: .constant(isExpanded)) {
                Text("Content")
            } label: {
                Text("Expandable Section")
            }
        }
    }
}
#endif
