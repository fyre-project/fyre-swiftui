//
//  DatePicker.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

#if !os(tvOS)

/// A control that lets the user pick a date and/or time.
///
/// ## Attributes
/// * `selection` / `value` - The date, such as `2026-12-24T18:30`, in the time zone of the user.
/// * `start` / `min` - The first date that the user can choose.
/// * `end` / `max` - The last date that the user can choose.
/// * `displayedComponents` - `date`, `hourAndMinute`, or both (default). On Apple Watch also `hourMinuteAndSecond`.
/// * `readonly` - Whether the user can only read the date.
struct DatePicker: View {
    /// What `displayedComponents` can say for a day, or for a time. The engine knows both lists from the manifest.
    static let dayOnly = ["date", ".date", "[date]", "[.date]"]
    static let timeOnly = ["hourAndMinute", ".hourAndMinute", "[hourAndMinute]", "[.hourAndMinute]"]
    #if os(watchOS)
    static let timeWithSeconds = ["hourMinuteAndSecond", ".hourMinuteAndSecond", "[hourMinuteAndSecond]", "[.hourMinuteAndSecond]"]
    #else
    /// SwiftUI has no such picker here.
    static let timeWithSeconds: [String] = []
    #endif

    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.timeZone) private var timeZone
    /// What the user has picked. When a clock is set back, an hour comes twice, and the text of the value does not say which
    /// of the two it is.
    @State private var picked: Date?
    /// Changes when the keyboard has changed a picker that is only there to read.
    @State private var refusals = 0

    private var dates: FyreDates {
        FyreDates(in: timeZone)
    }

    static func parts(_ displayedComponents: String?) -> FyreDates.Parts {
        func isWritten(as list: [String]) -> Bool {
            list.contains { $0.caseInsensitiveCompare(displayedComponents ?? "") == .orderedSame }
        }
        if isWritten(as: dayOnly) { return .day }
        if isWritten(as: timeOnly) { return .time }
        return isWritten(as: timeWithSeconds) ? .timeWithSeconds : .dayAndTime
    }

    private var parts: FyreDates.Parts {
        Self.parts(node.attributeValue(for: "displayedComponents"))
    }

    var components: DatePickerComponents {
        #if os(watchOS)
        if parts == .timeWithSeconds { return .hourMinuteAndSecond }
        #endif
        return switch parts {
        case .day: .date
        case .time, .timeWithSeconds: .hourAndMinute
        case .dayAndTime: [.date, .hourAndMinute]
        }
    }

    private var selection: Binding<Date> {
        Binding(
            get: {
                guard case let .date(text) = node.controlState else { return .now }
                if let picked, dates.write(picked, parts) == text { return picked }
                return dates.read(text, parts) ?? .now
            },
            set: { date in
                guard !isReadOnly else { return refusals += 1 }
                picked = date
                let text = dates.write(date, parts)
                guard !node.isDisabled, node.controlState != .date(iso8601: text) else { return }
                FyreControlHelpers.editControl(
                    node,
                    state: .date(iso8601: text),
                    session: session,
                    fyreContext: fyreContext,
                    isFrozenSnapshot: isFrozenSnapshot
                )
            }
        )
    }

    /// The first and the last moment that the user can choose. The last day counts as a whole.
    private var range: (first: Date?, last: Date?) {
        let (first, last) = dates.range(
            from: node.attributeValue(for: "start") ?? node.attributeValue(for: "min"),
            to: node.attributeValue(for: "end") ?? node.attributeValue(for: "max"),
            parts
        )
        return (first, parts == .day ? last.map { dates.endOfDay($0).addingTimeInterval(-1) } : last)
    }

    private var isReadOnly: Bool {
        node.presenceBool(for: "readonly")
    }

    var body: some View {
        let _ = refusals
        picker.allowsHitTesting(!isReadOnly)
    }

    @ViewBuilder
    private var picker: some View {
        switch range {
        case let (first?, last?):
            SwiftUI.DatePicker(selection: selection, in: first...last, displayedComponents: components) {
                node.childrenViews()
            }
        case let (first?, nil):
            SwiftUI.DatePicker(selection: selection, in: first..., displayedComponents: components) {
                node.childrenViews()
            }
        case let (nil, last?):
            SwiftUI.DatePicker(selection: selection, in: ...last, displayedComponents: components) {
                node.childrenViews()
            }
        case (nil, nil):
            SwiftUI.DatePicker(selection: selection, displayedComponents: components) {
                node.childrenViews()
            }
        }
    }
}
#endif
