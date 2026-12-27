import SwiftUI

extension FyreNode {
    /// What the user has arranged, such as the columns of a table, as the page keeps it in an attribute: the JSON that
    /// SwiftUI writes.
    @MainActor
    func arrangement<Value: Decodable>(_ attribute: String) -> Value? {
        attributeValue(for: attribute).flatMap { try? JSONDecoder().decode(Value.self, from: Data($0.utf8)) }
    }
}

/// Keeps what the user has arranged in step with the page: the page hears of it in `change`, and what it writes into the
/// attribute wins.
struct FyreArrangementSync<Value: Codable & Equatable>: ViewModifier {
    let node: FyreNode
    let attribute: String
    /// `nil` while the user has changed nothing since the page has last said what it wants.
    @Binding var arranged: Value?

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    func body(content: Content) -> some View {
        content
            .onEveryChange(of: node.instanceID) {
                // What the user has arranged stays if the page does not say what it wants.
                if requested != nil { arranged = nil }
            }
            .onEveryChange(of: node.attributeValue(for: attribute)) { arranged = nil }
            .onEveryChange(of: arranged) { _, arranged in
                if let arranged { report(arranged) }
            }
    }

    private var requested: Value? { node.arrangement(attribute) }

    private func report(_ arranged: Value) {
        guard let session = session ?? fyreContext.session,
              !session.drops("change", of: node, if: isFrozenSnapshot || fyreContext.isFrozenSnapshot) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = (try? encoder.encode(arranged)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        // Two texts of one arrangement can differ, so this compares the values. SwiftUI also writes by itself, as into the
        // binding of an app.
        NodeAttributeReference<String>(attributeName: attribute).report(
            json, insteadOf: arranged == requested ? json : nil, to: node, in: session, isFromUser: false
        )
    }
}
