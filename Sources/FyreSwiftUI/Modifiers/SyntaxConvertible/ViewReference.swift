import SwiftUI

struct ViewReference: View, SyntaxConvertible {
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    let reference: String?

    nonisolated init(reference: String?) {
        self.reference = reference
    }

    nonisolated init?(syntax: ModifierExpr) {
        switch syntax {
        case .slot(let name), .identifier(let name):
            guard !name.isEmpty, !name.hasPrefix("$") else {
                return nil
            }
            self.reference = name
        default:
            return nil
        }
    }

    var body: some View {
        if let reference, let node {
            if node.isEvicted {
                EmptyView()
            } else {
                let _ = Self.reportMissingTemplate(reference, of: node, in: session)
                node.childrenViews(in: reference, default: false)
            }
        } else {
            if let reference {
                let _ = FyreDiagnostics.emit(
                    code: .env001,
                    message: "Cannot resolve template slot '\(reference)' because enclosing FyreNode is missing from SwiftUI environment.",
                    hint: "Ensure ViewReference is rendered inside a Fyre NodeView hierarchy.",
                    session: session,
                    dedupeKey: "slot-no-node:\(reference)",
                    deferSessionRecord: true
                )
            }
            EmptyView()
        }
    }

    /// Says it if `node` has no element in this template.
    static func reportMissingTemplate(_ name: String, of node: FyreNode, in session: FyreTabSession?) {
        guard !node.isEvicted, !node.children.contains(where: { $0.templateName == name }) else { return }
        FyreDiagnostics.emit(
            code: .tag003,
            message: "Modifier referenced template slot '\(name)', but no direct child with template=\"\(name)\" was found.",
            hint: "Add a child element with template=\"\(name)\" inside <\(node.tagName)>.",
            node: node,
            session: session,
            dedupeKey: "slot-missing:\(node.id):\(name)",
            deferSessionRecord: true
        )
    }
}
