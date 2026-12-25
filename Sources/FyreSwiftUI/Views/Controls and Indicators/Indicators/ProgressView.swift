//
//  ProgressView.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// Displays progress toward a target value or across a timer interval.
///
/// ## Attributes
/// * `value`
/// * `total` / `max`
/// * `timerInterval:start` / `timerIntervalStart`
/// * `timerInterval:end` / `timerIntervalEnd`
/// * `countsDown`
///
/// ## Children
/// * `label` (default)
/// * `currentValueLabel`
struct ProgressView: View {
    let node: FyreNode
    let session: FyreTabSession?
    let timeZone: TimeZone

    private var countsDown: Bool {
        node.explicitBool(for: "countsDown", session: session) ?? true
    }

    private func resolveValue() -> Double? {
        FyreNumberParsing.parseFiniteDouble(node: node, attribute: "value", session: session)
    }

    private func resolveTotal() -> Double {
        let parsed = FyreNumberParsing.parseFiniteDouble(node: node, attribute: "total", session: session)
            ?? FyreNumberParsing.parseFiniteDouble(node: node, attribute: "max", session: session)
        guard let parsed else { return 1.0 }
        guard parsed > 0 else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Ignored non-positive ProgressView total=\"\(parsed)\" (must be > 0) — fell back to 1.0.",
                hint: "Provide a positive total value (> 0) on <ProgressView>.",
                node: node,
                session: session,
                dedupeKey: "progress-total:\(node.id):\(parsed)",
                deferSessionRecord: true
            )
            return 1.0
        }
        return parsed
    }

    private func bucketChildren() -> (label: [FyreNode], currentValue: [FyreNode]) {
        var label: [FyreNode] = []
        var currentValue: [FyreNode] = []
        for child in node.renderableChildren {
            switch child.templateName {
            case nil, "label":
                label.append(child)
            case "currentValueLabel":
                currentValue.append(child)
            default:
                break
            }
        }
        return (label, currentValue)
    }

    var body: some View {
        let buckets = bucketChildren()
        let labelItems = FyreNode.disambiguatedChildren(buckets.label)
        let currentItems = FyreNode.disambiguatedChildren(buckets.currentValue)
        let hasLabel = !labelItems.isEmpty
        let hasCurrent = !currentItems.isEmpty

        SwiftUI.Group {
            if let interval = node.timerInterval(in: timeZone, session: session) {
                switch (hasLabel, hasCurrent) {
                case (false, false):
                    SwiftUI.ProgressView(
                        timerInterval: interval,
                        countsDown: countsDown
                    )
                case (true, false):
                    SwiftUI.ProgressView(
                        timerInterval: interval,
                        countsDown: countsDown
                    ) {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                case (false, true):
                    SwiftUI.ProgressView(
                        timerInterval: interval,
                        countsDown: countsDown
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        ForEach(currentItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                case (true, true):
                    SwiftUI.ProgressView(
                        timerInterval: interval,
                        countsDown: countsDown
                    ) {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    } currentValueLabel: {
                        ForEach(currentItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                }
            } else if let value = resolveValue() {
                let safeTotal = resolveTotal()
                let clampedValue = min(max(value, 0), safeTotal)
                switch (hasLabel, hasCurrent) {
                case (false, false):
                    SwiftUI.ProgressView(
                        value: clampedValue,
                        total: safeTotal
                    )
                case (true, false):
                    SwiftUI.ProgressView(
                        value: clampedValue,
                        total: safeTotal
                    ) {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                case (false, true):
                    SwiftUI.ProgressView(
                        value: clampedValue,
                        total: safeTotal
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        ForEach(currentItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                case (true, true):
                    SwiftUI.ProgressView(
                        value: clampedValue,
                        total: safeTotal
                    ) {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    } currentValueLabel: {
                        ForEach(currentItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                }
            } else {
                // Evaluate total even when value is invalid (e.g. value="NaN" total="0")
                // so invalid total diagnostics are still surfaced.
                let _ = resolveTotal()
                if hasLabel {
                    SwiftUI.ProgressView {
                        ForEach(labelItems) { item in
                            NodeView(node: item.node)
                        }
                    }
                } else {
                    SwiftUI.ProgressView()
                }
            }
        }
    }
}
