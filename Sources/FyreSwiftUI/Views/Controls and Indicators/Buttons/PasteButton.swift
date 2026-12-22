//
//  PasteButton.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if os(iOS) || os(macOS) || os(visionOS)

/// Dispatches a `"paste"` custom event with the clipboard's `String` contents when tapped.
struct PasteButton: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    var body: some View {
        SwiftUI.PasteButton(payloadType: String.self) { strings in
            Task { @MainActor in
                guard !isDisabled else { return }
                FyreControlHelpers.dispatchCustomEvent(
                    node,
                    name: "paste",
                    detail: ["strings": strings],
                    isFromUser: true,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        }
    }
}
#endif
