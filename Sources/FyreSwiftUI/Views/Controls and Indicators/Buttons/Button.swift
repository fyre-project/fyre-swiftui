//
//  Button.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// `<Button>`, activates the bound Fyre element when tapped.
///
/// ## Attributes
/// * `role` - Optional semantic role (`destructive`, `cancel`, `close`, `confirm`).
struct Button: View {
    private let node: FyreNode
    private let role: ButtonRole?
    private let children: [FyreNode.DisambiguatedChildNode]

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreLifecycleActionHandler) private var lifecycleActionHandler

    /// Reads the element here, for ``NodeContent``. If `body` did, SwiftUI would follow the element once more.
    init(node: FyreNode) {
        self.node = node
        role = node.attributeValue(for: "role", strategy: .buttonRole)
        children = node.disambiguatedRenderableNonTemplateChildren()
    }

    var body: some View {
        StableButton(
            node: node,
            session: session ?? fyreContext.session,
            children: children,
            lifecycleActionHandler: lifecycleActionHandler,
            role: role,
            isFrozenSnapshot: isFrozenSnapshot || fyreContext.isFrozenSnapshot
        )
    }
}

/// Runs again only if one of its values has changed. For SwiftUI, each new closure is a change, and it would build the
/// whole control group around the button again (`ControlLabel`).
///
/// For a while after the start of an app, SwiftUI compares these values byte by byte. There, an `@Environment` always
/// differs, and so does a gap between two values. So the largest ones come first.
private struct StableButton: View {
    let node: FyreNode
    let session: FyreTabSession?
    let children: [FyreNode.DisambiguatedChildNode]
    let lifecycleActionHandler: (@MainActor (FyreLifecycleLocalAction) -> Void)?
    let role: ButtonRole?
    let isFrozenSnapshot: Bool

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    var body: some View {
        SwiftUI.Button(role: role) {
            guard !isDisabled else { return }
            if let lifecycleActionHandler,
               let rawAction = node.attributeValue(for: "action")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               let localAction = FyreLifecycleLocalAction(rawValue: rawAction)
            {
                lifecycleActionHandler(localAction)
                return
            }
            FyreControlHelpers.activate(node, session: session, isFrozenSnapshot: isFrozenSnapshot)
        } label: {
            ControlLabel(children: children)
        }
    }
}

extension ParseStrategy where Self == ButtonRoleParseStrategy {
    static var buttonRole: ButtonRoleParseStrategy { ButtonRoleParseStrategy() }
}

struct ButtonRoleParseStrategy: ParseStrategy, Sendable {
    typealias ParseInput = String
    typealias ParseOutput = ButtonRole

    func parse(_ value: String) throws -> ButtonRole {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedValue = trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed

        switch normalizedValue {
        case "cancel":
            return .cancel
        case "destructive":
            return .destructive
        case "close":
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
                return .close
            }
            throw FyreControlParseError()
        case "confirm":
            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
                return .confirm
            }
            throw FyreControlParseError()
        default:
            throw FyreControlParseError()
        }
    }
}
