//
//  SteadyTextControl.swift
//  FyreSwiftUI
//

import SwiftUI

/// Updates a text control only when it has something else to show, because an update can disturb typing.
/// SwiftUI writes the text of an editor again, which ends the composition of an input method.
/// On iOS, SwiftUI also ignores a key that UIKit handles while a field updates, and then takes the letter back
/// (FB26086693).
struct SteadyTextControl<Control: View, Value: Equatable>: View, @MainActor Equatable {
    let text: Value
    /// ``PageTextSelection/revision``
    var selection = 0
    let instanceID: UInt64
    let isFrozen: Bool
    /// The attributes it reads update the control by themselves.
    @ViewBuilder let control: () -> Control

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.selection == rhs.selection && lhs.instanceID == rhs.instanceID && lhs.isFrozen == rhs.isFrozen
    }

    var body: some View {
        control()
    }
}
