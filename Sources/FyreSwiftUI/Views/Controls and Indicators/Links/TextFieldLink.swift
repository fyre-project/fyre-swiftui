//
//  TextFieldLink.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if os(watchOS)

/// Requests text input on Apple Watch and submits it through `FyreTabSession.editControl`.
///
/// ## Attributes
/// * `prompt` - Describes the text input being requested.
struct TextFieldLink: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private var prompt: String? {
        node.attributeValue(for: "prompt")
    }

    private var meaningfulChildren: [FyreNode] {
        node.renderableNonTemplateChildren()
    }

    @ViewBuilder
    private var labelView: some View {
        let children = meaningfulChildren
        if children.isEmpty {
            SwiftUI.Text(prompt ?? "")
        } else {
            ForEach(FyreNode.disambiguatedChildren(children)) { item in
                NodeView(node: item.node)
            }
        }
    }

    var body: some View {
        SwiftUI.TextFieldLink(
            prompt: prompt.map(SwiftUI.Text.init)
        ) {
            labelView
        } onSubmit: { newValue in
            guard !isDisabled else { return }
            FyreControlHelpers.editControl(
                node,
                state: .text(value: newValue),
                session: session,
                fyreContext: fyreContext,
                isFrozenSnapshot: isFrozenSnapshot
            )
        }
    }
}
#endif
