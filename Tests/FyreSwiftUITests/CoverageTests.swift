import AuthenticationServices
import Foundation
#if !os(tvOS)
import PhotosUI
#endif
import SwiftUI
import Testing
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Compares what the client registers on this platform with `SwiftUICoverage.txt`,
/// which `scripts/swiftui-coverage.py` writes from Apple's SDKs, as it does `SwiftUIForms.txt`.
@MainActor
@Suite("SwiftUI coverage", .oneAtATime)
struct CoverageTests {
    #if os(iOS)
    static let platform = "ios"
    #elseif os(macOS)
    static let platform = "macos"
    #elseif os(tvOS)
    static let platform = "tvos"
    #elseif os(watchOS)
    static let platform = "watchos"
    #elseif os(visionOS)
    static let platform = "visionos"
    #endif

    @MainActor
    struct Entry {
        let name: String
        /// Each platform of the SDK that has the name, with its first version if the package supports older ones.
        var platforms: [String: String] = [:]
        var note = ""

        /// Whether the note explains why the name is not registered on a platform.
        func isLeftOut(on platform: String) -> Bool {
            guard !note.isEmpty, !note.hasPrefix("own name") else { return false }
            guard let colon = note.firstIndex(of: ":"), note[..<colon].split(separator: " ").allSatisfy({
                ["ios", "macos", "tvos", "watchos", "visionos"].contains($0)
            }) else { return true }
            return note[..<colon].split(separator: " ").contains(Substring(platform))
        }

        /// The modifier that a form is one of, or the modifier or view that has an action.
        var modifier: String { String(name.prefix { $0 != "(" }) }

        #if !compiler(>=6.4.4)
        // An older Xcode cannot build what came in a later SDK.
        #if compiler(>=6.4.2)
        private static let newestSDK = (27, 2)
        #elseif canImport(SwiftUI, _version: 8.1)
        private static let newestSDK = (27, 1)
        #else
        private static let newestSDK = (27, 0)
        #endif
        #endif

        func isInRunningSystem() -> Bool {
            guard let first = platforms[CoverageTests.platform] else { return false }
            let parts = first.split(separator: ".").compactMap { Int($0) }
            guard let major = parts.first else { return true }
            let minor = parts.dropFirst().first ?? 0
            #if !compiler(>=6.4.4)
            if (major, minor) > Self.newestSDK { return false }
            #endif
            return ProcessInfo.processInfo.isOperatingSystemAtLeast(
                OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
            )
        }
    }

    private final class InThisBundle {}

    static func list(_ section: String, of resource: String = "SwiftUICoverage") throws -> [Entry] {
        // A real device does not have the source code, so the Xcode project puts a copy into the bundle.
        let file = Bundle(for: InThisBundle.self).url(forResource: resource, withExtension: "txt")
            ?? URL(filePath: #filePath).deletingLastPathComponent().appending(path: "\(resource).txt")
        var current = ""
        var entries: [Entry] = []
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                current = String(line.dropFirst().dropLast())
                continue
            }
            guard current == section else { continue }
            let columns = line.split(separator: "|", maxSplits: 1)
            let words = columns[0].split(separator: " ")
            var entry = Entry(name: String(words[0]))
            for word in words.dropFirst() {
                let parts = word.split(separator: ":")
                entry.platforms[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
            }
            entry.note = columns.count > 1 ? columns[1].trimmingCharacters(in: .whitespaces) : ""
            entries.append(entry)
        }
        return entries
    }

    static func check(_ registered: Set<String>, against entries: [Entry]) {
        let expected = entries.filter { $0.platforms[platform] != nil }
        let extra = registered.subtracting(expected.map(\.name))
        #expect(extra.isEmpty, "Registered on \(platform), but Apple does not have it there: \(extra.sorted())")

        let missing = expected.filter { $0.isInRunningSystem() && !$0.isLeftOut(on: platform) }
            .map(\.name).filter { !registered.contains($0) }
        #expect(missing.isEmpty, "Not registered on \(platform), and the list does not say why: \(missing)")

        // An old name may be registered or not.
        let stale = expected.filter { $0.isLeftOut(on: platform) && !$0.note.hasSuffix("old name") }
            .map(\.name).filter { registered.contains($0) }
        #expect(stale.isEmpty, "Registered on \(platform), so the note is out of date: \(stale)")
    }

