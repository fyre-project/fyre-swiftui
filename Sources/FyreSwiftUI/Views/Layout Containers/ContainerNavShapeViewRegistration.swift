//
//  ContainerNavShapeViewRegistration.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

extension FyreElementRegistry {
    func registerBuiltInContainerNavShapeViews() {
        registerView(
            "VStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing"],
                defaultAriaRole: "group"
            )
        ) { VStack(node: $0) }
        registerView(
            "HStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing"],
                defaultAriaRole: "group"
            )
        ) { HStack(node: $0) }
        registerView(
            "ZStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment"],
                defaultAriaRole: "group"
            )
        ) { ZStack(node: $0) }
        registerView(
            "LazyVStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "group"
            )
        ) { LazyVStack(node: $0) }
        registerView(
            "LazyHStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "group"
            )
        ) { LazyHStack(node: $0) }
        registerView(
            "LazyVGrid",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["columns", "alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "grid"
            )
        ) { LazyVGrid(node: $0) }
        registerView(
            "LazyHGrid",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["rows", "alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "grid"
            )
        ) { LazyHGrid(node: $0) }
        registerView(
            "Grid",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "horizontalSpacing", "verticalSpacing"],
                defaultAriaRole: "grid"
            )
        ) { Grid(node: $0) }
        registerView(
            "GridRow",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment"],
                defaultAriaRole: "row"
            )
        ) { GridRow(node: $0) }
        registerView(
            "List",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "multiple"],
                defaultAriaRole: "list",
                dispatchedEvents: ["selectionChange", "delete", "move"]
            )
        ) { List(node: $0) }
        registerView(
            "Section",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["isExpanded", "header", "footer"],
                defaultAriaRole: "region",
                templateSlots: ["content", "header", "footer"]
            )
        ) { Section(node: $0) }
        registerView(
            "Table",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "sortOrder"],
                defaultAriaRole: "table"
            )
        ) { Table(node: $0) }
        registerView(
            "TableColumn",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title", "sortBy"],
                defaultAriaRole: "columnheader"
            )
        ) { _ in EmptyView() }
        registerView(
            "TableRow",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["id", "value"],
                defaultAriaRole: "row"
            )
        ) { _ in EmptyView() }
        registerView(
            "Form",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "form"
            )
        ) { Form(node: $0) }
        registerView(
            "LabeledContent",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["label", "value"],
                templateSlots: ["content", "label"]
            )
        ) { LabeledContent(node: $0) }
        registerView(
            "ControlGroup",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "group",
                templateSlots: ["content", "label"]
            )
        ) { ControlGroup(node: $0) }
        registerView(
            "DisclosureGroup",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["isExpanded", "label"],
                formAssociated: true,
                controlStateSchema: .checked,
                defaultAriaRole: "group",
                templateSlots: ["content", "label"],
                jsProperties: ["open"],
                dispatchedEvents: ["toggle", "change"]
            )
        ) { DisclosureGroup(node: $0) }
        registerView(
            "Group",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "group"
            )
        ) { Group(node: $0) }
        registerView(
            "GroupBox",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["label"],
                defaultAriaRole: "group",
                templateSlots: ["content", "label"]
            )
        ) { GroupBox(node: $0) }
        registerView(
            "ScrollView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["axes", "axis", "showsIndicators", "scrollPosition", "scrollPositionAnchor"],
                defaultAriaRole: "region",
                jsProperties: ["scrollTop", "scrollLeft", "scrollWidth", "scrollHeight"],
                jsMethods: ["scrollTo", "scrollIntoView"],
                dispatchedEvents: ["scroll"]
            )
        ) { ScrollView(node: $0) }
        registerView(
            "Spacer",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["minLength"]
            )
        ) { Spacer(node: $0) }
        registerView(
            "Divider",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "separator"
            )
        ) { _ in SwiftUI.Divider() }
        registerView(
            "ViewThatFits",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["axes"]
            )
        ) { ViewThatFits(node: $0) }
        registerView(
            "TabView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "value"],
                controlStateSchema: .selection,
                defaultAriaRole: "tablist",
                jsProperties: ["selection"],
                dispatchedEvents: ["change"]
            )
        ) { TabView(node: $0) }
        registerView(
            "Tab",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title", "systemImage", "value", "badge", "role"],
                defaultAriaRole: "tab",
                templateSlots: ["content", "label"]
            )
        ) { _ in EmptyView() }
        registerView(
            "TabSection",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title"],
                templateSlots: ["header"]
            )
        ) { _ in EmptyView() }
        registerView(
            "GlassEffectContainer",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["spacing"]
            )
        ) { GlassEffectContainer(node: $0) }
        registerView(
            "ToolbarItem",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["placement", "id"],
                templateSlots: ["content"]
            )
        ) { _ in EmptyView() }
        registerView(
            "ToolbarItemGroup",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["placement"],
                templateSlots: ["content", "label"]
            )
        ) { _ in EmptyView() }
        registerView(
            "ToolbarTitleMenu",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "menu"
            )
        ) { _ in EmptyView() }
        registerView(
            "NavigationStack",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "navigation"
            )
        ) { NavigationStack(node: $0) }
        registerView(
            "NavigationSplitView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["columnVisibility"],
                defaultAriaRole: "navigation",
                templateSlots: ["sidebar", "content", "detail"]
            )
        ) { NavigationSplitView(node: $0) }
        registerView(
            "NavigationLink",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["destination", "href", "value", "disabled"],
                defaultAriaRole: "link",
                templateSlots: ["label", "destination"],
                dispatchedEvents: ["click", "navigate"]
            )
        ) { NavigationLink(node: $0) }
        #if os(macOS)
        registerView(
            "HSplitView",
            descriptor: FyreElementDescriptor(defaultAriaRole: "group")
        ) { HSplitView(node: $0) }
        registerView(
            "VSplitView",
            descriptor: FyreElementDescriptor(defaultAriaRole: "group")
        ) { VSplitView(node: $0) }
        #else
        registerView(
            "HSplitView",
            descriptor: FyreElementDescriptor(defaultAriaRole: "group")
        ) { HStack(node: $0) }
        registerView(
            "VSplitView",
            descriptor: FyreElementDescriptor(defaultAriaRole: "group")
        ) { VStack(node: $0) }
        #endif
        registerView(
            "Color",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["name", "value"]
            )
        ) { ColorView(node: $0) }
        registerView(
            "NamespaceContext",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["id"]
            )
        ) { NamespaceContext(node: $0) }
        registerView(
            "Rectangle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0) }
        registerView(
            "RoundedRectangle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["cornerRadius", "style"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0) }
        registerView(
            "Circle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0) }
        registerView(
            "Capsule",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["style"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0) }
        registerView(
            "Ellipse",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0) }
        registerView(
            "UnevenRoundedRectangle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["topLeadingRadius", "bottomLeadingRadius", "bottomTrailingRadius", "topTrailingRadius", "style"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0) }
        #if os(visionOS)
        registerView(
            "RealityView",
            descriptor: FyreElementDescriptor(
                templateSlots: ["phase.empty", "phase.failure"]
            )
        ) { RealityView(node: $0) }
        registerView(
            "Model3D",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["url", "name"],
                templateSlots: ["phase.empty", "phase.failure"]
            )
        ) { Model3D(node: $0) }
        registerView("Box") { _ in EmptyView() }
        registerView("Sphere") { _ in EmptyView() }
        registerView("Cylinder") { _ in EmptyView() }
        registerView("Cone") { _ in EmptyView() }
        registerView("Text3D") { _ in EmptyView() }
        #endif
    }
}

