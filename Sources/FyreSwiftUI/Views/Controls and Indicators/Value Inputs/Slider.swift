//
//  Slider.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if !os(tvOS)

/// A form element for selecting a numeric value within a range.
///
/// ## Attributes
/// * `value`
/// * `in` (`"0...1"` or `"0..<100"`)
/// * `lowerBound` / `min`
/// * `upperBound` / `max`
/// * `step`
///
/// ## Children
/// * `label` (default)
/// * `minimumValueLabel`
/// * `maximumValueLabel`
struct Slider: View {
    /// Maximum discrete step count allowed before falling back to a continuous `Slider`
    /// so adversarial inputs like `min="0" max="1e20" step="1"` never trap or hang SwiftUI.
    static let maxStepCount: Double = 100_000

    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    /// Whether the user holds the thumb, and has moved it since.
    @State private var isHeld = false
    @State private var hasMoved = false

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var isDisabled: Bool {
        FyreControlHelpers.isDisabled(node)
    }

    @MainActor
    static func resolveBounds(for node: FyreNode, session: FyreTabSession?) -> ClosedRange<Double> {
        guard case let .numeric(_, low?, high?, _) = node.controlState else { return 0...1 }
        if low < high, (high - low).isFinite {
            return low...high
        }

        FyreDiagnostics.emit(
            code: .attr001,
            message: "Widened degenerate or non-finite Slider range (\(low)...\(high)).",
            hint: "Ensure 'lowerBound' is strictly less than 'upperBound' with a finite span on <Slider>.",
            node: node,
            session: session,
            dedupeKey: "slider-span:\(node.id):\(low):\(high)",
            deferSessionRecord: true
        )
        let widenedHigh = low + 1.0
        if widenedHigh.isFinite, widenedHigh > low, (widenedHigh - low).isFinite {
            return low...widenedHigh
        }
        return 0.0...1.0
    }

    @MainActor
    static func resolveStep(
        for node: FyreNode,
        in bounds: ClosedRange<Double>,
        session: FyreTabSession?
    ) -> Double? {
        guard case let .numeric(_, _, _, rawStep?) = node.controlState else { return nil }

        let span = bounds.upperBound - bounds.lowerBound
        guard rawStep > 0, rawStep <= span, span / rawStep <= Self.maxStepCount else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Ignored invalid or excessive Slider step=\"\(rawStep)\" for range \(bounds.lowerBound)...\(bounds.upperBound) (step count must be <= \(Int(Self.maxStepCount))).",
                hint: "Provide a positive step <= (upperBound - lowerBound) producing at most \(Int(Self.maxStepCount)) steps.",
                node: node,
                session: session,
                dedupeKey: "slider-step:\(node.id):\(rawStep):\(bounds.lowerBound):\(bounds.upperBound)",
                deferSessionRecord: true
            )
            return nil
        }
        return rawStep
    }

    @MainActor
    static func resolveCurrentValue(for node: FyreNode, in bounds: ClosedRange<Double>) -> Double {
        guard case let .numeric(value, _, _, _) = node.controlState else { return bounds.lowerBound }
        return min(max(value, bounds.lowerBound), bounds.upperBound)
    }

    /// The state of the control with a new value.
    @MainActor
    static func updatedControlState(for node: FyreNode, value: Double) -> FyreControlState {
        if case let .numeric(_, existingMin, existingMax, existingStep) = node.controlState {
            return .numeric(value: value, min: existingMin, max: existingMax, step: existingStep)
        }
        return .numeric(value: value, min: nil, max: nil, step: nil)
    }

    private func valueBinding(bounds: ClosedRange<Double>) -> Binding<Double> {
        Binding(
            get: { Self.resolveCurrentValue(for: node, in: bounds) },
            set: { newValue in
                guard !isDisabled, newValue.isFinite else { return }
                let clamped = min(max(newValue, bounds.lowerBound), bounds.upperBound)
                let freshCurrent = Self.resolveCurrentValue(for: node, in: bounds)
                guard clamped != freshCurrent else { return }
                if isHeld { hasMoved = true }
                FyreControlHelpers.editControl(
                    node,
                    state: Self.updatedControlState(for: node, value: clamped),
                    isFinal: !isHeld,
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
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

    private func bucketChildren() -> (
        label: [FyreNode],
        minLabel: [FyreNode],
        maxLabel: [FyreNode]
    ) {
        var label: [FyreNode] = []
        var minLabel: [FyreNode] = []
        var maxLabel: [FyreNode] = []
        for child in node.renderableChildren {
            switch child.templateName {
            case nil, "label":
                label.append(child)
            case "minimumValueLabel":
                minLabel.append(child)
            case "maximumValueLabel":
                maxLabel.append(child)
            default:
                break
            }
        }
        return (label, minLabel, maxLabel)
    }

    var body: some View {
        let bounds = Self.resolveBounds(for: node, session: activeSession)
        let step = Self.resolveStep(for: node, in: bounds, session: activeSession)
        // Subscribe to current value on body evaluation while reading fresh value inside the binding.
        let _ = Self.resolveCurrentValue(for: node, in: bounds)
        let binding = valueBinding(bounds: bounds)
        let buckets = bucketChildren()
        let labelItems = FyreNode.disambiguatedChildren(buckets.label)
        let minItems = FyreNode.disambiguatedChildren(buckets.minLabel)
        let maxItems = FyreNode.disambiguatedChildren(buckets.maxLabel)
        let hasBoundaryLabels = !minItems.isEmpty || !maxItems.isEmpty

        SwiftUI.Group {
            if let step {
                if hasBoundaryLabels {
                    SwiftUI.Slider(
                        value: binding,
                        in: bounds,
                        step: step,
                        label: {
                            ForEach(labelItems) { item in
                                NodeView(node: item.node)
                            }
                        },
                        minimumValueLabel: {
                            ForEach(minItems) { item in
                                NodeView(node: item.node)
                            }
                        },
                        maximumValueLabel: {
                            ForEach(maxItems) { item in
                                NodeView(node: item.node)
                            }
                        },
                        onEditingChanged: handleEditingChanged
                    )
                } else {
                    SwiftUI.Slider(
                        value: binding,
                        in: bounds,
                        step: step,
                        onEditingChanged: handleEditingChanged
                    ) {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                }
            } else {
                if hasBoundaryLabels {
                    SwiftUI.Slider(
                        value: binding,
                        in: bounds,
                        label: {
                            ForEach(labelItems) { item in
                                NodeView(node: item.node)
                            }
                        },
                        minimumValueLabel: {
                            ForEach(minItems) { item in
                                NodeView(node: item.node)
                            }
                        },
                        maximumValueLabel: {
                            ForEach(maxItems) { item in
                                NodeView(node: item.node)
                            }
                        },
                        onEditingChanged: handleEditingChanged
                    )
                } else {
                    SwiftUI.Slider(
                        value: binding,
                        in: bounds,
                        onEditingChanged: handleEditingChanged
                    ) {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                }
            }
        }
    }
}
#endif