    @Test("The registered modifiers are the ones Apple has on this platform")
    func modifiers() throws {
        let entries = try Self.list("modifiers")
        #expect(entries.count > 500)
        Self.check(FyreElementRegistry.standard().registeredModifierNames, against: entries)
    }

    @Test("The registered elements are the ones Apple has on this platform")
    func elements() throws {
        let entries = try Self.list("elements")
        #expect(entries.count > 150)
        Self.check(FyreElementRegistry.standard().registeredElementNames, against: entries)
    }

    /// The forms whose views a page writes with other labels than SwiftUI has.
    private static let writtenForms = [
        "contextMenu(forSelectionType:menu:)": ["menu"],
        "searchScopes(_:activation:_:)": ["_", "activation", "scopes"], "touchBar(content:)": ["_"],
    ]

    /// Whether a modifier takes the form of an entry of `SwiftUIForms.txt`. Each value and each view is `x`, so parsing can
    /// fail, but not over a label that the modifier does not know, or over one argument too many.
    static func takes(_ form: Entry, _ registry: FyreElementRegistry) -> Bool {
        let name = form.modifier
        let labels = writtenForms[form.name]
            ?? form.name.dropFirst(name.count + 1).dropLast().split(separator: ":").map(String.init)
        return accepts(labels, of: name, registry)
    }

    /// Whether a modifier can have arguments with these labels.
    static func accepts(_ labels: [String], of name: String, _ registry: FyreElementRegistry) -> Bool {
        let call = ModifierCall(name: name, arguments: labels.map {
            ModifierArgument(label: $0 == "_" ? nil : $0, expression: .identifier("x"))
        })
        let view = registry.resolveViewModifierWithDiagnostic(named: name, syntax: call)
        let text = registry.resolveTextModifierWithDiagnostic(named: name, syntax: call)
        let image = registry.resolveImageModifierWithDiagnostic(named: name, syntax: call)
        let shape = registry.resolveShapeModifierWithDiagnostic(named: name, syntax: call)
        return view.modifier != nil || text.modifier != nil || image.modifier != nil || shape.modifier != nil
            || [view.lastError, text.lastError, image.lastError, shape.lastError].contains { $0.map(knowsItsLabels) == true }
    }

    /// The labels that a page writes for closures which SwiftUI names otherwise, or does not label.
    private static let writtenLabels = [
        "accessibilityAction(_:)": "perform", "accessibilityAction(action:)": "perform", "onChange(_:)": "perform",
        "onHingeChange(_:)": "action", "onImmersionChange(_:)": "action", "onInteractiveResizeChange(_:)": "action",
        "onScrollPhaseChange(_:)": "action", "onScrollTargetVisibilityChange(_:)": "action", "onSubmit(_:)": "action",
        "onVolumeViewpointChange(_:)": "action", "renameAction(_:)": "action", "task(_:)": "action",
        "userActivity(_:)": "update",
    ]

    /// The actions of views, each of which an event of the element tells.
    private static let heardFromElements: Set = [
        "Button(action:)", "HelpLink(action:)", "Menu(primaryAction:)", "PasteButton(onPaste:)",
        "PasteButton(payloadAction:)", "SignInWithAppleButton(onCompletion:)", "Slider(onEditingChanged:)",
        "Stepper(onDecrement:)", "Stepper(onEditingChanged:)", "Stepper(onIncrement:)", "TextFieldLink(onSubmit:)",
    ]

    /// Whether an event can tell a page of an action of `SwiftUIForms.txt`.
    static func hears(_ action: Entry, _ registry: FyreElementRegistry) -> Bool {
        if action.name.first?.isUppercase == true { return heardFromElements.contains(action.name) }
        let label = writtenLabels[action.name] ?? String(action.name.dropFirst(action.modifier.count + 1).dropLast(2))
        return accepts([label], of: action.modifier, registry)
    }

    nonisolated static func knowsItsLabels(_ error: any Error) -> Bool {
        guard let error = error as? ModifierParseError else { return true }
        switch error {
        case .unexpectedArgumentCount, .ambiguousVariant, .closureNotSupported: return false
        case .invalidArgumentValue(_, _, let reason): return !reason.contains("argument label")
        case .noMatchingVariant(_, let errors): return errors.contains(where: knowsItsLabels)
        default: return true
        }
    }

