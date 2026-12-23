//
//  Stepper.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if !os(tvOS)

/// A form element for incrementing or decrementing a value within optional bounds.
///
/// ## Attributes
/// * `value`
/// * `step`
/// * `lowerBound` / `min`
/// * `upperBound` / `max`
struct Stepper: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    @MainActor
    static func resolveStep(for node: FyreNode, session: FyreTabSession?) -> Double {
        let parsed: Double?
        if case let .numeric(_, _, _, stepVal?) = node.controlState {
            parsed = stepVal
        } else {
            parsed = FyreNumberParsing.parseFiniteDouble(node: node, attribute: "step", session: session)
        }
        guard let parsed else { return 1.0 }
        guard parsed.isFinite, parsed > 0 else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Ignored non-positive Stepper step=\"\(parsed)\" (must be > 0) — fell back to 1.0.",
                hint: "Provide a positive finite value (> 0) for 'step' on <Stepper>.",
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
    static func resolveBounds(
        for node: FyreNode,
        session: FyreTabSession?
    ) -> (lower: Double?, upper: Double?) {
        let range = FyreNumberParsing.parseNumericRange(node: node, attribute: "in", session: session)

        let rawLower: Double?
        if case let .numeric(_, minVal?, _, _) = node.controlState {
            rawLower = minVal.isFinite ? minVal : nil
        } else {
            rawLower = FyreNumberParsing.parseFiniteDouble(node: node, attribute: "lowerBound", session: session)
                ?? FyreNumberParsing.parseFiniteDouble(node: node, attribute: "min", session: session)
                ?? range?.lower
        }

        let rawUpper: Double?
        if case let .numeric(_, _, maxVal?, _) = node.controlState {
            rawUpper = maxVal.isFinite ? maxVal : nil
        } else {
            rawUpper = FyreNumberParsing.parseFiniteDouble(node: node, attribute: "upperBound", session: session)
                ?? FyreNumberParsing.parseFiniteDouble(node: node, attribute: "max", session: session)
                ?? range?.upper
        }

        if let low = rawLower, let high = rawUpper {
            if low > high {
                FyreDiagnostics.emit(
                    severity: .warning,
                    category: .attribute,
                    code: "FYRE-ATTR-001",
                    message: "Normalized inverted Stepper range (\(low)...\(high)) to \(high)...\(low).",
                    hint: "Ensure 'lowerBound'/'min' is less than or equal to 'upperBound'/'max' on <Stepper>.",
                    node: node,
                    session: session,
                    dedupeKey: "stepper-inv:\(node.id):\(low):\(high)",
                    deferSessionRecord: true
                )
                return (high, low)
            }
            return (low, high)
        }
        return (rawLower, rawUpper)
    }

    @MainActor
    static func resolveCurrentValue(
        for node: FyreNode,
        lowerBound: Double?,
        session: FyreTabSession?
    ) -> Double {
        let raw: Double
        if case let .numeric(val, _, _, _) = node.controlState {
            if val.isFinite {
                raw = val
            } else {
                FyreDiagnostics.emit(
                    severity: .warning,
                    category: .attribute,
                    code: "FYRE-ATTR-001",
                    message: "Ignored non-finite Stepper control state value (\(val)).",
                    hint: "Provide a finite number for <Stepper> value.",
                    node: node,
                    session: session,
                    dedupeKey: "stepper-val-state:\(node.id)",
                    deferSessionRecord: true
                )
                raw = lowerBound ?? 0.0
            }
        } else {
            raw = FyreNumberParsing.parseFiniteDouble(node: node, attribute: "value", session: session)
                ?? lowerBound
                ?? 0.0
        }
        return raw.isFinite ? raw : (lowerBound ?? 0.0)
    }

    /// Builds the updated `.numeric` control state without freezing attribute-sourced
    /// `min`/`max`/`step` into `node.controlState`.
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
            let bounds = Self.resolveBounds(for: node, session: activeSession)
            return Self.resolveCurrentValue(for: node, lowerBound: bounds.lower, session: activeSession)
        } set: { value in
            change(to: value)
        }
    }

    private func change(to newValue: Double) {
        let current = value.wrappedValue
        guard !isDisabled, newValue.isFinite, newValue != current else { return }
        FyreControlHelpers.editControl(
            node,
            state: Self.updatedControlState(for: node, value: newValue),
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
        FyreControlHelpers.dispatchCustomEvent(
            node,
            name: newValue > current ? "increment" : "decrement",
            detail: ["value": newValue, "step": Self.resolveStep(for: node, session: activeSession)],
            isFromUser: true,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    private func handleEditingChanged(_ isEditing: Bool) {
        guard !isDisabled else { return }
        FyreControlHelpers.dispatchCustomEvent(
            node,
            name: "editingChanged",
            detail: ["editing": isEditing],
            isFromUser: true,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    var body: some View {
        let bounds = Self.resolveBounds(for: node, session: activeSession)
        let lowest = -Double.greatestFiniteMagnitude
        let highest = Double.greatestFiniteMagnitude

        SwiftUI.Stepper(
            value: value,
            in: (bounds.lower ?? lowest)...(bounds.upper ?? highest),
            step: Self.resolveStep(for: node, session: activeSession)
        ) {
            node.childrenViews()
        } onEditingChanged: { isEditing in
            handleEditingChanged(isEditing)
        }
    }
}
#endif
