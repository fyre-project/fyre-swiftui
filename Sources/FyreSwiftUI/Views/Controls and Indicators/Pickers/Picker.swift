//
//  Picker.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// A control that picks one of several values.
///
/// ## Attributes
/// * `selection`, or its alias `value` - The value of the choice.
/// * `title` - Describes the picker, if it has no label.
///
/// ## Children
/// * `content` (default) - The choices (or `<Group>` / `<Section>` wrapping them). The value of each is its `tag`, or else
///   its text.
/// * `label` - Describes the picker.
struct Picker: View {
    private static let maxUnwrapDepth = 64

    /// The `ForEach` over these makes each id a tag. So the id is not a `String` as the selection is, or choosing
    /// the header of a section would select it.
    enum PickerItem: Identifiable {
        case option(id: FyreRenderID, node: FyreNode)
        case section(id: FyreRenderID, node: FyreNode, options: [FyreNode], header: [FyreNode], footer: [FyreNode])

        var id: FyreRenderID {
            switch self {
            case let .option(id, _):
                return id
            case let .section(id, _, _, _, _):
                return id
            }
        }
    }

    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    /// `nil` if nothing is selected. A choice can have an empty value.
    private var selectedValue: String? {
        if case let .selection(values) = node.controlState { values.first } else { nil }
    }