    @Test("Each form of a modifier is taken, or the list says why")
    func forms() throws {
        let registry = FyreElementRegistry.standard()
        let registered = registry.registeredModifierNames
        let all = try Self.list("forms", of: "SwiftUIForms")
        let listed = try Self.list("forms")
        #expect(all.count > 700)

        let unknown = Set(listed.map(\.name)).subtracting(all.map(\.name))
        #expect(unknown.isEmpty, "Listed, but SwiftUI has no such form: \(unknown.sorted())")

        let leftOut = Set(listed.filter { $0.isLeftOut(on: Self.platform) }.map(\.name))
        let here = all.filter { $0.isInRunningSystem() && registered.contains($0.modifier) }
        let missing = here.filter { !leftOut.contains($0.name) && !Self.takes($0, registry) }.map(\.name)
        #expect(missing.isEmpty, "Not taken on \(Self.platform), and the list does not say why: \(missing)")

        let stale = here.filter { leftOut.contains($0.name) && Self.takes($0, registry) }.map(\.name)
        #expect(stale.isEmpty, "Taken on \(Self.platform), so the note is out of date: \(stale)")
    }

    @Test("An event tells a page of each action, or the list says why not")
    func actions() throws {
        let registry = FyreElementRegistry.standard()
        let registered = registry.registeredModifierNames.union(registry.registeredElementNames)
        let all = try Self.list("actions", of: "SwiftUIForms")
        let listed = try Self.list("actions")
        #expect(all.count > 80)

        let unknown = Set(listed.map(\.name)).subtracting(all.map(\.name))
        #expect(unknown.isEmpty, "Listed, but SwiftUI has no such action: \(unknown.sorted())")

        let leftOut = Set(listed.filter { $0.isLeftOut(on: Self.platform) }.map(\.name))
        let here = all.filter { $0.isInRunningSystem() && registered.contains($0.modifier) }
        let missing = here.filter { !leftOut.contains($0.name) && !Self.hears($0, registry) }.map(\.name)
        #expect(missing.isEmpty, "Not heard on \(Self.platform), and the list does not say why: \(missing)")

        let stale = here.filter { leftOut.contains($0.name) && Self.hears($0, registry) }.map(\.name)
        #expect(stale.isEmpty, "Heard on \(Self.platform), so the note is out of date: \(stale)")
    }

    /// Whether the client reads a style without a message. ` or ` stands between two for different systems.
    private static func reads(_ styles: String) -> Bool {
        styles.components(separatedBy: " or ").contains { ModifierParser.parseStatic($0).issues.isEmpty }
    }

