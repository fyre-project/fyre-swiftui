import Foundation
import FyreBridge

/// The dialogs of a guest on the page, such as `alert()`, `confirm()` and `prompt()` of a website inside of it.
///
/// They look like those of a script on the page, but the title always says who asks. So nobody takes them for a question of the page or of the app:
///
/// ```swift
/// /// Something in your view that asks the user by itself, such as a script or a website.
/// @MainActor
/// final class Guest {
///     let origin = "https://parcels.example"
///     private let dialogs = FyreGuestDialogs()
///
///     func confirm(_ message: String, on page: FyreRenderContext) async -> Bool {
///         await dialogs.ask(.confirm(message: message), from: origin, on: page) == .accepted(text: nil)
///     }
/// }
/// ```
///
/// The user sees one dialog at a time, and those of the page come first. From the second one of the same `FyreGuestDialogs` on, the user can block all
/// others of it. That does not block those of the page.
@MainActor
public final class FyreGuestDialogs {
    /// It has shown one, so the next one offers to show no more of them, as for a page.
    var hasShownOne = false
    /// The user wants no more of them.
    var isBlocked = false {
        didSet { if isBlocked { close() } }
    }
    /// The tabs that they have been in. A guest can only be in one at a time.
    private let sessions = NSHashTable<FyreTabSession>.weakObjects()

    public init() {}

    /// Shows a dialog, and returns when the user has answered.
    ///
    /// If nobody can answer any more, it closes by itself, and the answer is `.dismissed`: when another page comes, when the page or the element that `page`
    /// belongs to goes away, or when the task around this is cancelled. The answer is also `.dismissed` if the user has blocked the dialogs.
    ///
    /// - Parameters:
    ///   - kind: `.alert`, `.confirm` or `.prompt`. The others are questions of the app, and nobody else can ask them.
    ///   - origin: Who asks, such as `https://parcels.example`. The title shows its host. Without a host, no dialog appears.
    ///   - page: What the view of the guest finds with `@Environment(\.fyreContext)`.
    public func ask(_ kind: FyreDialogKind, from origin: String, on page: FyreRenderContext) async -> FyreDialogResponse {
        guard let session = page.session, session.isMountedInFyreView, !page.isFrozenSnapshot, !isBlocked, !Task.isCancelled else { return .dismissed }
        if let node = page.node, session.store.node(for: node.id) !== node { return .dismissed }
        guard kind.canBeOfGuest, URL(string: origin)?.host()?.isEmpty == false else {
            page.report(
                "A guest on the page wanted to ask something, and nobody would have known who asks: '\(origin)' is no address with a host.",
                hint: "FyreGuestDialogs shows an alert, a confirm or a prompt with an origin such as 'https://parcels.example'."
            )
            return .dismissed
        }
        sessions.add(session)
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { answer in
                session.receiveGuestDialog(kind, from: origin, FyreGuestQuestion(id: id, dialogs: self, node: page.node) { answer.resume(returning: $0) })
            }
        } onCancel: {
            Task { @MainActor in session.closeGuestDialogs { $0.id == id } }
        }
    }

    /// Closes the dialog that is open, and those that wait. The guest has gone, or the user cannot see it any more. The answers are `.dismissed`.
    public func close() {
        for session in sessions.allObjects { session.closeGuestDialogs { $0.dialogs === self } }
    }
}

/// A question that waits in the client, and not in the engine.
struct FyreGuestQuestion {
    let id: UUID
    let dialogs: FyreGuestDialogs
    /// The element that the guest is in.
    let node: FyreNode?
    let answer: @MainActor (FyreDialogResponse) -> Void
}

private extension FyreDialogKind {
    /// The client has its own words for the other questions, and nobody else speaks in its name.
    var canBeOfGuest: Bool {
        switch self {
        case .alert, .confirm, .prompt: true
        case .leavePage, .sendAgain: false
        }
    }
}
