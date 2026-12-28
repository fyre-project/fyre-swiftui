//
//  MultiDatePicker.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if os(iOS) || os(visionOS)

/// A control that allows the user to pick multiple calendar dates.
///
/// ## Attributes
/// * `selection`, or its alias `value` - JSON array or comma-separated list of days, such as `2026-12-24`.
/// * `min` - The first day that the user can choose.
/// * `max` - The last day that the user can choose.
struct MultiDatePicker: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone

    private var dates: FyreDates {
        FyreDates(in: timeZone)
    }

    /// The days are in the calendar of the user here, and in the Gregorian one in the page.
    private var selection: Binding<Set<DateComponents>> {
        var calendar = calendar
        calendar.timeZone = timeZone
        return Binding(
            get: {
                guard case let .multiDate(days) = node.controlState else { return [] }
                return Set(days.compactMap { dates.read($0, .day) }.map {
                    calendar.dateComponents([.calendar, .era, .year, .month, .day], from: $0)
                })
            },
            set: { days in
                let days = days.compactMap(calendar.date).map { dates.write($0, .day) }.sorted()
                guard !node.isDisabled, node.controlState != .multiDate(iso8601Values: days) else { return }
                FyreControlHelpers.editControl(
                    node,
                    state: .multiDate(iso8601Values: days),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    var body: some View {
        let _ = node.reportUnknown("start", "end", instead: "min and max", session: session ?? fyreContext.session)
        let (first, last) = dates.range(
            from: node.attributeValue(for: "min"),
            to: node.attributeValue(for: "max"),
            .day
        )
        // The end of the range is the first day that the user cannot choose.
        switch (first, last.map(dates.endOfDay)) {
        case let (first?, end?):
            SwiftUI.MultiDatePicker(selection: selection, in: first..<end) {
                node.childrenViews()
            }
        case let (first?, nil):
            SwiftUI.MultiDatePicker(selection: selection, in: first...) {
                node.childrenViews()
            }
        case let (nil, end?):
            SwiftUI.MultiDatePicker(selection: selection, in: ..<end) {
                node.childrenViews()
            }
        case (nil, nil):
            SwiftUI.MultiDatePicker(selection: selection) {
                node.childrenViews()
            }
        }
    }
}
#endif
