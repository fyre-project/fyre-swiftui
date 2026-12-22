#if !os(tvOS)
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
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
        try await withKnownIssue("Soon after launch, visionOS draws the text in the wrong color (#85)", isIntermittent: true) {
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
        } when: {
            isVisionOS
        }
    }

    @Test func controlGroupWithLabel() async throws {
        try await withKnownIssue("Soon after launch, visionOS draws the text in the wrong color (#85)", isIntermittent: true) {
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
        } when: {
            isVisionOS
        }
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
