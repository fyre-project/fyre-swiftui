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

    @State private var localSelection: String?
    @State private var hasLocalOverride: Bool = false

    init(node: FyreNode) {
        self.node = node
        let initial = Self.authoritativeSelection(for: node)
        self._localSelection = State(initialValue: initial)
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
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
                guard !node.isDisabled, newValue != currentSelection,
                      activeSession?.drops("change", of: node, if: isFrozen) != true else { return }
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
            .onEveryChange(of: ShownTab(nodeID: node.id, value: currentSelection), initial: true) { _, shown in
                node.shownTab = shown.value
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
        if !entries.isEmpty {
            let _ = diagnoseDuplicateTabValues(in: tabNodes)
            SwiftUI.TabView(selection: selectionBinding) {
                ForEach(FyreNode.disambiguatedChildren(entries)) { item in
                    makeTabEntry(for: item.node)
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
    private func makeTabEntry(for entryNode: FyreNode) -> some TabContent<String> {
        if entryNode.tagName == "TabSection" {
            makeTabSection(for: entryNode)
        } else {
            makeTab(for: entryNode)
        }
    }

    @TabContentBuilder<String>
    private func makeTabSection(for sectionNode: FyreNode) -> some TabContent<String> {
        tabSection(for: sectionNode)
            .fyreModifiers(sectionNode.elementModifiers(session: activeSession))
    }

    @TabContentBuilder<String>
    private func tabSection(for sectionNode: FyreNode) -> some TabContent<String> {
        let sectionTabs = Self.resolveSectionTabNodes(in: sectionNode)
        if sectionNode.hasTemplate("header") {
            SwiftUI.TabSection {
                ForEach(FyreNode.disambiguatedChildren(sectionTabs)) { item in
                    makeTab(for: item.node)
                }
            } header: {
                sectionNode.childrenViews(in: "header")
            }
        } else if let headerTitle = Self.tabSectionHeader(for: sectionNode) {
            SwiftUI.TabSection(headerTitle) {
                ForEach(FyreNode.disambiguatedChildren(sectionTabs)) { item in
                    makeTab(for: item.node)
                }
            }
        } else {
            SwiftUI.TabSection {
                ForEach(FyreNode.disambiguatedChildren(sectionTabs)) { item in
                    makeTab(for: item.node)
                }
            }
        }
    }

    /// The attributes belong to the tab itself, not to what it shows.
    @TabContentBuilder<String>
    private func makeTab(for tabNode: FyreNode) -> some TabContent<String> {
        let spec = tabNode.accessibilitySpec
        let value = spec.resolvedValue(in: activeSession?.appLocale ?? .current)
        let tab = badgedTab(for: tabNode)
            .accessibilityLabel(SwiftUI.Text(verbatim: spec.label ?? ""), isEnabled: spec.label != nil)
            .accessibilityHint(SwiftUI.Text(verbatim: spec.hint ?? ""), isEnabled: spec.hint != nil)
            .accessibilityValue(SwiftUI.Text(value ?? ""), isEnabled: value != nil)
            .fyreModifiers(tabNode.elementModifiers(session: activeSession))
        #if os(watchOS)
        tab
        #else
        if #available(iOS 18.4, macOS 15.4, tvOS 18.4, visionOS 2.4, *) {
            tab.disabled(tabNode.isDisabled)
        } else {
            tab
        }
        #endif
    }

    @TabContentBuilder<String>
    private func badgedTab(for tabNode: FyreNode) -> some TabContent<String> {
        #if !os(tvOS) && !os(watchOS)
        if let rawBadge = tabNode.attributeValue(for: "badge"), !rawBadge.isEmpty {
            if let intBadge = Int(rawBadge.trimmingCharacters(in: .whitespacesAndNewlines)) {
                baseTab(for: tabNode)
                    .badge(intBadge)
            } else {
                baseTab(for: tabNode)
                    .badge(SwiftUI.Text(rawBadge))
            }
        } else {
            baseTab(for: tabNode)
        }
        #else
        baseTab(for: tabNode)
        #endif
    }

    @TabContentBuilder<String>
    private func baseTab(for tabNode: FyreNode) -> some TabContent<String> {
        let value = Self.tabValue(for: tabNode)
        let title = tabNode.attributeValue(for: "title") ?? ""
        let role = Self.tabRole(for: tabNode)

        if tabNode.hasTemplate("label") {
            SwiftUI.Tab(value: value, role: role) {
                tabNode.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: tabNode, appliesAttributes: false))
            } label: {
                tabNode.childrenViews(in: "label")
            }
        } else if let image = tabNode.attributeValue(for: "image"), !image.isEmpty {
            SwiftUI.Tab(title, image: image, value: value, role: role) {
                tabNode.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: tabNode, appliesAttributes: false))
            }
        } else if let systemImage = tabNode.attributeValue(for: "systemImage"), !systemImage.isEmpty {
            SwiftUI.Tab(title, systemImage: systemImage, value: value, role: role) {
                tabNode.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: tabNode, appliesAttributes: false))
            }
        } else if role != nil && title.isEmpty {
            SwiftUI.Tab(value: value, role: role) {
                tabNode.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: tabNode, appliesAttributes: false))
            }
        } else {
            SwiftUI.Tab(value: value, role: role) {
                tabNode.childrenViews(in: "content", default: true)
                    .modifier(FyreUnwrappedElementModifier(node: tabNode, appliesAttributes: false))
            } label: {
                SwiftUI.Text(title)
            }
        }
    }

    private func diagnoseDuplicateTabValues(in items: [FyreNode]) {
        var seen: Set<String> = []
        for item in items {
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
        if let header = sectionNode.attributeValue(for: "header"), !header.isEmpty {
            return header
        }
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

    /// The value that the page gives to a tab: its `tag`, its `value`, as in SwiftUI, or its `id`.
    @MainActor
    static func explicitValue(ofTab tabNode: FyreNode) -> String? {
        tabNode.attributeValue(for: "tag") ?? tabNode.attributeValue(for: "value") ?? tabNode.rowValue
    }

    @MainActor
    static func shownTabNode(of node: FyreNode) -> FyreNode? {
        let shownTab = shownTab(of: node)
        return (resolveTabNodes(in: node) + fallbackTabChildren(in: node)).first { tabValue(for: $0) == shownTab }
    }

    /// The value of the tab that `node` shows.
    @MainActor
    static func shownTab(of node: FyreNode) -> String? {
        if let shownTab = node.shownTab ?? authoritativeSelection(for: node) { return shownTab }
        let tabs = resolveTabNodes(in: node)
        return (tabs.first ?? fallbackTabChildren(in: node).first).map(tabValue)
    }

    @MainActor
    static func tabRole(for tabNode: FyreNode) -> TabRole? {
        guard let raw = tabNode.attributeValue(for: "role") else { return nil }
        switch FyreContainerParsing.normalizeToken(raw).lowercased() {
        case "search":
            return .search
        default:
            return nil
        }
    }
}

extension TabContent<String> {
    /// What the style of a `<Tab>` or `<TabSection>` says about the tab itself.
    @TabContentBuilder<String>
    fileprivate func fyreModifiers(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            fyreHelp(modifiers).fyreDefaultSectionExpansion(modifiers)
        } else {
            self
        }
    }

    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @TabContentBuilder<String>
    private func fyreHelp(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .help(let text)? = modifiers.last(HelpModifier.self) {
            help(text)
        } else {
            self
        }
    }

    @available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    @TabContentBuilder<String>
    private func fyreDefaultSectionExpansion(_ modifiers: [any FyreElementModifier]) -> some TabContent<String> {
        if case .defaultSectionExpansion(let expansion)? = modifiers.last(DefaultSectionExpansionModifier.self) {
            defaultSectionExpansion(expansion)
        } else {
            self
        }
    }
}
