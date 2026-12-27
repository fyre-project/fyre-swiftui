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
        // Without any of these, a list only arranges its rows, see `List.usesSelection`.
        let selectionAttributes = ["selection", "selectionMode", "allowsMultipleSelection", "multiple"]
        // Whether the user can select several rows. `List` reads these attributes in the same way.
        let rowSelection = [
            FyreStateAttribute(.multiple, "selectionMode", value: "multiple"),
            FyreStateAttribute(.multiple, "selectionMode", value: ".multiple"),
            FyreStateAttribute(.multiple, "allowsMultipleSelection", value: "true"),
            FyreStateAttribute(.multiple, "allowsMultipleSelection", value: "1"),
        ]
        registerPlainView(
            "VStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing"],
                defaultAriaRole: "group"
            )
        ) { node, _ in VStack(node: node) }
        registerPlainView(
            "HStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing"],
                defaultAriaRole: "group"
            )
        ) { node, _ in HStack(node: node) }
        registerPlainView(
            "ZStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment"],
                defaultAriaRole: "group"
            )
        ) { node, _ in ZStack(node: node) }
        registerPlainView(
            "LazyVStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "group"
            )
        ) { node, _ in LazyVStack(node: node) }
        registerPlainView(
            "LazyHStack",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "group"
            )
        ) { node, _ in LazyHStack(node: node) }
        registerPlainView(
            "LazyVGrid",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["columns", "alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "grid"
            )
        ) { LazyVGrid(node: $0, session: $1.context.session) }
        registerPlainView(
            "LazyHGrid",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["rows", "alignment", "spacing", "pinnedViews"],
                defaultAriaRole: "grid"
            )
        ) { LazyHGrid(node: $0, session: $1.context.session) }
        registerPlainView(
            "Grid",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment", "horizontalSpacing", "verticalSpacing"],
                defaultAriaRole: "grid"
            )
        ) { node, _ in Grid(node: node) }
        registerPlainView(
            "GridRow",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["alignment"],
                defaultAriaRole: "row"
            )
        ) { node, _ in GridRow(node: node) }
        registerView(
            "List",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "selectionMode", "allowsMultipleSelection", "disabled"],
                formRole: .control,
                formRoleAttributes: selectionAttributes,
                controlStateSchema: .selection,
                valueAttributes: ["selection"],
                stateAttributes: rowSelection,
                defaultAriaRole: "list",
                jsProperties: ["selection"] + scrollProperties,
                jsMethods: scrollMethods,
                dispatchedEvents: ["input", "change"]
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
                jsProperties: ["isExpanded"],
                dispatchedEvents: ["input", "change"]
            )
        ) { Section(node: $0) }
        #if !os(tvOS) && !os(watchOS)
        registerView(
            "Table",
            descriptor: FyreElementDescriptor(
                observedAttributes: [
                    "selection", "selectionMode", "allowsMultipleSelection", "disabled", "columnCustomization",
                ],
                formRole: .control,
                formRoleAttributes: selectionAttributes,
                controlStateSchema: .selection,
                valueAttributes: ["selection"],
                stateAttributes: rowSelection,
                defaultAriaRole: "table",
                templateSlots: ["columns", "rows"],
                jsProperties: ["selection"] + scrollProperties,
                jsMethods: scrollMethods,
                dispatchedEvents: ["input", "change"]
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
        registerPlainView(
            "LabeledContent",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "format", "currencyCode", "nameStyle"],
                templateSlots: ["content", "label"]
            )
        ) { LabeledContent(node: $0, timeZone: $1.timeZone) }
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
                dispatchedEvents: ["input", "change"]
            )
        ) { DisclosureGroup(node: $0) }
        #endif
        registerView(
            "Group",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "group"
            )
        ) { Group(node: $0) }
        // The engine gathers the values of its controls and sends them. For the client, it is only a group.
        registerView(
            "WebForm",
            descriptor: FyreElementDescriptor(
                formRole: .form,
                defaultAriaRole: "form"
            )
        ) { Group(node: $0) }
        #if !os(tvOS) && !os(watchOS)
        registerPlainView(
            "GroupBox",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title"],
                defaultAriaRole: "group",
                templateSlots: ["content", "label"]
            )
        ) { node, _ in GroupBox(node: node) }
        #endif
        registerView(
            "ScrollView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["axes", "axis", "showsIndicators", "scrollPosition", "scrollPositionAnchor"],
                defaultAriaRole: "region",
                jsProperties: scrollProperties,
                jsMethods: scrollMethods
            )
        ) { ScrollView(node: $0) }
        registerPlainView(
            "Spacer",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["minLength"]
            )
        ) { node, _ in Spacer(node: node) }
        registerView(
            "Divider",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "separator"
            )
        ) { _ in SwiftUI.Divider() }
        registerView("EmptyView") { _ in SwiftUI.EmptyView() }
        registerPlainView(
            "ViewThatFits",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["axes"]
            )
        ) { node, _ in ViewThatFits(node: node) }
        registerView(
            "TabView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "disabled"],
                controlStateSchema: .selection,
                valueAttributes: ["selection"],
                defaultAriaRole: "tablist",
                jsProperties: ["selection"],
                dispatchedEvents: ["input", "change"]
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
            registerPlainView(
                "GlassEffectContainer",
                descriptor: FyreElementDescriptor(
                    observedAttributes: ["spacing"]
                )
            ) { node, _ in GlassEffectContainer(node: node) }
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
                observedAttributes: ["columnVisibility", "preferredCompactColumn"],
                defaultAriaRole: "navigation",
                templateSlots: ["sidebar", "content", "detail"],
                dispatchedEvents: ["change"]
            )
        ) { NavigationSplitView(node: $0) }
        registerView(
            "NavigationLink",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["destination", "value", "title", "disabled"],
                linkAttributes: ["destination"],
                linkOpens: .push,
                defaultAriaRole: "link",
                templateSlots: ["label", "destination"],
                dispatchedEvents: ["click"]
            )
        ) { NavigationLink(node: $0) }
        #if canImport(SwiftUI, _version: 8.1)
        if #available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *) {
            registerView(
                "ArrangementView",
                descriptor: FyreElementDescriptor(
                    defaultAriaRole: "group",
                    templateSlots: ["primary", "secondary"]
                )
            ) { ArrangementView(node: $0) }
        }
        #endif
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
        registerPlainView(
            "Color",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["name", "red", "green", "blue", "white", "hue", "saturation", "brightness", "opacity", "colorSpace"]
            )
        ) { node, _ in ColorView(node: node) }
        registerView(
            "NamespaceContext",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["id"]
            )
        ) { NamespaceContext(node: $0) }
        registerPlainView(
            "Rectangle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "RoundedRectangle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["cornerRadius", "cornerSize", "cornerWidth", "cornerHeight", "cornerStyle"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "Circle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "Capsule",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["cornerStyle"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "Ellipse",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "UnevenRoundedRectangle",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["cornerRadius", "topLeadingRadius", "topLeading", "bottomLeadingRadius", "bottomLeading", "bottomTrailingRadius", "bottomTrailing", "topTrailingRadius", "topTrailing", "cornerStyle"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "ContainerRelativeShape",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "Path",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["string"],
                defaultAriaRole: "img"
            )
        ) { ShapeView(node: $0, context: $1.context) }
        registerPlainView(
            "ButtonBorderShape",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(defaultAriaRole: "img")
        ) { ShapeView(node: $0, context: $1.context) }
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            registerPlainView(
                "TextInputBorderShape",
                contextSpecificModifiers: true,
                descriptor: FyreElementDescriptor(defaultAriaRole: "img")
            ) { ShapeView(node: $0, context: $1.context) }
        }
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerPlainView(
                "ConcentricRectangle",
                contextSpecificModifiers: true,
                descriptor: FyreElementDescriptor(
                    observedAttributes: [
                        "corners", "isUniform", "topLeadingCorner", "topTrailingCorner", "bottomLeadingCorner",
                        "bottomTrailingCorner", "uniformTopCorners", "uniformBottomCorners", "uniformLeadingCorners",
                        "uniformTrailingCorners",
                    ],
                    defaultAriaRole: "img"
                )
            ) { ShapeView(node: $0, context: $1.context) }
        }
        registerPlainView(
            "LinearGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "startPoint", "endPoint"]
            )
        ) { GradientView(node: $0, session: $1.context.session) }
        registerPlainView(
            "RadialGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "center", "startRadius", "endRadius"]
            )
        ) { GradientView(node: $0, session: $1.context.session) }
        registerPlainView(
            "AngularGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "center", "angle", "startAngle", "endAngle"]
            )
        ) { GradientView(node: $0, session: $1.context.session) }
        registerPlainView(
            "EllipticalGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["gradient", "colors", "stops", "center", "startRadiusFraction", "endRadiusFraction"]
            )
        ) { GradientView(node: $0, session: $1.context.session) }
        registerPlainView(
            "MeshGradient",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["width", "height", "points", "bezierPoints", "colors", "background", "smoothsColors", "colorSpace"]
            )
        ) { MeshGradientView(node: $0, session: $1.context.session) }
        #if !os(watchOS)
        if #available(tvOS 26.0, *) {
            registerView(
                "RealityView",
                descriptor: FyreElementDescriptor(templateSlots: ["phase.empty"])
            ) { RealityView(node: $0) }
            // An Apple TV has no way to point at one of them.
            #if os(tvOS)
            let events: [String] = []
            #else
            let events = ["click"]
            #endif
            for shape in ["Box", "Sphere", "Cylinder", "Cone", "Text3D"] {
                registerView(shape, descriptor: FyreElementDescriptor(dispatchedEvents: events)) { _ in EmptyView() }
            }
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
    /// (excluding `.comment`, `.template`, whitespace-only `.text` nodes, and elements such as `<style>`).
    var isRenderableInContainer: Bool {
        switch kind {
        case .comment, .template:
            return false
        case .text:
            return !textValue.allSatisfy(\.isXMLWhitespace)
        case .element:
            return !NodeContent.nonVisualDocumentTags.contains(tagName)
        case .document, .documentFragment, .documentType:
            return true
        }
    }
}
