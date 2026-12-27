import SwiftUI
import Testing
import FyreSwiftUI
#if SWIFT_PACKAGE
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

    @Test("A list has no row for an <EmptyView>, and a form and a section have none")
    func emptyViews() async throws {
        try await expectMatch("""
        <List>
            <Text>1</Text>
            <EmptyView />
            <Section><Text template="header">Header</Text><EmptyView /><Text>2</Text></Section>
        </List>
        """) {
            List {
                Text("1")
                EmptyView()
                Section {
                    EmptyView()
                    Text("2")
                } header: {
                    Text("Header")
                }
            }
        }
        try await expectMatch("<Form><EmptyView /><Text>1</Text><EmptyView /><Text>2</Text></Form>") {
            Form { EmptyView(); Text("1"); EmptyView(); Text("2") }
        }
    }

    #if os(macOS)
    @Test("A tab view has no tab for an <EmptyView>")
    func emptyTab() async throws {
        try await expectMatch("<TabView><EmptyView /><Text>First</Text><Text>Second</Text></TabView>") {
            TabView(selection: .constant(1)) {
                EmptyView()
                Text("First").tag(1)
                Text("Second").tag(2)
            }
        }
    }

    /// A cell of a table is in the column of its place, so an empty one keeps that place.
    @Test func emptyCell() async throws {
        struct Row: Identifiable {
            let id = 0
        }
        try await expectMatch("""
        <Table>
            <TableColumn title="First" />
            <TableColumn title="Second" />
            <TableRow><EmptyView /><Text>2</Text></TableRow>
        </Table>
        """) {
            Table([Row()]) {
                TableColumn("First") { _ in EmptyView() }
                TableColumn("Second") { _ in Text("2") }
            }
        }
    }
    #endif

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

    /// A lazy stack guesses its width, and rounds it. With some sizes of text, it is another whole number in a `NavigationStack`, which the
    /// client has around each page. So SwiftUI needs one, too.
    @Test(arguments: [DynamicTypeSize.large, .medium])
    func stylesForTheContainerInLazyStacks(typeSize: DynamicTypeSize) async throws {
        try await expectMatch("""
        <VStack style="dynamicTypeSize(.\(typeSize))">
            <LazyHStack><Text>0</Text><Divider /><Text>1</Text></LazyHStack>
            <LazyVStack spacing="-20">
                <Color name="red" style="frame(height: 40).zIndex(5).padding(8)" />
                <Color name="blue" style="frame(height: 40)" />
            </LazyVStack>
        </VStack>
        """) {
            NavigationStack {
                VStack {
                    LazyHStack {
                        Text("0")
                        Divider()
                        Text("1")
                    }
                    LazyVStack(spacing: -20) {
                        Color.red.frame(height: 40).zIndex(5).padding(8)
                        Color.blue.frame(height: 40)
                    }
                }
                .dynamicTypeSize(typeSize)
                #if !os(macOS)
                .toolbarVisibility(.hidden, for: .navigationBar)
                #endif
            }
        }
    }

    @Test func rowBackgroundAndInsets() async throws {
        try await expectMatch("""
        <List>
            <Text style="listRowBackground(.yellow)">0</Text>
            <Text style="padding(4); listRowBackground(:back)">1<Color name="green" template="back" /></Text>
            <Text style="listRowInsets(EdgeInsets(top: 20, leading: 60, bottom: 5, trailing: 0))">2</Text>
            <HStack style="listRowBackground(.orange).padding(4)"><Text>3</Text></HStack>
            <Group style="listRowBackground(.red).listRowInsets(EdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 0))">
                <Text>4</Text>
                <Text style="listRowBackground(.blue)">5</Text>
                <Group><Text style="listRowBackground(nil)">6</Text><Text>7</Text></Group>
            </Group>
        </List>
        """, size: CGSize(width: 320, height: 400)) {
            List {
                Text("0").listRowBackground(Color.yellow)
                Text("1").padding(4).listRowBackground(Color.green)
                Text("2").listRowInsets(EdgeInsets(top: 20, leading: 60, bottom: 5, trailing: 0))
                HStack { Text("3") }.listRowBackground(Color.orange).padding(4)
                Group {
                    Text("4")
                    Text("5").listRowBackground(Color.blue)
                    Group {
                        Text("6").listRowBackground(nil as Color?)
                        Text("7")
                    }
                }
                .listRowBackground(Color.red)
                .listRowInsets(EdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 0))
            }
        }
    }

    /// A `<List>` builds its rows in another way when it is long.
    private nonisolated static let rowsBehind = [0, 500]

    private func texts(_ count: Int) -> String {
        String(repeating: "<Text>Text</Text>", count: count)
    }

    @Test(arguments: rowsBehind)
    func rowStylesInSwiftCode(rowsBehind: Int) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Red") { _ in Text("Red").listRowBackground(Color.red) }
        registry.registerView("Blue") { _ in BlueRow() }
        registry.registerView("Inset") { _ in
            Text("Inset").listRowInsets(EdgeInsets(top: 20, leading: 60, bottom: 5, trailing: 0))
        }
        registry.registerView("Plain") { _ in Text("Plain").listRowBackground(nil as Color?) }
        registry.registerView("Tinted") { _ in Label("Tinted", systemImage: "star").listItemTint(.red) }
        try await expectMatch("""
        <List>
            <Red />
            <Text>Text</Text>
            <Red style="listRowBackground(.green)" />
            <Group style="listRowBackground(.orange)"><Blue /><Inset /><Plain /></Group>
            <Section><Inset /></Section>
            <Tinted />
            \(texts(rowsBehind))
        </List>
        """, registry: registry, size: CGSize(width: 320, height: 400)) {
            List {
                Text("Red").listRowBackground(Color.red)
                Text("Text")
                Text("Red").listRowBackground(Color.red).listRowBackground(Color.green)
                Group {
                    BlueRow()
                    Text("Inset").listRowInsets(EdgeInsets(top: 20, leading: 60, bottom: 5, trailing: 0))
                    Text("Plain").listRowBackground(nil as Color?)
                }
                .listRowBackground(Color.orange)
                Section {
                    Text("Inset").listRowInsets(EdgeInsets(top: 20, leading: 60, bottom: 5, trailing: 0))
                }
                Label("Tinted", systemImage: "star").listItemTint(.red)
                ForEach(0..<rowsBehind, id: \.self) { _ in Text("Text") }
            }
        }
    }

    @Test(arguments: rowsBehind)
    func rowInsetsOfOneEdgeInSwiftCode(rowsBehind: Int) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Leading") { _ in Text("Leading").listRowInsets(.leading, 60) }
        registry.registerView("Both") { _ in
            Text("Both").listRowInsets(EdgeInsets(top: 20, leading: 5, bottom: 5, trailing: 0)).listRowInsets(.leading, 60)
        }
        try await expectMatch("""
        <List><Leading /><Both /><Text>Text</Text>\(texts(rowsBehind))</List>
        """, registry: registry) {
            List {
                Text("Leading").listRowInsets(.leading, 60)
                Text("Both").listRowInsets(EdgeInsets(top: 20, leading: 5, bottom: 5, trailing: 0)).listRowInsets(.leading, 60)
                Text("Text")
                ForEach(0..<rowsBehind, id: \.self) { _ in Text("Text") }
            }
        }
    }

    #if !os(tvOS)
    @Test(arguments: rowsBehind)
    func rowSeparatorsAndBadgesInSwiftCode(rowsBehind: Int) async throws {
        let registry = FyreElementRegistry.standard()
        registry.registerView("Hidden") { _ in Text("Hidden").listRowSeparator(.hidden) }
        registry.registerView("Tint") { _ in Text("Tint").listRowSeparatorTint(.red) }
        registry.registerView("Both") { _ in
            Text("Both").listRowSeparator(.hidden, edges: .bottom).listRowSeparatorTint(.blue, edges: .top)
        }
        registry.registerView("Badge") { _ in Text("Badge").badge(4) }
        try await expectMatch("""
        <List><Text>0</Text><Hidden /><Text>1</Text><Tint /><Both /><Badge /><Text>2</Text>\(texts(rowsBehind))</List>
        """, registry: registry) {
            List {
                Text("0")
                Text("Hidden").listRowSeparator(.hidden)
                Text("1")
                Text("Tint").listRowSeparatorTint(.red)
                Text("Both").listRowSeparator(.hidden, edges: .bottom).listRowSeparatorTint(.blue, edges: .top)
                Text("Badge").badge(4)
                Text("2")
                ForEach(0..<rowsBehind, id: \.self) { _ in Text("Text") }
            }
        }
    }

    @Test func rowSeparatorsAndBadges() async throws {
        try await expectMatch("""
        <List>
            <Text>0</Text>
            <Text style="listRowSeparator(.hidden)">1</Text>
            <Text style="listRowSeparatorTint(.red)">2</Text>
            <Text style="listRowSeparator(.hidden, edges: .bottom).listRowSeparatorTint(.blue)">3</Text>
            <Text style="badge(4)">4</Text>
            <Text>5</Text>
        </List>
        """) {
            List {
                Text("0")
                Text("1").listRowSeparator(.hidden)
                Text("2").listRowSeparatorTint(.red)
                Text("3").listRowSeparator(.hidden, edges: .bottom).listRowSeparatorTint(.blue)
                Text("4").badge(4)
                Text("5")
            }
        }
    }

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

    @Test("The style of a table column aligns it")
    func tableColumnAlignment() async throws {
        // A narrow table shows only its first column, so that one is not leading.
        try await expectMatch("""
        <Table>
            <TableColumn title="Trailing" style="alignment(.trailing)" />
            <TableColumn title="Center" style="alignment(.center)" />
            <TableColumn title="Leading" style="alignment(.leading)" />
            <TableColumn title="Numeric" style="alignment(.numeric)" />
            <TableRow id="1"><Text>1</Text><Text>2</Text><Text>3</Text><Text>4</Text></TableRow>
        </Table>
        """, size: CGSize(width: 600, height: 300)) {
            Table([Item(id: 1)]) {
                TableColumn("Trailing") { _ in Text("1") }.alignment(.trailing)
                TableColumn("Center") { _ in Text("2") }.alignment(.center)
                TableColumn("Leading") { _ in Text("3") }.alignment(.leading)
                TableColumn("Numeric") { _ in Text("4") }.alignment(.numeric)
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

private struct BlueRow: View {
    var body: some View {
        HStack { Text("Blue") }.modifier(BlueBackground())
    }
}

private struct BlueBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.listRowBackground(Color.blue)
    }
}
