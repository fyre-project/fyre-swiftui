import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

/// An element with `hidden` leaves no trace, not even a gap (VML 3.4).
@MainActor
@Suite("The hidden attribute", .oneAtATime)
struct HiddenAttributeTests {
    @Test func stack() async throws {
        try await expectMatch("""
        <VStack spacing="20">
            <Text>Above</Text>
            <Text hidden="" style="padding(40).background(.red)">Hidden</Text>
            <HStack hidden="true"><Text>Hidden</Text></HStack>
            <Text hidden="false">Below</Text>
        </VStack>
        """) {
            VStack(spacing: 20) {
                Text("Above")
                Text("Below")
            }
        }
    }

    @Test func grid() async throws {
        try await expectMatch("""
        <Grid>
            <GridRow><Text>1</Text><Text hidden="">Hidden</Text><Text>2</Text></GridRow>
            <GridRow hidden=""><Text>Hidden</Text></GridRow>
            <GridRow><Text>3</Text><Text>4</Text></GridRow>
        </Grid>
        """) {
            Grid {
                GridRow {
                    Text("1")
                    Text("2")
                }
                GridRow {
                    Text("3")
                    Text("4")
                }
            }
        }
    }

    @Test func partOfText() async throws {
        try await expectMatch("""
        <VStack>
            <Text>One<Text hidden=""> hidden</Text> two</Text>
            <Text><Link destination="/more">More<Text hidden=""> hidden</Text></Link></Text>
        </VStack>
        """) {
            VStack {
                Text("One two")
                Text("[More](https://fyre.local/more)")
            }
        }
    }

    @Test func listRowsAndSections() async throws {
        try await expectMatch("""
        <List>
            <Text>1</Text>
            <Text hidden="">Hidden</Text>
            <Group><Text hidden="">Hidden</Text><Text>2</Text></Group>
            <Section hidden=""><Text template="header">Hidden</Text><Text>Hidden</Text></Section>
            <Section>
                <Text template="header">Header</Text>
                <Text template="footer" hidden="">Hidden</Text>
                <Text hidden="">Hidden</Text>
                <Text>3</Text>
            </Section>
        </List>
        """, size: CGSize(width: 320, height: 320)) {
            List {
                Text("1")
                Group { Text("2") }
                Section {
                    Text("3")
                } header: {
                    Text("Header")
                }
            }
        }
    }

    @Test func pickerOptions() async throws {
        // On tvOS the picker has a shadow, and a drawing gets it wrong where the screen does not. On black nobody sees it,
        // if there is enough room around the picker.
        #if os(tvOS)
        let background = (name: "black", color: Color.black)
        #else
        let background = (name: "clear", color: Color.clear)
        #endif
        try await expectMatch("""
        <Picker selection="b" style="pickerStyle(.inline).padding(60).background(.\(background.name))">
            <Text template="label">Size</Text>
            <Text tag="a" hidden="">Hidden</Text>
            <Text tag="b">Medium</Text>
            <Text tag="c">Large</Text>
            <Section hidden=""><Text tag="d">Hidden</Text></Section>
        </Picker>
        """, size: CGSize(width: 1000, height: 240)) {
            Picker(selection: .constant("b")) {
                Text("Medium").tag("b")
                Text("Large").tag("c")
            } label: {
                Text("Size")
            }
            .pickerStyle(.inline)
            .padding(60)
            .background(background.color)
        }
    }

    #if !os(tvOS)
    @Test func labelInTemplate() async throws {
        try await expectMatch("""
        <GroupBox>
            <Text template="label" hidden="">Hidden</Text>
            <Text>Content</Text>
        </GroupBox>
        """) {
            GroupBox { Text("Content") }
        }
    }
    #endif

    #if os(macOS)
    @Test func tabs() async throws {
        try await expectMatch("""
        <TabView>
            <Tab title="Hidden" value="a" hidden=""><Text>Hidden</Text></Tab>
            <Tab title="One" value="b"><Text>First</Text></Tab>
            <Tab title="Two" value="c"><Text>Second</Text></Tab>
            <TabSection title="Hidden" hidden=""><Tab title="Hidden" value="d"><Text>Hidden</Text></Tab></TabSection>
        </TabView>
        """) {
            TabView(selection: .constant("b")) {
                Tab(value: "b") { Text("First") } label: { Text("One") }
                Tab(value: "c") { Text("Second") } label: { Text("Two") }
            }
        }
    }

    @Test("Every cell stays in its column")
    func table() async throws {
        struct Row: Identifiable {
            let id: String
            let size: String
        }
        try await expectMatch("""
        <Table>
            <TableColumn title="Name" />
            <TableColumn title="Hidden" hidden="" />
            <TableColumn title="Size" />
            <TableRow><Text>One</Text><Text>Hidden</Text><Text>1 MB</Text></TableRow>
            <TableRow hidden=""><Text>Hidden</Text><Text>Hidden</Text><Text>Hidden</Text></TableRow>
            <TableRow><Text hidden="">Hidden</Text><Text>Hidden</Text><Text>2 MB</Text></TableRow>
        </Table>
        """) {
            Table([Row(id: "One", size: "1 MB"), Row(id: "", size: "2 MB")]) {
                TableColumn("Name") { Text($0.id) }
                TableColumn("Size") { Text($0.size) }
            }
        }
    }
    #endif
}
