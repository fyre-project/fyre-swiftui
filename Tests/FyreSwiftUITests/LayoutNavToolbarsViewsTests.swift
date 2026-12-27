import Foundation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Layout, Navigation & Toolbars Views Tests", .oneAtATime)
@MainActor
struct LayoutNavToolbarsViewsTests {

    // MARK: - 1. The Columns of a Grid

    @Test("The columns of a grid are JSON with the names of SwiftUI", arguments: [
        (nil, ["flexible 10.0 inf nil nil"]),
        // As in SwiftUI, a grid without columns shows nothing.
        ("[]", []),
        (#"[{"size": "flexible"}, {"size": {"fixed": 80}}]"#, ["flexible 10.0 inf nil nil", "fixed 80.0 nil nil"]),
        (#"[{"size": {"flexible": {}}}, {"size": {"flexible": {"minimum": 50, "maximum": 150}}}]"#, ["flexible 10.0 inf nil nil", "flexible 50.0 150.0 nil nil"]),
        (#"[{"size": {"adaptive": {"minimum": 80}}}, {"size": {"adaptive": {"minimum": 60, "maximum": 200}}}]"#, ["adaptive 80.0 inf nil nil", "adaptive 60.0 200.0 nil nil"]),
        (#"[{"size": "flexible", "spacing": 12, "alignment": "topLeading"}]"#, ["flexible 10.0 inf 12.0 topLeading"]),
        // SwiftUI would never end with columns of no width.
        (#"[{"size": {"adaptive": {"minimum": 0.0001}}}, {"size": {"adaptive": {"minimum": 0}}}]"#, ["adaptive 1.0 inf nil nil", "adaptive 1.0 inf nil nil"]),
        (#"[{"size": {"adaptive": {"minimum": 80, "maximum": 20}}}]"#, ["adaptive 80.0 80.0 nil nil"]),
        (#"[{"size": {"adaptive": {"minimum": 999999999}}}]"#, ["adaptive \(CGFloat.largestLength) inf nil nil"]),
    ] as [(String?, [String])])
    func columns(text: String?, expected: [String]) async {
        var items: [GridItem] = []
        let events = await captureDiagnostics { items = Self.columns(text) }
        #expect(items.map(Self.describe) == expected)
        #expect(events.isEmpty, "\(events)")
    }

    @Test("Columns that are no such JSON are ignored, and the author reads what counts", arguments: [
        "flexible, flexible", "adaptive(120)", "adaptive(minimum: 120)", "fixed(80)", "flexible", ".flexible()", "[.flexible()]", "80", "[80]", "[",
        #"{"size": "flexible"}"#, "[{}]", #"[{"size": "wide"}]"#, #"[{"size": {"fixed": -1}}]"#, #"[{"size": {"fixed": true}}]"#,
        #"[{"size": {"fixed": "80"}}]"#, #"[{"size": {"fixed": 1e999}}]"#, #"[{"size": {"adaptive": {}}}]"#, #"[{"size": {"adaptive": {"minimum": -12}}}]"#,
        #"[{"size": {"flexible": {"minimum": 40, "maximum": true}}}]"#, #"[{"size": "flexible", "spacing": -20}]"#,
        #"[{"size": "flexible", "alignment": ".leading"}]"#, #"[{"size": "flexible"}, {"size": "wide"}]"#,
    ])
    func wrongColumns(text: String) async {
        var items: [GridItem] = []
        let events = await captureDiagnostics { items = Self.columns(text) }
        #expect(items.map(Self.describe) == ["flexible 10.0 inf nil nil"])
        #expect(events.map(\.code) == ["FYRE-ATTR-001"])
        #expect(events.first?.message.contains(#"JSON such as [{"size": {"adaptive": {"minimum": 80}}}]"#) == true, "\(events)")
    }

    private static func columns(_ text: String?) -> [GridItem] {
        FyreNode(id: 101, kind: .element, tagName: "LazyVGrid", attributes: text.map { ["columns": $0] } ?? [:]).gridItems(for: "columns", session: nil)
    }

    private static func describe(_ item: GridItem) -> String {
        let size = switch item.size {
        case .fixed(let length): "fixed \(length)"
        case .flexible(let minimum, let maximum): "flexible \(minimum) \(maximum)"
        case .adaptive(let minimum, let maximum): "adaptive \(minimum) \(maximum)"
        @unknown default: "?"
        }
        let alignment = item.alignment.map { $0 == .topLeading ? "topLeading" : "\($0)" }
        return "\(size) \(item.spacing.map { "\($0)" } ?? "nil") \(alignment ?? "nil")"
    }

    // MARK: - 2. Toolbars Subsystem & ToolbarModifier

    @Test("ToolbarItemPlacementParseStrategy normalizes tokens and handles cross-platform placements")
    func toolbarItemPlacementParseStrategy() throws {
        let strategy = ToolbarItemPlacementParseStrategy()

        _ = try strategy.parse("  automatic  ")
        _ = try strategy.parse("primaryAction")
        _ = try strategy.parse("confirmationAction")
        _ = try strategy.parse("cancellationAction")
        _ = try strategy.parse("destructiveAction")

        #if !os(watchOS)
        _ = try strategy.parse("principal")
        _ = try strategy.parse("navigation")
        _ = try strategy.parse("status")
        #endif

        #if !os(tvOS) && !os(watchOS)
        _ = try strategy.parse("secondaryAction")
        #endif

        #if os(iOS) || os(macOS)
        _ = try strategy.parse(" keyboard ")
        #endif

        #if !os(macOS)
        _ = try strategy.parse("topBarLeading")
        _ = try strategy.parse("topBarTrailing")
        _ = try strategy.parse("bottomBar")
        _ = try strategy.parse("navigationBarLeading")
        _ = try strategy.parse("navigationBarTrailing")
        #endif

        #if os(visionOS)
        _ = try strategy.parse("bottomOrnament")
        #endif

        #expect(throws: (any Error).self) {
            _ = try strategy.parse("nonExistentPlacement")
        }
    }

    @Test("ToolbarModifier wires FyreToolbarContent, unwraps Group, and CustomizableToolbarItem diagnoses missing id")
    func toolbarModifierAndContentWiring() async throws {
        let parsedStandard = ModifierParser.parseStatic("toolbar(content: actions)")
        #expect(parsedStandard.issues.isEmpty)
        #expect(parsedStandard.modifiers.count == 1)

        let parsedCustom = ModifierParser.parseStatic(#"toolbar(id: "main-toolbar", content: actions)"#)
        #expect(parsedCustom.issues.isEmpty)
        #expect(parsedCustom.modifiers.count == 1)

        // Verify FyreToolbarContent resolves <ToolbarItem>, <ToolbarItemGroup>, <ToolbarTitleMenu>,
        // unwraps transparent <Group>, and filters comments / whitespace text nodes.
        let item1 = FyreNode(
            id: 201,
            kind: .element,
            tagName: "ToolbarItem",
            attributes: ["placement": "primaryAction"],
            children: [FyreNode(id: 202, kind: .element, tagName: "Text", children: [FyreNode(id: 203, kind: .text, textValue: "Save")])]
        )
        let groupItem = FyreNode(
            id: 204,
            kind: .element,
            tagName: "ToolbarItemGroup",
            attributes: ["placement": "automatic"],
            children: [FyreNode(id: 205, kind: .element, tagName: "Text", children: [FyreNode(id: 206, kind: .text, textValue: "A")])]
        )
        let titleMenu = FyreNode(
            id: 207,
            kind: .element,
            tagName: "ToolbarTitleMenu",
            children: [FyreNode(id: 208, kind: .element, tagName: "Text", children: [FyreNode(id: 209, kind: .text, textValue: "Rename")])]
        )
        let wrapperGroup = FyreNode(
            id: 210,
            kind: .element,
            tagName: "Group",
            attributes: ["template": "actions"],
            children: [
                FyreNode(id: 211, kind: .comment, textValue: "ignored comment"),
                FyreNode(id: 212, kind: .text, textValue: "   \n  "),
                item1,
                groupItem,
                titleMenu,
            ]
        )
        let hostNode = FyreNode(
            id: 200,
            kind: .element,
            tagName: "VStack",
            attributes: ["style": "toolbar(content: actions)"],
            children: [wrapperGroup]
        )

        let resolved = FyreToolbarContent.resolveToolbarItems(reference: "actions", node: hostNode, session: nil)
        #expect(resolved.map(\.tagName) == ["ToolbarItem", "ToolbarItemGroup", "ToolbarTitleMenu"])

        // SwiftUI fills a menu without content with commands of the app. A test has none, so this looks for the kind of the menu.
        let emptyMenu = FyreNode(id: 213, kind: .element, tagName: "ToolbarTitleMenu")
        #expect("\(ToolbarTitleMenu(node: emptyMenu).body)".contains(".trueContent("))
        #expect("\(ToolbarTitleMenu(node: titleMenu).body)".contains(".falseContent("))

        // CustomizableToolbarItem missing explicit id emits FYRE-ATTR-001 diagnostic.
        let missingIDItem = FyreNode(id: 220, kind: .element, tagName: "ToolbarItem")
        var fallbackID = ""
        let events = await captureDiagnostics {
            fallbackID = CustomizableToolbarItem.resolvedItemID(for: missingIDItem, session: nil)
        }
        #expect(fallbackID == "toolbar-item-220")
        #expect(events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("id") })

        // Explicit id produces no diagnostic.
        let explicitIDItem = FyreNode(id: 221, kind: .element, tagName: "ToolbarItem", attributes: ["id": "save-btn"])
        var stableID = ""
        let cleanEvents = await captureDiagnostics {
            stableID = CustomizableToolbarItem.resolvedItemID(for: explicitIDItem, session: nil)
        }
        #expect(stableID == "save-btn")
        let explicitItemEvents = cleanEvents.filter { $0.nodeSummary == FyreDiagnostics.describe(explicitIDItem) }
        #expect(explicitItemEvents.isEmpty)
    }

    // MARK: - 3. LabeledContent Formatting Without Double Style

    @Test("LabeledContent formats value directly without echoing label children or instantiating TextView")
    func labeledContentFormattedWithoutDoubleStyle() async throws {
        // Number format
        let numberNode = FyreNode(
            id: 301,
            kind: .element,
            tagName: "LabeledContent",
            attributes: ["value": "42.5", "format": "number", "style": "padding(12)"],
            children: [FyreNode(id: 302, kind: .element, tagName: "Text", children: [FyreNode(id: 303, kind: .text, textValue: "Score")])]
        )
        #expect(LabeledContent.resolveFormattedValue(for: numberNode) == .number(42.5))

        // Currency format
        let currencyNode = FyreNode(
            id: 304,
            kind: .element,
            tagName: "LabeledContent",
            attributes: ["value": "19.99", "format": "currency", "currencyCode": "USD"],
            children: [FyreNode(id: 305, kind: .element, tagName: "Text", children: [FyreNode(id: 306, kind: .text, textValue: "Price")])]
        )
        #expect(LabeledContent.resolveFormattedValue(for: currencyNode) == .currency(19.99, code: "USD"))

        // Percent format
        let percentNode = FyreNode(
            id: 307,
            kind: .element,
            tagName: "LabeledContent",
            attributes: ["value": "0.75", "format": "percent"]
        )
        #expect(LabeledContent.resolveFormattedValue(for: percentNode) == .percent(0.75))

        // URL format
        let urlNode = FyreNode(
            id: 308,
            kind: .element,
            tagName: "LabeledContent",
            attributes: ["value": "https://example.com", "format": "url"]
        )
        #expect(LabeledContent.resolveFormattedValue(for: urlNode) == .url(URL(string: "https://example.com")!))

        // Missing value attribute must NOT echo child label text as the value.
        let missingValueNode = FyreNode(
            id: 309,
            kind: .element,
            tagName: "LabeledContent",
            attributes: ["format": "number"],
            children: [FyreNode(id: 310, kind: .element, tagName: "Text", children: [FyreNode(id: 311, kind: .text, textValue: "Label Only")])]
        )
        #expect(LabeledContent.resolveFormattedValue(for: missingValueNode) == .empty)

        // The label and the formatted value show, with the style applied once.
        let registry = FyreElementRegistry.standard()
        let engine = FyreEngine(host: LocalVMLMockHost(), registry: registry)
        let page = NodeView(node: numberNode)
            .environment(engine)
            .environment(engine.modifierParser)
            .environment(\.fyreContext, FyreRenderContext(session: nil, engine: engine))
        await expectMatch(page, size: CGSize(width: 240, height: 60)) {
            SwiftUI.LabeledContent {
                SwiftUI.Text(42.5, format: .number)
            } label: {
                SwiftUI.Text("Score")
            }
            .padding(12)
        }
    }

    // MARK: - 4. List & Table Selection Clearing, Strict JSON, Row Deduplication & Comments

    @Test("A list knows from its attributes whether the user can select several rows")
    func severalRowsOfList() {
        // Explicit selectionMode="single" / allowsMultipleSelection="false" prevents multi-select flip.
        let explicitSingle = FyreNode(
            id: 401,
            kind: .element,
            tagName: "List",
            attributes: ["selectionMode": "single", "selection": #"["a","b"]"#],
            controlState: .selection(values: ["a", "b"])
        )
        #expect(List.resolvedAllowsMultipleSelection(for: explicitSingle, latchedMultiSelect: false) == false)

        // Transient values.count > 1 does NOT flip allowsMultipleSelection when not latched or explicit.
        let transientMulti = FyreNode(
            id: 402,
            kind: .element,
            tagName: "List",
            attributes: ["selection": "row1"],
            controlState: .selection(values: ["row1", "row2"])
        )
        #expect(List.resolvedAllowsMultipleSelection(for: transientMulti, latchedMultiSelect: false) == false)

        // Text in brackets that is no list is one row.
        for (selection, isList) in [("[draft]", false), (#"["row1", "row2"]"#, true), (" []", true), ("[1]", false)] {
            let list = FyreNode(id: 403, kind: .element, tagName: "List", attributes: ["selection": selection])
            #expect(List.resolvedAllowsMultipleSelection(for: list, latchedMultiSelect: false) == isList, "\(selection)")
        }

        // `multiple` means the same for every control.
        let multiple = FyreNode(id: 404, kind: .element, tagName: "List", attributes: ["multiple": "true"])
        #expect(List.usesSelection(multiple) && List.resolvedAllowsMultipleSelection(for: multiple, latchedMultiSelect: false))
    }

    #if !os(tvOS)
    @Test("Table deduplicates row IDs, handles empty id, unwraps nested Groups, and excludes comments from cells")
    func tableRowDeduplicationGroupUnwrappingAndComments() async {
        let row1 = FyreNode(
            id: 501,
            kind: .element,
            tagName: "TableRow",
            attributes: ["id": "dup"],
            children: [
                FyreNode(id: 510, kind: .comment, textValue: "leading comment"),
                FyreNode(id: 511, kind: .text, textValue: "   \n "),
                FyreNode(id: 512, kind: .element, tagName: "Text", children: [FyreNode(id: 513, kind: .text, textValue: "Cell A")]),
                FyreNode(id: 514, kind: .comment, textValue: "middle comment"),
                FyreNode(id: 515, kind: .element, tagName: "Text", children: [FyreNode(id: 516, kind: .text, textValue: "Cell B")]),
            ]
        )
        let row2 = FyreNode(
            id: 502,
            kind: .element,
            tagName: "TableRow",
            attributes: ["id": "dup"],
            children: [
                FyreNode(id: 517, kind: .element, tagName: "Text", children: [FyreNode(id: 518, kind: .text, textValue: "Cell C")]),
            ]
        )
        let rowEmptyID = FyreNode(
            id: 503,
            kind: .element,
            tagName: "TableRow",
            attributes: ["id": ""],
            children: []
        )
        let innerGroup = FyreNode(id: 504, kind: .element, tagName: "Group", children: [row2, rowEmptyID])
        let outerGroup = FyreNode(id: 505, kind: .element, tagName: "Group", children: [row1, innerGroup])

        let col1 = FyreNode(id: 506, kind: .element, tagName: "TableColumn", attributes: ["title": "Col 1"])
        let col2 = FyreNode(id: 507, kind: .element, tagName: "TableColumn", attributes: ["title": "Col 2"])
        let colGroup = FyreNode(id: 508, kind: .element, tagName: "Group", children: [col1, col2])

        let tableNode = FyreNode(
            id: 500,
            kind: .element,
            tagName: "Table",
            children: [colGroup, outerGroup]
        )

        var builtRows: [FyreTableRowItem] = []
        let events = await captureDiagnostics {
            builtRows = Table.buildRows(from: tableNode, session: nil)
        }

        // Columns unwrapped from nested Group.
        let resolvedColumns = Table.resolveColumnNodes(in: tableNode)
        #expect(resolvedColumns.count == 2)

        // Rows unwrapped, duplicate IDs suffixed with "#<node.id>", empty id treated as absent.
        #expect(builtRows.map(\.id) == ["dup", "dup#502", "\u{0}503"])
        #expect(events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("have the same name") })

        // Comment and whitespace-only text nodes are excluded from precomputed row cells.
        #expect(builtRows[0].cells.count == 2)
        #expect(builtRows[0].cells[0].id == 512)
        #expect(builtRows[0].cells[1].id == 515)
    }
    #endif

    // MARK: - 5. TabView Empty selection="" & value="" & Dynamic Removal

    @Test("TabView treats selection=\"\" as nil, supports value=\"\", and coerces removed selected tab")
    func tabViewEmptySelectionAndDynamicCoercion() {
        let tabEmptyValue = FyreNode(id: 601, kind: .element, tagName: "Tab", attributes: ["value": "", "title": "All"])
        let tabSecond = FyreNode(id: 602, kind: .element, tagName: "Tab", attributes: ["value": "favorites", "title": "Favorites"])
        let templateChild = FyreNode(id: 603, kind: .element, tagName: "Tab", attributes: ["template": "other", "value": "ignored"])

        let tabViewNode = FyreNode(
            id: 600,
            kind: .element,
            tagName: "TabView",
            controlState: .selection(values: []),
            children: [tabEmptyValue, tabSecond, templateChild]
        )

        // Non-template <Tab> elements only.
        let tabs = TabView.resolveTabNodes(in: tabViewNode)
        #expect(tabs.map(\.id) == [601, 602])

        // Without a selection, the client chooses the tab.
        #expect(TabView.authoritativeSelection(for: tabViewNode) == nil)

        // Explicit value="" is preserved as a selectable tab value.
        #expect(TabView.tabValue(for: tabEmptyValue) == "")
        #expect(TabView.tabValue(for: tabSecond) == "favorites")

        // When localSelection is Optional("") (not nil), value="" stays selected!
        let selectedEmpty = TabView.resolveSelection(
            authoritativeSelection: nil,
            localSelection: "",
            hasLocalOverride: false,
            isAttached: true,
            availableValues: ["favorites", ""]
        )
        #expect(selectedEmpty == "")

        // When selection="" attribute is absent/nil and localSelection is nil, falls back to first tab.
        let fallbackFirst = TabView.resolveSelection(
            authoritativeSelection: nil,
            localSelection: nil,
            hasLocalOverride: false,
            isAttached: true,
            availableValues: ["favorites", "settings"]
        )
        #expect(fallbackFirst == "favorites")

        // When currently selected tab is dynamically removed, coerces to first remaining tab.
        let coerced = TabView.resolveSelection(
            authoritativeSelection: "removed-tab",
            localSelection: "removed-tab",
            hasLocalOverride: false,
            isAttached: true,
            availableValues: ["overview", "settings"]
        )
        #expect(coerced == "overview")
    }

    // MARK: - 6. NavigationLink, NavigationStack & NavigationSplitView

    @Test("The address of a NavigationLink trims whitespace, uses modal base URL, and ignores comments when choosing label vs title")
    func navigationLinkURLAndLabelResolution() throws {
        let coordinator = NavigationCoordinator()
        let rootURL = try #require(URL(string: "https://fyre.local/app/home"))
        let pushedURL = try #require(URL(string: "https://fyre.local/app/items/list"))
        let sheetURL = try #require(URL(string: "https://fyre.local/modal/step1"))
        let coverURL = try #require(URL(string: "https://fyre.local/cover/intro"))

        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: rootURL, entryIndex: 0, entryKey: "root"),
            currentRoot: nil
        )
        #expect(coordinator.activeURL == rootURL)

        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: pushedURL, entryIndex: 1, entryKey: "push1", presentationHint: .push),
            currentRoot: nil
        )
        #expect(coordinator.activeURL == pushedURL)

        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: sheetURL, entryIndex: 2, entryKey: "sheet1", presentationHint: .sheet),
            currentRoot: nil
        )
        #expect(coordinator.activeURL == sheetURL)

        // Relative URL from sheet resolves against sheetURL and trims surrounding whitespace.
        let resolvedFromSheet = FyreNode.sanitizedURL(
            from: "  step2?tab=info \n", relativeTo: coordinator.activeURL, context: .navigation
        )
        #expect(resolvedFromSheet?.absoluteString == "https://fyre.local/modal/step2?tab=info")

        // Full-screen cover takes highest precedence over sheet.
        coordinator.handleNavigationEvent(
            FyreNavigationEvent(tabID: 1, kind: .committed, url: coverURL, entryIndex: 3, entryKey: "cover1", presentationHint: .fullScreenCover),
            currentRoot: nil
        )
        #expect(coordinator.activeURL == coverURL)
        let resolvedFromCover = FyreNode.sanitizedURL(
            from: "  finish ", relativeTo: coordinator.activeURL, context: .navigation
        )
        #expect(resolvedFromCover?.absoluteString == "https://fyre.local/cover/finish")

        // Whitespace-only destination returns nil.
        #expect(FyreNode.sanitizedURL(from: "   \n\t  ", relativeTo: coverURL, context: .navigation) == nil)

        // Comment and whitespace-only text children do NOT hide title="..." fallback.
        let linkNode = FyreNode(
            id: 700,
            kind: .element,
            tagName: "NavigationLink",
            attributes: ["title": "Open Details", "destination": "/details"],
            children: [
                FyreNode(id: 701, kind: .comment, textValue: "explanatory comment"),
                FyreNode(id: 702, kind: .text, textValue: "  \n  "),
            ]
        )
        #expect(NavigationLink.hasRenderableLabelChildren(in: linkNode) == false)
    }

    @Test("NavigationSplitView excludes comments and whitespace text in positional child fallback")
    func navigationSplitViewCommentExclusion() {
        let sidebar = FyreNode(id: 801, kind: .element, tagName: "List")
        let detail = FyreNode(id: 802, kind: .element, tagName: "VStack")
        let splitNode = FyreNode(
            id: 800,
            kind: .element,
            tagName: "NavigationSplitView",
            children: [
                FyreNode(id: 803, kind: .comment, textValue: "sidebar comment"),
                FyreNode(id: 804, kind: .text, textValue: "\n  "),
                sidebar,
                FyreNode(id: 805, kind: .comment, textValue: "detail comment"),
                detail,
            ]
        )

        let positional = NavigationSplitView.positionalChildren(for: splitNode)
        #expect(positional.map(\.id) == [801, 802])
    }

    // MARK: - 7. Normalized Container Parse Strategies

    @Test("Container parse strategies read words, with commas between them, and no Swift")
    func containerParseStrategiesNormalization() throws {
        let axisStrategy = AxisSetParseStrategy()
        #expect(try axisStrategy.parse(" horizontal ") == .horizontal)
        #expect(try axisStrategy.parse("horizontal, vertical") == [.horizontal, .vertical])
        for swift in [".horizontal", "[.horizontal, .vertical]", "[horizontal]", "horizontal,", "Horizontal"] {
            #expect(throws: (any Error).self) { try axisStrategy.parse(swift) }
        }

        let unitPointStrategy = UnitPointParseStrategy()
        #expect(try unitPointStrategy.parse(" topLeading ") == .topLeading)
        #expect(try unitPointStrategy.parse("0.25, 0.75") == UnitPoint(x: 0.25, y: 0.75))
        for swift in [".topLeading", "(x: 0.5, y: 0.2)", "UnitPoint(x: 0.5, y: 0.2)", "0.5", "0.5,0,1", "nan,0"] {
            #expect(throws: (any Error).self) { try unitPointStrategy.parse(swift) }
        }

        let pinnedStrategy = PinnedScrollableViewsParseStrategy()
        #expect(try pinnedStrategy.parse(" sectionHeaders ") == .sectionHeaders)
        #expect(try pinnedStrategy.parse("sectionHeaders,sectionFooters") == [.sectionHeaders, .sectionFooters])

        let vAlignStrategy = VerticalAlignmentParseStrategy()
        #expect(try vAlignStrategy.parse(" firstTextBaseline ") == .firstTextBaseline)

        let hAlignStrategy = HorizontalAlignmentParseStrategy()
        #expect(try hAlignStrategy.parse(" leading ") == .leading)

        let splitVisStrategy = NavigationSplitViewVisibilityParseStrategy()
        #expect(try splitVisStrategy.parse(" doubleColumn ") == .doubleColumn)

        let visStrategy = VisibilityParseStrategy()
        #expect(try visStrategy.parse(" hidden ") == .hidden)

        let customBehaviorStrategy = ToolbarCustomizationBehaviorParseStrategy()
        _ = try customBehaviorStrategy.parse(" reorderable ")
        _ = try customBehaviorStrategy.parse("default")
        _ = try customBehaviorStrategy.parse("disabled")
        #expect(throws: (any Error).self) {
            _ = try customBehaviorStrategy.parse("invalidBehavior")
        }

        #expect(try AlignmentParseStrategy().parse(" bottomTrailing ") == .bottomTrailing)
    }
}
