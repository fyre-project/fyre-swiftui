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
/// * `selection`, or its alias `value` - The date, such as `2026-12-24T18:30`, in the time zone of the user.
/// * `min` - The first date that the user can choose.
/// * `max` - The last date that the user can choose.
/// * `displayedComponents` - `date`, `hourAndMinute`, or both (default). On Apple Watch also `hourMinuteAndSecond`.
/// * `readonly` - Whether the user can only read the date.
struct DatePicker: View {
    /// What `displayedComponents` can say for a day, or for a time. The engine knows these words from the manifest.
    static let day = "date", time = "hourAndMinute", timeWithSeconds = "hourMinuteAndSecond"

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

    /// `nil` if it says something else, or what this system does not have.
    static func parts(_ displayedComponents: String) -> FyreDates.Parts? {
        func says(_ word: String) -> Bool { displayedComponents.caseInsensitiveCompare(word) == .orderedSame }
        if says(day) { return .day }
        if says(time) { return .time }
        #if os(watchOS)
        if says(timeWithSeconds) { return .timeWithSeconds }
        #endif
        return Set(displayedComponents.words) == [day, time] ? .dayAndTime : nil
    }

    /// What `node` says, or `nil` without the attribute.
    static func parts(of node: FyreNode, session: FyreTabSession?) -> FyreDates.Parts? {
        #if os(watchOS)
        let expected = "date, hourAndMinute, both with a comma, or hourMinuteAndSecond"
        #else
        let expected = "date, hourAndMinute, or both with a comma"
        #endif
        return node.attributeValue(
            for: "displayedComponents", expected: expected, wordsOfSomeSystems: [timeWithSeconds], session: session, parse: parts
        )
    }

    private var parts: FyreDates.Parts { Self.parts(of: node, session: session) ?? .dayAndTime }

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
        node.reportUnknown("start", "end", instead: "min and max", session: session ?? fyreContext.session)
        let (first, last) = dates.range(
            from: node.attributeValue(for: "min"),
            to: node.attributeValue(for: "max"),
            parts
        )
        return (first, parts == .day ? last.map { dates.endOfDay($0).addingTimeInterval(-1) } : last)
    }

    private var isReadOnly: Bool {
        node.presenceBool(for: "readonly", session: session ?? fyreContext.session)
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
