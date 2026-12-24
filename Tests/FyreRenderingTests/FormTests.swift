import SwiftUI
import Testing
#if SWIFT_PACKAGE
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

    /// A `<WebForm>` draws nothing. Everything in it is a row of its own, and what is hidden has none.
    @Test(arguments: ["Form", "List", "Section", "LazyVStack"])
    func webForm(container: String) async throws {
        let rows = """
        <\(container)><WebForm action="/profile">
            <Text>0</Text>
            <TextField name="token" value="secret" hidden="true" />
            <WebForm><Text>1</Text><Text>2</Text></WebForm>
            <Text style="listRowBackground(.yellow)">3</Text>
        </WebForm></\(container)>
        """
        let vml = container == "Section" ? "<List>\(rows)</List>" : rows
        try await expectMatch(vml, size: CGSize(width: 320, height: 320)) {
            let rows = SwiftUI.Group {
                Text("0")
                Text("1")
                Text("2")
                Text("3").listRowBackground(Color.yellow)
            }
            switch container {
            case "Form": Form { rows }
            case "List": List { rows }
            case "Section": List { Section { rows } }
            default: LazyVStack { rows }
            }
        }
    }

    @Test func styleOfWebForm() async throws {
        try await expectMatch("""
        <VStack>
            <WebForm style="bold().padding(4)"><Text>A</Text><Text>B</Text></WebForm>
            <HStack><WebForm><Text>C</Text><Spacer /><Text>D</Text></WebForm></HStack>
        </VStack>
        """) {
            VStack {
                SwiftUI.Group {
                    Text("A")
                    Text("B")
                }
                .bold().padding(4)
                HStack {
                    Text("C")
                    Spacer()
                    Text("D")
                }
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
