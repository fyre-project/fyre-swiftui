import Foundation
import Observation
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

private final class ObservationFlag: Sendable {
    private let flag = Mutex<Bool>(false)

    var value: Bool {
        flag.withLock { $0 }
    }

    func mark() {
        flag.withLock { $0 = true }
    }
}

private struct StrictIntParseStrategy: ParseStrategy {
    struct ParseError: Error {}

    func parse(_ value: String) throws -> Int {
        guard let parsed = Int(value) else {
            throw ParseError()
        }
        return parsed
    }
}

/// Adds an empty `<Text>`.
private func insert(_ id: FyreNodeID, into parent: FyreNodeID, after sibling: FyreNodeID? = nil) -> RenderOp {
    .insertSubtree(parentID: parent, previousSiblingID: sibling, node: FyreSubtreeNode(id: id, kind: .element, tagName: "Text"))
}

@Suite("FyreNodeStore & FyreNode Tests", .oneAtATime)
@MainActor
struct FyreNodeStoreTests {
    // MARK: - Helpers

    private func makeBasicTree() -> FyreSubtreeNode {
        FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "VStack",
                    attributes: ["spacing": "8"],
                    children: [
                        FyreSubtreeNode(
                            id: 3,
                            kind: .element,
                            tagName: "Text",
                            attributes: ["id": "first"],
                            children: [
                                FyreSubtreeNode(id: 4, kind: .text, textValue: "First"),
                            ]
                        ),
                        FyreSubtreeNode(
                            id: 5,
                            kind: .element,
                            tagName: "Text",
                            attributes: ["id": "second"],
                            children: [
                                FyreSubtreeNode(id: 6, kind: .text, textValue: "Second"),
                            ]
                        ),
                    ]
                ),
            ]
        )
    }

    // MARK: - Document Reset & Indexing

    @Test("Initial resetDocument populates root, nodesByID index, nodeCount, and parent back-links")
    func resetDocumentPopulatesRootIndexAndParentLinks() throws {
        let store = FyreNodeStore()
        #expect(store.root == nil)
        #expect(store.nodeCount == 0)
        #expect(store.lastSequence == 0)

        let result = store.apply(
            RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
        )
        #expect(result == .applied)
        #expect(store.lastSequence == 1)
        #expect(store.nodeCount == 6)

        let root = try #require(store.root)
        #expect(root.id == 1)
        #expect(root.kind == .document)
        #expect(root.parent == nil)

        let vstack = try #require(store.node(for: 2))
        #expect(vstack.tagName == "VStack")
        #expect(vstack.parent === root)

        let firstTextEl = try #require(store.node(for: 3))
        let firstTextLeaf = try #require(store.node(for: 4))
        let secondTextEl = try #require(store.node(for: 5))
        let secondTextLeaf = try #require(store.node(for: 6))

        #expect(firstTextEl.parent === vstack)
        #expect(firstTextLeaf.parent === firstTextEl)
        #expect(secondTextEl.parent === vstack)
        #expect(secondTextLeaf.parent === secondTextEl)
        #expect(vstack.children.map(\.id) == [3, 5])
    }

    @Test("Subsequent resetDocument evicts previous nodes, clears geometry, and clears focusedNodeID")
    func resetDocumentReplacesTreeAndClearsGeometryAndFocus() throws {
        let geometry = GeometrySnapshot()
        let store = FyreNodeStore(geometry: geometry)

        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 1,
                    ops: [
                        .resetDocument(root: makeBasicTree()),
                        .setFocus(nodeID: 3),
                    ]
                )
            ) == .applied
        )
        geometry.updateNode(3, frame: FyreRect(x: 0, y: 0, width: 100, height: 24), isRendered: true)
        #expect(store.focusedNodeID == 3)
        #expect(geometry.trackedNodeCount == 1)

        let replacement = FyreSubtreeNode(
            id: 100,
            kind: .document,
            children: [
                FyreSubtreeNode(id: 101, kind: .element, tagName: "Text"),
            ]
        )
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 2, ops: [.resetDocument(root: replacement)])
            ) == .applied
        )

        #expect(store.nodeCount == 2)
        #expect(store.root?.id == 100)
        #expect(store.node(for: 1) == nil)
        #expect(store.node(for: 3) == nil)
        #expect(store.node(for: 101)?.tagName == "Text")
        #expect(store.focusedNodeID == nil)
        #expect(geometry.trackedNodeCount == 0)
    }

    // MARK: - Subtree Insertion

    @Test("insertSubtree with nil previousSiblingID prepends at index 0")
    func insertSubtreeWithNilPreviousSiblingPrependsAtIndexZero() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        let prepended = FyreSubtreeNode(
            id: 20,
            kind: .element,
            tagName: "Text",
            children: [FyreSubtreeNode(id: 21, kind: .text, textValue: "Zero")]
        )
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [.insertSubtree(parentID: 2, previousSiblingID: nil, node: prepended)]
                )
            ) == .applied
        )

        let vstack = try #require(store.node(for: 2))
        #expect(vstack.children.map(\.id) == [20, 3, 5])
        #expect(store.node(for: 20)?.parent === vstack)
        #expect(store.node(for: 21)?.parent === store.node(for: 20))
        #expect(store.nodeCount == 8)

        // Prepending again puts the newest node at index 0 ahead of node 20.
        let prependedAgain = FyreSubtreeNode(id: 22, kind: .element, tagName: "Spacer")
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 3,
                    ops: [.insertSubtree(parentID: 2, previousSiblingID: nil, node: prependedAgain)]
                )
            ) == .applied
        )
        #expect(vstack.children.map(\.id) == [22, 20, 3, 5])
    }

    @Test("insertSubtree after a specific sibling inserts at siblingIndex + 1")
    func insertSubtreeAfterSpecificSibling() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        let middleNode = FyreSubtreeNode(id: 30, kind: .element, tagName: "Divider")
        let trailingNode = FyreSubtreeNode(id: 31, kind: .element, tagName: "Button")
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [
                        .insertSubtree(parentID: 2, previousSiblingID: 3, node: middleNode),
                        .insertSubtree(parentID: 2, previousSiblingID: 5, node: trailingNode),
                    ]
                )
            ) == .applied
        )

        let vstack = try #require(store.node(for: 2))
        #expect(vstack.children.map(\.id) == [3, 30, 5, 31])
        #expect(store.node(for: 30)?.parent === vstack)
        #expect(store.node(for: 31)?.parent === vstack)
    }

    @Test("Adding a row takes no longer in a long list, wherever it goes", arguments: [
        "after the last new one", "all after the same one", "one after each old one",
    ])
    func addRowsToLongList(places: String) throws {
        let count: FyreNodeID = 10_000
        let old = Array(1...count)
        let new = old.map { count + $0 }
        let middle = count / 2
        let (siblings, expected): ([FyreNodeID], [FyreNodeID]) = switch places {
        case "after the last new one": ([middle] + new.dropLast(), old[..<Int(middle)] + new + old[Int(middle)...])
        case "all after the same one":
            (new.map { _ in middle }, old[..<Int(middle)] + new.reversed() + old[Int(middle)...])
        default: (old, zip(old, new).flatMap { [$0, $1] })
        }

        let store = FyreNodeStore()
        let rows = old.map { FyreSubtreeNode(id: $0, kind: .element, tagName: "Text") }
        let list = FyreSubtreeNode(id: 100_000, kind: .element, tagName: "List", children: rows)
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: list)])) == .applied)

        let ops = zip(new, siblings).map { insert($0, into: list.id, after: $1) }
        let time = processorTime {
            #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: ops)) == .applied)
        }
        #expect(try #require(store.root).children.map(\.id) == expected)
        #expect(time < .seconds(2), "Adding \(count) rows took \(time)")
    }

    @Test("Replacing rows one by one takes no longer in a long list, wherever they are", arguments: [
        (first: 0, atEnd: false), (first: 2_500, atEnd: false), (first: 0, atEnd: true), (first: 2_500, atEnd: true),
    ])
    func replaceRowsInLongList(first: Int, atEnd: Bool) throws {
        let old = Array(FyreNodeID(1)...10_000)
        let new = (FyreNodeID(1)...5_000).map { 10_000 + $0 }
        let end = first + new.count
        let store = FyreNodeStore(geometry: GeometrySnapshot())
        let rows = old.map { FyreSubtreeNode(id: $0, kind: .element, tagName: "Text") }
        let list = FyreSubtreeNode(id: 100_000, kind: .element, tagName: "List", children: rows)
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: list)])) == .applied)

        // Each new row takes the place of the old one, or goes to the end, as in a log.
        let before = atEnd ? old.last : first == 0 ? nil : old[first - 1]
        let ops = zip(zip(old[first...], [before] + new), new).flatMap { rows, row -> [RenderOp] in
            [.removeNode(nodeID: rows.0), insert(row, into: list.id, after: rows.1)]
        }
        let time = processorTime {
            #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: ops)) == .applied)
        }
        let expected = atEnd ? old[..<first] + old[end...] + new : old[..<first] + new + old[end...]
        #expect(try #require(store.root).children.map(\.id) == Array(expected))
        #expect(time < .seconds(1), "Replacing \(new.count) rows took \(time)")
    }

    @Test("insertSubtree registers every nested descendant and wires parent back-links")
    func insertSubtreeNestedRegistersAllDescendantsAndParentLinks() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        let nested = FyreSubtreeNode(
            id: 50,
            kind: .element,
            tagName: "HStack",
            children: [
                FyreSubtreeNode(
                    id: 51,
                    kind: .element,
                    tagName: "VStack",
                    children: [
                        FyreSubtreeNode(
                            id: 52,
                            kind: .element,
                            tagName: "Text",
                            children: [
                                FyreSubtreeNode(id: 53, kind: .text, textValue: "Deep leaf"),
                            ]
                        ),
                    ]
                ),
            ]
        )

        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [.insertSubtree(parentID: 2, previousSiblingID: 5, node: nested)]
                )
            ) == .applied
        )

        #expect(store.nodeCount == 10)
        let n50 = try #require(store.node(for: 50))
        let n51 = try #require(store.node(for: 51))
        let n52 = try #require(store.node(for: 52))
        let n53 = try #require(store.node(for: 53))

        #expect(n50.parent === store.node(for: 2))
        #expect(n51.parent === n50)
        #expect(n52.parent === n51)
        #expect(n53.parent === n52)
        #expect(n50.textContent == "Deep leaf")
    }

    @Test("insertSubtree with colliding live node ID rejects entire batch atomically without mutating live store")
    func insertSubtreeWithExistingIDRejectsBatchAtomically() throws {
        let geometry = GeometrySnapshot()
        let store = FyreNodeStore(geometry: geometry)
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )
        geometry.updateNode(4, frame: FyreRect(x: 0, y: 0, width: 40, height: 20), isRendered: true)

        let colliding = FyreSubtreeNode(
            id: 3,
            kind: .element,
            tagName: "Text",
            attributes: ["id": "replaced"],
            children: [FyreSubtreeNode(id: 70, kind: .text, textValue: "Replaced")]
        )
        let result = store.apply(
            RenderCommit(
                tabID: 1,
                sequence: 2,
                ops: [
                    .setAttribute(nodeID: 2, name: "staged", value: "must-rollback"),
                    .insertSubtree(parentID: 2, previousSiblingID: 5, node: colliding),
                ]
            )
        )
        if case .invalidBatch = result {
            // expected
        } else {
            Issue.record("Expected .invalidBatch for colliding live node ID, got \(result)")
        }

        // Entire batch rolled back: sequence stays 1, staged attribute not applied, live tree intact.
        #expect(store.lastSequence == 1)
        let vstack = try #require(store.node(for: 2))
        #expect(vstack.attributeValue(for: "staged") == nil)
        #expect(vstack.children.map(\.id) == [3, 5])
        #expect(store.node(for: 4) != nil)
        #expect(geometry.layoutBox(for: 4) != nil)
        #expect(store.node(for: 70) == nil)
        #expect(store.nodeCount == 6)

        // Explicit removeNode followed by insertSubtree reusing the removed ID in the same batch succeeds.
        let replaceAfterRemove = store.apply(
            RenderCommit(
                tabID: 1,
                sequence: 2,
                ops: [
                    .removeNode(nodeID: 3),
                    .insertSubtree(parentID: 2, previousSiblingID: 5, node: colliding),
                ]
            )
        )
        #expect(replaceAfterRemove == .applied)
        #expect(vstack.children.map(\.id) == [5, 3])
        #expect(store.node(for: 4) == nil)
        #expect(geometry.layoutBox(for: 4) == nil)
        #expect(store.node(for: 70)?.textValue == "Replaced")
        #expect(store.nodeCount == 6)
    }

    // MARK: - Subtree Removal & Memory Leak Regression

    @Test("removeNode detaches child and recursively evicts node, all descendants, and geometry")
    func removeNodeDetachesAndEvictsDescendantsAndGeometry() throws {
        let geometry = GeometrySnapshot()
        let store = FyreNodeStore(geometry: geometry)

        let deepTree = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 2,
                    kind: .element,
                    tagName: "VStack",
                    children: [
                        FyreSubtreeNode(
                            id: 10,
                            kind: .element,
                            tagName: "HStack",
                            children: [
                                FyreSubtreeNode(
                                    id: 11,
                                    kind: .element,
                                    tagName: "Button",
                                    children: [
                                        FyreSubtreeNode(id: 12, kind: .text, textValue: "Click"),
                                    ]
                                ),
                                FyreSubtreeNode(id: 13, kind: .element, tagName: "Spacer"),
                            ]
                        ),
                        FyreSubtreeNode(id: 20, kind: .element, tagName: "Text"),
                    ]
                ),
            ]
        )

        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: deepTree)])
            ) == .applied
        )
        #expect(store.nodeCount == 7)

        for id: FyreNodeID in [2, 10, 11, 12, 13, 20] {
            geometry.updateNode(id, frame: FyreRect(x: 0, y: 0, width: 50, height: 20), isRendered: true)
            geometry.updateScroll(id, metrics: FyreScrollMetrics(offsetY: Double(id)), isFromUser: false)
        }
        #expect(geometry.trackedNodeCount == 6)

        let removedBranch = try #require(store.node(for: 10))
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 2, ops: [.removeNode(nodeID: 10)])
            ) == .applied
        )

        #expect(removedBranch.parent == nil)
        #expect(store.node(for: 2)?.children.map(\.id) == [20])
        #expect(store.nodeCount == 3)

        // All evicted nodes must be absent from both nodesByID and GeometrySnapshot.
        for evictedID: FyreNodeID in [10, 11, 12, 13] {
            #expect(store.node(for: evictedID) == nil)
            #expect(geometry.layoutBox(for: evictedID) == nil)
            #expect(geometry.scrollPosition(for: evictedID) == nil)
        }

        // Surviving nodes remain intact in both store and geometry.
        #expect(store.node(for: 20) != nil)
        #expect(geometry.layoutBox(for: 20) != nil)
        #expect(geometry.trackedNodeCount == 2)
    }

    @Test("An element is connected with VoiceOver from its first focus on, if VoiceOver runs", arguments: [true, false])
    func rememberFocus(isVoiceOverOn: Bool) throws {
        FyreScreenReader.isOnInTest = isVoiceOverOn
        defer { FyreScreenReader.isOnInTest = nil }
        let store = FyreNodeStore()
        let page = FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: [
            FyreSubtreeNode(id: 2, kind: .element, tagName: "Button"),
            FyreSubtreeNode(id: 3, kind: .element, tagName: "Button"),
        ])
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: page), .setFocus(nodeID: 2)])) == .applied)
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: [.setFocus(nodeID: nil)])) == .applied)
        #expect([2, 3].map { store.node(for: $0)?.hasHadFocus } == [isVoiceOverOn, false])
    }

    /// The `goal` can also be a text without an element, such as "Prices".
    @Test("VoiceOver goes to the first thing in an element that it can read", arguments: [
        (#"<Text id="place">Prices</Text>"#, "place"),
        (#"<TextField id="place" />"#, "place"),
        (#"<VStack id="place" role="button"><Text>Prices</Text></VStack>"#, "place"),
        (#"<Rectangle id="place" aria-label="Prices" />"#, "place"),
        (#"<Section id="place"><Text>Tea</Text><Text id="goal" template="header">Prices</Text></Section>"#, "goal"),
        (#"<DisclosureGroup id="place"><Text>Tea</Text><Text id="goal" template="label">Prices</Text></DisclosureGroup>"#, "goal"),
        (#"<VStack id="place"><Divider /><HStack><Spacer /><Text id="goal">Prices</Text></HStack></VStack>"#, "goal"),
        (#"<VStack id="place"><Image systemName="star" aria-hidden="true" /><Text hidden="">Old</Text><Text id="goal">Prices</Text></VStack>"#, "goal"),
        (#"<VStack id="place" style="sheet(isPresented: attr(open), content: :more)"><Text template="more">More</Text><Text id="goal">Prices</Text></VStack>"#, "goal"),
        (#"<TabView id="place" selection="b"><Tab value="a"><Text>Tea</Text></Tab><Tab value="b"><Text id="goal">Prices</Text></Tab></TabView>"#, "goal"),
        (#"<VStack id="place"> Prices <Text>Tea</Text></VStack>"#, "Prices"),
        (#"<HStack id="place"><Divider /></HStack>"#, nil),
    ])
    func goalOfVoiceOver(vml: String, goal: String?) throws {
        FyreScreenReader.isOnInTest = true
        defer { FyreScreenReader.isOnInTest = nil }
        let store = FyreNodeStore()
        var nextID: FyreNodeID = 1
        let page = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: page)])) == .applied)
        let place = try #require(store.root?.descendant(withID: "place"))
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: [.setFocus(nodeID: place.id)])) == .applied)
        #expect(store.focusedNodeID == place.id)
        let node = store.focusRequest?.voiceOverNodeID.flatMap(store.node(for:))
        #expect(node?.explicitID ?? node?.textValue.trimmingCharacters(in: .whitespaces) == goal)
        #expect(node?.hasHadFocus ?? true)
    }

    @Test("Only the element that gets the focus and the one that had it hear what the page wants")
    func focusRequests() {
        FyreScreenReader.isOnInTest = true
        defer { FyreScreenReader.isOnInTest = nil }
        let store = FyreNodeStore()
        let buttons = (2...4).map { FyreSubtreeNode(id: $0, kind: .element, tagName: "Button") }
        func apply(_ ops: [RenderOp]) {
            #expect(store.apply(RenderCommit(tabID: 1, sequence: store.lastSequence + 1, ops: ops)) == .applied)
        }
        /// Which elements know what the page has wanted last.
        func hearers() -> [FyreNodeID] { (2...4).filter { store.node(for: $0)?.focusRequest == store.focusRequest } }

        apply([.resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: buttons)), .setFocus(nodeID: 2)])
        #expect(hearers() == [2])
        // The user goes on, and the page wants the focus somewhere else.
        store.noteFocus(3)
        apply([.setFocus(nodeID: 4)])
        #expect(hearers() == [3, 4])
        apply([.setFocus(nodeID: nil)])
        #expect(hearers() == [4])
        // An element that the user is at keeps its view.
        store.noteFocus(3)
        apply([.setFocus(nodeID: 3)])
        #expect(hearers() == [3])
        #expect((2...4).map { store.node(for: $0)?.hasHadFocus } == [true, false, true])
    }

    @Test("A page waits for the focus that it wants until the element has it, and the element can ask once more")
    func awaitedFocus() {
        let store = FyreNodeStore()
        let buttons = (2...4).map { FyreSubtreeNode(id: $0, kind: .element, tagName: "Button") }
        func apply(_ ops: [RenderOp]) {
            #expect(store.apply(RenderCommit(tabID: 1, sequence: store.lastSequence + 1, ops: ops)) == .applied)
        }
        apply([.resetDocument(root: FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack", children: buttons)), .setFocus(nodeID: 2)])
        store.focusArrived(at: 3)
        #expect(store.awaitsFocus)
        store.focusArrived(at: 2)
        #expect(!store.awaitsFocus)
        // It has it already.
        apply([.setFocus(nodeID: 2)])
        #expect(!store.awaitsFocus)

        apply([.removeNode(nodeID: 2), .setFocus(nodeID: 4)])
        #expect(store.awaitsFocus)
        let request = store.focusRequest
        store.repeatFocusRequest()
        #expect(store.focusRequest != request && store.focusRequest?.nodeID == 4)
        #expect(store.node(for: 4)?.focusRequest == store.focusRequest)
        #expect(!store.awaitsFocus && store.focusedNodeID == 4)

        apply([.setFocus(nodeID: 3)])
        store.noteFocus(4)
        #expect(!store.awaitsFocus)
    }

    @Test("A page can begin with a focus that it does not know, and one that comes back can have one that it knows")
    func firstFocus() {
        let store = FyreNodeStore()
        func apply(_ ops: [RenderOp]) {
            #expect(store.apply(RenderCommit(tabID: 1, sequence: store.lastSequence + 1, ops: ops)) == .applied)
        }
        func page(_ id: FyreNodeID, states: FyreInteractionStates = []) -> RenderOp {
            let buttons = [FyreSubtreeNode(id: id + 1, kind: .element, tagName: "Button", interactionStates: states)]
                + [FyreSubtreeNode(id: id + 2, kind: .element, tagName: "Button")]
            return .resetDocument(root: FyreSubtreeNode(id: id, kind: .element, tagName: "VStack", children: buttons))
        }
        apply([page(10)])
        #expect(store.focusedNodeID == nil && !store.hasMovedFocus)
        // An element with such a focus also hears that the page wants it somewhere else.
        store.firstFocusNodeID = 11
        apply([.setFocus(nodeID: 12)])
        #expect(store.node(for: 11)?.focusRequest == store.focusRequest)
        #expect(store.firstFocusNodeID == nil && store.hasMovedFocus)
        apply([page(20)])
        #expect(store.focusedNodeID == nil && !store.hasMovedFocus)
        apply([page(30, states: .focus)])
        #expect(store.focusedNodeID == 31 && store.hasMovedFocus)
        // Without this element, nothing has it, as on a new page.
        apply([.removeNode(nodeID: 31)])
        #expect(store.focusedNodeID == nil && !store.hasMovedFocus)
    }

    @Test("removeNode clears focusedNodeID when focused node or ancestor is removed, keeps unrelated focus")
    func removeNodeClearsFocusedNodeIDWhenFocusedDescendantRemoved() {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 1,
                    ops: [
                        .resetDocument(root: makeBasicTree()),
                        .setFocus(nodeID: 4),
                    ]
                )
            ) == .applied
        )
        #expect(store.focusedNodeID == 4)

        // Removing an unrelated branch (node 5) must preserve focus on node 4.
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 2, ops: [.removeNode(nodeID: 5)])
            ) == .applied
        )
        #expect(store.focusedNodeID == 4)

        // Removing ancestor node 3 of focused descendant 4 must clear focusedNodeID.
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 3, ops: [.removeNode(nodeID: 3)])
            ) == .applied
        )
        #expect(store.focusedNodeID == nil)
    }

    @Test("removeNode on root clears root, index, focus, and geometry")
    func removeRootNodeClearsRootAndAllDescendants() {
        let geometry = GeometrySnapshot()
        let store = FyreNodeStore(geometry: geometry)
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 1,
                    ops: [
                        .resetDocument(root: makeBasicTree()),
                        .setFocus(nodeID: 6),
                    ]
                )
            ) == .applied
        )
        geometry.updateNode(6, frame: FyreRect(x: 0, y: 0, width: 20, height: 20), isRendered: true)

        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 2, ops: [.removeNode(nodeID: 1)])
            ) == .applied
        )

        #expect(store.root == nil)
        #expect(store.nodeCount == 0)
        #expect(store.focusedNodeID == nil)
        #expect(geometry.trackedNodeCount == 0)
    }

    // MARK: - Attribute, Text, ControlState, Focus, and InteractionState Ops

    @Test("setAttribute and removeAttribute preserve exact case sensitivity")
    func setAndRemoveAttributeAreCaseSensitive() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [
                        .setAttribute(nodeID: 3, name: "isOn", value: "true"),
                        .setAttribute(nodeID: 3, name: "ison", value: "false"),
                        .setAttribute(nodeID: 3, name: "style", value: "font(.headline)"),
                    ]
                )
            ) == .applied
        )

        let node = try #require(store.node(for: 3))
        #expect(node.attributeValue(for: "isOn") == "true")
        #expect(node.attributeValue(for: "ison") == "false")
        #expect(node.style == "font(.headline)")

        // Removing lowercase "ison" must not remove camelCase "isOn".
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 3,
                    ops: [.removeAttribute(nodeID: 3, name: "ison")]
                )
            ) == .applied
        )

        #expect(node.attributeValue(for: "isOn") == "true")
        #expect(node.attributeValue(for: "ison") == nil)
    }

    @Test("setText, setControlState, setFocus, and setInteractionStates update target nodes")
    func setTextControlStateFocusAndInteractionStates() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        let textState = FyreControlState.text(value: "Updated", selectionStart: 2, selectionEnd: 7)
        let states: FyreInteractionStates = [.hover, .focus, .focusVisible]

        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [
                        .setText(nodeID: 4, text: "Renamed"),
                        .setControlState(nodeID: 3, state: textState),
                        .setFocus(nodeID: 3),
                        .setInteractionStates(nodeID: 3, states: states),
                    ]
                )
            ) == .applied
        )

        #expect(try #require(store.node(for: 4)).textValue == "Renamed")
        let node3 = try #require(store.node(for: 3))
        #expect(node3.controlState == textState)
        #expect(node3.interactionStates == states)
        #expect(store.focusedNodeID == 3)

        // Clearing focus and switching control state works cleanly.
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 3,
                    ops: [
                        .setControlState(nodeID: 3, state: .numeric(value: 42, min: 0, max: 100, step: 1)),
                        .setFocus(nodeID: nil),
                        .setInteractionStates(nodeID: 3, states: [.disabled]),
                    ]
                )
            ) == .applied
        )

        #expect(node3.controlState == .numeric(value: 42, min: 0, max: 100, step: 1))
        #expect(store.focusedNodeID == nil)
        #expect(node3.interactionStates == [.disabled])
    }

    /// The page is `1 (2 (3 (4), 5 (6)))`, where 4 and 6 are texts.
    @Test("Every operation counts with what the ones before it in the same commit have added and removed", arguments: [
        // A node can move, and its old parent can go after that.
        ([.removeNode(nodeID: 3), insert(3, into: 1), .removeNode(nodeID: 2), .setAttribute(nodeID: 3, name: "a", value: "b")], nil),
        ([insert(7, into: 2), insert(8, into: 7), .setText(nodeID: 8, text: "New")], nil),
        ([insert(7, into: 2), insert(8, into: 2, after: 7), .removeNode(nodeID: 7), .removeNode(nodeID: 8)], nil),
        ([.resetDocument(root: FyreSubtreeNode(id: 3, kind: .document)), insert(4, into: 3)], nil),
        // What is inside a removed node goes with it, also if the commit has only just added it.
        ([insert(7, into: 3), .removeNode(nodeID: 2), .setText(nodeID: 7, text: "Gone")], "there is no node 7"),
        ([insert(7, into: 2), insert(8, into: 7), .removeNode(nodeID: 7), .setText(nodeID: 8, text: "Gone")], "there is no node 8"),
        // A node that comes back does not bring back what was inside it.
        ([.removeNode(nodeID: 3), insert(3, into: 2), .setText(nodeID: 4, text: "Gone")], "there is no node 4"),
        ([insert(7, into: 3), .removeNode(nodeID: 3), insert(3, into: 2), .removeNode(nodeID: 7)], "there is no node 7"),
        ([.removeNode(nodeID: 3), .removeNode(nodeID: 3)], "there is no node 3"),
        ([.removeNode(nodeID: 3), insert(7, into: 2, after: 3)], "node 3 is not a child of node 2"),
        ([insert(7, into: 3), insert(8, into: 2, after: 7)], "node 7 is not a child of node 2"),
        ([insert(7, into: 2), .removeNode(nodeID: 2), insert(8, into: 2, after: 7)], "there is no node 2"),
        ([insert(7, into: 2), .removeNode(nodeID: 7), insert(8, into: 2, after: 7)], "node 7 is not a child of node 2"),
        ([insert(7, into: 2), insert(7, into: 3)], "there already is a node 7"),
        ([insert(7, into: 4)], "node 4 cannot have children"),
        ([.resetDocument(root: FyreSubtreeNode(id: 1, kind: .document)), .setFocus(nodeID: 2)], "there is no node 2"),
    ] as [([RenderOp], String?)])
    func operationsAreCheckedInOrder(ops: [RenderOp], problem: String?) {
        let store = FyreNodeStore()
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])) == .applied)
        func page() -> String {
            var text = ""
            dump(store.root, to: &text)
            return text
        }
        let before = page()
        let result = store.apply(RenderCommit(tabID: 1, sequence: 2, ops: ops))
        #expect(result == (problem.map { .invalidBatch(reason: $0) } ?? .applied))
        #expect(problem == nil || page() == before)
    }

    // MARK: - Sequence Continuity & Recovery

    @Test("Sequence gap returns .sequenceGap(expected:received:) without mutating store state")
    func sequenceGapReturnsGapWithoutMutatingState() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        // Forward gap: expected 2, received 5.
        let forwardGap = store.apply(
            RenderCommit(
                tabID: 1,
                sequence: 5,
                ops: [
                    .setText(nodeID: 4, text: "ShouldNotApply"),
                    .setAttribute(nodeID: 3, name: "corrupted", value: "true"),
                ]
            )
        )
        #expect(forwardGap == .sequenceGap(expected: 2, received: 5))
        #expect(store.lastSequence == 1)
        #expect(try #require(store.node(for: 4)).textValue == "First")
        #expect(try #require(store.node(for: 3)).attributeValue(for: "corrupted") == nil)

        // Duplicate sequence (== lastSequence) is ignored idempotently without mutation.
        let duplicateResult = store.apply(
            RenderCommit(
                tabID: 1,
                sequence: 1,
                ops: [.removeNode(nodeID: 3)]
            )
        )
        #expect(duplicateResult == .ignoredDuplicate)
        #expect(store.lastSequence == 1)
        #expect(store.node(for: 3) != nil)
    }

    @Test("Subsequent resetDocument recovers cleanly from a sequence gap and adopts new sequence")
    func resetDocumentRecoversFromSequenceGap() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 4, ops: [.setText(nodeID: 4, text: "Dropped")])
            ) == .sequenceGap(expected: 2, received: 4)
        )

        let resyncedRoot = FyreSubtreeNode(
            id: 200,
            kind: .document,
            children: [
                FyreSubtreeNode(id: 201, kind: .element, tagName: "Text", children: [
                    FyreSubtreeNode(id: 202, kind: .text, textValue: "Recovered"),
                ]),
            ]
        )
        let recovery = store.apply(
            RenderCommit(tabID: 1, sequence: 10, ops: [.resetDocument(root: resyncedRoot)])
        )
        #expect(recovery == .applied)
        #expect(store.lastSequence == 10)
        #expect(store.nodeCount == 3)
        #expect(try #require(store.node(for: 202)).textValue == "Recovered")

        // Next contiguous sequence (11) applies normally.
        let next = store.apply(
            RenderCommit(tabID: 1, sequence: 11, ops: [.setText(nodeID: 202, text: "Live")])
        )
        #expect(next == .applied)
        #expect(store.lastSequence == 11)
        #expect(try #require(store.node(for: 202)).textValue == "Live")
    }

    @Test("store.reset() clears root, index, focus, sequence, and geometry")
    func storeResetClearsAllStateAndGeometry() {
        let geometry = GeometrySnapshot()
        let store = FyreNodeStore(geometry: geometry)
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 1,
                    ops: [
                        .resetDocument(root: makeBasicTree()),
                        .setFocus(nodeID: 3),
                    ]
                )
            ) == .applied
        )
        geometry.updateNode(3, frame: FyreRect(x: 0, y: 0, width: 10, height: 10), isRendered: true)

        store.reset()

        #expect(store.root == nil)
        #expect(store.nodeCount == 0)
        #expect(store.focusedNodeID == nil)
        #expect(store.lastSequence == 0)
        #expect(geometry.trackedNodeCount == 0)
    }

    // MARK: - FyreNode Helpers & Snapshotting

    @Test("FyreNode style, exact case-sensitive attributeValue, and ParseStrategy parsing")
    func nodeAttributeHelpersStyleAndCaseSensitivity() {
        let node = FyreNode(
            id: 1,
            kind: .element,
            tagName: "Toggle",
            attributes: [
                "style": "padding(12).tint(.blue)",
                "isOn": "true",
                "spacing": "16",
                "invalidInt": "not-a-number",
            ]
        )

        #expect(node.style == "padding(12).tint(.blue)")
        #expect(node.attributeValue(for: "isOn") == "true")
        #expect(node.attributeValue(for: "ison") == nil)
        #expect(node.attributeValue(for: "ISON") == nil)

        let parsedSpacing = node.attributeValue(for: "spacing", strategy: StrictIntParseStrategy())
        #expect(parsedSpacing == 16)
        #expect(node.attributeValue(for: "invalidInt", strategy: StrictIntParseStrategy()) == nil)
        #expect(node.attributeValue(for: "missing", strategy: StrictIntParseStrategy()) == nil)
    }

    @Test("A warning about an attribute that is neither true nor false says what is allowed")
    @MainActor
    func unknownBooleans() async {
        let events = await captureDiagnostics {
            let node = FyreNode(
                id: 1, kind: .element, tagName: "Toggle", attributes: ["isOn": "yes", "disabled": "no", "aria-hidden": ""]
            )
            #expect(node.explicitBool(for: "isOn") == nil)
            #expect(node.explicitBool(for: "ison") == nil)
            #expect(!node.isDisabled)
            node.setAttribute("aria-hidden", value: "maybe")
        }
        #expect(events.map(\.code) == Array(repeating: "FYRE-ATTR-001", count: 3))
        #expect(events.map(\.message) == [
            #"Ignored disabled="no" (expected "true", "1", "disabled", "false" or "0")."#,
            #"Ignored isOn="yes" (expected "true", "1", "false" or "0")."#,
            #"Ignored aria-hidden="maybe" (expected "true", "1", "false" or "0")."#,
        ])
    }

    @Test("Without a value, an attribute means true, and an attribute of WAI-ARIA its default")
    @MainActor
    func booleansWithoutValue() async {
        let events = await captureDiagnostics {
            let node = FyreNode(
                id: 1, kind: .element, tagName: "Toggle", attributes: ["isOn": "", "disabled": "", "aria-hidden": "", "aria-selected": ""]
            )
            #expect(node.explicitBool(for: "isOn") == true)
            #expect(node.isDisabled)
            #expect(node.explicitBool(for: "aria-hidden") == nil)
            let spec = FyreAccessibilitySpec.parse(from: node.attributes)
            #expect(spec.hidden != true && spec.selected == nil)
        }
        #expect(events.isEmpty, "\(events)")
    }

    @Test("FyreNode textContent, nonTemplateChildren, childNodes(in:default:), and hasTemplate")
    func nodeTextContentAndTemplateChildHelpers() {
        let header = FyreNode(id: 2, kind: .element, tagName: "Text", attributes: ["template": "header"], children: [
            FyreNode(id: 3, kind: .text, textValue: "Header "),
        ])
        let body = FyreNode(id: 4, kind: .element, tagName: "Text", children: [
            FyreNode(id: 5, kind: .text, textValue: "Body "),
        ])
        let footer = FyreNode(id: 6, kind: .element, tagName: "Text", attributes: ["template": "footer"], children: [
            FyreNode(id: 7, kind: .text, textValue: "Footer"),
        ])
        let container = FyreNode(id: 1, kind: .element, tagName: "Section", children: [header, body, footer])

        #expect(container.textContent == "Header Body Footer")
        #expect(body.children[0].textContent == "Body ")

        #expect(container.nonTemplateChildren().map(\.id) == [4])
        #expect(container.childNodes(in: "header").map(\.id) == [2])
        #expect(container.childNodes(in: "header", default: true).map(\.id) == [2, 4])
        #expect(container.childNodes(in: "missing").isEmpty)
        #expect(container.childNodes(in: "missing", default: true).map(\.id) == [4])

        #expect(container.hasTemplate("header") == true)
        #expect(container.hasTemplate("footer") == true)
        #expect(container.hasTemplate("HEADER") == false)
        #expect(container.hasTemplate("missing") == false)
        #expect(container.hasTemplate("missing", default: true) == true)
    }

    @Test("A copy of a page has the same content and the same views, and changes on its own")
    func copy() throws {
        let leaf = FyreNode(id: 3, kind: .text, textValue: "Original")
        let toggle = FyreNode(
            id: 2,
            kind: .element,
            tagName: "Toggle",
            attributes: ["isOn": "true", "style": "tint(.green)"],
            controlState: .checked(true),
            interactionStates: [.checked, .focus],
            children: [leaf]
        )
        toggle.outboundEditRevision = 5
        toggle.acknowledgedEditRevision = 4
        let root = FyreNode(id: 1, kind: .document, children: [toggle])

        let copy = root.copy()
        leaf.textValue = "Changed"
        toggle.attributes["isOn"] = "false"
        toggle.controlState = .checked(false)
        toggle.interactionStates = [.disabled]

        #expect(copy !== root)
        #expect(copy.id == 1)
        #expect(copy.parent == nil)
        let toggleCopy = try #require(copy.children.first)
        #expect(toggleCopy !== toggle)
        #expect(toggleCopy.parent === copy)
        #expect(toggleCopy.baseRenderID == toggle.baseRenderID)
        #expect(toggleCopy.tagName == "Toggle")
        #expect(toggleCopy.attributes["isOn"] == "true")
        #expect(toggleCopy.style == "tint(.green)")
        #expect(toggleCopy.controlState == .checked(true))
        #expect(toggleCopy.interactionStates == [.checked, .focus])
        #expect(toggleCopy.outboundEditRevision == 5)
        #expect(toggleCopy.acknowledgedEditRevision == 4)
        let leafCopy = try #require(toggleCopy.children.first)
        #expect(leafCopy.parent === toggleCopy)
        #expect(leafCopy.textValue == "Original")
    }

    @Test("The elements of a page that comes back have the views of the same elements before")
    func takeViews() throws {
        func element(_ id: FyreNodeID, _ tagName: String, _ explicitID: String? = nil, _ children: [FyreNode] = []) -> FyreNode {
            let attributes = explicitID.map { ["id": $0] } ?? [:]
            return FyreNode(id: id, kind: .element, tagName: tagName, attributes: attributes, children: children)
        }
        let previous = element(1, "VStack", nil, [
            element(2, "Text"), element(3, "List"), element(4, "Text"), element(5, "Text", "a"), element(6, "Text", "b"),
            element(7, "HStack", nil, [element(8, "Text")]),
        ])
        let page = element(11, "VStack", nil, [
            element(12, "Text"), element(13, "Toggle"), element(14, "Text", "b"), element(15, "List"), element(16, "Text"),
            element(17, "Text"), element(18, "Text", "c"), element(19, "ZStack", nil, [element(20, "Text")]),
        ])
        #expect(page.disambiguatedNonTemplateChildren().map(\.id).first == .node(12))

        page.takeViews(from: previous)
        #expect(page.viewID == 1)
        #expect(page.children.map(\.viewID) == [2, 13, 6, 3, 4, 17, 18, 19])
        #expect(page.children.last?.children.first?.viewID == 20)
        #expect(page.disambiguatedNonTemplateChildren().map(\.id).first == .node(2))
        // Only the views are the old ones.
        #expect(page.children.map(\.id) == Array(12...19))

        // It works again for the next time.
        let next = element(21, "VStack", nil, [element(22, "Text")])
        next.takeViews(from: page)
        #expect(next.children.map(\.viewID) == [2])
        // Another root is another page.
        let other = element(31, "HStack", nil, [element(32, "Text")])
        other.takeViews(from: page)
        #expect(other.children.map(\.viewID) == [32])
    }

    /// The user can have moved the cursor since the engine has heard of it.
    @Test("A text that is still the same keeps what the user has selected in it", arguments: [("Ada", false), ("Eve", true)])
    func selectionOfKeptField(text: String, hasNewSelection: Bool) {
        func field(_ id: FyreNodeID, _ text: String) -> FyreNode {
            let state = FyreControlState.text(value: text, selectionStart: 0, selectionEnd: 3)
            return FyreNode(id: id, kind: .element, tagName: "TextField", controlState: state)
        }
        let node = field(2, text)
        #expect(node.hasNewSelection)
        node.takeViews(from: field(1, "Ada"))
        #expect(node.hasNewSelection == hasNewSelection)
    }

    // MARK: - Performance Regression

    @Test("A 200-op RenderCommit applies completely")
    func burst200OpRenderCommitPerformance() throws {
        let store = FyreNodeStore()

        var rowChildren: [FyreSubtreeNode] = []
        rowChildren.reserveCapacity(100)
        for index in 0..<100 {
            let rowID = FyreNodeID(1000 + index * 2)
            let textID = FyreNodeID(1000 + index * 2 + 1)
            rowChildren.append(
                FyreSubtreeNode(
                    id: rowID,
                    kind: .element,
                    tagName: "Text",
                    attributes: ["id": "row-\(index)"],
                    children: [FyreSubtreeNode(id: textID, kind: .text, textValue: "Initial \(index)")]
                )
            )
        }

        let rootSubtree = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(id: 2, kind: .element, tagName: "VStack", children: rowChildren),
            ]
        )

        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: rootSubtree)])
            ) == .applied
        )

        // Build a 200-op burst (100 text updates + 80 attribute updates + 10 controlState + 10 interactionStates).
        var burstOps: [RenderOp] = []
        burstOps.reserveCapacity(200)
        for index in 0..<100 {
            let textID = FyreNodeID(1000 + index * 2 + 1)
            burstOps.append(.setText(nodeID: textID, text: "Burst-\(index)"))
        }
        for index in 0..<80 {
            let rowID = FyreNodeID(1000 + index * 2)
            burstOps.append(.setAttribute(nodeID: rowID, name: "dataRevision", value: "\(index)"))
        }
        for index in 80..<90 {
            let rowID = FyreNodeID(1000 + index * 2)
            burstOps.append(.setControlState(nodeID: rowID, state: .numeric(value: Double(index))))
        }
        for index in 90..<100 {
            let rowID = FyreNodeID(1000 + index * 2)
            burstOps.append(.setInteractionStates(nodeID: rowID, states: [.hover]))
        }
        #expect(burstOps.count == 200)

        #expect(store.apply(RenderCommit(tabID: 1, sequence: 2, ops: burstOps)) == .applied)
        #expect(try #require(store.node(for: 1001)).textValue == "Burst-0")
        #expect(try #require(store.node(for: 1199)).textValue == "Burst-99")
        #expect(try #require(store.node(for: 1158)).attributeValue(for: "dataRevision") == "79")
    }

    // MARK: - Subtree Collision, Cycle, Stale Reset & Control Sync Regressions

    @Test("insertSubtree rejects self re-insertion, ancestor re-insertion, and duplicate IDs inside subtree atomically")
    func insertSubtreeRejectsCyclesAndInternalDuplicateIDs() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )
        #expect(store.nodeCount == 6)

        // 1. Self re-insertion (subtree root ID == parentID 2) fails entire batch atomically.
        let selfCycle = FyreSubtreeNode(id: 2, kind: .element, tagName: "VStack")
        if case .invalidBatch = store.apply(
            RenderCommit(tabID: 1, sequence: 2, ops: [
                .setAttribute(nodeID: 2, name: "k", value: "v"),
                .insertSubtree(parentID: 2, previousSiblingID: nil, node: selfCycle),
            ])
        ) {
            // expected
        } else {
            Issue.record("Expected .invalidBatch for self re-insertion")
        }
        #expect(store.lastSequence == 1)
        #expect(store.nodeCount == 6)
        #expect(store.node(for: 2)?.attributeValue(for: "k") == nil)
        #expect(store.node(for: 2)?.children.map(\.id) == [3, 5])

        // 2. Ancestor re-insertion (inserting VStack 2 under child 3) fails entire batch atomically.
        let ancestorCycle = FyreSubtreeNode(
            id: 90,
            kind: .element,
            tagName: "HStack",
            children: [FyreSubtreeNode(id: 2, kind: .element, tagName: "VStack")]
        )
        if case .invalidBatch = store.apply(
            RenderCommit(tabID: 1, sequence: 2, ops: [
                .setAttribute(nodeID: 3, name: "k", value: "v"),
                .insertSubtree(parentID: 3, previousSiblingID: nil, node: ancestorCycle),
            ])
        ) {
            // expected
        } else {
            Issue.record("Expected .invalidBatch for ancestor cycle")
        }
        #expect(store.lastSequence == 1)
        #expect(store.node(for: 3)?.attributeValue(for: "k") == nil)
        #expect(store.node(for: 90) == nil)
        #expect(store.nodeCount == 6)

        // 3. Duplicate node IDs inside the inserted subtree fail entire batch atomically.
        let dupInternal = FyreSubtreeNode(
            id: 95,
            kind: .element,
            tagName: "HStack",
            children: [
                FyreSubtreeNode(id: 96, kind: .element, tagName: "Text"),
                FyreSubtreeNode(id: 96, kind: .element, tagName: "Text"),
            ]
        )
        if case .invalidBatch = store.apply(
            RenderCommit(tabID: 1, sequence: 2, ops: [
                .setAttribute(nodeID: 2, name: "k", value: "v"),
                .insertSubtree(parentID: 2, previousSiblingID: nil, node: dupInternal),
            ])
        ) {
            // expected
        } else {
            Issue.record("Expected .invalidBatch for intra-subtree duplicate IDs")
        }
        #expect(store.lastSequence == 1)
        #expect(store.node(for: 2)?.attributeValue(for: "k") == nil)
        #expect(store.node(for: 95) == nil)
        #expect(store.node(for: 96) == nil)
        #expect(store.nodeCount == 6)
    }

    @Test("insertSubtree rejects colliding descendant IDs atomically without mutating live tree")
    func insertSubtreeRejectsDescendantCollisionsAtomically() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )

        // Add third sibling 7 under VStack(2) -> children [3, 5, 7].
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [.insertSubtree(parentID: 2, previousSiblingID: 5, node: FyreSubtreeNode(id: 7, kind: .element, tagName: "Text"))]
                )
            ) == .applied
        )
        let vstack = try #require(store.node(for: 2))
        #expect(vstack.children.map(\.id) == [3, 5, 7])

        // Attempting to insert a subtree containing live descendant ID 4 must fail atomically.
        let collidingDescendant = FyreSubtreeNode(
            id: 80,
            kind: .element,
            tagName: "HStack",
            children: [FyreSubtreeNode(id: 4, kind: .text, textValue: "Colliding Leaf")]
        )
        if case .invalidBatch = store.apply(
            RenderCommit(
                tabID: 1,
                sequence: 3,
                ops: [
                    .setAttribute(nodeID: 7, name: "mutated", value: "true"),
                    .insertSubtree(parentID: 2, previousSiblingID: 5, node: collidingDescendant),
                ]
            )
        ) {
            // expected
        } else {
            Issue.record("Expected .invalidBatch for colliding descendant ID")
        }

        #expect(store.lastSequence == 2)
        #expect(vstack.children.map(\.id) == [3, 5, 7])
        #expect(store.node(for: 7)?.attributeValue(for: "mutated") == nil)
        #expect(store.node(for: 80) == nil)
        #expect(store.node(for: 4)?.parent === store.node(for: 3))
        #expect(store.node(for: 4)?.textValue == "First")
    }

    @Test("A full copy with a number that has already been applied is ignored")
    func oldCopyIsIgnored() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 2, ops: [.setText(nodeID: 4, text: "Current")])
            ) == .applied
        )

        let staleRoot = FyreSubtreeNode(id: 999, kind: .document)
        let duplicateEqual = store.apply(
            RenderCommit(tabID: 1, sequence: 2, ops: [.resetDocument(root: staleRoot)])
        )
        #expect(duplicateEqual == .ignoredDuplicate)
        #expect(store.root?.id == 1)
        #expect(store.node(for: 4)?.textValue == "Current")

        let staleLower = store.apply(
            RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: staleRoot)])
        )
        #expect(staleLower == .ignoredDuplicate)
        #expect(store.root?.id == 1)
    }

    @Test("An attribute never changes a control, neither its value nor its limits")
    func attributesLeaveValuesAlone() throws {
        let store = FyreNodeStore()
        let controlsRoot = FyreSubtreeNode(
            id: 1,
            kind: .document,
            children: [
                FyreSubtreeNode(
                    id: 10,
                    kind: .element,
                    tagName: "TextField",
                    attributes: ["value": "Ada"],
                    controlState: .text(value: "Ada", selectionStart: 3, selectionEnd: 3)
                ),
                FyreSubtreeNode(
                    id: 11,
                    kind: .element,
                    tagName: "Toggle",
                    attributes: ["isOn": "true"],
                    controlState: .checked(true)
                ),
                FyreSubtreeNode(
                    id: 12,
                    kind: .element,
                    tagName: "Slider",
                    attributes: ["value": "50", "min": "0", "max": "100", "step": "5"],
                    controlState: .numeric(value: 50, min: 0, max: 100, step: 5)
                ),
                FyreSubtreeNode(
                    id: 13,
                    kind: .element,
                    tagName: "Picker",
                    attributes: ["selection": "a"],
                    controlState: .selection(values: ["a"])
                ),
                FyreSubtreeNode(
                    id: 14,
                    kind: .element,
                    tagName: "DisclosureGroup",
                    attributes: ["isExpanded": "false"],
                    controlState: .checked(false)
                ),
            ]
        )

        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: controlsRoot)])) == .applied)

        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [
                        .setAttribute(nodeID: 10, name: "value", value: "Grace"),
                        .setAttribute(nodeID: 11, name: "isOn", value: "false"),
                        .setAttribute(nodeID: 12, name: "value", value: "75"),
                        .setAttribute(nodeID: 12, name: "max", value: "200"),
                        .setAttribute(nodeID: 13, name: "selection", value: "b"),
                        .setAttribute(nodeID: 14, name: "isExpanded", value: "true"),
                    ]
                )
            ) == .applied
        )

        #expect(store.node(for: 10)?.controlState == .text(value: "Ada", selectionStart: 3, selectionEnd: 3))
        #expect(store.node(for: 11)?.controlState == .checked(true))
        #expect(store.node(for: 12)?.controlState == .numeric(value: 50, min: 0, max: 100, step: 5))
        #expect(store.node(for: 13)?.controlState == .selection(values: ["a"]))
        #expect(store.node(for: 14)?.controlState == .checked(false))

        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 3,
                    ops: [
                        .removeAttribute(nodeID: 10, name: "value"),
                        .removeAttribute(nodeID: 12, name: "max"),
                        .removeAttribute(nodeID: 13, name: "selection"),
                    ]
                )
            ) == .applied
        )
        #expect(store.node(for: 10)?.controlState == .text(value: "Ada", selectionStart: 3, selectionEnd: 3))
        #expect(store.node(for: 12)?.controlState == .numeric(value: 50, min: 0, max: 100, step: 5))
        #expect(store.node(for: 13)?.controlState == .selection(values: ["a"]))
    }

    @Test("A full copy keeps the nodes that the page still has, and lets go of the others")
    func copyKeepsNodes() throws {
        func document(_ children: [FyreSubtreeNode]) -> RenderOp {
            .resetDocument(root: FyreSubtreeNode(id: 1, kind: .document, children: children))
        }
        func element(_ id: FyreNodeID, _ tagName: String, _ children: [FyreSubtreeNode] = []) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: tagName, children: children)
        }
        let geometry = GeometrySnapshot()
        let store = FyreNodeStore(geometry: geometry)
        store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [
            document([element(2, "VStack", [element(3, "TextField"), element(4, "Divider")]), element(5, "HStack")]),
            .setFocus(nodeID: 3),
        ]))
        let kept = try [1, 2, 3].map { try #require(store.node(for: $0)) }
        let removed = try [4, 5].map { try #require(store.node(for: $0)) }
        for id in 1...5 as ClosedRange<FyreNodeID> {
            geometry.updateNode(id, frame: FyreRect(x: 0, y: 0, width: 1, height: 1), isRendered: true)
        }

        // The text field moves out of the stack. 6 is new.
        store.apply(RenderCommit(tabID: 1, sequence: 7, ops: [
            document([element(3, "TextField"), element(2, "VStack", [element(6, "Divider")])]),
        ]))
        #expect(store.root === kept[0])
        #expect(kept.allSatisfy { store.node(for: $0.id) === $0 })
        #expect(store.root?.children.map(\.id) == [3, 2])
        #expect(kept[2].parent === kept[0])
        #expect(kept[1].children.map(\.id) == [6])
        #expect(store.focusedNodeID == 3)
        #expect(removed.allSatisfy { store.node(for: $0.id) == nil && $0.parent == nil })
        #expect(store.nodeCount == 4)
        #expect((1...6).filter { geometry.isRendered($0) } == [1, 2, 3])

        store.apply(RenderCommit(tabID: 1, sequence: 8, ops: [document([])]))
        #expect(store.focusedNodeID == nil)
    }

    @Test("The elements of a full copy know what their views have to keep")
    func copyKnowsWhatToKeep() {
        func element(_ id: FyreNodeID, _ tagName: String, _ children: [FyreSubtreeNode] = []) -> FyreSubtreeNode {
            FyreSubtreeNode(id: id, kind: .element, tagName: tagName, children: children)
        }
        let store = FyreNodeStore()
        let field = element(2, "TextField")
        // The field is new, then it moves into another stack, and then below 40 of them.
        let deepest = (100..<140).reduce(field) { element($1, "HStack", [$0]) }
        let pages = [element(1, "VStack", [field]), element(1, "VStack", [element(3, "HStack", [field])]), deepest]
        for (index, page) in pages.enumerated() {
            store.apply(RenderCommit(tabID: 1, sequence: UInt64(index + 1), ops: [.resetDocument(root: page)]))
            #expect(store.root?.stateToKeep == .input)
            #expect(store.node(for: 3)?.stateToKeep == (index == 1 ? .input : nil))
            #expect(store.node(for: 2)?.stateToKeep == (index < 2 ? .input : []))
        }
    }

    @Test("Observable nodeCount tracks changes")
    func observableNodeCount() {
        let store = FyreNodeStore()
        let countChanged = ObservationFlag()
        withObservationTracking {
            _ = store.nodeCount
        } onChange: {
            countChanged.mark()
        }

        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])) == .applied)
        #expect(countChanged.value == true)
        #expect(store.nodeCount == 6)

        store.shrinkIfNeeded()
        #expect(store.node(for: 3) != nil)
    }

    @Test("Updating unrelated attributes on a child does NOT invalidate parent nonTemplateChildren or stableRenderID")
    func observableParentIsolationOnChildAttributeUpdate() throws {
        let store = FyreNodeStore()
        #expect(
            store.apply(
                RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: makeBasicTree())])
            ) == .applied
        )
        let vstack = try #require(store.node(for: 2))

        let parentInvalidated = ObservationFlag()
        withObservationTracking {
            let children = vstack.nonTemplateChildren()
            _ = children.map(\.stableRenderID)
        } onChange: {
            parentInvalidated.mark()
        }

        // Mutating style/value/disabled on child #3 must NOT invalidate parent container tracking.
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 2,
                    ops: [
                        .setAttribute(nodeID: 3, name: "style", value: "opacity(0.5)"),
                        .setAttribute(nodeID: 3, name: "value", value: "abc"),
                        .setAttribute(nodeID: 3, name: "disabled", value: "true"),
                    ]
                )
            ) == .applied
        )
        #expect(parentInvalidated.value == false)
        #expect(store.node(for: 3)?.isDisabled == true)

        // Mutating "template" on child #3 DOES invalidate parent container tracking.
        #expect(
            store.apply(
                RenderCommit(
                    tabID: 1,
                    sequence: 3,
                    ops: [.setAttribute(nodeID: 3, name: "template", value: "header")]
                )
            ) == .applied
        )
        #expect(parentInvalidated.value == true)
        #expect(vstack.nonTemplateChildren().map(\.id) == [5])
    }

    @Test("renderableNonTemplateChildren filters whatever shows nothing; duplicate stableRenderIDs disambiguate")
    func renderableChildrenAndDuplicateStableRenderIDDisambiguation() {
        let parent = FyreNode(
            id: 1,
            kind: .element,
            tagName: "VStack",
            children: [
                FyreNode(id: 2, kind: .comment, textValue: "ignored"),
                FyreNode(id: 3, kind: .template, tagName: "template"),
                FyreNode(id: 4, kind: .text, textValue: "   \n\t  "),
                FyreNode(id: 5, kind: .element, tagName: "Text", attributes: ["template": "header"]),
                FyreNode(id: 6, kind: .text, textValue: "Visible"),
                FyreNode(id: 7, kind: .element, tagName: "NavigationStack"),
                FyreNode(id: 8, kind: .element, tagName: "NavigationStack"),
                FyreNode(id: 9, kind: .element, tagName: "Text", attributes: ["id": "dup"]),
                FyreNode(id: 10, kind: .element, tagName: "Text", attributes: ["id": "dup"]),
                FyreNode(id: 11, kind: .element, tagName: "style"),
                FyreNode(id: 12, kind: .element, tagName: "script"),
                FyreNode(id: 13, kind: .element, tagName: "FontFace"),
            ]
        )

        #expect(parent.renderableNonTemplateChildren().map(\.id) == [6, 7, 8, 9, 10])

        let disambiguated = FyreNode.disambiguatedChildren(parent.nonTemplateChildren())
        let ids = disambiguated.map(\.renderID)
        #expect(Set(ids).count == ids.count)
        // First occurrence of each preserves its exact canonical stableRenderID.
        #expect(disambiguated.first(where: { $0.node.id == 7 })?.renderID == "el:NavigationStack")
        #expect(disambiguated.first(where: { $0.node.id == 8 })?.renderID != "el:NavigationStack")
        #expect(disambiguated.first(where: { $0.node.id == 9 })?.renderID == "el:Text:dup")
        #expect(disambiguated.first(where: { $0.node.id == 10 })?.renderID != "el:Text:dup")
    }

    @Test("Deep 2,500-node tree builds, is copied, reads textContent, and tears down without stack overflow")
    func deepTreeIterativeOperationsSurviveWithoutStackOverflow() throws {
        let depth = 2_500
        var leaf = FyreSubtreeNode(id: FyreNodeID(depth + 1), kind: .text, textValue: "DeepEnd")
        for level in stride(from: depth, through: 1, by: -1) {
            leaf = FyreSubtreeNode(
                id: FyreNodeID(level),
                kind: level == 1 ? .document : .element,
                tagName: level == 1 ? "" : "VStack",
                children: [leaf]
            )
        }

        let store = FyreNodeStore()
        #expect(store.apply(RenderCommit(tabID: 1, sequence: 1, ops: [.resetDocument(root: leaf)])) == .applied)
        #expect(store.nodeCount == depth + 1)

        let root = try #require(store.root)
        #expect(root.textContent == "DeepEnd")

        #expect(root.copy().textContent == "DeepEnd")

        store.reset()
        #expect(store.nodeCount == 0)
        #expect(store.root == nil)
    }
}
