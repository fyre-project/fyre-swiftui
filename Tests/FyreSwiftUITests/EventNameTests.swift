import Foundation
import SwiftUI
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

/// A style must not be able to press a button: modifiers refuse the names of events that
/// the client and the engine use themselves.
@MainActor
@Suite("Names of events", .oneAtATime)
struct EventNameTests {

    /// Every modifier of this system that takes the name of an event. `§` stands for the name.
    static var styles: [String] {
        var styles = mostSystems
        if #available(macOS 26, *) {
            styles += ["onDragSessionUpdated(§)", "onDropSessionUpdated(§)"]
        }
        if #available(macOS 27, *) {
            styles.append("reorderContainer(move: §)")
        }
        // They need Xcode 27.3, too.
        #if (os(iOS) || os(macOS) || os(visionOS)) && compiler(>=6.4.4)
        if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) {
            styles += ["photosPickerOnPrimaryAction(§)", "photosPickerOnSecondaryAction(§)"]
        }
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        styles.append("contextMenu(menu: :slot, primaryAction: §)")
        #endif
        #if os(watchOS)
        styles += [
            "digitalCrownRotation(attr(value), onChange: §)", "digitalCrownRotation(attr(value), onIdle: §)",
        ]
        #endif
        #if os(tvOS)
        styles += [
            "onLongTouchGesture(perform: §)", "onLongTouchGesture(perform: rowShown, onTouchingChanged: §)",
            "continuityDevicePicker(isPresented: attr(shown), onDidConnect: §)", "onPlayPauseCommand(perform: §)"
        ]
        #elseif os(visionOS)
        styles += ["onImmersionChange(§)", "onVolumeViewpointChange(§)"]
        if #available(visionOS 26, *) {
            styles += [
                "manipulable(onChanged: §)", "manipulationGesture(updating: handle, onChanged: §)",
                "onWorldRecenter(action: §)"
            ]
        }
        #endif
        let registry = FyreElementRegistry.standard()
        return styles.filter { registry.hasAnyModifier(named: name(of: $0)) }
    }

    /// A style without its arguments.
    private static func name(of style: String) -> String { String(style.prefix { $0 != "(" }) }

    private static let mostSystems = [
        "accessibilityAction(action: §, label: name)",
        "accessibilityAction(perform: §)",
        #"accessibilityAction(named: "Mark", perform: §)"#,
        "accessibilityAdjustableAction(§)",
        "accessibilityScrollAction(§)",
        "accessibilityZoomAction(§)",
        "onAppear(perform: §)",
        "onChange(of: value, perform: §)",
        "onContinuousHover(perform: §)",
        "onDelete(perform: §)",
        "onDisappear(perform: §)",
        "onGeometryChange(for: .size, action: §)",
        "onHingeChange(§)",
        "onHingeChange(isEnabled: false, action: §)",
        #"onInsert(of: [.plainText], perform: §)"#,
        "onInteractiveResizeChange(action: §)",
        "onLongPressGesture(perform: §)",
        "onMove(perform: §)",
        "onScrollGeometryChange(action: §)",
        "onScrollPhaseChange(action: §)",
        "onScrollPhaseChange(§)",
        "onScrollTargetVisibilityChange(action: §)",
        "onSubmit(action: §)",
        "onTapGesture(perform: §)",
        "onScrollVisibilityChange(§)",
        "refreshable(action: §)",
        "renameAction(action: §)",
        "task(action: §)",
        "task(id: value, action: §)",
        #"userActivity("com.example.read", update: §)"#,
        "gesture(TapGesture().onEnded(§))",
        "gesture(DragGesture().onChanged(§))",
        "highPriorityGesture(TapGesture().onEnded(§))",
        "simultaneousGesture(DragGesture().onEnded(§))",
        "gesture(LongPressGesture().sequenced(before: DragGesture()).onEnded(§))",
        "gesture(LongPressGesture().sequenced(before: DragGesture().onEnded(§)))",
        "gesture(DragGesture().onChanged(§).simultaneously(with: TapGesture()))",
        "fileImporter(isPresented: attr(shown), allowedContentTypes: [.plainText], onCompletion: §)",
        "fileExporter(isPresented: attr(shown), item: 'a', onCompletion: §)",
        "fileMover(isPresented: attr(shown), onCompletion: §)",
        "onHover(perform: §)",
        "onKeyPress(.return, action: §)",
        "dropDestination(action: §)",
        "dropDestination(action: rowShown, isTargeted: §)",
        "onDrop(of: [.plainText], perform: §)",
        "onDrop(of: [.plainText], isTargeted: §, perform: rowShown)",
        "onPencilDoubleTap(perform: §)",
        "onPencilSqueeze(perform: §)",
        "exportableToServices('a', onEdit: §)",
        "exportsItemProviders([.plainText], onExport: 'a', onEdit: §)",
        "importableFromServices(action: §)",
        "importsItemProviders([.png], onImport: §)",
        "onCopyCommand('a', perform: §)",
        "onCutCommand('a', perform: §)",
        "onPasteCommand(of: [.plainText], perform: §)",
        #"onCommand("copy:", perform: §)"#,
        "onDeleteCommand(perform: §)",
        "onExitCommand(perform: §)",
        "onModifierKeysChanged(§)",
        "onMoveCommand(perform: §)",
        "pasteDestination(action: §)",
        "sheet(isPresented: attr(shown), content: :slot, onDismiss: §)",
        "fullScreenCover(isPresented: attr(shown), content: :slot, onDismiss: §)",
        "fileImporter(isPresented: attr(shown), allowedContentTypes: [.plainText], onCancellation: §)",
        "fileExporter(isPresented: attr(shown), item: 'a', onCancellation: §)",
        "fileMover(isPresented: attr(shown), onCancellation: §)",
        "onLongPressGesture(onPressingChanged: §)",
        "cuttable('a', action: §)",
        "swipeActions(content: :slot, onPresentationChanged: §)"
    ]

    @Test("Every modifier refuses the client's own names and takes any other")
    func everyModifier() {
        let parser = ModifierParser(registry: .standard())
        for style in Self.styles {
            for name in ["click", "Submit", "keydown", #""click""#] {
                let parsed = parser.parse(style.replacingOccurrences(of: "§", with: name))
                let explained = parsed.issues.contains {
                    $0.code == "FYRE-MOD-002" && $0.message.contains("rowShown")
                }
                #expect(parsed.allAsViewModifiers.modifiers.isEmpty, "\(style) took \(name)")
                #expect(explained, "\(style) with \(name): \(parsed.issues.map(\.message))")
            }
            let parsed = parser.parse(style.replacingOccurrences(of: "§", with: "rowShown"))
            #expect(parsed.issues.isEmpty, "\(style): \(parsed.issues.map(\.message))")
            #expect(parsed.allAsViewModifiers.modifiers.count == 1, "\(style)")
        }
    }

    /// The kit has a list of them, too. As soon as that one has all names, `FyreTCKTests.eventNames` is enough.
    @Test("The names are those of the client spec")
    func reservedNames() {
        let reserved = [
            "click", "dblclick", "auxclick", "contextmenu", "input", "beforeinput", "textInput", "change", "submit",
            "reset", "invalid", "formdata", "focus", "blur", "focusin", "focusout", "DOMActivate", "DOMFocusIn",
            "DOMFocusOut", "select", "selectionchange", "copy", "cut", "paste", "drop", "scroll", "scrollend", "wheel",
            "gotpointercapture", "lostpointercapture", "load", "error", "abort", "toggle", "close", "cancel", "dismiss",
            "refresh", "success", "failure",
            "DOMContentLoaded", "readystatechange", "pageshow", "pagehide", "pagereveal", "pageswap", "visibilitychange",
            "beforeunload", "unload", "popstate", "hashchange", "message", "messageerror", "storage", "online", "offline",
            "resize", "languagechange", "beforeprint", "afterprint", "unhandledrejection", "rejectionhandled",
            "key", "keyPress", "mouseUp", "pointerDown", "touchstart", "drag", "dragEnd",
            "compositionend", "CLICK", "DragEnd", "PopState",
        ]
        for name in reserved {
            #expect(FyreEventName(syntax: .identifier(name)) == nil, "\(name)")
        }
        // Only the case of ASCII letters is ignored: U+212A is the Kelvin sign, not a k.
        for name in ["rowShown", "clicked", "onClick", "dropped", "scrollPhaseChange", "\u{212A}eydown"] {
            #expect(FyreEventName(syntax: .identifier(name))?.rawValue == name)
        }
    }

    @Test("A stylesheet value that comes from an attribute is checked too")
    func nameFromAnAttribute() {
        let node = FyreNode(id: 1, kind: .element, tagName: "VStack", attributes: ["event": "click"])
        let parsed = ModifierParser(registry: .standard()).parse("onAppear(perform: attr(event))", resolvingAttributesOf: node)
        #expect(parsed.allAsViewModifiers.modifiers.isEmpty)
        #expect(parsed.issues.contains { $0.message.contains("rowShown") })
    }

    #if !os(tvOS)
    /// `isTargeted: attr(name)` names the event `name`.
    @Test("The name in isTargeted: attr(name) is checked too")
    func nameOfAnAttribute() {
        let parsed = ModifierParser(registry: .standard())
            .parse("onDrop(of: [.plainText], isTargeted: attr(keydown), perform: rowShown)")
        #expect(parsed.allAsViewModifiers.modifiers.isEmpty)
        #expect(parsed.issues.contains { $0.message.contains("rowShown'") })
    }
    #endif

    @Test("A default name after a changed attribute does not start like a reserved name")
    func defaultNameOfChange() throws {
        for (attribute, expected) in [("count", "countChanged"), ("keyword", "onKeywordChanged"), ("dragged", "onDraggedChanged")] {
            let call = try #require(ModifierSyntaxParser.parseChains(from: "onChange(of: \(attribute))", maxModifiers: 1).calls.first)
            switch try OnChangeModifier(syntax: call) {
            case .onChange(_, _, let perform):
                #expect(perform == expected)
            }
        }
    }

    /// A modifier that sends an event under a name from a page has to be in the table above.
    @Test("No modifier is missing from the table, and no default name is a reserved one")
    func sources() throws {
        let modifiers = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/FyreSwiftUI/Modifiers")
        // These only ever send `change`, to say what the user did to a control.
        let fixedNames = [
            "AccessibilityDefaultFocusModifier", "AccessibilityFocusedModifier",
            "DefaultFocusModifier", "FocusedModifier", "ScrollPositionModifier", "SearchFocusedModifier",
            "SearchSelectionModifier", "SearchableModifier", "TabViewCustomizationModifier"
        ]
        // `reorderable` only says what `reorderContainer` can move.
        let namelessNames = ["ReorderableModifier"]
        let table = Set(Self.styles.map(Self.name))
        let defaults = /(?:rawValue\s*\}\s*\?\?|(?:perform|action|update|onCompletion|handler) =) "(\w+)"/
        // The user has just done this, and the client sends the same event anyway.
        let allowedDefaults = ["refresh"]

        let files = try FileManager.default.contentsOfDirectory(at: modifiers, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }

        var defaultCount = 0
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for match in source.matches(of: defaults) where !allowedDefaults.contains(String(match.1)) {
                defaultCount += 1
                #expect(FyreEventName(syntax: .identifier(String(match.1))) != nil, "\(file.lastPathComponent): \(match.1)")
            }
            let type = file.deletingPathExtension().lastPathComponent
            let sends = ["dispatchCustomEvent", "FyreDynamicListActions.", "FyreEventSender("].contains(where: source.contains)
            guard type.hasSuffix("Modifier"), sends, !(fixedNames + namelessNames).contains(type) else { continue }
            let name = type.dropLast("Modifier".count)
            let baseName = name.prefix(1).lowercased() + name.dropFirst()
            // A modifier that only another system has is not in this system's table.
            if FyreElementRegistry.standard().hasAnyModifier(named: baseName) {
                #expect(table.contains(baseName), "\(baseName) is missing from the table")
            }
        }
        #expect(defaultCount > 40)
    }

    /// A page could take its `submit` for that of a form.
    @Test("onSubmit needs a name")
    func onSubmitWithoutName() {
        for style in ["onSubmit()", "onSubmit(of: .search)"] {
            let parsed = ModifierParser(registry: .standard()).parse(style)
            #expect(parsed.allAsViewModifiers.modifiers.isEmpty)
            #expect(parsed.issues.map(\.code) == ["FYRE-MOD-002"], "\(parsed.issues.map(\.message))")
        }
    }
}
