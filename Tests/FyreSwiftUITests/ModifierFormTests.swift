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
