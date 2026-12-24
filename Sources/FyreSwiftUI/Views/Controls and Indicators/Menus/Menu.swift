//
//  Menu.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if !os(watchOS)

/// Tappable element that expands to reveal a list of options.
///
/// ## Children
/// * `content` - Elements displayed when expanded (default slot).
/// * `label` - Describes the menu trigger.
struct Menu: View {
    let node: FyreNode

    /// What it shows if it has no label.
    private var title: String? {
        ["label", "title"].compactMap { node.attributeValue(for: $0) }.first { !$0.isEmpty }
    }

    var body: some View {
        StableMenu(node: node, title: title)
    }
}

/// Runs again only if one of its values has changed, for the same reasons as `StableButton`.
private struct StableMenu: View {
    let node: FyreNode
    let title: String?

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

    var body: some View {
        let buckets = bucketChildren()
        SwiftUI.Menu {
            ForEach(FyreNode.disambiguatedChildren(buckets.content)) { item in
                NodeView(node: item.node)
            }
            .environment(\.fyreIsInMenu, true)
        } label: {
            if !buckets.label.isEmpty {
                ControlLabel(children: FyreNode.disambiguatedChildren(buckets.label))
            } else if let title {
                SwiftUI.Text(title)
            } else {
                EmptyView()
            }
        }
    }
}
#endif
