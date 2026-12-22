import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Text fields and value inputs", .oneAtATime)
struct InputTests {
    @Test func textField() async throws {
        try await expectMatch("<TextField>Type here</TextField>") {
            TextField("Type here", text: .constant(""))
        }
        try await expectMatch(#"<TextField prompt="Prompt">Placeholder</TextField>"#) {
            TextField("Placeholder", text: .constant(""), prompt: Text("Prompt"))
        }
        try await expectMatch(#"<TextField value="Ada Lovelace">Name</TextField>"#) {
            TextField("Name", text: .constant("Ada Lovelace"))
        }
    }

    /// Only the text of a page is tidied up, never what somebody typed.
    @Test func spacesInATextField() async throws {
        try await expectMatch(#"<TextField value="  Ada   Lovelace">Name</TextField>"#) {
            TextField("Name", text: .constant("  Ada   Lovelace"))
        }
    }

    @Test func secureField() async throws {
        try await expectMatch("<SecureField>Password</SecureField>") {
            SecureField("Password", text: .constant(""))
        }
        try await expectMatch(#"<SecureField prompt="Prompt">Placeholder</SecureField>"#) {
            SecureField("Placeholder", text: .constant(""), prompt: Text("Prompt"))
        }
        #if !os(iOS)
        // An iPhone leaves passwords out of pictures of the screen.
        try await expectMatch(#"<SecureField value="secret">Password</SecureField>"#) {
            SecureField("Password", text: .constant("secret"))
        }
        #endif
    }

    @Test(arguments: [true, false])
    func toggle(isOn: Bool) async throws {
        try await expectMatch(#"<Toggle isOn="\#(isOn)">Switch</Toggle>"#) {
            Toggle("Switch", isOn: .constant(isOn))
        }
    }

    #if !os(tvOS)
    @Test func textEditor() async throws {
        try await expectMatch(#"<TextEditor value="Some notes" />"#) {
            TextEditor(text: .constant("Some notes"))
        }
        try await expectMatch(#"<TextEditor value="  Some&#10;&#10;   notes" />"#) {
            TextEditor(text: .constant("  Some\n\n   notes"))
        }
    }

    @Test func slider() async throws {
        try await expectMatch("<Slider />") {
            Slider(value: .constant(0))
        }
        try await expectMatch(#"<Slider value="25" lowerBound="0" upperBound="100" />"#) {
            Slider(value: .constant(25), in: 0...100)
        }
    }

    @Test func sliderWithLabels() async throws {
        try await expectMatch("""
        <Slider>
            <Text template="label">Label</Text>
            <Text template="minimumValueLabel">Min</Text>
            <Text template="maximumValueLabel">Max</Text>
        </Slider>
        """) {
            Slider(value: .constant(0)) {
                Text("Label")
            } minimumValueLabel: {
                Text("Min")
            } maximumValueLabel: {
                Text("Max")
            }
        }
    }

    @Test func stepper() async throws {
        try await expectMatch("<Stepper>Stepper Label</Stepper>") {
            Stepper("Stepper Label", value: .constant(0))
        }
    }

    /// At each end of its range, one of its buttons is disabled.
    @Test(arguments: [1, 5, 10])
    func stepperWithARange(value: Int) async throws {
        try await expectMatch(#"<Stepper value="\#(value)" in="1...10">Stepper Label</Stepper>"#) {
            Stepper("Stepper Label", value: .constant(value), in: 1...10)
        }
    }
    #endif
}
