import SwiftUI

/// A control that talks to the system by itself, so that its session cannot hold it back.
///
/// On an offline, loading or error screen it is turned off, because nothing works there but the three actions of the
/// screen (client-spec 9.3).
struct SystemControl<Control: View>: View {
    let node: FyreNode
    @ViewBuilder let control: Control

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        if let session = session ?? fyreContext.session, session.isLifecycleScreen {
            control
                .disabled(true)
                .allowsHitTesting(false)
                .onAppear { session.reportDropped(from: node.id) }
        } else {
            control
        }
    }
}

/// A modifier that talks to the system by itself. On an offline, loading or error screen it does nothing.
struct SystemModifier<Modifier: RuntimeViewModifier & Sendable>: RuntimeViewModifier {
    nonisolated static var baseName: String { Modifier.baseName }
    nonisolated static var attributeReferences: [String] { Modifier.attributeReferences }

    let modifier: Modifier

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    nonisolated init(syntax: ModifierCall) throws {
        modifier = try Modifier(syntax: syntax)
    }

    func body(content: Content) -> some View {
        if let session = session ?? fyreContext.session, session.isLifecycleScreen {
            content.onAppear { session.reportDropped(from: (node ?? fyreContext.node)?.id) }
        } else {
            content.modifier(modifier)
        }
    }
}

/// A `SystemModifier` of any modifier.
@MainActor
protocol FyreSystemModifier {
    var wrapped: any ViewModifier { get }
}

extension SystemModifier: FyreSystemModifier {
    var wrapped: any ViewModifier { modifier }
}
