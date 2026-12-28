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
/// * `readonly` - The link opens no input.
struct TextFieldLink: View {
    let control: FyreFormControl<String>

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var node: FyreNode { control.node }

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
        if control.isReadOnly {
            // SwiftUI has no `readonly`. This looks like the link, and does nothing.
            SwiftUI.Button {} label: {
                labelView
            }
        } else {
            SwiftUI.TextFieldLink(
                prompt: prompt.map(SwiftUI.Text.init)
            ) {
                labelView
            } onSubmit: { newValue in
                // The page can have changed while the input was open.
                guard !isDisabled, !control.isReadOnly else { return }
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
}
#endif
