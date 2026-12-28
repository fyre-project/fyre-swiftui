//
//  TabView.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

/// Container that presents content across selectable tabs.
///
/// Reads selection from `node.controlState` (`.selection(values:)`), and reports selection changes via `session.editControl(node.id, state: .selection(values: [newValue]))`.
struct TabView: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreNamespace) private var fyreNamespace
    #if os(iOS) || os(macOS) || os(visionOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var popovers = FyreTabPopovers()
    #endif

    @State private var localSelection: String?
    @State private var hasLocalOverride: Bool = false
    #if os(tvOS)
    @State private var bar = LateTabBar()
    #endif

    init(node: FyreNode) {
        self.node = node
        let initial = Self.authoritativeSelection(for: node)
        self._localSelection = State(initialValue: initial)
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    /// What the modifiers of the tabs need.
    private func tabContext(of entries: [FyreNode]) -> FyreTabContext? {
        guard let session = activeSession else { return nil }
        let element = FyreElementContext(
            session: session, namespace: fyreNamespace ?? fyreContext.namespace,
            isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        )
        let names = Self.customizationIDs(in: entries, session: session)
        #if os(iOS) || os(macOS) || os(visionOS)
        return FyreTabContext(
            element: element, customizationIDs: names, popovers: popovers, isCompact: horizontalSizeClass == .compact
        )
        #else
        return FyreTabContext(element: element, customizationIDs: names)
        #endif
    }

    private var tabEntries: [FyreNode] {
        Self.resolveTabEntries(in: node)
    }

    private var tabNodes: [FyreNode] {
        Self.resolveTabNodes(in: node)
    }

    private var fallbackTabChildren: [FyreNode] {
        Self.fallbackTabChildren(in: node)
    }

    /// Without `<Tab>` elements, each child is a tab, except for an `<EmptyView>`.
    private static func fallbackTabChildren(in node: FyreNode) -> [FyreNode] {
        node.renderableNonTemplateChildren().filter { !$0.isEmptyView }
    }

    private var availableTabValues: [String] {
        if !tabEntries.isEmpty {
            return tabNodes.map { Self.tabValue(for: $0) }
        }
        return fallbackTabChildren.map { Self.tabValue(for: $0) }
    }

    private struct ShownTab: Equatable {
        let nodeID: FyreNodeID
        let value: String
    }

    private var authoritativeSelection: String? {
        Self.authoritativeSelection(for: node)
    }

    private var currentSelection: String {
        Self.resolveSelection(
            authoritativeSelection: authoritativeSelection,
            localSelection: localSelection,
            hasLocalOverride: hasLocalOverride,
            isAttached: activeSession != nil,
            availableValues: availableTabValues
        )
    }

    private var selectionBinding: Binding<String> {
        Binding(
            get: { currentSelection },
            set: { newValue in
                let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
                guard !node.isDisabled, newValue != currentSelection else { return }
                #if os(tvOS)
                if bar.isLate(with: newValue) { return }
                #endif
                guard activeSession?.drops("change", of: node, if: isFrozen) != true else { return }
                localSelection = newValue
                if activeSession == nil {
                    hasLocalOverride = true
                }
                FyreControlHelpers.editControl(
                    node,
                    state: .selection(values: [newValue]),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
                activeSession?.userHasChosen(tab: newValue, of: node)
            }
        )
    }

    var body: some View {
        tabContent
            #if os(iOS) || os(macOS) || os(visionOS)
            .onAppear { popovers.appear() }
            #endif
            .onEveryChange(of: ShownTab(nodeID: node.id, value: currentSelection), initial: true) { last, shown in
                node.shownTab = shown.value
                #if os(tvOS)
                if last.value != shown.value { bar.tabHasChanged(from: last.value) }
                #endif
            }
            .onEveryChange(of: node.id) { _, _ in
                hasLocalOverride = false
                // The tab of the user stays if the page does not say which one it wants.
                if let selection = authoritativeSelection { localSelection = selection }
            }
            .onEveryChange(of: authoritativeSelection) { _, newValue in
                hasLocalOverride = false
                if let newValue {
                    localSelection = newValue
                }
            }
            .onEveryChange(of: availableTabValues) { oldValues, newValues in
                guard let fallback = newValues.first else { return }
                if let local = localSelection, oldValues.contains(local), !newValues.contains(local) {
                    localSelection = fallback
                }
                // Only coerce server selection back to `fallback` when the previously
                // mounted tab was actively removed — never during incremental tab insertion
                // before the server's target tab has been appended.
                if let authoritative = authoritativeSelection,
                   oldValues.contains(authoritative),
                   !newValues.contains(authoritative)
                {
                    let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
                    guard !node.isDisabled, activeSession?.drops("change", of: node, if: isFrozen) != true else { return }
                    localSelection = fallback
                    if activeSession == nil {
                        hasLocalOverride = true
                    }
                    FyreControlHelpers.editControl(
                        node,
                        state: .selection(values: [fallback]),
                        session: session,
                        fyreContext: fyreContext,
                        isFrozenSnapshot: isFrozenSnapshot
                    )
                }
            }
    }

    @ViewBuilder
    private var tabContent: some View {
        let entries = tabEntries
        #if os(tvOS)
        // UIKit shows the wrong tab until SwiftUI has updated this view once more.
        let _ = bar.refusals
        #endif
        if !entries.isEmpty {
            let _ = diagnoseDuplicateTabValues(in: tabNodes)
            let tabs = tabContext(of: entries)
            SwiftUI.TabView(selection: selectionBinding) {
                ForEach(FyreNode.disambiguatedChildren(entries)) { item in
                    makeTabEntry(for: item.node, in: tabs)
                }
            }
        } else {
            let children = fallbackTabChildren
            let _ = diagnoseDuplicateTabValues(in: children)
            SwiftUI.TabView(selection: selectionBinding) {
                ForEach(FyreNode.disambiguatedChildren(children)) { item in
                    NodeView(node: item.node)
                        .tag(Self.tabValue(for: item.node))
                }
            }
        }
    }

    @TabContentBuilder<String>
    private func makeTabEntry(for entryNode: FyreNode, in tabs: FyreTabContext?) -> some TabContent<String> {
        if entryNode.tagName == "TabSection" {
            makeTabSection(for: entryNode, in: tabs)
        } else {
            makeTab(for: entryNode, in: tabs)
        }
    }

    @TabContentBuilder<String>
    private func makeTabSection(for sectionNode: FyreNode, in tabs: FyreTabContext?) -> some TabContent<String> {
        let _ = sectionNode.reportUnknown("header", instead: "title", session: activeSession)
        let modifiers = sectionNode.elementModifiers(session: activeSession)
        tabSection(for: sectionNode, saying: modifiers, in: tabs)
            .fyreModifiers(modifiers, of: sectionNode, in: tabs)
    }

    /// Every section has a header, also an empty one, so that its tabs keep their views when it gets one.
    @TabContentBuilder<String>
    private func tabSection(
        for sectionNode: FyreNode, saying modifiers: [any FyreElementModifier], in tabs: FyreTabContext?
    ) -> some TabContent<String> {
        let sectionTabs = Self.resolveSectionTabNodes(in: sectionNode)
        SwiftUI.TabSection {
            ForEach(FyreNode.disambiguatedChildren(sectionTabs)) { item in
                makeTab(for: item.node, in: tabs, below: modifiers)
            }
        } header: {
            if sectionNode.hasTemplate("header") {
                sectionNode.childrenViews(in: "header")
            } else if let headerTitle = Self.tabSectionHeader(for: sectionNode) {
                SwiftUI.Text(headerTitle)
            }
        }
    }

    /// The attributes belong to the tab itself, not to what it shows.
    @TabContentBuilder<String>
    private func makeTab(
        for tabNode: FyreNode, in tabs: FyreTabContext?, below section: [any FyreElementModifier] = []
    ) -> some TabContent<String> {
        let spec = tabNode.accessibilitySpec
        let value = spec.resolvedValue(in: activeSession?.appLocale ?? .current)
        let tab = badgedTab(for: tabNode)
            .accessibilityLabel(SwiftUI.Text(verbatim: spec.label ?? ""), isEnabled: spec.label != nil)
            .accessibilityHint(SwiftUI.Text(verbatim: spec.hint ?? ""), isEnabled: spec.hint != nil)
            .accessibilityValue(SwiftUI.Text(value ?? ""), isEnabled: value != nil)
            .fyreModifiers(
                tabNode.elementModifiers(session: activeSession), of: tabNode, in: tabs, below: section
            )
        #if os(watchOS)
        tab
        #else
        tab.disabled(tabNode.isDisabled)
        #endif
    }

    /// Every tab has a badge, also one that shows nothing, so that it keeps its view when the page adds or removes one.
    @TabContentBuilder<String>
    private func badgedTab(for tabNode: FyreNode) -> some TabContent<String> {
        #if !os(tvOS) && !os(watchOS)
        baseTab(for: tabNode).badge(Self.badge(for: tabNode))
        #else
        baseTab(for: tabNode)
        #endif
    }

    #if !os(tvOS) && !os(watchOS)
    private static func badge(for tabNode: FyreNode) -> SwiftUI.Text? {
        guard let raw = tabNode.attributeValue(for: "badge"), !raw.isEmpty else { return nil }
        guard let count = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return SwiftUI.Text(raw) }
        // As `badge(_:)` of a number, which shows no zero.
        return count == 0 ? nil : SwiftUI.Text(count, format: .number)
    }
    #endif

    /// A label of the page, an image or only a title make the same kind of tab, so that it keeps its view when the page
    /// changes from one to another.
    @TabContentBuilder<String>
    private func baseTab(for tabNode: FyreNode) -> some TabContent<String> {
        let value = Self.tabValue(for: tabNode)
        let title = tabNode.attributeValue(for: "title") ?? ""
        let role = Self.tabRole(for: tabNode, session: activeSession)
        let image = tabNode.attributeValue(for: "image").flatMap { $0.isEmpty ? nil : $0 }
        let systemImage = tabNode.attributeValue(for: "systemImage").flatMap { $0.isEmpty ? nil : $0 }

        // A tab with a role and nothing else has the label that SwiftUI gives to the role.
        if role != nil, title.isEmpty, image == nil, systemImage == nil, !tabNode.hasTemplate("label") {
            SwiftUI.Tab(value: value, role: role) {
                content(of: tabNode)
            }
        } else {
            SwiftUI.Tab(value: value, role: role) {
                content(of: tabNode)
            } label: {
                if tabNode.hasTemplate("label") {
                    tabNode.childrenViews(in: "label")
                } else if let image {
                    SwiftUI.Label(title, image: image)
                } else if let systemImage {
                    SwiftUI.Label(title, systemImage: systemImage)
                } else {
                    SwiftUI.Text(title)
                }
            }
        }
    }

    private func content(of tabNode: FyreNode) -> some View {
        tabNode.childrenViews(in: "content", default: true)
            .modifier(FyreUnwrappedElementModifier(node: tabNode, appliesAttributes: false))
    }

    private func diagnoseDuplicateTabValues(in items: [FyreNode]) {
        var seen: Set<String> = []
        for item in items {
            if item.tagName == "Tab" { item.reportUnknown("tag", instead: "value", session: activeSession) }
            let value = Self.tabValue(for: item)
            if !seen.insert(value).inserted {
                FyreDiagnostics.emit(
                    code: .attr001,
                    message: "Duplicate tab selection value \"\(value)\" in <TabView> — tab selection may behave unpredictably.",
                    hint: "Ensure each <Tab> or child inside <TabView> has a unique 'value' or 'id' attribute.",
                    node: item,
                    session: activeSession,
                    dedupeKey: "tabview-dup:\(node.id):\(item.id):\(value)",
                    deferSessionRecord: true
                )
            }
        }
    }

    /// The names under which SwiftUI keeps what the user does to the tabs and sections, by their elements. UIKit ends the app
    /// if two are the same, so a name that could be there twice does not count.
    @MainActor
    static func customizationIDs(in entries: [FyreNode], session: FyreTabSession?) -> [FyreNodeID: String] {
        let sections = entries.filter { $0.tagName == "TabSection" }
        let elements = entries.flatMap { $0.tagName == "TabSection" ? resolveSectionTabNodes(in: $0) + [$0] : [$0] }
        var names: [FyreNodeID: String] = [:]
        var used: Set<String> = []
        func leaveOut(_ name: String, of element: FyreNode, because problem: String) {
            names[element.id] = nil
            FyreDiagnostics.emit(
                code: .mod002,
                message: problem,
                hint: "Give every <Tab> and every <TabSection> a customizationID of its own.",
                node: element,
                session: session,
                dedupeKey: "tab-customization:\(element.id):\(name)",
                deferSessionRecord: true
            )
        }
        for element in elements {
            guard case .customizationID(let name)? = element.elementModifiers(session: session).last(CustomizationIDModifier.self)
            else { continue }
            if used.insert(name).inserted {
                names[element.id] = name
            } else {
                leaveOut(name, of: element, because: "Another tab or section has the customizationID \"\(name)\", too.")
            }
        }
        if #unavailable(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0) {
            // SwiftUI gives the name of a section to a tab in it that has none.
            for section in sections where resolveSectionTabNodes(in: section).contains(where: { names[$0.id] == nil }) {
                guard let name = names[section.id] else { continue }
                leaveOut(name, of: section, because: "A <TabSection> with a customizationID needs one on each of its tabs, too.")
            }
        }
        #if !os(macOS)
        if #available(iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *), names.count < elements.count {
            // SwiftUI gives a number to each tab that has no name.
            for element in elements {
                guard let name = names[element.id], UInt(name).map(String.init) == name else { continue }
                leaveOut(name, of: element, because: "The customizationID \"\(name)\" can be the number of a tab without one.")
            }
        }
        #endif
        return names
    }

    // MARK: - Selection & Tab Value Helpers

    @MainActor
    static func resolveTabEntries(in node: FyreNode) -> [FyreNode] {
        node.nonTemplateChildren().filter {
            $0.kind == .element && ($0.tagName == "Tab" || $0.tagName == "TabSection")
        }
    }

    @MainActor
    static func resolveSectionTabNodes(in sectionNode: FyreNode) -> [FyreNode] {
        sectionNode.childNodes(in: "content", default: true).filter {
            $0.kind == .element && $0.tagName == "Tab"
        }
    }

    @MainActor
    static func resolveTabNodes(in node: FyreNode) -> [FyreNode] {
        var tabs: [FyreNode] = []
        for child in node.nonTemplateChildren() where child.kind == .element {
            if child.tagName == "Tab" {
                tabs.append(child)
            } else if child.tagName == "TabSection" {
                tabs.append(contentsOf: resolveSectionTabNodes(in: child))
            }
        }
        return tabs
    }

    @MainActor
    static func tabSectionHeader(for sectionNode: FyreNode) -> String? {
        if let title = sectionNode.attributeValue(for: "title"), !title.isEmpty {
            return title
        }
        return nil
    }

    @MainActor
    static func authoritativeSelection(for node: FyreNode) -> String? {
        if case .selection(let values) = node.controlState { values.first } else { nil }
    }

    static func resolveSelection(
        authoritativeSelection: String?,
        localSelection: String?,
        hasLocalOverride: Bool,
        isAttached: Bool,
        availableValues: [String]
    ) -> String {
        let candidate: String
        if !isAttached, hasLocalOverride, let localSelection {
            candidate = localSelection
        } else if let authoritativeSelection {
            candidate = authoritativeSelection
        } else if let localSelection {
            candidate = localSelection
        } else {
            candidate = availableValues.first ?? ""
        }

        if !availableValues.isEmpty && !availableValues.contains(candidate) {
            return availableValues[0]
        }
        return candidate
    }

    @MainActor
    static func tabValue(for tabNode: FyreNode) -> String {
        explicitValue(ofTab: tabNode) ?? String(tabNode.viewID)
    }

    /// The value that the page gives to a tab: its `value`, as in SwiftUI, or else its `id`. A child that is no `<Tab>` can also say it
    /// with `tag`, as a row of a list.
    @MainActor
    static func explicitValue(ofTab tabNode: FyreNode) -> String? {
        let tag = tabNode.tagName == "Tab" ? nil : tabNode.attributeValue(for: "tag")
        return tag ?? tabNode.attributeValue(for: "value") ?? tabNode.explicitID.flatMap { $0.isEmpty ? nil : $0 }
    }

    @MainActor
    static func shownTabNode(of node: FyreNode) -> FyreNode? {
        let shownTab = shownTab(of: node)
        return (resolveTabNodes(in: node) + fallbackTabChildren(in: node)).first { tabValue(for: $0) == shownTab }
    }

    /// Whether there are tabs, but not the one that `node` should show.
    @MainActor
    static func lacksShownTab(_ node: FyreNode) -> Bool {
        shownTabNode(of: node) == nil && !(resolveTabNodes(in: node) + fallbackTabChildren(in: node)).isEmpty
    }

    /// The value of the tab that `node` shows.
    @MainActor
    static func shownTab(of node: FyreNode) -> String? {
        if let shownTab = node.shownTab ?? authoritativeSelection(for: node) { return shownTab }
        let tabs = resolveTabNodes(in: node)
        return (tabs.first ?? fallbackTabChildren(in: node).first).map(tabValue)
    }

    @MainActor
    static func tabRole(for tabNode: FyreNode, session: FyreTabSession? = nil) -> TabRole? {
        tabNode.words(for: "role", TabRoleParseStrategy(), session: session)
    }
}