    /// The style of a value with a name in its place that SwiftUI does not have.
    private static func withoutValue(_ value: Entry) -> String {
        let name = value.name.prefix { $0 != "(" }.split(separator: ".").last ?? ""
        let end = value.name.hasSuffix(")") ? "(" : ""
        return value.note.replacingOccurrences(
            of: "\\.\(name)\(end.isEmpty ? "(?![A-Za-z(])" : "\\(")", with: ".notInSwiftUI\(end)", options: .regularExpression
        )
    }

    @Test("A style can write each value that its modifiers take, or the list says why not")
    func values() throws {
        let all = try Self.list("values", of: "SwiftUIForms")
        let listed = try Self.list("values")
        #expect(all.count > 1000)

        let unknown = Set(listed.map(\.name)).subtracting(all.map(\.name))
        #expect(unknown.isEmpty, "Listed, but no modifier takes such a value: \(unknown.sorted())")

        // A value can be older than the modifier of its style. The style is for a newer system then.
        let forms = try Self.list("forms", of: "SwiftUIForms").filter { $0.platforms[Self.platform] != nil }
        let newer = Set(forms.map(\.modifier)).subtracting(forms.filter { $0.isInRunningSystem() }.map(\.modifier))
        let leftOut = Set(listed.filter { $0.isLeftOut(on: Self.platform) }.map(\.name))
        let here = all.filter { value in
            value.isInRunningSystem() && !value.note.components(separatedBy: " or ").allSatisfy { style in
                newer.contains(String(style.prefix { $0 != "(" }))
            }
        }
        let silent = here.filter { !leftOut.contains($0.name) && $0.note.isEmpty }.map(\.name)
        #expect(silent.isEmpty, "scripts/swiftui-coverage.py has no style for these: \(silent)")

        let taken = Set(here.filter { !$0.note.isEmpty && Self.reads($0.note) }.map(\.name))
        let missing = here.filter { !leftOut.contains($0.name) && !$0.note.isEmpty && !taken.contains($0.name) }
        #expect(missing.isEmpty, "Not taken on \(Self.platform), and the list does not say why: \(missing.map { "\n\($0.name): \($0.note)" })")

        let stale = here.map(\.name).filter { leftOut.contains($0) && taken.contains($0) }
        #expect(stale.isEmpty, "Taken on \(Self.platform), so the note is out of date: \(stale)")

        // A modifier that takes any name would pass all of the above.
        let deaf = here.filter { taken.contains($0.name) && Self.reads(Self.withoutValue($0)) }
        #expect(deaf.isEmpty, "These give no message for a name that SwiftUI does not have: \(deaf.map { Self.withoutValue($0) })")
    }

    /// How the client reads the words of each type: what it makes of the attribute of an element, or `nil`.
    private static var readers: [String: (FyreNode, String) -> Any?] {
        func words(_ strategy: some PlainWords) -> (FyreNode, String) -> Any? {
            { $0.words(for: $1, strategy, session: nil) }
        }
        var readers: [String: (FyreNode, String) -> Any?] = [
            "Alignment": words(AlignmentParseStrategy()), "Axis": words(AxisParseStrategy()), "Axis.Set": words(AxisSetParseStrategy()),
            "ButtonRole": words(ButtonRoleParseStrategy()), "Color.RGBColorSpace": words(RGBColorSpaceParseStrategy()),
            "Edge.Corner.Style": { node, _ in ConcentricRectangle(fyreNode: node) },
            "Gradient.ColorSpace": { $0.value(for: $1, expected: "", session: nil) as Gradient.ColorSpace? },
            "HorizontalAlignment": words(HorizontalAlignmentParseStrategy()),
            "NavigationSplitViewColumn": words(NavigationSplitViewColumnParseStrategy()),
            "NavigationSplitViewVisibility": words(NavigationSplitViewVisibilityParseStrategy()),
            "PinnedScrollableViews": words(PinnedScrollableViewsParseStrategy()),
            "RoundedCornerStyle": words(RoundedCornerStyleParseStrategy()),
            "SignInWithAppleButton.Label": words(SignInLabelParseStrategy()), "TabRole": { node, _ in FyreSwiftUI.TabView.tabRole(for: node) },
            "Text.DateStyle": words(DateStyleParseStrategy()),
            "ToolbarCustomizationBehavior": words(ToolbarCustomizationBehaviorParseStrategy()),
            "ToolbarItemPlacement": { node, _ in FyreSwiftUI.ToolbarItem(node: node).placement }, "UnitPoint": words(UnitPointParseStrategy()),
            "VerticalAlignment": words(VerticalAlignmentParseStrategy()), "Visibility": words(VisibilityParseStrategy()),
        ]
        #if os(iOS) || os(macOS)
        readers["SpacerSizing"] = { node, _ in FyreSwiftUI.ToolbarSpacer(node: node).sizing }
        #endif
        #if !os(tvOS)
        readers["DatePickerComponents"] = { node, _ in FyreSwiftUI.DatePicker.parts(of: node, session: nil) }
        readers["PHPickerFilter"] = { node, _ in PhotosPickerArguments.filters(of: node, session: nil) }
        readers["PhotosPickerItem.EncodingDisambiguationPolicy"] = {
            $0.value(for: $1, expected: "", session: nil) as PhotosPickerItem.EncodingDisambiguationPolicy?
        }
        readers["PhotosPickerSelectionBehavior"] = { node, _ in PhotosPickerArguments.selectionBehavior(of: node, session: nil) }
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        readers["UTType"] = { node, _ in FyreSwiftUI.PasteButton.types(of: node, session: nil) }
        #endif
        return readers
    }

    /// The element of a line of `[words]`, such as `<ZStack alignment="leading">`, and the attribute with the word.
    private static func element(_ text: String, id: UInt64 = 1) throws -> (node: FyreNode, attribute: String) {
        let match = try #require(text.wholeMatch(of: /<(\w+)((?: [\w:]+="[^"]*")+)>/), "\(text)")
        let attributes = match.2.matches(of: /([\w:]+)="([^"]*)"/).map { (String($0.1), String($0.2)) }
        let node = FyreNode(
            id: id, kind: .element, tagName: String(match.1), attributes: Dictionary(attributes) { first, _ in first }
        )
        return (node, attributes[0].0)
    }

    /// The type of `readers` that a word is one of.
    private static func typeName(of word: Entry, in types: some Sequence<String>) -> String {
        types.filter { word.name.hasPrefix("\($0).") }.max { $0.count < $1.count } ?? ""
    }

    @Test("An attribute can say each word that its element takes in SwiftUI, or the list says why not")
    func words() throws {
        let registry = FyreElementRegistry.standard(), readers = Self.readers
        let all = try Self.list("words", of: "SwiftUIForms"), listed = try Self.list("words")
        #expect(all.count > 200)

        let unknown = Set(listed.map(\.name)).subtracting(all.map(\.name))
        #expect(unknown.isEmpty, "Listed, but no element takes such a word: \(unknown.sorted())")

        let leftOut = Set(try (listed + Self.list("values")).filter { $0.isLeftOut(on: Self.platform) }.map(\.name))
        let here = all.filter { $0.isInRunningSystem() && !leftOut.contains($0.name) }
        let silent = here.filter { word in word.note.isEmpty || !readers.keys.contains { word.name.hasPrefix("\($0).") } }.map(\.name)
        #expect(silent.isEmpty, "scripts/swiftui-coverage.py has no element for these, or this test does not read them: \(silent)")

        var unread: [String] = [], deaf: [String] = []
        for (type, words) in Dictionary(grouping: here.filter { !silent.contains($0.name) }, by: {
            Self.typeName(of: $0, in: readers.keys)
        }) {
            let read = try #require(readers[type])
            /// Everything inside of what the client makes of the attribute.
            func parts(of node: FyreNode, _ attribute: String) -> String? {
                guard let value = read(node, attribute) else { return nil }
                var text = ""
                dump(value, to: &text)
                return text
            }
            var likeNone: [String] = []
            for word in words {
                let (node, attribute) = try Self.element(word.note)
                for name in node.attributes.keys where !Self.has(Substring(name), in: node.tagName, registry) {
                    unread.append("\(word.note): <\(node.tagName)> does not know \(name)")
                }
                let none = parts(of: FyreNode(id: 1, kind: .element, tagName: node.tagName, attributes: [:]), attribute)
                switch parts(of: node, attribute) {
                case nil: unread.append(word.note)
                case none: likeNone.append(word.note)
                default: break
                }
                let wrong = FyreNode(id: 1, kind: .element, tagName: node.tagName, attributes: [attribute: "notInSwiftUI"])
                if let parts = parts(of: wrong, attribute), parts != none { deaf.append(word.note) }
            }
            // One of the words says the same as no attribute, such as `automatic`. If there are more, the client only took them for that one.
            if likeNone.count > 1 { unread += likeNone }
        }
        #expect(unread.isEmpty, "Not read on \(Self.platform), and the list does not say why: \(unread.sorted())")
        #expect(deaf.isEmpty, "These elements take a word that SwiftUI does not have: \(deaf)")
    }

    @Test("An attribute ignores a word that this system does not have, and says once which ones it has")
    func wordsOfOtherSystems() async throws {
        let registry = FyreElementRegistry.standard(), readers = Self.readers
        let all = try Self.list("words", of: "SwiftUIForms").filter { !$0.note.isEmpty }
        let leftOut = Set(try (Self.list("words") + Self.list("values")).map(\.name))
        let missing = Dictionary(grouping: all.filter { !$0.isInRunningSystem() }) { Self.typeName(of: $0, in: readers.keys) }

        var events: [String: [FyreDiagnosticEvent]] = [:]
        let observer = FyreDiagnostics.addObserver { events[$0.nodeSummary ?? "", default: []].append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        var asked: [(element: String, word: String, elsewhere: Set<String>)] = [], taken: [String] = [], id: UInt64 = 485_000
        for (type, words) in missing {
            let elsewhere = Set(words.map { String($0.name.dropFirst(type.count + 1).prefix { $0 != "(" }) })
            for word in words where !leftOut.contains(word.name) {
                id += 1
                let (node, attribute) = try Self.element(word.note, id: id)
                // The page has another message for an element that this system does not have.
                guard registry.registeredElementNames.contains(node.tagName) else { continue }
                let read = try #require(readers[type], "\(word.name)")
                let without = FyreNode(id: 1, kind: .element, tagName: node.tagName, attributes: [:])
                // A view reads its attributes each time that SwiftUI builds it.
                for _ in 1...2 where read(node, attribute).map({ "\($0)" }) != read(without, attribute).map({ "\($0)" }) {
                    taken.append(word.note)
                }
                asked.append((FyreDiagnostics.describe(node), node.attributeValue(for: attribute) ?? "", elsewhere))
            }
        }
        #expect(taken.isEmpty, "Something stands in for these on \(Self.platform): \(Set(taken).sorted())")
        #expect(!asked.isEmpty)

        _ = await waitUntil { asked.allSatisfy { events[$0.element] != nil } }
        for (element, word, elsewhere) in asked {
            let heard = events[element] ?? []
            #expect(heard.count == 1, "\(element) \(word): \(heard.map(\.message))")
            guard let event = heard.first else { continue }
            // Of several words, the system can have some, as a watch has the first one of `images,videos`.
            #expect(word.words.contains { event.message.hasSuffix("does not have \($0).") }, "\(event.message)")
            let named = (event.hint ?? "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
            #expect(!named.isEmpty && elsewhere.isDisjoint(with: named), "\(event.message) \(event.hint ?? "")")
        }
    }

    @Test("The message about a word in capital letters does not say that this system lacks it")
    func wordsInCapitalLetters() async throws {
        let readers = Self.readers
        let here = try Self.list("words", of: "SwiftUIForms").filter { !$0.note.isEmpty && $0.isInRunningSystem() }
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(observer) }
        var id: UInt64 = 486_000, elements: Set<String> = []
        for word in here {
            guard let read = readers[Self.typeName(of: word, in: readers.keys)] else { continue }
            id += 1
            let (node, attribute) = try Self.element(word.note, id: id)
            node.attributes[attribute] = node.attributes[attribute]?.uppercased()
            _ = read(node, attribute)
            elements.insert(FyreDiagnostics.describe(node))
        }
        let last = FyreNode(id: id + 1, kind: .element, tagName: "VStack", attributes: ["alignment": "last"])
        _ = readers["HorizontalAlignment"]?(last, "alignment")
        #expect(await waitUntil { events.contains { $0.nodeSummary == FyreDiagnostics.describe(last) } })
        let heard = events.filter { elements.contains($0.nodeSummary ?? "") }.map(\.message)
        #expect(heard.count > 50)
        let wrong = heard.filter { $0.contains("does not have") }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    /// Styles with the modifiers that an element without a view of its own takes itself. Each other name is tried as
    /// `name(x)`.
    private static let elementStyles = [
        "accessibilityIdentifier": #"accessibilityIdentifier("x")"#,
        "accessibilityInputLabels": #"accessibilityInputLabels(["x"])"#, "alignment": "alignment(.trailing)",
        "axisBehavior": "axisBehavior(.automatic)", "contentMarginsRemoved": "contentMarginsRemoved()",
        "contextMenu": "contextMenu(menuItems: :x)",
        "customizationBehavior": "customizationBehavior(.automatic, for: .tabBar)",
        "customizationID": "customizationID('x')", "defaultSectionExpansion": "defaultSectionExpansion(.automatic)",
        "defaultVisibility": "defaultVisibility(.hidden)",
        "disabledCustomizationBehavior": "disabledCustomizationBehavior(.resize)", "draggable": #"draggable("x")"#,
        "dropDestination": "dropDestination(action: x)", "help": #"help("x")"#, "itemProvider": #"itemProvider("x")"#,
        "matchedTransitionSource": "matchedTransitionSource(id: 'x', in: x)", "onHover": "onHover(perform: x)",
        "popover": "popover(isPresented: attr(x), content: :x)", "sectionActions": "sectionActions(content: :x)",
        "sharedBackgroundVisibility": "sharedBackgroundVisibility(.visible)",
        "springLoadingBehavior": "springLoadingBehavior(.enabled)", "swipeActions": "swipeActions(content: :x)",
        "tabPlacement": "tabPlacement(.pinned)",
        "visibilityPriority": "visibilityPriority(.automatic)",
    ]

    /// The parts of the list with the modifiers of elements that have no view of their own
    nonisolated private static let contents = [
        ("TabContent", "Tab"), ("ToolbarContent", "ToolbarItem"), ("CustomizableToolbarContent", "ToolbarItem"),
        ("TableRowContent", "TableRow"), ("TableColumnContent", "TableColumn"),
    ]

    @Test("Each modifier of a tab, a toolbar item, and a table row or column is taken, or the list says why", arguments: contents)
    func content(part: String, tag: String) throws {
        let entries = try Self.list(part)
        try #require(!entries.isEmpty)
        let taken = entries.filter { entry in
            let style = Self.elementStyles[entry.name] ?? "\(entry.name)(x)"
            let node = FyreNode(id: 1, kind: .element, tagName: tag, attributes: ["style": style])
            return node.elementModifiers(session: nil).contains { type(of: $0).baseName == entry.name }
        }
        Self.check(Set(taken.map(\.name)), against: entries)
    }

    /// Why the client does not take something.
    private static let reason = /([a-z ]+: )?(takes code.*|SwiftUI makes it|old name|an attribute|own name of the client|no use in a page: .+|the same as .+|not done yet \(#[0-9]+\))/

    @Test("Each note gives a reason")
    func reasons() throws {
        let parts = ["TabContent", "ToolbarContent", "CustomizableToolbarContent", "TableRowContent", "TableColumnContent"]
        let sections = ["modifiers", "elements", "forms", "actions", "values", "words"] + parts
        let unclear = try sections.flatMap { try Self.list($0) }
            .filter { !$0.note.isEmpty && $0.note.wholeMatch(of: Self.reason) == nil }
            .map { "\($0.name): \($0.note)" }
        #expect(unclear.isEmpty, "\(unclear)")
    }

    /// Attributes that an element reads without observing them.
    private static let unobserved = ["Menu": ["primaryAction"]]

    /// Whether the element `tag` or the client has what a note of `[initializers]` names.
    static func has(_ part: Substring, in tag: String, _ registry: FyreElementRegistry) -> Bool {
        if part == "children" || part == "empty element" { return true }
        if part.hasSuffix("()") { return registry.registeredModifierNames.contains(String(part.dropLast(2))) }
        if part.hasPrefix("<") {
            let words = part.dropFirst().dropLast().split(separator: " ")
            let child = String(words[0])
            return registry.registeredElementNames.contains(child)
                && words.dropFirst().allSatisfy { has($0, in: child, registry) }
        }
        guard let element = registry.elementDescriptor(for: tag) else { return false }
        if part.hasPrefix(":") {
            let words = part.dropFirst().split(separator: " ", maxSplits: 1)
            return element.templateSlots.contains(String(words[0]))
                && (words.count == 1 || has(words[1], in: tag, registry))
        }
        return element.reads(String(part)) || unobserved[tag, default: []].contains(String(part))
    }

    /// SwiftUI has these only on some systems, but the client does the same on the others.
    private static let onEverySystem: Set = [
        // Only visionOS still has these two initializers. Everywhere, there are `scrollIndicators` and `defaultCustomization`.
        "ScrollView showsIndicators", "ToolbarItem defaultVisibility",
        // The client leaves out each element with this attribute itself.
        "Tab hidden", "ToolbarItem hidden",
    ]

    /// Each attribute of an element for which SwiftUI has an initializer or a modifier, as `Tab badge`, with the systems that have it.
    /// Those of the element itself have no attribute in their name.
    private static func attributes() throws -> [String: Entry] {
        var systems: [String: Entry] = [:]
        func add(_ name: String, _ entry: Entry) {
            systems[name, default: Entry(name: name)].platforms.merge(entry.platforms) {
                $0.compare($1, options: .numeric) == .orderedAscending ? $0 : $1
            }
        }
        for initializer in try list("initializers") {
            add(initializer.modifier, initializer)
            guard initializer.note.wholeMatch(of: reason) == nil, !initializer.note.hasPrefix("missing: ") else { continue }
            for part in initializer.note.prefix(while: { $0 != ";" }).components(separatedBy: ", ")
            where part != "children" && part.wholeMatch(of: /[A-Za-z][A-Za-z:]*/) != nil {
                add("\(initializer.modifier) \(part)", initializer)
            }
        }
        for (part, tag) in contents {
            for modifier in try list(part) where modifier.note == "an attribute" { add("\(tag) \(modifier.name)", modifier) }
        }
        return systems
    }

    @Test("The client knows each attribute that only some systems have, and an element registers those that this one has")
    func attributesOfSomeSystems() throws {
        let systems = try Self.attributes(), registry = FyreElementRegistry.standard()
        #expect(systems.count > 200)
        let some = systems.values.filter { attribute in
            guard let element = systems[attribute.modifier.components(separatedBy: " ")[0]] else { return false }
            return attribute.platforms != element.platforms && !Self.onEverySystem.contains(attribute.name)
        }
        let known = FyreElementRegistry.attributesOfSomeSystems.flatMap { tag, names in names.map { "\(tag) \($0)" } }
        #expect(known.sorted() == some.map(\.name).sorted(), "On the left is what the client knows, and on the right what SwiftUI says")

        for attribute in some {
            let words = attribute.name.components(separatedBy: " ")
            // The page has another message for an element that this system does not have.
            guard let element = registry.elementDescriptor(for: words[0]) else { continue }
            #expect(element.reads(words[1]) == attribute.isInRunningSystem(), "\(attribute.name) on \(Self.platform)")
            #expect(registry.missingAttributes[words[0], default: []].contains(words[1]) != attribute.isInRunningSystem(), "\(attribute.name)")
        }
    }

    @Test("Each initializer of an element says how a page writes it, or why it cannot")
    func initializers() throws {
        let registry = FyreElementRegistry.standard()
        let all = try Self.list("initializers", of: "SwiftUIForms")
        let listed = try Self.list("initializers")
        #expect(all.count > 400)
        // SwiftUI has no view for these elements, and they have initializers all the same.
        let elements = [
            "Tab", "TabSection", "TableColumn", "TableRow", "ToolbarItem", "ToolbarItemGroup", "ToolbarSpacer",
            "ToolbarTitleMenu",
        ]
        let unlisted = elements.filter { element in !all.contains { $0.modifier == element } }
        #expect(unlisted.isEmpty, "SwiftUIForms.txt has no initializers of these: \(unlisted)")

        let unknown = Set(listed.map(\.name)).subtracting(all.map(\.name))
        #expect(unknown.isEmpty, "Listed, but SwiftUI has no such initializer: \(unknown.sorted())")

        let notes = Dictionary(listed.map { ($0.name, $0.note) }) { first, _ in first }
        let silent = all.map(\.name).filter { notes[$0, default: ""].isEmpty }
        #expect(silent.isEmpty, "The list does not say how a page writes these: \(silent)")

        func explains(_ text: some StringProtocol) -> Bool {
            text.hasPrefix("missing: ") || String(text).wholeMatch(of: Self.reason) != nil
        }
        let registered = registry.registeredElementNames
        let wrong = all.filter { $0.isInRunningSystem() && registered.contains($0.modifier) }.filter { entry in
            let note = notes[entry.name, default: ""]
            guard !note.isEmpty, !explains(note) else { return false }
            let halves = note.split(separator: "; ", maxSplits: 1)
            if halves.count > 1, !explains(halves[1]) { return true }
            return !halves[0].split(separator: ", ").allSatisfy { Self.has($0, in: entry.modifier, registry) }
        }
        let shown = wrong.map { "\($0.name): \(notes[$0.name, default: ""])" }
        #expect(shown.isEmpty, "On \(Self.platform), the client does not have what these notes name: \(shown)")
    }
}
