//
//  KeyNames.swift
//  FyreSwiftUI
//

#if os(iOS) || os(macOS) || os(visionOS)
/// Names keys as browsers do (UI Events).
enum KeyNames {
    /// Where a key is, named after a US keyboard, such as `KeyA`. Empty for a key without a name.
    static func code(of keyCode: Int) -> String {
        codes.indices.contains(keyCode) && codes[keyCode] != "-" ? codes[keyCode] : ""
    }

    /// What a key types, or its name, such as `Enter`. `typed` is what the system says that it types.
    static func key(typing typed: String, code: String) -> String {
        let isText = typed.unicodeScalars.allSatisfy {
            ![.control, .privateUse].contains($0.properties.generalCategory)
        }
        // UIKit has names of its own for the arrow keys and others, such as `UIKeyInputUpArrow`.
        if isText, !typed.isEmpty, !typed.hasPrefix("UIKeyInput") { return typed }
        if let modifier = ["Shift", "Control", "Alt", "Meta"].first(where: code.hasPrefix) { return modifier }
        // An accent that waits for its letter types nothing yet.
        if typed.isEmpty { return "Dead" }
        if code.isEmpty { return "Unidentified" }
        return code.hasPrefix("Numpad") ? String(code.dropFirst("Numpad".count)) : code
    }

    #if os(macOS)
    /// In the order of the key codes of macOS, `kVK_ANSI_A` and so on, 16 in a row.
    private static let codes = """
    KeyA KeyS KeyD KeyF KeyH KeyG KeyZ KeyX KeyC KeyV IntlBackslash KeyB KeyQ KeyW KeyE KeyR
    KeyY KeyT Digit1 Digit2 Digit3 Digit4 Digit6 Digit5 Equal Digit9 Digit7 Minus Digit8 Digit0 BracketRight KeyO
    KeyU BracketLeft KeyI KeyP Enter KeyL KeyJ Quote KeyK Semicolon Backslash Comma Slash KeyN KeyM Period
    Tab Space Backquote Backspace - Escape MetaRight MetaLeft \
    ShiftLeft CapsLock AltLeft ControlLeft ShiftRight AltRight ControlRight Fn
    F17 NumpadDecimal - NumpadMultiply - NumpadAdd - NumLock \
    AudioVolumeUp AudioVolumeDown AudioVolumeMute NumpadDivide NumpadEnter - NumpadSubtract F18
    F19 NumpadEqual Numpad0 Numpad1 Numpad2 Numpad3 Numpad4 Numpad5 Numpad6 Numpad7 F20 Numpad8 Numpad9 \
    IntlYen IntlRo NumpadComma
    F5 F6 F7 F3 F8 F9 Lang2 F11 Lang1 F13 F16 F14 - F10 ContextMenu F12
    - F15 Help Home PageUp Delete F4 End F2 PageDown F1 ArrowLeft ArrowRight ArrowDown ArrowUp
    """.split(whereSeparator: \.isWhitespace).map(String.init)
    #else
    /// In the order of `UIKeyboardHIDUsage`, 16 in a row.
    private static let codes = """
    - - - - KeyA KeyB KeyC KeyD KeyE KeyF KeyG KeyH KeyI KeyJ KeyK KeyL
    KeyM KeyN KeyO KeyP KeyQ KeyR KeyS KeyT KeyU KeyV KeyW KeyX KeyY KeyZ Digit1 Digit2
    Digit3 Digit4 Digit5 Digit6 Digit7 Digit8 Digit9 Digit0 Enter Escape Backspace Tab Space Minus Equal BracketLeft
    BracketRight Backslash Backslash Semicolon Quote Backquote Comma Period Slash CapsLock F1 F2 F3 F4 F5 F6
    F7 F8 F9 F10 F11 F12 PrintScreen ScrollLock Pause Insert Home PageUp Delete End PageDown ArrowRight
    ArrowLeft ArrowDown ArrowUp NumLock NumpadDivide NumpadMultiply NumpadSubtract NumpadAdd NumpadEnter \
    Numpad1 Numpad2 Numpad3 Numpad4 Numpad5 Numpad6 Numpad7
    Numpad8 Numpad9 Numpad0 NumpadDecimal IntlBackslash ContextMenu Power NumpadEqual F13 F14 F15 F16 F17 F18 F19 F20
    F21 F22 F23 F24
    """.split(whereSeparator: \.isWhitespace).map(String.init)
    #endif
}
#endif
