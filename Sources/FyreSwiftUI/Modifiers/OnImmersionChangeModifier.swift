import SwiftUI

#if os(visionOS)

/// Sends an event when the person makes an immersive space more or less immersive:
/// `onImmersionChange(immersed)` or `onImmersionChange(initial: false, action: immersed)`.
public enum OnImmersionChangeModifier: Sendable {
    case onImmersionChange(initial: Bool, action: String)
}

extension OnImmersionChangeModifier: RuntimeViewModifier {
    public static var baseName: String { "onImmersionChange" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnImmersionChangeModifier"
        try syntax.validateArguments(allowedLabels: ["initial", "action"], maxUnlabeled: 1, modifier: modifier)
        let initial: Bool = try syntax.parseDefaultArgument(named: "initial", default: true, modifier: modifier)
        let argument = syntax.argument(named: "action") ?? syntax.unlabeledArgument(at: 0)
        let action = try argument.map { try FyreEventName($0, modifier: modifier).rawValue } ?? "immersionChange"
        self = .onImmersionChange(initial: initial, action: action)
    }

    public func body(content: Content) -> some View {
        switch self {
        case let .onImmersionChange(initial, action):
            OnImmersionChangeBody(initial: initial, eventName: action, content: content)
        }
    }
}

private struct OnImmersionChangeBody<Content: View>: View {
    let initial: Bool
    let eventName: String
    let content: Content

    private var events = FyreEventSender(isFromUser: false)

    init(initial: Bool, eventName: String, content: Content) {
        self.initial = initial
        self.eventName = eventName
        self.content = content
    }

    var body: some View {
        let send = events.send
        content.onImmersionChange(initial: initial) { _, context in
            send(eventName, ["amount": context.amount.map { $0 as Any } ?? NSNull()])
        }
    }
}
#endif