// MARK: - Shared Container Parsing & Child Helpers

enum FyreContainerParsing {
    /// Trims surrounding whitespace/newlines and strips a single optional leading `.`.
    static func normalizeToken(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed
    }

    /// Parses a SwiftUI `Alignment` after normalizing surrounding whitespace and an optional leading `.`.
    static func parseAlignment(_ raw: String?) -> Alignment? {
        guard let raw else { return nil }
        let normalized = normalizeToken(raw)
        guard !normalized.isEmpty else { return nil }
        return try? AlignmentParseStrategy().parse(normalized)
    }

    /// Splits a comma-separated option-set string (optionally enclosed in `[...]`) into normalized tokens.
    static func splitOptionTokens(_ raw: String) -> [String] {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            trimmed = String(trimmed.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return [] }
        return trimmed.split(separator: ",").map { normalizeToken(String($0)) }
    }
}

extension FyreNode {
    /// Returns `true` when this node represents meaningful renderable content
    /// (excluding `.comment`, `.template`, and whitespace-only `.text` nodes).
    var isRenderableInContainer: Bool {
        switch kind {
        case .comment, .template:
            return false
        case .text:
            return !textValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .element, .document, .documentFragment, .documentType:
            return true
        }
    }

    /// Returns `true` when `style` declares a parsed `tag(...)` view modifier so enclosing
    /// containers (`Picker`, `List`, `Section`, `Group`, `TabView`) do not overwrite it.
    @MainActor
    func hasExplicitStyleTag(using parser: ModifierParser? = nil) -> Bool {
        guard let style, !style.isEmpty, style.contains("tag(") else { return false }
        let parsed = parser?.parse(style, resolvingAttributesOf: self)
            ?? ModifierParser.parseStatic(style, resolvingAttributesOf: self)
        return parsed.modifiers.contains { $0.viewModifier?.modifier is TagModifier }
    }

    /// Extracts the string tag declared via `style="tag(...)"`, if any.
    @MainActor
    func explicitStyleStringTag(using parser: ModifierParser? = nil) -> String? {
        guard let style, !style.isEmpty, style.contains("tag(") else { return nil }
        let parsed = parser?.parse(style, resolvingAttributesOf: self)
            ?? ModifierParser.parseStatic(style, resolvingAttributesOf: self)
        var resolved: String?
        for entry in parsed.modifiers {
            if case .tag(let value, _) = entry.viewModifier?.modifier as? TagModifier {
                if let str = value.base as? String {
                    resolved = str
                } else {
                    resolved = String(describing: value.base)
                }
            }
        }
        return resolved
    }
}
