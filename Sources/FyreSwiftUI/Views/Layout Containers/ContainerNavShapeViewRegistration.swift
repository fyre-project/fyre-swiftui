//
//  ContainerNavShapeViewRegistration.swift
//  FyreSwiftUI
//

import FyreBridge
import SwiftUI

extension FyreElementRegistry {
    func registerBuiltInContainerNavShapeViews() {
        let scrollProperties = ["scrollTop", "scrollLeft", "scrollWidth", "scrollHeight"]
        let scrollMethods = ["scrollTo", "scrollIntoView"]
        // Whether the user can select several rows. `List` reads these attributes in the same way.
        let rowSelection = [
            FyreStateAttribute(.multiple, "selectionMode", value: "multiple"),
            FyreStateAttribute(.multiple, "selectionMode", value: ".multiple"),
            FyreStateAttribute(.multiple, "allowsMultipleSelection", value: "true"),
            FyreStateAttribute(.multiple, "allowsMultipleSelection", value: "1"),
        ]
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
                observedAttributes: ["selection", "selectionMode", "allowsMultipleSelection", "disabled"],
                formRole: .control,
                controlStateSchema: .selection,
                valueAttributes: ["selection"],
                stateAttributes: rowSelection,
                defaultAriaRole: "list",
                jsProperties: ["selection"] + scrollProperties,
                jsMethods: scrollMethods,
                dispatchedEvents: ["selectionChange", "delete", "move"]
            )
        ) { List(node: $0) }
        registerView(
            "Section",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["isExpanded"],
                controlStateSchema: .checked,
                valueAttributes: ["isExpanded"],
                defaultValue: "true",
                defaultAriaRole: "region",
                templateSlots: ["content", "header", "footer"],
                jsProperties: ["isExpanded"]
            )
        ) { Section(node: $0) }
        #if !os(tvOS) && !os(watchOS)
        registerView(
            "Table",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "selectionMode", "allowsMultipleSelection", "disabled"],
                formRole: .control,
                controlStateSchema: .selection,
                valueAttributes: ["selection"],
                stateAttributes: rowSelection,
                defaultAriaRole: "table",
                templateSlots: ["columns", "rows"],
                jsProperties: ["selection"] + scrollProperties,
                jsMethods: scrollMethods
            )
        ) { Table(node: $0) }
        registerView(
            "TableColumn",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title", "width", "minWidth", "idealWidth", "maxWidth"],
                defaultAriaRole: "columnheader"
            )
        ) { _ in EmptyView() }
        registerView(
            "TableRow",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["id"],
                defaultAriaRole: "row"
            )
        ) { _ in EmptyView() }
        #endif
        registerView(
            "Form",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "form",
                jsProperties: scrollProperties,
                jsMethods: scrollMethods
            )
        ) { Form(node: $0) }
        registerView(
            "LabeledContent",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "format", "currencyCode", "nameStyle"],
                templateSlots: ["content", "label"]
            )
        ) { LabeledContent(node: $0) }
        #if !os(watchOS)
        registerView(
            "ControlGroup",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "group",
                templateSlots: ["content", "label"]
            )
        ) { ControlGroup(node: $0) }
        #endif
        #if !os(tvOS) && !os(watchOS)
        registerView(
            "DisclosureGroup",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["isExpanded", "disabled"],
                controlStateSchema: .checked,
                valueAttributes: ["isExpanded"],
                defaultAriaRole: "group",
                templateSlots: ["content", "label"],
                jsProperties: ["isExpanded"],
                dispatchedEvents: ["toggle", "change"]
            )
        ) { DisclosureGroup(node: $0) }
        #endif
        registerView(
            "Group",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "group"
            )
        ) { Group(node: $0) }
        #if !os(tvOS) && !os(watchOS)
        registerView(
            "GroupBox",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title"],
                defaultAriaRole: "group",
                templateSlots: ["content", "label"]
            )
        ) { GroupBox(node: $0) }
        #endif
        registerView(
            "ScrollView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["axes", "axis", "showsIndicators", "scrollPosition", "scrollPositionAnchor"],
                defaultAriaRole: "region",
                jsProperties: scrollProperties,
                jsMethods: scrollMethods,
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
                observedAttributes: ["selection", "disabled"],
                controlStateSchema: .selection,
                valueAttributes: ["selection"],
                defaultAriaRole: "tablist",
                jsProperties: ["selection"],
                dispatchedEvents: ["change"]
            )
        ) { TabView(node: $0) }
        registerView(
            "Tab",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title", "image", "systemImage", "value", "badge", "role", "disabled"],
                defaultAriaRole: "tab",
                templateSlots: ["content", "label"]
            )
        ) { _ in EmptyView() }
        registerView(
            "TabSection",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["header", "title"],
                templateSlots: ["content", "header"]
            )
        ) { _ in EmptyView() }
        #if !os(visionOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            registerView(
                "GlassEffectContainer",
                descriptor: FyreElementDescriptor(
                    observedAttributes: ["spacing"]
                )
            ) { GlassEffectContainer(node: $0) }
        }
        #endif
        registerView(
            "ToolbarItem",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["placement", "id", "defaultVisibility", "alwaysAvailable", "customizationBehavior"],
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
        #if os(iOS) || os(macOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            registerView(
                "ToolbarSpacer",
                descriptor: FyreElementDescriptor(
                    observedAttributes: ["placement", "sizing"]
                )
            ) { _ in EmptyView() }
        }
        #endif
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
                observedAttributes: ["destination", "value", "title", "disabled"],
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
        #endif
        registerView(
            "Color",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["name", "red", "green", "blue", "white", "hue", "saturation", "brightness", "opacity", "colorSpace"]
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
                observedAttributes: ["cornerRadius", "cornerSize", "cornerWidth", "cornerHeight", "cornerStyle"],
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
                observedAttributes: ["cornerStyle"],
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
                observedAttributes: ["cornerRadius", "topLeadingRadius", "topLeading", "bottomLeadingRadius", "bottomLeading", "bottomTrailingRadius", "bottomTrailing", "topTrailingRadius", "topTrailing", "cornerStyle"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0) }
        registerView(
            "ContainerRelativeShape",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0) }
        registerView(
            "LinearGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "startPoint", "endPoint"]
            )
        ) { GradientView(node: $0) }
        registerView(
            "RadialGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "center", "startRadius", "endRadius"]
            )
        ) { GradientView(node: $0) }
        registerView(
            "AngularGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "center", "angle", "startAngle", "endAngle"]
            )
        ) { GradientView(node: $0) }
        registerView(
            "EllipticalGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "center", "startRadiusFraction", "endRadiusFraction"]
            )
        ) { GradientView(node: $0) }
        registerView(
            "MeshGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["width", "height", "points", "bezierPoints", "colors", "background", "smoothsColors", "colorSpace"]
            )
        ) { MeshGradientView(node: $0) }
        #if !os(watchOS)
        if #available(tvOS 26.0, *) {
            registerView(
                "RealityView",
                descriptor: FyreElementDescriptor(templateSlots: ["phase.empty"])
            ) { RealityView(node: $0) }
            registerView("Box") { _ in EmptyView() }
            registerView("Sphere") { _ in EmptyView() }
            registerView("Cylinder") { _ in EmptyView() }
            registerView("Cone") { _ in EmptyView() }
            registerView("Text3D") { _ in EmptyView() }
        }
        #endif
        #if os(visionOS)
        registerView(
            "Model3D",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["url", "src", "named"],
                templateSlots: ["phase.empty", "phase.failure", "placeholder"]
            )
        ) { Model3D(node: $0) }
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

    /// Fast pre-check for whether effective styles (pre-resolved VSS statements or inline
    /// `style`) could contain a `tag(...)` modifier before invoking the modifier parser.
    @MainActor
    private var mayContainStyleTag: Bool {
        if let statements = resolvedStyleStatements {
            return statements.contains { $0.contains("tag(") }
        }
        return style?.contains("tag(") ?? false
    }

    /// Returns `true` when effective styles (pre-resolved VSS statements or inline `style`)
    /// declare a parsed `tag(...)` view modifier. A `<Group>` or `<Section>` with one is an option of its own.
    @MainActor
    func hasExplicitStyleTag(using parser: ModifierParser? = nil) -> Bool {
        guard mayContainStyleTag else { return false }
        let parsed = parser?.parse(for: self)
            ?? ModifierParser.parseStatic(for: self)
        return parsed.modifiers.contains { $0.viewModifier?.modifier is TagModifier }
    }

    /// Extracts the string tag declared via effective styles (pre-resolved VSS statements
    /// or inline `style="tag(...)"`), if any. The first one, because for SwiftUI the innermost tag counts.
    @MainActor
    func explicitStyleStringTag(using parser: ModifierParser? = nil) -> String? {
        guard mayContainStyleTag else { return nil }
        let parsed = parser?.parse(for: self)
            ?? ModifierParser.parseStatic(for: self)
        for entry in parsed.modifiers {
            if case .tag(let value, _) = entry.viewModifier?.modifier as? TagModifier {
                return value.base as? String ?? String(describing: value.base)
            }
        }
        return nil
    }
}
