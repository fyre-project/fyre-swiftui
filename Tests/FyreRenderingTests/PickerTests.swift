import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Pickers", .oneAtATime)
struct PickerTests {
    // On tvOS the picker has a shadow, and a drawing gets it wrong where the screen does not. On black nobody sees it.
    @Test func picker() async throws {
        try await expectMatch("""
        <Picker selection="paperplane" style="padding(60).background(.black)">
            <Text template="label">Pick an icon</Text>
            <Group template="content">
                <Label systemImage="paperplane" tag="paperplane"><Text>paperplane</Text></Label>
                <Label systemImage="graduationcap" tag="graduationcap"><Text>graduationcap</Text></Label>
                <Label systemImage="ellipsis.bubble" tag="ellipsis.bubble"><Text>ellipsis.bubble</Text></Label>
            </Group>
        </Picker>
        """, size: CGSize(width: 1000, height: 240)) {
            Picker(selection: .constant("paperplane")) {
                ForEach(["paperplane", "graduationcap", "ellipsis.bubble"], id: \.self) { name in
                    Label(name, systemImage: name).tag(name)
                }
            } label: {
                Text("Pick an icon")
            }
            .padding(60)
            .background(.black)
        }
    }

    #if !os(tvOS)
    @Test(arguments: [("'two'", "two"), ("2", "2")])
    func optionsWithTagsInTheirStyle(tag: String, selection: String) async throws {
        try await expectMatch("""
        <VStack>
            <Picker selection="\(selection)" style="pickerStyle(.segmented)">
                <Text style="tag(1)">One</Text>
                <Text style="tag(\(tag)).padding(1)">Two</Text>
            </Picker>
            <TabView selection="\(selection)">
                <Text style="tag(1).tabItem(:label)">One<Text template="label">First</Text></Text>
                <Text style="tag(\(tag)).tabItem(:label)">Two<Text template="label">Second</Text></Text>
            </TabView>
        </VStack>
        """) {
            VStack {
                Picker(selection: .constant(2)) {
                    Text("One").tag(1)
                    Text("Two").tag(2).padding(1)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                TabView(selection: .constant(2)) {
                    Text("One").tabItem { Text("First") }.tag(1)
                    Text("Two").tabItem { Text("Second") }.tag(2)
                }
            }
        }
    }

    @Test func colorPicker() async throws {
        try await expectMatch(##"<ColorPicker selection="#3366FF">Foreground</ColorPicker>"##) {
            ColorPicker(
                "Foreground",
                selection: .constant(Color(red: 0x33 / 255, green: 0x66 / 255, blue: 0xFF / 255))
            )
        }
    }

    // In a stack, as the client shows every page. Without one, SwiftUI shortens the date on an iPhone.
    @Test func datePicker() async throws {
        let date = try Date("2026-06-01T09:30:00Z", strategy: .iso8601)
        try await expectMatch("""
        <NavigationStack>
            <DatePicker selection="2026-06-01T09:30:00Z"><Text>Pick a date</Text></DatePicker>
        </NavigationStack>
        """) {
            NavigationStack {
                DatePicker(selection: .constant(date), displayedComponents: [.date, .hourAndMinute]) {
                    Text("Pick a date")
                }
            }
        }
    }
    #endif

    #if os(iOS)
    @Test func multiDatePicker() async throws {
        let calendar = Calendar(identifier: .gregorian)
        let start = try #require(DateComponents(calendar: calendar, year: 2023, month: 1, day: 1).date)
        let end = try #require(DateComponents(calendar: calendar, year: 2023, month: 1, day: 31).date)
        try await expectMatch("""
        <MultiDatePicker start="2023-01-01" end="2023-01-31">
            <Text>Pick some dates</Text>
        </MultiDatePicker>
        """, size: CGSize(width: 390, height: 500)) {
            MultiDatePicker(selection: .constant([]), in: start..<end) {
                Text("Pick some dates")
            }
        }
    }
    #endif
}
