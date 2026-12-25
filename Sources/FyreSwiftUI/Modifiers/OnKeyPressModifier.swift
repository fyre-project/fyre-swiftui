import SwiftUI
import FyreBridge

#if os(iOS) || os(macOS) || os(visionOS) || os(tvOS)
/// Tells the page of key presses on a focusable view, and keeps them from the view: `onKeyPress(.return, action: send)`.
///
/// `onKeyPress(.return)` only says that the key was pressed. The other forms, `onKeyPress(.return, phases:)`,
/// `onKeyPress(keys:)`, `onKeyPress(characters:)` and `onKeyPress(phases:)`, also say what the key typed, the phase
/// and the modifiers.
@available(iOS 17.0, macOS 14.0, *)
public enum OnKeyPressModifier: @unchecked Sendable {
    case onKeyPress(key: KeyEquivalent, action: String)
    case report(Keys, phases: KeyPress.Phases, action: String)

    /// Which keys a `report` is about.
    public enum Keys {
        case key(KeyEquivalent)
        case keys(Set<KeyEquivalent>)
        case characters(CharacterSet)
        case any
    }
}

@available(iOS 17.0, macOS 14.0, *)
extension OnKeyPressModifier: RuntimeViewModifier {
    public static var baseName: String { "onKeyPress" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnKeyPressModifier"
        try syntax.validateArguments(
            allowedLabels: ["keys", "characters", "phases", "action"], maxUnlabeled: 1, modifier: modifier
        )
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "shortcutPress"

        var which: [(argument: String, keys: Keys)] = []
        if syntax.unlabeledArgument(at: 0) != nil {
            which.append(("key", .key(try syntax.parseUnlabeledArgument(at: 0, name: "key", modifier: modifier))))
        }
        if let keys: [KeyEquivalent] = try syntax.parseOptionalArgument(named: "keys", modifier: modifier) {
            which.append(("keys", .keys(Set(keys))))
        }
        if let characters: CharacterSet = try syntax.parseOptionalArgument(named: "characters", modifier: modifier) {
            which.append(("characters", .characters(characters)))
        }
        guard which.count <= 1 else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: which[1].argument, reason: "only one of the key, keys and characters"
            )
        }
        let phases: KeyPress.Phases? = try syntax.parseOptionalArgument(named: "phases", modifier: modifier)

        if case .key(let key) = which.first?.keys, phases == nil {
            self = .onKeyPress(key: key, action: action)
        } else {
            self = .report(which.first?.keys ?? .any, phases: phases ?? [.down, .repeat], action: action)
        }
    }

    public func body(content _content: Content) -> some View {
        switch self {
        case .onKeyPress(let key, let action):
            OnKeyPressModifierBody(key: key, eventName: action, content: _content)
        case .report(let keys, let phases, let action):
            KeyPressReportBody(keys: keys, phases: phases, eventName: action, content: _content)
        }
    }

    /// The name of a key with one, or else its character.
    fileprivate static func name(of key: KeyEquivalent) -> String {
        switch key {
        case .return: return "return"
        case .tab: return "tab"
        case .space: return "space"
        case .clear: return "clear"
        // The delete key of a Mac types DEL, which is not `.delete`.
        case .delete, "\u{7F}": return "delete"
        case .deleteForward: return "deleteForward"
        case .upArrow: return "upArrow"
        case .downArrow: return "downArrow"
        case .leftArrow: return "leftArrow"
        case .rightArrow: return "rightArrow"
        case .pageUp: return "pageUp"
        case .pageDown: return "pageDown"
        case .home: return "home"
        case .end: return "end"
        case .escape: return "escape"
        default: return String(key.character)
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
private struct OnKeyPressModifierBody<Content: View>: View {
    let key: KeyEquivalent
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: true, isPress: false)

    var body: some View {
        let send = events.send, isListening = events.nodeID != nil
        content.onKeyPress(key) {
            guard isListening else { return .ignored }
            send(eventName, ["key": OnKeyPressModifier.name(of: key)])
            return .handled
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
private struct KeyPressReportBody<Content: View>: View {
    let keys: OnKeyPressModifier.Keys
    let phases: KeyPress.Phases
    let eventName: String
    let content: Content

    private let events = FyreEventSender(isFromUser: true, isPress: false)

    var body: some View {
        let send = events.send, isListening = events.nodeID != nil
        let report = { (press: KeyPress) -> KeyPress.Result in
            guard isListening else { return .ignored }
            send(eventName, [
                "key": OnKeyPressModifier.name(of: press.key),
                "characters": press.characters,
                "phase": press.phase == .up ? "up" : press.phase == .repeat ? "repeat" : "down",
                "modifiers": press.modifiers.names,
            ])
            return .handled
        }
        switch keys {
        case .key(let key): content.onKeyPress(key, phases: phases, action: report)
        case .keys(let keys): content.onKeyPress(keys: keys, phases: phases, action: report)
        case .characters(let characters): content.onKeyPress(characters: characters, phases: phases, action: report)
        case .any: content.onKeyPress(phases: phases, action: report)
        }
    }
}

extension EventModifiers {
    /// The keys as events name them.
    var names: [String] {
        let all: [(EventModifiers, String)] = [
            (.capsLock, "capsLock"), (.shift, "shift"), (.control, "control"), (.option, "option"),
            (.command, "command"), (.numericPad, "numericPad"),
        ]
        return all.filter { contains($0.0) }.map(\.1)
    }
}

@available(iOS 17.0, macOS 14.0, *)
extension KeyPress.Phases: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            var phases: KeyPress.Phases = []
            for element in elements {
                guard let phase = KeyPress.Phases(syntax: element) else { return nil }
                phases.formUnion(phase)
            }
            self = phases
            return
        }
        switch syntax.memberName(allowingBase: "KeyPress.Phases") {
        case "down": self = .down
        case "repeat": self = .repeat
        case "up": self = .up
        case "all": self = .all
        default: return nil
        }
    }
}

/// `.decimalDigits` and the like, or `CharacterSet(charactersIn: "+-")`.
extension CharacterSet: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if case .call(let call) = syntax {
            guard call.callee.identifierName == "CharacterSet", call.arguments.count == 1,
                  let characters = call.argument(named: "charactersIn").flatMap({ String(syntax: $0.expression) })
            else { return nil }
            self.init(charactersIn: characters)
            return
        }
        switch syntax.memberName(allowingBase: "CharacterSet") {
        case "alphanumerics": self = .alphanumerics
        case "capitalizedLetters": self = .capitalizedLetters
        case "controlCharacters": self = .controlCharacters
        case "decimalDigits": self = .decimalDigits
        case "letters": self = .letters
        case "lowercaseLetters": self = .lowercaseLetters
        case "newlines": self = .newlines
        case "punctuationCharacters": self = .punctuationCharacters
        case "symbols": self = .symbols
        case "uppercaseLetters": self = .uppercaseLetters
        case "whitespaces": self = .whitespaces
        case "whitespacesAndNewlines": self = .whitespacesAndNewlines
        default: return nil
        }
    }
}
#endif
