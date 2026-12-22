//
//  Link.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// Opens a URL externally via `SwiftUI.Link` or navigates in-app via `FyreTabSession.navigate(to:)`.
///
/// ## Attributes
/// * `destination` / `href` - Target URL (absolute or relative).
/// * `target` - Set to `"_blank"` to force opening externally.
/// * `external` - Boolean attribute to force opening externally.
struct Link: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    private func shouldOpenExternally(url: URL) -> Bool {
        if node.boolAttribute("external") {
            return true
        }
        if node.attributeValue(for: "target") == "_blank" {
            return true
        }
        return !url.isWebsite
    }

    var body: some View {
        if let url = node.linkURL(relativeTo: FyreControlHelpers.activeURL(for: activeSession), session: activeSession) {
            if shouldOpenExternally(url: url), url.scheme != nil {
                SwiftUI.Link(destination: url) {
                    node.childrenViews()
                }
            } else {
                SwiftUI.Button {
                    guard !isDisabled else { return }
                    FyreControlHelpers.navigate(
                        node,
                        to: url,
                        session: session,
                        fyreContext: fyreContext,
                        isFrozenSnapshot: isFrozenSnapshot
                    )
                } label: {
                    node.childrenViews()
                }
            }
        } else {
            SwiftUI.Group {
                node.childrenViews()
            }
        }
    }
}
