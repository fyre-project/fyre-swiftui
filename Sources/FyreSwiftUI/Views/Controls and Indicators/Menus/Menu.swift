//
//  Menu.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if !os(watchOS)

/// Tappable element that expands to reveal a list of options.
///
/// ## Attributes
/// * `primaryAction` - There if a tap does something of its own, as with SwiftUI's `primaryAction`. The page hears it as
///   a click, and holding opens the menu.
///
/// ## Children
/// * `content` - Elements displayed when expanded (default slot).
/// * `label` - Describes the menu trigger.
struct Menu: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    /// What it shows if it has no label.
    private var title: String? {
        node.attributeValue(for: "title").flatMap { $0.isEmpty ? nil : $0 }
    }

    var body: some View {
        let _ = node.reportUnknown("label", instead: "title", session: session ?? fyreContext.session)
        StableMenu(
            node: node, session: session ?? fyreContext.session, title: title,
            hasPrimaryAction: node.presenceBool(for: "primaryAction", session: session ?? fyreContext.session),
            isFrozenSnapshot: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        )
    }
}

/// Runs again only if one of its values has changed, for the same reasons as `StableButton`.
private struct StableMenu: View {
    let node: FyreNode
    let session: FyreTabSession?
    let title: String?
    let hasPrimaryAction: Bool
    let isFrozenSnapshot: Bool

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
        if hasPrimaryAction {
            SwiftUI.Menu {
                items(buckets.content)
            } label: {
                label(buckets.label)
            } primaryAction: {
                guard !FyreControlHelpers.isDisabled(node) else { return }
                FyreControlHelpers.activate(node, session: session, isFrozenSnapshot: isFrozenSnapshot)
            }
        } else {
            SwiftUI.Menu {
                items(buckets.content)
            } label: {
                label(buckets.label)
            }
        }
    }

    private func items(_ content: [FyreNode]) -> some View {
        ForEach(FyreNode.disambiguatedChildren(content)) { item in
            NodeView(node: item.node)
        }
        .fyreItemEnvironment()
    }

    @ViewBuilder
    private func label(_ children: [FyreNode]) -> some View {
        if !children.isEmpty {
            ControlLabel(children: FyreNode.disambiguatedChildren(children))
        } else if let title {
            SwiftUI.Text(title)
        } else {
            EmptyView()
        }
    }
}
#endif
