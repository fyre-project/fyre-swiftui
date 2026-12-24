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
    /// With another number, the control updates although its text is the same.
    var revision = 0
    /// A control needs these two if its bindings keep the element.
    var instanceID: UInt64 = 0
    var isFrozen = false
    /// The attributes it reads update the control by themselves.
    @ViewBuilder let control: () -> Control

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.revision == rhs.revision && lhs.instanceID == rhs.instanceID && lhs.isFrozen == rhs.isFrozen
    }

    var body: some View {
        control()
    }
}
