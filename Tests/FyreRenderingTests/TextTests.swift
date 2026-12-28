import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Text and labels", .oneAtATime)
struct TextTests {
    @Test func text() async throws {
        try await expectMatch("<Text>Hello, world!</Text>") {
            Text("Hello, world!")
        }
    }

    /// The line breaks and spaces around a text are there to make the markup readable.
    @Test func textOnALineOfItsOwn() async throws {
        try await expectMatch("""
        <Text>
            Hello, world!
        </Text>
        """) {
            Text("Hello, world!")
        }
        try await expectMatch("""
        <Button>
            Save
        </Button>
        """) {
            Button("Save") {}
        }
    }

    /// The ones in the middle of a text become one space.
    @Test(arguments: ["Text", "VStack"])
    func textOnTwoLines(tag: String) async throws {
        try await expectMatch("""
        <\(tag)>
            Hello,
            world!
        </\(tag)>
        """) {
            Text("Hello, world!")
        }
    }

    /// `&#160;` is how a page asks for a space that has to stay.
    @Test(arguments: ["Text", "VStack"])
    func nonBreakingSpaces(tag: String) async throws {
        try await expectMatch("<\(tag)>10&#160;&#160;km</\(tag)>") {
            Text("10\u{A0}\u{A0}km")
        }
    }

    @Test func nonBreakingSpaceAlone() async throws {
        try await expectMatch("<HStack><Text>A</Text>&#160;<Text>B</Text></HStack>") {
            HStack {
                Text("A")
                Text("\u{A0}")
                Text("B")
            }
        }
    }

    @Test func textInsideText() async throws {
        try await expectMatch("""
        <Text>
            <Image systemName="person.crop.circle.fill" />
            <Text verbatim=" " />
            <Text style="bold()">John Doe</Text>
            <Text verbatim=" is " />
            <Text style="italic().foregroundStyle(.red)">here</Text>
        </Text>
        """) {
            Text("\(Image(systemName: "person.crop.circle.fill")) \(Text("John Doe").bold()) is \(Text("here").italic().foregroundStyle(.red))")
        }
    }

    @Test func markdown() async throws {
        try await expectMatch(#"<Text markdown="*Hello, world!* This is [a link](https://apple.com)" />"#) {
            Text("*Hello, world!* This is [a link](https://apple.com)")
        }
    }

    /// A "timer" looks different every second, so it cannot be compared.
    @Test(arguments: [
        ("time", Text.DateStyle.time), ("date", .date), ("relative", .relative), ("offset", .offset),
    ])
    func date(name: String, style: Text.DateStyle) async throws {
        // Years ago, so "relative" and "offset" do not change while the test runs.
        let date = Date(timeIntervalSince1970: 1_673_931_600)
        try await expectMatch(#"<Text date="\#(date.formatted(.iso8601))" dateStyle="\#(name)" />"#) {
            Text(date, style: style)
        }
    }

    @Test func textVariant() async throws {
        let date = Date(timeIntervalSince1970: 1_673_931_600)
        let style = "textVariant(.sizeDependent).frame(width: 90).lineLimit(1)"
        try await expectMatch(#"<Text date="\#(date.formatted(.iso8601))" style="\#(style)" />"#) {
            // A page is always in a stack. Outside of one, visionOS 27.3 draws a shorter variant in another color than all other text.
            NavigationStack { Text(date, style: .date).textVariant(.sizeDependent).frame(width: 90).lineLimit(1) }
        }
    }

    @Test func formats() async throws {
        let date = Date(timeIntervalSince1970: 1_673_931_600)
        try await expectMatch(#"<Text format="dateTime" value="\#(date.formatted(.iso8601))" />"#) {
            Text(date, format: .dateTime)
        }
        try await expectMatch(#"<Text format="iso8601" value="\#(date.formatted(.iso8601))" />"#) {
            Text(date, format: .iso8601)
        }
        try await expectMatch(#"<Text format="url">apple.com</Text>"#) {
            Text(URL(string: "apple.com")!, format: .url)
        }
        try await expectMatch(#"<Text format="number" value="0.42" />"#) {
            Text(0.42, format: .number)
        }
        try await expectMatch(#"<Text format="percent" value="0.42" />"#) {
            Text(0.42, format: .percent)
        }
        try await expectMatch(#"<Text format="currency" currencyCode="mxn" value="42" />"#) {
            Text(42, format: .currency(code: "mxn"))
        }
        let name = try PersonNameComponents("John Doe", strategy: .name)
        try await expectMatch(#"<Text format="name" nameStyle="short">John Doe</Text>"#) {
            Text(name, format: .name(style: .short))
        }
    }

    @Test(arguments: [
        #"<Label systemImage="bolt.fill">Lightning</Label>"#,
        """
        <Label>
            <Image template="icon" systemName="bolt.fill" />
            <Text template="title">Lightning</Text>
        </Label>
        """,
    ])
    func label(vml: String) async throws {
        try await expectMatch(vml) {
            Label("Lightning", systemImage: "bolt.fill")
        }
    }

    /// These numbers are for VoiceOver. Whatever they are, they change nothing on the screen.
    @Test(arguments: ["1e300", "-1e300", "infinity", "nan"])
    func numbersInARIAAttributes(number: String) async throws {
        try await expectMatch("""
        <VStack>
            <Text aria-valuenow="\(number)" aria-valuemin="0" aria-valuemax="100">Now</Text>
            <Text aria-valuenow="50" aria-valuemin="\(number)" aria-valuemax="100">Min</Text>
            <Text aria-valuenow="50" aria-valuemin="0" aria-valuemax="\(number)">Max</Text>
            <Text role="heading" aria-level="\(number)">Level</Text>
        </VStack>
        """) {
            VStack {
                Text("Now")
                Text("Min")
                Text("Max")
                Text("Level")
            }
        }
    }
}
