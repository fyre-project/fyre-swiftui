//
//  Stepper.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if !os(tvOS)

/// A form element for incrementing or decrementing a value within optional bounds.
///
/// While the user holds a button, each step sends `input`, and `change` comes when the user lets go. The Mac does not say
/// when that is, so there each step sends both.
///
/// ## Attributes
/// * `value`
/// * `step`
/// * `min` and `max`
/// * `format` (`number`, `percent`, `currency`) - Shows the value, and on a Mac the user can write it.
/// * `currencyCode`
struct Stepper: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    /// Whether the user holds a button, and has changed the value since.
    @State private var isHeld = false
    @State private var hasMoved = false

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    @MainActor
    static func resolveStep(for node: FyreNode, session: FyreTabSession?) -> Double {
        guard case let .numeric(_, _, _, parsed?) = node.controlState else { return 1.0 }
        guard parsed > 0 else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Ignored non-positive Stepper step=\"\(parsed)\" (must be > 0) — fell back to 1.0.",
                hint: "Provide a positive value (> 0) for 'step' on <Stepper>.",
                node: node,
                session: session,
                dedupeKey: "stepper-step:\(node.id):\(parsed)",
                deferSessionRecord: true
            )
            return 1.0
        }
        return parsed
    }

    @MainActor
    static func resolveCurrentValue(for node: FyreNode) -> Double {
        if case let .numeric(value, _, _, _) = node.controlState { value } else { 0 }
    }

    private var bounds: ClosedRange<Double> {
        node.reportUnknown("in", "lowerBound", "upperBound", instead: "min and max", session: activeSession)
        guard case let .numeric(_, low, high, _) = node.controlState else { return -.greatestFiniteMagnitude ... .greatestFiniteMagnitude }
        let ends = (low ?? -.greatestFiniteMagnitude, high ?? .greatestFiniteMagnitude)
        return min(ends.0, ends.1)...max(ends.0, ends.1)
    }

    /// The state of the control with a new value.
    @MainActor
    static func updatedControlState(for node: FyreNode, value: Double) -> FyreControlState {
        if case let .numeric(_, existingMin, existingMax, existingStep) = node.controlState {
            return .numeric(value: value, min: existingMin, max: existingMax, step: existingStep)
        }
        return .numeric(value: value, min: nil, max: nil, step: nil)
    }

    /// SwiftUI reads and changes the value several times before it draws again when somebody taps quickly.
    private var value: Binding<Double> {
        Binding {
            Self.resolveCurrentValue(for: node)
        } set: { value in
            change(to: value)
        }
    }

    private func change(to newValue: Double) {
        guard !isDisabled, newValue.isFinite, newValue != value.wrappedValue else { return }
        if isHeld { hasMoved = true }
        FyreControlHelpers.editControl(
            node,
            state: Self.updatedControlState(for: node, value: newValue),
            isFinal: !isHeld,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    private func handleEditingChanged(_ isEditing: Bool) {
        guard !isDisabled else { return }
        isHeld = isEditing
        if !isEditing && hasMoved {
            hasMoved = false
            FyreControlHelpers.editControl(
                node,
                state: node.controlState,
                session: session,
                fyreContext: fyreContext,
                isFrozenSnapshot: isFrozenSnapshot
            )
        }
    }

    var body: some View {
        let step = Self.resolveStep(for: node, session: activeSession)
        switch node.attributeValue(for: "format") {
        case "number": formatted(FloatingPointFormatStyle<Double>.number, step: step)
        case "percent": formatted(FloatingPointFormatStyle<Double>.Percent.percent, step: step)
        case "currency" where node.currencyCode != nil:
            formatted(FloatingPointFormatStyle<Double>.Currency.currency(code: node.currencyCode ?? ""), step: step)
        default:
            SwiftUI.Stepper(
                value: value, in: bounds, step: step,
                label: { node.childrenViews() }, onEditingChanged: handleEditingChanged
            )
        }
    }

    private func formatted<Format: ParseableFormatStyle>(
        _ format: Format, step: Double
    ) -> some View where Format.FormatInput == Double, Format.FormatOutput == String {
        SwiftUI.Stepper(
            value: value, in: bounds, step: step, format: format,
            label: { node.childrenViews() }, onEditingChanged: handleEditingChanged
        )
    }
}
#endif
