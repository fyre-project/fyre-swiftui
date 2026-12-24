import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Forms", .oneAtATime)
struct FormTests {
    @Test func form() async throws {
        try await expectMatch("""
        <Form>
            <Text id="0">0</Text>
            <Text id="1">1</Text>
            <Text id="2">2</Text>
        </Form>
        """, size: CGSize(width: 320, height: 320)) {
            Form {
                Text("0")
                Text("1")
                Text("2")
            }
        }
    }

    @Test func formWithControls() async throws {
        try await expectMatch("""
        <Form style="formStyle(.grouped)">
            <Section>
                <Text template="header">Account</Text>
                <TextField value="Ada"><Text>Name</Text></TextField>
                <Toggle isOn="true"><Text>Notifications</Text></Toggle>
                <Picker selection="b">
                    <Text template="label">Plan</Text>
                    <Text tag="a">Free</Text>
                    <Text tag="b">Team</Text>
                </Picker>
            </Section>
        </Form>
        """, size: CGSize(width: 400, height: 400)) {
            let form = Form {
                Section {
                    TextField(text: .constant("Ada")) { Text("Name") }
                    Toggle(isOn: .constant(true)) { Text("Notifications") }
                    Picker(selection: .constant("b")) {
                        Text("Free").tag("a")
                        Text("Team").tag("b")
                    } label: {
                        Text("Plan")
                    }
                } header: {
                    Text("Account")
                }
            }
            .formStyle(.grouped)
            #if os(tvOS)
            // The picker opens a page there. The client has a stack around every page, and without one SwiftUI turns it off.
            NavigationStack { form }
            #else
            form
            #endif
        }
    }

    @Test(arguments: [
        """
        <LabeledContent>
            <Text template="label">Label</Text>
            <Text>Content</Text>
        </LabeledContent>
        """,
        """
        <LabeledContent>
            <Text template="label">Label</Text>
            <Text template="content">Content</Text>
        </LabeledContent>
        """,
    ])
    func labeledContent(vml: String) async throws {
        try await expectMatch(vml) {
            LabeledContent {
                Text("Content")
            } label: {
                Text("Label")
            }
        }
    }

    @Test func labeledContentWithFormat() async throws {
        try await expectMatch(
            #"<LabeledContent value="100" format="currency" currencyCode="usd">Label</LabeledContent>"#
        ) {
            LabeledContent("Label", value: 100, format: .currency(code: "usd"))
        }
    }
}
