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

    @Test("Dragging a text, an address or a picture")
    func dragging() {
        #if os(iOS) || os(macOS) || os(visionOS)
        for payload in [#""a""#, #"URL(string: "https://fyre.dev")"#, #"Image("map")"#, #"Image(systemName: "star")"#] {
            expectParses("draggable(\(payload))")
            expectParses("draggable(\(payload), preview: :card)")
        }
        // Dropped on the app itself, the address of a file would open the file.
        for payload in [#"URL(string: "file:///etc/hosts")"#, "3"] {
            expectIssue("draggable(\(payload))", naming: "payload")
        }
        #endif
    }

    @Test("Dragging several items", arguments: [
        "dragContainer()", "dragContainer(in: cards)", #"draggable(containerItemID: "a")"#,
        #"draggable(containerItemID: "a", containerNamespace: cards)"#, #"dragContainerSelection(["a", "b"])"#,
        #"dragContainerSelection([], containerNamespace: cards)"#, "dragConfiguration(allowMove: true)",
        "dropConfiguration(operation: .move)",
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

    @Test("A drag that may delete")
    func draggingToDelete() {
        #if os(macOS)
        guard #available(macOS 26, *) else { return }
        expectParses("dragConfiguration(allowMove: true, allowDelete: true)")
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

    @Test("Bars, presentations and fields of OS 27", arguments: [
        "defaultTabBarPlacement(.tabBar)", "presentationPlacement(.automatic)", "textInputBorderShape(.capsule)",
        "textInputBorderShape(.roundedRectangle)", "toolbarMinimizationBehavior(.automatic, for: .automatic)",
        "toolbarMinimizationRestoration(.automatic, for: .automatic)",
        "toolbarMinimizationSafeAreaAdjustment(.automatic, for: .automatic)", "swipeActionsContainer()",
    ])
    func bars(style: String) {
        #if !os(tvOS)
        guard #available(iOS 27, macOS 27, watchOS 27, visionOS 27, *) else { return }
        expectParses(style)
        #endif
    }

    @Test("Bars, presentations and fields of OS 27, wrong", arguments: [
        ("defaultTabBarPlacement(.top)", "placement"), ("presentationPlacement(.top)", "placement"),
        ("textInputBorderShape(.square)", "shape"), ("toolbarMinimizationBehavior(.sometimes, for: .automatic)", "behavior"),
        ("toolbarMinimizationBehavior(.automatic, for: .lid)", "for"),
        ("toolbarMinimizationRestoration(.never, for: .automatic)", "restoration"),
        ("toolbarMinimizationSafeAreaAdjustment(.on, for: .automatic)", "adjustment"),
    ])
    func wrongBars(style: String, argument: String) {
        #if !os(tvOS)
        guard #available(iOS 27, macOS 27, watchOS 27, visionOS 27, *) else { return }
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("What only iOS has")
    func onlyOnIOS() {
        #if os(iOS)
        guard #available(iOS 27, *) else { return }
        expectParses(#"documentLaunchTitle("Notes")"#)
        expectParses(#"documentLaunchSubtitle("All of them")"#)
        expectParses("sceneAccessory(content: :screen)")
        expectParses("toolbarOverflowMenu(content: :more)")
        expectParses("toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)")
        expectIssue("documentLaunchTitle(3)", naming: "title")
        expectIssue("sceneAccessory(content: 3)", naming: "content")
        expectIssue("toolbarOverflowMenu(content: 3)", naming: "content")
        #endif
    }

    @Test("Lines and text controls", arguments: [
        "lineHeight(.tight)", "lineHeight(AttributedString.LineHeight.loose)", "lineHeight(.multiple(factor: 1.5))",
        "lineHeight(.exact(points: 20))", "lineHeight(.leading(increase: 4))", "lineHeight(nil)",
        "textInputFormattingControlVisibility(.hidden, for: .all)",
        "textInputFormattingControlVisibility(.visible, for: [.all, .default])",
    ])
    func lines(style: String) {
        guard #available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *) else { return }
        expectParses(style)
    }

    @Test("Lines and text controls, wrong", arguments: [
        ("lineHeight(.huge)", "lineHeight"), ("lineHeight(.multiple(2))", "lineHeight"), ("lineHeight()", "lineHeight"),
        ("textInputFormattingControlVisibility(.off, for: .all)", "visibility"),
        ("textInputFormattingControlVisibility(.hidden, for: .lid)", "for"),
        ("textInputFormattingControlVisibility(.hidden)", "for"),
    ])
    func wrongLines(style: String, argument: String) {
        guard #available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *) else { return }
        expectIssue(style, naming: argument)
    }

    @Test("The layout of a reality view")
    func realityViewLayout() {
        #if os(visionOS)
        expectParses("realityViewLayoutBehavior(.fixedSize)")
        expectIssue("realityViewLayoutBehavior(.wide)", naming: "layoutOption")
        #endif
    }

    @Test("Views in three dimensions")
    func spatial() {
        #if os(visionOS)
        guard #available(visionOS 26, *) else { return }
        for style in [
            "aspectRatio3D(contentMode: .fit)", "aspectRatio3D(Size3D(width: 2, height: 1, depth: 1), contentMode: .fill)",
            "scaledToFit3D()", "scaledToFill3D()", "rotation3DLayout(.degrees(45), axis: .y)",
            "rotation3DLayout(.degrees(45), axis: (x: 0, y: 1, z: 0))", "breakthroughEffect(.subtle)",
            "presentationBreakthroughEffect(.prominent)", "preferredWindowClippingMargins(100)",
            "preferredWindowClippingMargins([.top, .front], 100)", "spatialOverlay(content: :label)",
            "spatialOverlay(alignment: .front, content: :label)", "manipulable()",
            "manipulable(operations: [.translate, .scale], inertia: .low, isEnabled: false, onChanged: moved)",
            "manipulable(using: handle)", "manipulationGesture(updating: handle, onChanged: moved)",
        ] {
            expectParses(style)
        }
        expectIssue("aspectRatio3D(2, contentMode: .fit)", naming: "aspectRatio")
        expectIssue("aspectRatio3D()", naming: "contentMode")
        expectIssue("rotation3DLayout(.degrees(45), axis: .w)", naming: "axis")
        expectIssue("breakthroughEffect(.loud)", naming: "effect")
        expectIssue("preferredWindowClippingMargins(.lid, 100)", naming: "edges")
        expectIssue("spatialOverlay(alignment: .lid, content: :label)", naming: "alignment")
        expectIssue("manipulable(operations: .bend)", naming: "operations")
        expectIssue("manipulationGesture()", naming: "updating")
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