struct TabRoleParseStrategy: PlainWords {
    static let wordsOfSomeSystems = ["prominent"]
    static let expected = ["search", "prominent"].filter { (try? Self().parse($0)) != nil }.listed

    func parse(_ value: String) throws -> TabRole {
        switch value.word.lowercased() {
        case "search":
            return .search
        case "prominent":
            guard #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) else { throw PlainWordsError.unknown }
            return .prominent
        default:
            throw PlainWordsError.unknown
        }
    }
}

#if os(tvOS)
/// Knows when the bar selects a tab that nobody wants any more.
///
/// It selects a tab 0.3 seconds after the focus has come to it. If the page selects another one just before that, the focus still has to follow, and
/// the bar takes the tab before. What comes sooner than 0.3 seconds after a change is always from before it: the user has to move the focus first.
@MainActor
@Observable
private final class LateTabBar {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()
    @ObservationIgnored private var lastChange: (tab: String, time: ContinuousClock.Instant)?
    private(set) var refusals = 0

    func tabHasChanged(from tab: String) { lastChange = (tab, .now) }

    func isLate(with tab: String) -> Bool {
        guard let lastChange, lastChange.tab == tab, lastChange.time.duration(to: .now) < .milliseconds(300) else { return false }
        Task { refusals += 1 }
        return true
    }
}
#endif
