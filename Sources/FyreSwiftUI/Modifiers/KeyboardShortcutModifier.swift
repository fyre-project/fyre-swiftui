import SwiftUI

/// Modifier for adding keyboard shortcuts to buttons and controls.
///
/// Usage:
/// ```html
/// <button modifiers="keyboardShortcut(.defaultAction)">
/// <button modifiers="keyboardShortcut(.cancelAction)">
/// <button modifiers='keyboardShortcut("s", modifiers: .command)'>
/// <button modifiers='keyboardShortcut("[", localization: .withoutMirroring)'>
/// ```
#if os(iOS) || os(macOS) || os(visionOS)
public enum KeyboardShortcutModifier: @unchecked Sendable {
    case shortcut(KeyboardShortcut)
    case keyAndModifiers(KeyEquivalent, EventModifiers)
    case localized(KeyEquivalent, EventModifiers, KeyboardShortcut.Localization)
}

extension KeyboardShortcutModifier: RuntimeViewModifier {
    public static var baseName: String { "keyboardShortcut" }

    public init(syntax: ModifierCall) throws {
        let modifier = "KeyboardShortcutModifier"
        try syntax.validateArguments(allowedLabels: ["modifiers", "localization"], maxUnlabeled: 1, modifier: modifier)
        // With modifiers or a localization, the first argument is a key.
        let isKey = syntax.arguments.contains { $0.label != nil }
        let name = isKey ? "key" : "shortcut"
        guard let firstArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: name)
        }
        if !isKey, let shortcut = KeyboardShortcut(syntax: firstArg.expression) {
            self = .shortcut(shortcut)
            return
        }
        guard let key = KeyEquivalent(syntax: firstArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier,
                argument: name,
                reason: "could not parse '\(firstArg.expression.boundedDescription())' as "
                    + (isKey ? "KeyEquivalent" : "KeyboardShortcut or KeyEquivalent")
            )
        }
        let modifiers = try syntax.parseDefaultArgument(named: "modifiers", default: EventModifiers.command, modifier: modifier)
        guard syntax.argument(named: "localization") != nil else {
            self = .keyAndModifiers(key, modifiers)
            return
        }
        let localization = try syntax.parseDefaultArgument(
            named: "localization", default: KeyboardShortcut.Localization.automatic, modifier: modifier
        )
        self = .localized(key, modifiers, localization)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .shortcut(let shortcut):
            _content.keyboardShortcut(shortcut)
        case .keyAndModifiers(let key, let modifiers):
            _content.keyboardShortcut(key, modifiers: modifiers)
        case .localized(let key, let modifiers, let localization):
            _content.keyboardShortcut(key, modifiers: modifiers, localization: localization)
        }
    }
}

extension KeyboardShortcut.Localization: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "KeyboardShortcut.Localization") {
        case "automatic": self = .automatic
        case "withoutMirroring": self = .withoutMirroring
        case "custom": self = .custom
        default: return nil
        }
    }
}

extension KeyboardShortcut: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "KeyboardShortcut") else { return nil }

        switch name {
        case "defaultAction":
            self = .defaultAction
        case "cancelAction":
            self = .cancelAction
        default:
            return nil
        }
    }
}

extension EventModifiers: SyntaxConvertible {
    private static func parseSingle(_ syntax: ModifierExpr) -> EventModifiers? {
        guard let name = syntax.memberName(allowingBase: "EventModifiers") else { return nil }

        switch name {
        case "command":
            return .command
        case "shift":
            return .shift
        case "option":
            return .option
        case "control":
            return .control
        case "capsLock":
            return .capsLock
        case "numericPad":
            return .numericPad
        case "all":
            return .all
        default:
            return nil
        }
    }

    public init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            var combined = EventModifiers()
            for element in elements {
                guard let single = Self.parseSingle(element) else {
                    return nil
                }
                combined.insert(single)
            }
            self = combined
            return
        }

        guard let single = Self.parseSingle(syntax) else { return nil }
        self = single
    }
}
#endif
