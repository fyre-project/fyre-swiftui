import SwiftUI

#if os(macOS)

/// Tells the page which modifier keys the user holds: `onModifierKeysChanged(mask: .option, initial: false, changed)`.
///
/// The event has the names of the keys that were held, `old`, and of those that are held, `new`. With `initial`, the
/// page also hears which keys are held when the element shows.
public enum OnModifierKeysChangedModifier: Sendable {
    case onModifierKeysChanged(mask: EventModifiers, initial: Bool, perform: String)
}

extension OnModifierKeysChangedModifier: RuntimeViewModifier {
    public static var baseName: String { "onModifierKeysChanged" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnModifierKeysChangedModifier"
        try syntax.validateArguments(allowedLabels: ["mask", "initial"], maxUnlabeled: 3, modifier: modifier)
        let mask = try syntax.parseDefaultArgument(named: "mask", default: EventModifiers.all, modifier: modifier)
        let initial = try syntax.parseDefaultArgument(named: "initial", default: true, modifier: modifier)
        let names = syntax.arguments.filter { $0.label == nil }
        guard names.count == 1 else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "event name")
        }
        self = .onModifierKeysChanged(
            mask: mask, initial: initial, perform: try FyreEventName(names[0], modifier: modifier).rawValue
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onModifierKeysChanged(let mask, let initial, let perform):
            OnModifierKeysChangedBody(mask: mask, initial: initial, eventName: perform, content: content)
        }
    }
}

private struct OnModifierKeysChangedBody<Content: View>: View {
    let mask: EventModifiers
    let initial: Bool
    let eventName: String
    let content: Content

    private let presses = FyreEventSender(isFromUser: true, isPress: false)
    private let reports = FyreEventSender(isFromUser: false)

    var body: some View {
        let sendPress = presses.send
        let report = reports.send
        content.onModifierKeysChanged(mask: mask, initial: initial) { old, new in
            let (detail, isFromUser) = OnModifierKeysChangedModifier.report(old: old, new: new)
            (isFromUser ? sendPress : report)(eventName, detail)
        }
    }
}

extension OnModifierKeysChangedModifier {
    /// What the page hears when SwiftUI says that the keys are now `new` and were `old`.
    static func report(old: EventModifiers, new: EventModifiers) -> (detail: [String: [String]], isFromUser: Bool) {
        let all: [(EventModifiers, String)] = [
            (.capsLock, "capsLock"), (.shift, "shift"), (.control, "control"), (.option, "option"),
            (.command, "command"), (.numericPad, "numericPad"),
        ]
        let names = { (keys: EventModifiers) in all.filter { keys.contains($0.0) }.map(\.1) }
        // The first call of `initial` has no key press: the keys have not changed.
        return (["old": names(old), "new": names(new)], old != new)
    }
}
#endif