    private var selection: Binding<String?> {
        Binding(
            get: { selectedValue },
            set: { newValue in
                guard !isDisabled, let newValue, newValue != selectedValue else { return }
                FyreControlHelpers.editControl(
                    node,
                    state: .selection(values: [newValue]),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    private var fallbackLabelText: String? {
        if let title = node.attributeValue(for: "title"), !title.isEmpty {
            return title
        }
        return nil
    }

    private func bucketChildren() -> (content: [FyreNode], label: [FyreNode]) {
        var content: [FyreNode] = []
        var label: [FyreNode] = []
        for child in node.renderableChildren {
            switch child.templateName {
            case nil, "content":
                content.append(child)
            case "label":
                label.append(child)
            default:
                break
            }
        }
        return (content, label)
    }

    @MainActor
    static func collectItems(from nodes: [FyreNode], depth: Int = 0) -> [PickerItem] {
        var seenCounts: [FyreRenderID: Int] = [:]
        return collectItems(from: nodes, depth: depth, seenCounts: &seenCounts)
    }

    @MainActor
    private static func collectItems(
        from nodes: [FyreNode],
        depth: Int,
        seenCounts: inout [FyreRenderID: Int]
    ) -> [PickerItem] {
        guard depth <= maxUnwrapDepth else { return [] }
        var items: [PickerItem] = []

        func uniqueID(for child: FyreNode) -> FyreRenderID {
            let baseID = child.baseRenderID
            let ordinal = seenCounts[baseID, default: 0]
            seenCounts[baseID] = ordinal + 1
            return ordinal == 0 ? baseID : baseID.withDuplicateOrdinal(ordinal)
        }

        for child in nodes where child.kind == .element {
            // A `<Group>` or `<Section>` with a tag is a choice of its own.
            let hasExplicitTag = child.attributeValue(for: "tag") != nil

            if child.isGroup, !hasExplicitTag {
                items.append(contentsOf: collectItems(from: child.nonTemplateChildren(), depth: depth + 1, seenCounts: &seenCounts))
            } else if child.tagName == "Section", !hasExplicitTag {
                var sectionContent: [FyreNode] = []
                var header: [FyreNode] = []
                var footer: [FyreNode] = []
                for sectionChild in child.renderableChildren {
                    switch sectionChild.templateName {
                    case nil, "content":
                        sectionContent.append(sectionChild)
                    case "header":
                        header.append(sectionChild)
                    case "footer":
                        footer.append(sectionChild)
                    default:
                        break
                    }
                }
                let sectionOptions = collectFlatOptions(from: sectionContent, depth: depth + 1)
                items.append(.section(id: uniqueID(for: child), node: child, options: sectionOptions, header: header, footer: footer))
            } else {
                items.append(.option(id: uniqueID(for: child), node: child))
            }
        }
        return items
    }

    @MainActor
    private static func collectFlatOptions(from nodes: [FyreNode], depth: Int) -> [FyreNode] {
        guard depth <= maxUnwrapDepth else { return [] }
        var options: [FyreNode] = []
        for child in nodes where child.kind == .element {
            if child.isGroup, child.attributeValue(for: "tag") == nil {
                options.append(contentsOf: collectFlatOptions(from: child.nonTemplateChildren(), depth: depth + 1))
            } else {
                options.append(child)
            }
        }
        return options
    }

    /// As for an `option` in HTML, spaces around the text and several in a row do not count.
    private func value(of choice: FyreNode) -> String {
        choice.attributeValue(for: "tag") ?? choice.textContent.split(whereSeparator: \.isVMLWhitespace).joined(separator: " ")
    }

    private func optionView(for option: FyreNode) -> some View {
        NodeView(node: option)
            .tag(value(of: option))
    }

    var body: some View {
        let _ = node.reportUnknown("label", instead: "title", session: session ?? fyreContext.session)
        let buckets = bucketChildren()
        let items = Self.collectItems(from: buckets.content)

        SwiftUI.Picker(selection: selection) {
            ForEach(items) { item in
                switch item {
                case let .option(_, option):
                    optionView(for: option)
                case let .section(_, sectionNode, options, header, footer):
                    let disambiguatedOptions = FyreNode.disambiguatedChildren(options)
                    let disambiguatedHeader = FyreNode.disambiguatedChildren(header)
                    let disambiguatedFooter = FyreNode.disambiguatedChildren(footer)
                    // On the section itself, SwiftUI would give its label to every option.
                    let headerAttributes = FyreAccessibilityBridgeModifier(
                        node: sectionNode,
                        isFrozenSnapshot: isFrozenSnapshot,
                        isStructuralContainer: true
                    )

                    SwiftUI.Group {
                        if !disambiguatedHeader.isEmpty && !disambiguatedFooter.isEmpty {
                            SwiftUI.Section {
                                ForEach(disambiguatedOptions) { optItem in
                                    optionView(for: optItem.node)
                                }
                            } header: {
                                ForEach(disambiguatedHeader) { childItem in
                                    NodeView(node: childItem.node)
                                        .modifier(headerAttributes)
                                }
                            } footer: {
                                ForEach(disambiguatedFooter) { childItem in
                                    NodeView(node: childItem.node)
                                }
                            }
                        } else if !disambiguatedHeader.isEmpty {
                            SwiftUI.Section {
                                ForEach(disambiguatedOptions) { optItem in
                                    optionView(for: optItem.node)
                                }
                            } header: {
                                ForEach(disambiguatedHeader) { childItem in
                                    NodeView(node: childItem.node)
                                        .modifier(headerAttributes)
                                }
                            }
                        } else if !disambiguatedFooter.isEmpty {
                            SwiftUI.Section {
                                ForEach(disambiguatedOptions) { optItem in
                                    optionView(for: optItem.node)
                                }
                            } footer: {
                                ForEach(disambiguatedFooter) { childItem in
                                    NodeView(node: childItem.node)
                                }
                            }
                        } else {
                            SwiftUI.Section {
                                ForEach(disambiguatedOptions) { optItem in
                                    optionView(for: optItem.node)
                                }
                            }
                        }
                    }
                    .modifier(FyreUnwrappedElementModifier(node: sectionNode, appliesAttributes: false))
                    .disabled(sectionNode.isDisabled)
                }
            }
        } label: {
            if !buckets.label.isEmpty {
                ForEach(FyreNode.disambiguatedChildren(buckets.label)) { item in
                    NodeView(node: item.node)
                }
            } else if let labelText = fallbackLabelText {
                SwiftUI.Text(labelText)
            } else {
                EmptyView()
            }
        }
    }
}
