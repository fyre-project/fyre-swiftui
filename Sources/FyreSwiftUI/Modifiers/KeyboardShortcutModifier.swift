import SwiftUI

/// Modifier for adding keyboard shortcuts to buttons and controls.
///
/// Usage:
/// ```html
/// <button modifiers="keyboardShortcut(.defaultAction)">
/// <button modifiers="keyboardShortcut(.cancelAction)">
/// <button modifiers='keyboardShortcut("s", modifiers: .command)'>
/// ```
#if os(iOS) || os(macOS) || os(visionOS)
public enum KeyboardShortcutModifier: @unchecked Sendable {
    case shortcut(KeyboardShortcut)
    case keyAndModifiers(KeyEquivalent, EventModifiers)
}

extension KeyboardShortcutModifier: RuntimeViewModifier {
    public static var baseName: String { "keyboardShortcut" }

    public init(syntax: ModifierCall) throws {
        if let modifiersArg = syntax.argument(named: "modifiers") {
            try syntax.validateArguments(allowedLabels: ["modifiers"], maxUnlabeled: 1, modifier: "KeyboardShortcutModifier")
            guard let firstArg = syntax.unlabeledArgument(at: 0) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "KeyboardShortcutModifier", argument: "key")
            }
            guard let key = KeyEquivalent(syntax: firstArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "KeyboardShortcutModifier",
                    argument: "key",
                    reason: "could not parse '\(firstArg.expression.boundedDescription())' as KeyEquivalent"
                )
            }
            guard let modifiers = EventModifiers(syntax: modifiersArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "KeyboardShortcutModifier",
                    argument: "modifiers",
                    reason: "could not parse '\(modifiersArg.expression.boundedDescription())' as EventModifiers"
                )
            }
            self = .keyAndModifiers(key, modifiers)
            return
        }

        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "KeyboardShortcutModifier")
        guard let firstArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "KeyboardShortcutModifier", argument: "shortcut")
        }

        // Try parsing as a KeyboardShortcut first (.defaultAction, .cancelAction)
        if let shortcut = KeyboardShortcut(syntax: firstArg.expression) {
            self = .shortcut(shortcut)
            return
        }

        // Try parsing as key with default .command modifier
        if let key = KeyEquivalent(syntax: firstArg.expression) {
            self = .keyAndModifiers(key, .command)
            return
        }

        throw ModifierParseError.invalidArgumentValue(
            modifier: "KeyboardShortcutModifier",
            argument: "shortcut",
            reason: "could not parse '\(firstArg.expression.boundedDescription())' as KeyboardShortcut or KeyEquivalent"
        )
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .shortcut(let shortcut):
            _content.keyboardShortcut(shortcut)
        case .keyAndModifiers(let key, let modifiers):
            _content.keyboardShortcut(key, modifiers: modifiers)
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
