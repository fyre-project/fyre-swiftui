import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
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
        ("reorderable(collectionID: .three)", "collectionID"), ("reorderable(id: 3)", "id"),
        ("reorderContainer(move: click)", "move"), ("reorderContainer(isEnabled: 2)", "isEnabled"),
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
        for payload in [#"URL(string: "file:///etc/hosts")"#, "[1, 2]"] {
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
        ("dragContainer(in: .three)", "in"), ("draggable(containerItemID: .three)", "containerItemID"),
        (#"dragContainerSelection("a")"#, "selection"), ("dragConfiguration(allowMove: 2)", "allowMove"),
        ("dropConfiguration(operation: .swap)", "operation"), ("onDragSessionUpdated(.moved)", "event name"),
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

    @Test("Arrangements, hinges and bars of OS 27.1, wrong", arguments: [
        ("arrangementViewStyle(.stacked)", "style"), ("arrangementViewStyle(.automatic.axes(.vertical))", "style"),
        ("overlayArrangementEdge(.center)", "edge"), ("splitArrangementLayoutRatio(.half)", "ratio"),
        ("splitArrangementLayoutRatio(0.3, idealVertical: 0.5)", "idealVertical"),
        ("splitArrangementLayoutSize(idealWidth: .wide)", "idealWidth"),
        ("splitArrangementFixedLayoutSize(horizontal: 2)", "horizontal"), ("onHingeChange(isEnabled: 2)", "isEnabled"),
        ("onHingeChange(click)", "event name"), ("toolbarVerticalBehavior(.hidden)", "behavior"),
        ("toolbarVerticalCompressionBehavior(.tabs)", "behavior"), ("axisBehavior(.diagonal)", "behavior"),
    ])
    func wrongArrangements(style: String, argument: String) {
        #if canImport(SwiftUI, _version: 8.1)
        guard #available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *) else { return }
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("Bars and gestures of OS 27.3, wrong", arguments: [
        ("toolbarContainerBehavior(.global)", "behavior"), ("scrollGestureAxisLock(.free)", "lock"),
        ("directTouchSystemGesturesDisabled(2)", "prefersDisabled"),
    ])
    func wrongBarsAndGestures(style: String, argument: String) {
        #if os(macOS) && compiler(>=6.4.4)
        guard #available(macOS 27.3, *) else { return }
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
        #if !os(watchOS)
        guard #available(iOS 26, macOS 26, tvOS 26, visionOS 26, *) else { return }
        expectParses("realityViewLayoutBehavior(.fixedSize)")
        expectIssue("realityViewLayoutBehavior(.wide)", naming: "layoutOption")
        #endif
    }

    @Test("Turning the camera of a reality view")
    func realityViewCameraControls() {
        #if os(iOS) || os(macOS)
        for controls in ["none", "orbit", "pan", "tilt", "dolly"] {
            expectParses("realityViewCameraControls(.\(controls))")
        }
        expectIssue("realityViewCameraControls(.spin)", naming: "controls")
        expectIssue("realityViewCameraControls()", naming: "controls")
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

    @Test("Vision Pro: layout and drawing in space")
    func layoutInSpace() {
        #if os(visionOS)
        for style in [
            "padding3D()", "padding3D(20)", "padding3D(.front)", "padding3D([.front, .back], 20)",
            "padding3D(EdgeInsets3D(front: 20, back: 10))",
            "perspectiveRotationEffect(.degrees(45), axis: (x: 0, y: 1, z: 0))",
            "perspectiveRotationEffect(.degrees(45), axis: (0, 1, 0), anchor: .top, anchorZ: 4, perspective: 0.5)",
            "transform3DEffect(.identity)", "transform3DEffect(AffineTransform3D(translation: Vector3D(z: 20)))",
            "transform3DEffect(AffineTransform3D(scale: Size3D(width: 2, height: 1, depth: 1), "
                + "rotation: Rotation3D(angle: .degrees(30), axis: .y)))",
            "onGeometryChange3D()", "onGeometryChange3D(action: moved)",
        ] {
            expectParses(style)
        }
        expectIssue("padding3D(.lid, 2)", naming: "edges")
        expectIssue("padding3D(.front, .wide)", naming: "length")
        expectIssue("perspectiveRotationEffect(.degrees(45))", naming: "axis")
        expectIssue("transform3DEffect(.turned)", naming: "transform")
        expectIssue("onGeometryChange3D(action: click)", naming: "action")
        #endif
    }

    @Test("Vision Pro: hands and eyes")
    func handsAndEyes() {
        #if os(visionOS)
        for style in [
            "handPointerBehavior(.drawing)", "handPointerBehavior(.inactive)", "handPointerBehavior(nil)",
            "upperLimbVisibility(.hidden)", "hoverEffectGroup()", "hoverEffectGroup(in: cards)",
            #"hoverEffectGroup(id: "card", in: cards, behavior: .followsGroup)"#,
        ] {
            expectParses(style)
        }
        expectIssue("handPointerBehavior(.writing)", naming: "behavior")
        expectIssue("upperLimbVisibility(.gone)", naming: "visibility")
        expectIssue("hoverEffectGroup(id: .card, in: cards)", naming: "id")
        expectIssue(#"hoverEffectGroup(id: "card")"#, naming: "in")
        expectIssue("hoverEffectGroup(in: cards, behavior: .leads)", naming: "behavior")
        #endif
    }

    @Test("A page has no value of a type, so `navigationDestination(for:)` says what to use instead")
    func destinationForValue() {
        let style = "navigationDestination(for: String.self, destination: :order)"
        let messages = ModifierParser.parseStatic(style).issues.map(\.message)
        #expect(messages.count == 1 && messages[0].contains("navigationDestination(isPresented:"), "\(messages)")
        #expect(!FyreElementRegistry.standard().supportsModifierSignature(style))
    }

    @Test("Vision Pro: the space around a window")
    func aroundTheWindow() {
        #if os(visionOS)
        for style in [
            "cameraAnchor()", "cameraAnchor(isActive: false)", "onImmersionChange(immersed)",
            "onImmersionChange(initial: false, action: immersed)", "preferredSurroundingsEffect(.dark)",
            "preferredSurroundingsEffect(.dim(intensity: 0.5))", "preferredSurroundingsEffect(.colorMultiply(.red))",
            "preferredSurroundingsEffect(nil)", "volumeBaseplateVisibility(.hidden)",
        ] {
            expectParses(style)
        }
        expectIssue("cameraAnchor(isActive: 2)", naming: "isActive")
        expectIssue("onImmersionChange(click)", naming: "event name")
        expectIssue("preferredSurroundingsEffect(.black)", naming: "effect")
        expectIssue("volumeBaseplateVisibility(.gone)", naming: "visibility")
        #endif
    }

    @Test("Scrolling into view", arguments: [
        "onScrollVisibilityChange(shown)", "onScrollVisibilityChange(threshold: 0.9, shown)",
    ])
    func scrollVisibility(style: String) {
        expectParses(style)
    }

    @Test("Scrolling into view, wrong", arguments: [
        ("onScrollVisibilityChange(threshold: 2, shown)", "threshold"), ("onScrollVisibilityChange()", "event name"),
        ("onScrollVisibilityChange(click)", "event name"),
    ])
    func wrongScrollVisibility(style: String, argument: String) {
        expectIssue(style, naming: argument)
    }

    @Test("Pointers, keys and the Touch Bar of a Mac", arguments: [
        "pointerStyle(.default)", "pointerStyle(nil)", "pointerStyle(.horizontalText)", "pointerStyle(.verticalText)",
        "pointerStyle(.rectSelection)", "pointerStyle(.grabIdle)", "pointerStyle(.grabActive)", "pointerStyle(.link)",
        "pointerStyle(.zoomIn)", "pointerStyle(.zoomOut)", "pointerStyle(.columnResize)", "pointerStyle(.rowResize)",
        "pointerStyle(.columnResize(directions: .leading))", "pointerStyle(.rowResize(directions: [.up, .down]))",
        "pointerStyle(.frameResize(position: .top))", "pointerStyle(.frameResize(position: .bottomTrailing))",
        "pointerStyle(.frameResize(position: .leading, directions: .inward))",
        "pointerStyle(.frameResize(position: .topLeading, directions: [.inward, .outward]))",
        #"pointerStyle(.image(Image(systemName: "star"), hotSpot: .center))"#,
        "onModifierKeysChanged(held)", "onModifierKeysChanged(mask: [.option, .shift], initial: false, held)",
        "onMoveCommand(perform: moved)", "touchBar(:bar)",
    ])
    func macInput(style: String) {
        #if os(macOS)
        expectParses(style)
        #endif
    }

    @Test("Pointers, keys and the Touch Bar of a Mac, wrong", arguments: [
        ("pointerStyle(.hand)", "style"), ("pointerStyle()", "style"), ("pointerStyle(.frameResize(position: .middle))", "style"),
        ("pointerStyle(.columnResize(directions: .up))", "style"), ("pointerStyle(.shape(.circle, size: .zero))", "style"),
        ("onModifierKeysChanged(mask: .hyper, held)", "mask"), ("onModifierKeysChanged(initial: 2, held)", "initial"),
        ("onModifierKeysChanged()", "event name"), ("onMoveCommand(perform: click)", "perform"),
        ("touchBar()", "content"), ("touchBar(3)", "content"),
    ])
    func wrongMacInput(style: String, argument: String) {
        #if os(macOS)
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("A search selection", arguments: ["searchSelection(attr(picked))"])
    func searchSelection(style: String) {
        #if os(iOS) || os(macOS) || os(visionOS)
        guard #available(iOS 26, macOS 26, visionOS 26, *) else { return }
        expectParses(style)
        expectIssue("searchSelection(3)", naming: "selection")
        #endif
    }

    @Test("The focus of VoiceOver", arguments: [
        "accessibilityFocused(attr(isFocused))", #"accessibilityFocused(attr(focus), equals: "error")"#,
        "accessibilityFocused(attr(focus), equals: .error)", "accessibilityFocused(attr(isFocused), technologies: .voiceOver)",
        "accessibilityFocused(attr(focus), equals: .error, technologies: [.voiceOver, .switchControl])",
    ])
    func voiceOverFocus(style: String) {
        expectParses(style)
    }

    @Test("The focus of VoiceOver, wrong", arguments: [
        ("accessibilityFocused(true)", "binding"), ("accessibilityFocused(attr(focus), equals: [1])", "equals"),
        ("accessibilityFocused(attr(isFocused), technologies: .braille)", "technologies"),
    ])
    func wrongVoiceOverFocus(style: String, argument: String) {
        expectIssue(style, naming: argument)
    }

    @Test("Where VoiceOver starts")
    func defaultVoiceOverFocus() {
        guard #available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *) else { return }
        expectParses(#"accessibilityDefaultFocus(attr(focus), "error")"#)
        expectParses("accessibilityDefaultFocus(attr(focus), .error)")
        expectIssue("accessibilityDefaultFocus(attr(focus))", naming: "value")
        expectIssue("accessibilityDefaultFocus(.error, .error)", naming: "binding")
    }

    @Test("The pointer of visionOS")
    func visionPointer() {
        #if os(visionOS)
        expectParses("pointerStyle(.default)")
        expectParses("pointerStyle(.shape(.circle, size: CGSize(width: 20, height: 20)))")
        expectParses("pointerStyle(.shape(.rect(cornerRadius: 4), eoFill: true, size: CGSize(width: 20, height: 8)))")
        expectIssue("pointerStyle(.shape(.circle))", naming: "style")
        #endif
    }

    @Test("The remote of Apple TV", arguments: [
        "pageCommand(value: attr(page), in: 0...9)", "pageCommand(value: attr(page), in: 1...9, step: 2)",
        "onMoveCommand(perform: moved)", "onLongTouchGesture(perform: pressed)",
        "onLongTouchGesture(minimumDuration: 1, perform: pressed, onTouchingChanged: pressing)",
        "continuityDevicePicker(isPresented: attr(open))",
        "continuityDevicePicker(isPresented: attr(open), onDidConnect: connected)",
    ])
    func remote(style: String) {
        #if os(tvOS)
        expectParses(style)
        #endif
    }

    @Test("The remote of Apple TV, wrong", arguments: [
        ("pageCommand(value: 1, in: 0...3)", "value"), ("pageCommand(value: attr(page), in: 3)", "in"),
        ("pageCommand(value: attr(page), in: 0...3, step: 0)", "step"), ("onLongTouchGesture(perform: click)", "perform"),
        ("onLongTouchGesture(minimumDuration: -1, perform: pressed)", "minimumDuration"),
        ("onLongTouchGesture(onTouchingChanged: click, perform: pressed)", "onTouchingChanged"),
        ("continuityDevicePicker(isPresented: true)", "isPresented"),
        ("continuityDevicePicker(isPresented: attr(open), onDidConnect: click)", "onDidConnect"),
    ])
    func wrongRemote(style: String, argument: String) {
        #if os(tvOS)
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("The camera button", arguments: [
        "onCameraCaptureEvent(action: shot)", "onCameraCaptureEvent(isEnabled: false, action: shot)",
        "onCameraCaptureEvent(primaryAction: shot, secondaryAction: other)",
        "onCameraCaptureEvent(defaultSoundDisabled: true, action: shot)",
        "onCameraCaptureEvent(defaultSoundDisabled: true, primaryAction: shot, secondaryAction: other)",
    ])
    func cameraButton(style: String) {
        #if os(iOS)
        expectParses(style)
        #endif
    }

    @Test("The camera button, wrong", arguments: [
        ("onCameraCaptureEvent()", "action"), ("onCameraCaptureEvent(action: click)", "action"),
        ("onCameraCaptureEvent(primaryAction: shot)", "secondaryAction"),
        ("onCameraCaptureEvent(isEnabled: 1, action: shot)", "isEnabled"),
        ("onCameraCaptureEvent(defaultSoundDisabled: 1, action: shot)", "defaultSoundDisabled"),
    ])
    func wrongCameraButton(style: String, argument: String) {
        #if os(iOS)
        expectIssue(style, naming: argument)
        #endif
    }

    @Test("A title that the user can edit")
    func editableTitle() {
        expectParses("navigationTitle(editing: attr(title))")
        expectIssue(#"navigationTitle(editing: "Draft")"#, naming: "editing")
        expectIssue(#"navigationTitle("Draft", editing: attr(title))"#, naming: "editing")
    }

    #if os(macOS)
    @Test("A window shows the title that the user can edit")
    func editableTitleOfWindow() async throws {
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()
        var nextID: FyreNodeID = 1
        let page = #"<Text title="Draft" style="navigationTitle(editing: attr(title))">Text</Text>"#
        host.emitOps(tabID: session.id, ops: [
            .resetDocument(root: try LocalVMLParser.parse(page, startingNodeID: &nextID)),
        ])
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        defer { window.close() }
        window.hosting.sceneBridgingOptions = .title
        let isShown = await waitUntil { window.window.title == "Draft" }
        #expect(isShown)

        let text = try #require(session.store.root?.children.first { $0.tagName == "Text" })
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: text.id, name: "title", value: "Final")])
        let hasChanged = await waitUntil { window.window.title == "Final" }
        #expect(hasChanged)
        await engine.shutdown()
    }
    #endif

    @Test("Keys: more of them, and their phases")
    func keys() {
        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        for style in [
            "onKeyPress(.return, phases: .up, action: sent)", #"onKeyPress(keys: [.upArrow, "j"], action: step)"#,
            "onKeyPress(characters: .decimalDigits, phases: [.down, .repeat], action: typed)",
            #"onKeyPress(characters: CharacterSet(charactersIn: "+-"), action: typed)"#,
            "onKeyPress(phases: .all, action: typed)", "onKeyPress(action: typed)",
        ] {
            expectParses(style)
        }
        expectIssue("onKeyPress(.return, phases: .sometimes)", naming: "phases")
        expectIssue("onKeyPress(keys: .return)", naming: "keys")
        expectIssue(#"onKeyPress(characters: "abc")"#, naming: "characters")
        expectIssue("onKeyPress(.return, keys: [.tab])", naming: "keys")
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        expectParses(#"keyboardShortcut("[", localization: .withoutMirroring)"#)
        expectParses(#"keyboardShortcut("s", modifiers: [.command, .shift], localization: .custom)"#)
        expectParses("keyboardShortcut(.return, modifiers: [], localization: .automatic)")
        expectIssue(#"keyboardShortcut("s", localization: .never)"#, naming: "localization")
        expectIssue("keyboardShortcut(.defaultAction, localization: .custom)", naming: "key")
        #endif
    }

    @Test("What a view with the focus takes part in")
    func interactions() {
        expectParses("focusable(interactions: .edit)")
        expectParses("focusable(false, interactions: [.activate, .edit])")
        expectParses("focusable(interactions: .automatic)")
        expectIssue("focusable(interactions: .click)", naming: "interactions")
    }

    @Test("Where a tap or the pointer was, and what made the gesture")
    func places() {
        expectParses(#"coordinateSpace(.named("board"))"#)
        #if os(iOS) || os(macOS) || os(watchOS) || os(visionOS)
        expectParses(#"onTapGesture(coordinateSpace: .named("board"), perform: placed)"#)
        expectParses("onTapGesture(count: 2, coordinateSpace: .global, perform: placed)")
        expectIssue("onTapGesture(coordinateSpace: .page)", naming: "coordinateSpace")
        #endif
        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        expectParses("onContinuousHover(coordinateSpace: .global, perform: hovered)")
        expectIssue("onContinuousHover(coordinateSpace: 3)", naming: "coordinateSpace")
        #endif
        guard #available(iOS 27, macOS 27, tvOS 27, watchOS 27, visionOS 27, *) else { return }
        expectParses("onTapGesture(inputKinds: .pencil, perform: placed)")
        expectIssue("onTapGesture(inputKinds: .thumb)", naming: "inputKinds")
        #if !os(tvOS)
        expectParses("onLongPressGesture(inputKinds: [.pencil, .directTouch], perform: held)")
        expectParses("onLongPressGesture(minimumDuration: 1, maximumDistance: 20, inputKinds: .pointer)")
        expectIssue("onLongPressGesture(inputKinds: .thumb)", naming: "inputKinds")
        #endif
    }

    @Test("Vision Pro: a hover effect in a group")
    func hoverEffectInAGroup() {
        #if os(visionOS)
        expectParses(#"hoverEffect(.highlight, in: HoverEffectGroup(id: "card", in: cards))"#)
        expectParses("hoverEffect(.lift, in: HoverEffectGroup(cards, behavior: .followsGroup), isEnabled: false)")
        expectParses("hoverEffect(.automatic, in: nil)")
        expectIssue("hoverEffect(.highlight, in: cards)", naming: "in")
        expectIssue("hoverEffect(in: HoverEffectGroup(cards))", naming: "effect")
        #endif
    }

    @Test("Search: whether it shows, and where its suggestions do")
    func search() {
        #if os(iOS) || os(macOS) || os(visionOS)
        for style in [
            "searchable(text: attr(query), isPresented: attr(searching))",
            "searchable(text: attr(query), tokens: attr(tokens), isPresented: attr(searching), token: :token)",
            "searchable(text: attr(query), tokens: attr(tokens), suggestedTokens: attr(more), isPresented: attr(on), token: :token)",
        ] {
            expectParses(style)
        }
        expectIssue("searchable(text: attr(query), isPresented: true)", naming: "isPresented")
        #endif
        expectParses("searchSuggestions(.hidden, for: .content)")
        expectParses("searchSuggestions(.automatic, for: [.menu, .content])")
        expectIssue("searchSuggestions(.hidden, for: .sidebar)", naming: "for")
        expectIssue("searchSuggestions(for: .menu)", naming: "visibility")
    }

    @Test("Sheets and popovers: the height that is chosen, and where a popover hangs")
    func sheetsAndPopovers() {
        expectParses("presentationDetents([.medium, .large], selection: attr(detent))")
        expectParses("presentationDetents(.height(200), selection: attr(detent, .medium))")
        expectIssue("presentationDetents([.medium], selection: .large)", naming: "selection")
        #if os(iOS) || os(macOS) || os(visionOS)
        for style in [
            "popover(isPresented: attr(shown), attachmentAnchor: .rect(.bounds), content: :tip)",
            "popover(isPresented: attr(shown), attachmentAnchor: .point(.trailing), arrowEdge: .bottom, content: :tip)",
            "popover(isPresented: attr(shown), arrowEdge: nil, content: :tip)",
            "popover(isPresented: attr(shown), attachmentAnchor: .rect(.rect(CGRect(x: 1, y: 2, width: 3, height: 4))), content: :tip)",
        ] {
            expectParses(style)
        }
        expectIssue("popover(isPresented: attr(shown), attachmentAnchor: .top, content: :tip)", naming: "attachmentAnchor")
        expectIssue("popover(isPresented: attr(shown), arrowEdge: .all, content: :tip)", naming: "arrowEdge")
        #endif
    }

    @Test("Bars: what to take out of one, and an accessory that can be off")
    func bars() {
        expectParses("toolbar(removing: .sidebarToggle)")
        expectParses("toolbar(removing: nil)")
        #if !os(tvOS) && !os(watchOS)
        expectParses("toolbar(removing: .title)")
        if #available(iOS 26, macOS 26, visionOS 26, *) { expectParses("toolbar(removing: .search)") }
        #endif
        expectIssue("toolbar(removing: .bottomBar)", naming: "removing")
        #if os(visionOS)
        expectParses("toolbar(.hidden, for: .navigationBar)")
        expectIssue("toolbar(.gone, for: .navigationBar)", naming: "visibility")
        #endif
        #if os(iOS)
        guard #available(iOS 26.1, *) else { return }
        expectParses("tabViewBottomAccessory(isEnabled: false, content: :player)")
        expectIssue("tabViewBottomAccessory(isEnabled: 2, content: :player)", naming: "isEnabled")
        #endif
    }

    @Test("Layout: margins, anchors, the safe area and padding")
    func layout() {
        expectParses("defaultScrollAnchor(.bottom, for: .initialOffset)")
        expectParses("defaultScrollAnchor(nil, for: .sizeChanges)")
        expectParses("defaultScrollAnchor(.center, for: .alignment)")
        expectIssue("defaultScrollAnchor(.top, for: .top)", naming: "for")
        expectParses("scenePadding(.minimum)")
        expectParses("scenePadding(.minimum, edges: .horizontal)")
        expectIssue("scenePadding(.minimum, edges: .middle)", naming: "edges")
        if #available(iOS 27, macOS 27, tvOS 27, watchOS 27, visionOS 27, *) {
            expectParses("ignoresSafeArea(alignment: .top)")
            expectParses("ignoresSafeArea(.container, edges: .bottom, alignment: nil)")
            expectIssue("ignoresSafeArea(alignment: .middle)", naming: "alignment")
        }
        #if canImport(SwiftUI, _version: 8.1)
        if #available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *) {
            expectParses("contentMargins(for: .container)")
            expectParses("contentMargins(for: .container, edges: .horizontal, alignment: .leading)")
            expectIssue("contentMargins(for: .container, alignment: .middle)", naming: "alignment")
        }
        #endif
    }

    @Test("Several files, rows, and what a document looks like when it is shared")
    func filesRowsAndDocuments() {
        #if os(iOS) || os(macOS) || os(visionOS)
        expectParses("fileMover(isPresented: attr(moving), files: ['a', 'b'], onCompletion: moved)")
        expectIssue("fileMover(isPresented: attr(moving), files: 3)", naming: "files")
        expectIssue("fileMover(isPresented: attr(moving), file: 'a', files: ['b'])", naming: "files")
        expectParses("fileExporter(isPresented: attr(saving), items: ['a', 'b'], contentTypes: [.plainText], onCompletion: saved)")
        expectIssue("fileExporter(isPresented: attr(saving), items: 'a')", naming: "items")
        expectIssue("fileExporter(isPresented: attr(saving), items: ['a'], defaultFilename: 'a.txt')", naming: "defaultFilename")
        #endif
        #if !os(tvOS)
        let address = #"URL(string: "https://fyre.dev")"#
        for preview in [
            #"SharePreview("Report")"#, #"SharePreview("Report", icon: Image(systemName: "doc"))"#,
            #"SharePreview("Report", image: Image("map"))"#, #"SharePreview("Report", image: Image("map"), icon: Image("map"))"#,
        ] {
            expectParses("navigationDocument(\(address), preview: \(preview))")
        }
        expectIssue("navigationDocument(\(address), preview: 3)", naming: "preview")
        #endif
        if #available(iOS 26, macOS 26, tvOS 26, watchOS 26, visionOS 26, *) {
            expectParses("listRowInsets(.horizontal, 20)")
            expectParses("listRowInsets(.all, nil)")
            expectIssue("listRowInsets(.middle, 4)", naming: "edges")
            expectIssue("listRowInsets(.leading, .infinity)", naming: "length")
        }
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
