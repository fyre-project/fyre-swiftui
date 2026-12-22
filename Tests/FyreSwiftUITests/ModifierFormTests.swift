import Testing
import FyreSwiftUI
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

/// What a page can write in the modifiers of OS 26 and 27, and what a warning names when it cannot.
@MainActor
@Suite("Forms of new modifiers", .oneAtATime)
struct ModifierFormTests {
    @Test("Reordering", arguments: [
        "reorderable()", #"reorderable(collectionID: "todo")"#, "reorderContainer()",
        "reorderContainer(move: reordered)", "reorderContainer(isEnabled: false, move: reordered)",
    ])
    func reordering(style: String) {
        #if !os(tvOS)
        guard #available(iOS 27, macOS 27, watchOS 27, visionOS 27, *) else { return }
        expectParses(style)
        #endif
    }

    @Test("Reordering, wrong", arguments: [
        ("reorderable(collectionID: 3)", "collectionID"), ("reorderable(id: 3)", "id"),
        ("reorderContainer(move: click)", "move"), ("reorderContainer(isEnabled: 1)", "isEnabled"),
    ])
    func wrongReordering(style: String, argument: String) {
        #if !os(tvOS)
        guard #available(iOS 27, macOS 27, watchOS 27, visionOS 27, *) else { return }
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("Dragging several items", arguments: [
        "dragContainer()", "dragContainer(in: cards)", #"draggable(containerItemID: "a")"#,
        #"draggable(containerItemID: "a", containerNamespace: cards)"#, #"dragContainerSelection(["a", "b"])"#,
        #"dragContainerSelection([], containerNamespace: cards)"#, "dragConfiguration(allowMove: true)",
        "dragConfiguration(allowMove: true, allowDelete: true)", "dropConfiguration(operation: .move)",
        "onDragSessionUpdated(sessionChanged)", "onDropSessionUpdated(sessionChanged)",
    ])
    func draggingSeveral(style: String) {
        #if os(iOS) || os(macOS) || os(visionOS)
        guard #available(iOS 27, macOS 26, visionOS 27, *) else { return }
        expectParses(style)
        #endif
    }

    @Test("Dragging several items, wrong", arguments: [
        ("dragContainer(in: 3)", "in"), ("draggable(containerItemID: 3)", "containerItemID"),
        (#"dragContainerSelection("a")"#, "selection"), ("dragConfiguration(allowMove: 1)", "allowMove"),
        ("dropConfiguration(operation: .swap)", "operation"), ("onDragSessionUpdated(3)", "event name"),
        ("onDropSessionUpdated(drop)", "event name"),
    ])
    func wrongDraggingSeveral(style: String, argument: String) {
        #if os(iOS) || os(macOS) || os(visionOS)
        guard #available(iOS 27, macOS 26, visionOS 27, *) else { return }
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("Previews of a drag", arguments: ["dragPreviewsFormation(.pile)", "dropPreviewsFormation(.none)"])
    func previews(style: String) {
        #if os(macOS)
        guard #available(macOS 26, *) else { return }
        expectParses(style)
        expectIssue(style.replacing(/\(.*\)/, with: "(.fan)"), naming: "formation")
        #endif
    }

    @Test("Sections of tabs")
    func sections() {
        guard #available(iOS 27, macOS 27, tvOS 27, watchOS 27, visionOS 27, *) else { return }
        expectParses("defaultSectionExpansion(.automatic)")
        expectIssue("defaultSectionExpansion(.open)", naming: "expansion")
        #if os(iOS) || os(visionOS)
        expectParses("defaultSectionExpansion(.collapsed)")
        expectParses("defaultSectionExpansion(.expanded)")
        #endif
    }

    private func expectParses(_ style: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let parsed = ModifierParser.parseStatic(style)
        #expect(parsed.issues.map(\.message) == [], sourceLocation: sourceLocation)
        #expect(!parsed.modifiers.isEmpty, sourceLocation: sourceLocation)
    }

    private func expectIssue(_ style: String, naming argument: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let messages = ModifierParser.parseStatic(style).issues.map(\.message)
        #expect(
            messages.count == 1 && messages[0].contains("'\(argument)'"),
            "\(style): \(messages)",
            sourceLocation: sourceLocation
        )
    }
}
