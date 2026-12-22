import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Lists, sections and tables", .oneAtATime)
struct CollectionTests {
    @Test func list() async throws {
        try await expectMatch("""
        <List>
            <Text id="0">0</Text>
            <Text id="1">1</Text>
            <Text id="2">2</Text>
        </List>
        """) {
            List {
                Text("0")
                Text("1")
                Text("2")
            }
        }
    }

    @Test(arguments: [
        """
        <List>
            <Section>
                <Text template="header">Header</Text>
                <Text template="content">Content</Text>
                <Text template="footer">Footer</Text>
            </Section>
        </List>
        """,
        """
        <List>
            <Section>
                <Text template="header">Header</Text>
                <Text>Content</Text>
                <Text template="footer">Footer</Text>
            </Section>
        </List>
        """,
    ])
    func section(vml: String) async throws {
        try await expectMatch(vml, size: CGSize(width: 320, height: 320)) {
            List {
                Section {
                    Text("Content")
                } header: {
                    Text("Header")
                } footer: {
                    Text("Footer")
                }
            }
        }
    }

    @Test func rowsBetweenGroupsAndSections() async throws {
        try await expectMatch("""
        <List>
            <Text>0</Text>
            <Group>
                <Text>1</Text>
                <Text>2</Text>
            </Group>
            <Text>3</Text>
            <Section>
                <Text template="header">Header</Text>
                <Text>4</Text>
                <Text>5</Text>
            </Section>
        </List>
        """, size: CGSize(width: 320, height: 320)) {
            List {
                Text("0")
                Group {
                    Text("1")
                    Text("2")
                }
                Text("3")
                Section {
                    Text("4")
                    Text("5")
                } header: {
                    Text("Header")
                }
            }
        }
    }

    @Test func spacersInLazyStacks() async throws {
        try await expectMatch("""
        <VStack>
            <LazyVStack><Text>0</Text><Spacer minLength="30" /><Text>1</Text></LazyVStack>
            <LazyHStack><Text>0</Text><Spacer minLength="30" /><Text>1</Text></LazyHStack>
        </VStack>
        """) {
            VStack {
                LazyVStack {
                    Text("0")
                    Spacer(minLength: 30)
                    Text("1")
                }
                LazyHStack {
                    Text("0")
                    Spacer(minLength: 30)
                    Text("1")
                }
            }
        }
    }

    #if !os(tvOS)
    @Test func groupHidesSeparators() async throws {
        try await expectMatch("""
        <List>
            <Text>0</Text>
            <Group style="listRowSeparator(.hidden)">
                <Text>1</Text>
                <Text>2</Text>
            </Group>
            <Text>3</Text>
            <Text>4</Text>
        </List>
        """) {
            List {
                Text("0")
                Group {
                    Text("1")
                    Text("2")
                }
                .listRowSeparator(.hidden)
                Text("3")
                Text("4")
            }
        }
    }

    private struct Item: Identifiable {
        let id: Int
        var a: String { "A\(id)" }
        var b: String { "B\(id)" }
        var c: String { "C\(id)" }
    }

    @Test(arguments: [
        """
        <Table>
            <TableColumn title="A" />
            <TableColumn title="B" />
            <TableColumn title="C" />
            <TableRow id="1"><Text>A1</Text><Text>B1</Text><Text>C1</Text></TableRow>
            <TableRow id="2"><Text>A2</Text><Text>B2</Text><Text>C2</Text></TableRow>
            <TableRow id="3"><Text>A3</Text><Text>B3</Text><Text>C3</Text></TableRow>
        </Table>
        """,
        """
        <Table>
            <Group template="columns">
                <TableColumn>A</TableColumn>
                <TableColumn>B</TableColumn>
                <TableColumn>C</TableColumn>
            </Group>
            <Group template="rows">
                <TableRow id="1"><Text>A1</Text><Text>B1</Text><Text>C1</Text></TableRow>
                <TableRow id="2"><Text>A2</Text><Text>B2</Text><Text>C2</Text></TableRow>
                <TableRow id="3"><Text>A3</Text><Text>B3</Text><Text>C3</Text></TableRow>
            </Group>
        </Table>
        """,
    ])
    func table(vml: String) async throws {
        try await expectMatch(vml, size: CGSize(width: 600, height: 300)) {
            Table(of: Item.self) {
                TableColumn("A", value: \.a)
                TableColumn("B", value: \.b)
                TableColumn("C", value: \.c)
            } rows: {
                TableRow(Item(id: 1))
                TableRow(Item(id: 2))
                TableRow(Item(id: 3))
            }
        }
    }

    @Test func tableColumnOnTwoLines() async throws {
        try await expectMatch("""
        <Table>
            <TableColumn>
                Last
                name
            </TableColumn>
            <TableRow id="1"><Text>A1</Text></TableRow>
        </Table>
        """, size: CGSize(width: 600, height: 300)) {
            Table([Item(id: 1)]) {
                TableColumn("Last name", value: \.a)
            }
        }
    }
    #endif
}
