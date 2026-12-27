//
//  FyreDates.swift
//  FyreSwiftUI
//

import Foundation

/// Reads and writes dates as client-spec 3.4 says: `2026-12-24`, `18:30`, `18:30:15` or `2026-12-24T18:30`, in the time zone of the
/// user and in the Gregorian calendar, whatever calendar the user has.
struct FyreDates {
    /// What a control shows.
    enum Parts {
        case day, time, timeWithSeconds, dayAndTime

        var isTime: Bool { self == .time || self == .timeWithSeconds }
    }

    let calendar: Calendar

    init(in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    /// Reads a date with or without the seconds and a time zone, such as `2026-12-24T18:30:15.5+01:00`. A day alone means its
    /// first minute. A time alone is only enough for a control that shows no day.
    func read(_ text: String, _ parts: Parts = .dayAndTime) -> Date? {
        var reader = DateReader(text)
        if parts.isTime, let time = reader.time(), reader.isAtEnd { return dateOfTime(time) }

        reader = DateReader(text)
        guard var date = reader.day(), isInCalendar(date) else { return nil }
        if !reader.isAtEnd {
            guard reader.skip("Tt "), let time = reader.time() else { return nil }
            (date.hour, date.minute, date.second, date.nanosecond) = (time.hour, time.minute, time.second, time.nanosecond)
            if !reader.isAtEnd {
                date.timeZone = reader.timeZone()
                guard date.timeZone != nil, reader.isAtEnd else { return nil }
            }
        }
        let moment = calendar.date(from: date)
        return parts.isTime ? moment.flatMap { dateOfTime(calendar.dateComponents([.hour, .minute, .second], from: $0)) } : moment
    }

    func write(_ date: Date, _ parts: Parts) -> String {
        let values = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day = String(format: "%04d-%02d-%02d", values.year ?? 0, values.month ?? 0, values.day ?? 0)
        let time = String(format: "%02d:%02d", values.hour ?? 0, values.minute ?? 0)
        return switch parts {
        case .day: day
        case .time: time
        case .timeWithSeconds: time + String(format: ":%02d", values.second ?? 0)
        case .dayAndTime: "\(day)T\(time)"
        }
    }

    /// Writes the day and the time, which only has seconds if there are any.
    func write(_ date: Date) -> String {
        guard calendar.component(.second, from: date) > 0 else { return write(date, .dayAndTime) }
        return "\(write(date, .day))T\(write(date, .timeWithSeconds))"
    }

    /// The first and the last date that the user can choose. The page can also have written them the wrong way round.
    func range(from first: String?, to last: String?, _ parts: Parts) -> (first: Date?, last: Date?) {
        let ends = (first.flatMap { read($0, parts) }, last.flatMap { read($0, parts) })
        if let first = ends.0, let last = ends.1, first > last { return (last, first) }
        return ends
    }

    /// When the day after `date` starts. A day can have 23 or 25 hours.
    func endOfDay(_ date: Date) -> Date {
        calendar.dateInterval(of: .day, for: date)?.end ?? date
    }

    /// A time without a day is on 1 January 2001: no clock on earth was changed on that day.
    private func dateOfTime(_ time: DateComponents) -> Date? {
        var time = time
        (time.year, time.month, time.day) = (2001, 1, 1)
        return calendar.date(from: time)
    }

    /// Whether there is such a day: 29 February is only there in some years.
    private func isInCalendar(_ day: DateComponents) -> Bool {
        let month = calendar.date(from: DateComponents(year: day.year, month: day.month))
        return month.flatMap { calendar.range(of: .day, in: .month, for: $0) }?.contains(day.day ?? 0) ?? false
    }
}

/// Reads the parts of a date, one after another.
private struct DateReader {
    private var signs: Substring.UTF8View

    init(_ text: String) {
        signs = text.trimmingCharacters(in: .whitespacesAndNewlines)[...].utf8
    }

    var isAtEnd: Bool { signs.isEmpty }

    mutating func skip(_ allowed: String) -> Bool {
        guard let sign = signs.first, allowed.utf8.contains(sign) else { return false }
        signs.removeFirst()
        return true
    }

    /// Reads a number of two or four digits.
    private mutating func number(_ digits: Int, upTo highest: Int) -> Int? {
        let written = signs.prefix(digits)
        guard written.count == digits, written.allSatisfy({ "0123456789".utf8.contains($0) }),
              let number = Int(Substring(written)), number <= highest else { return nil }
        signs.removeFirst(digits)
        return number
    }

    mutating func day() -> DateComponents? {
        guard let year = number(4, upTo: 9999), skip("-"),
              let month = number(2, upTo: 12), month > 0, skip("-"),
              let day = number(2, upTo: 31) else { return nil }
        return DateComponents(year: year, month: month, day: day)
    }

    mutating func time() -> DateComponents? {
        guard let hour = number(2, upTo: 23), skip(":"), let minute = number(2, upTo: 59) else { return nil }
        var time = DateComponents(hour: hour, minute: minute, second: 0)
        guard skip(":") else { return time }
        time.second = number(2, upTo: 59)
        guard time.second != nil else { return nil }
        if skip(".") {
            let fraction = signs.prefix { "0123456789".utf8.contains($0) }
            guard let part = Double("0.\(Substring(fraction))"), !fraction.isEmpty else { return nil }
            time.nanosecond = Int(part * 1_000_000_000)
            signs.removeFirst(fraction.count)
        }
        return time
    }

    /// `Z`, `+01:00` or `+0100`
    mutating func timeZone() -> TimeZone? {
        if skip("Zz") { return .gmt }
        let isBehind = skip("-")
        guard isBehind || skip("+"), let hours = number(2, upTo: 23) else { return nil }
        _ = skip(":")
        guard let minutes = number(2, upTo: 59) else { return nil }
        return TimeZone(secondsFromGMT: (hours * 3600 + minutes * 60) * (isBehind ? -1 : 1))
    }
}
