#if !os(tvOS)
import SwiftUI
import Testing
import FyreTestSupport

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

    @Test(arguments: [
        """
        <DisclosureGroup>
            <Text template="label">Expandable Section</Text>
            Content
        </DisclosureGroup>
        """,
        """
        <DisclosureGroup>
            <Text template="label">Expandable Section</Text>
            <Text template="content">Content</Text>
        </DisclosureGroup>
        """,
    ])
    func disclosureGroup(vml: String) async throws {
        try await expectMatch(vml) {
            DisclosureGroup {
                Text("Content")
            } label: {
                Text("Expandable Section")
            }
        }
    }
}
#endif
