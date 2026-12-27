import SwiftUI
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

/// A page and its user have the same dates, whatever time zone and calendar the user has.
@MainActor
@Suite("Dates", .oneAtATime)
struct DateTests {
    nonisolated static let zones = ["Europe/Berlin", "America/New_York", "Asia/Kolkata", "Pacific/Kiritimati"]

    private static func dates(in zone: String) throws -> FyreDates {
        FyreDates(in: try #require(TimeZone(identifier: zone)))
    }

    private static func utc(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    @Test("A date without a time zone is one of the user", arguments: [
        ("2026-12-24T18:30", "2026-12-24T17:30:00Z"),
        ("2026-07-01 18:30", "2026-07-01T16:30:00Z"),
        ("2026-12-24t18:30:15", "2026-12-24T17:30:15Z"),
        ("2026-12-24", "2026-12-23T23:00:00Z"),
        (" 2026-12-24T18:30:00Z\n", "2026-12-24T18:30:00Z"),
        ("2026-12-24T18:30z", "2026-12-24T18:30:00Z"),
        ("2026-12-24T18:30-03:30", "2026-12-24T22:00:00Z"),
        ("2026-12-24T18:30:59+0530", "2026-12-24T13:00:59Z"),
        ("2024-02-29", "2024-02-28T23:00:00Z"),
    ])
    func reads(text: String, moment: String) throws {
        #expect(try Self.dates(in: "Europe/Berlin").read(text) == Self.utc(moment))
    }

    @Test("A fraction of a second counts")
    func fraction() throws {
        let date = try #require(try Self.dates(in: "UTC").read("2024-03-14T15:19:26.25Z"))
        #expect(try abs(date.timeIntervalSince(Self.utc("2024-03-14T15:19:26Z")) - 0.25) < 0.001)
    }

    @Test("The client reads and writes a date as the engine does", arguments: zones, [
        ("", FyreDates.Parts.dayAndTime), ("date", .day), ("hourAndMinute", .time),
    ])
    func sameAsEngine(zone: String, displayed: (String, FyreDates.Parts)) async throws {
        let dates = try Self.dates(in: zone)
        let texts = [
            "2026-12-24", "2026-12-24T18:30", "2026-12-24 08:05:59", "2026-12-24t18:30:59.999", "18:30", "08:05:15.25",
            "2026-12-24T23:30:00Z", "2026-07-01T23:30:00-03:30", "2026-01-01T00:15+0100", "2026-10-25T00:30Z",
            "2026-10-25T01:30Z", "2026-11-01T05:30Z", "2026-11-01T06:30Z", "2026-03-29T01:30Z", "2024-02-29", " 2026-12-24 ",
            "", "tomorrow", "24.12.2026", "2026-12", "20261224", "2026-13-01", "2026-00-01", "2026-04-31", "2026-02-29",
            "2026-12-2", "2026-12-24T", "2026-12-24T18", "2026-12-24T18:3", "2026-12-24T24:00", "2026-12-24T18:60",
            "2026-12-24T18:30:60", "2026-12-24T18:30:0", "2026-12-24T18:30:00.", "2026-12-24T18:30:00Zulu", "18:30Z",
            "2026-12-24T18:30:00+1", "2026-12-24T18:30:00+24:00", "2026-12-24T18:30:00+01:0", "2026-12-24X18:30", "2026-12-24Z",
        ]
        let host = LocalVMLMockHost()
        host.setTime(try Self.utc("2001-02-03T04:05:06Z"))
        let page = texts.map { "<DatePicker displayedComponents='\(displayed.0)' value='\($0)' />" }.joined()
        host.registerRoute("/", vml: "<VStack>\(page)</VStack>")
        let engine = FyreEngine(host: host)
        engine.setClientProfile(FyreClientProfile(target: .macos, osVersion: "26.0", timeZone: zone))
        let session = try await engine.openTab(url: URL(string: "https://app.example/"))
        #expect(await waitUntil { session.hasRenderedBody })

        let now = try dates.write(Self.utc("2001-02-03T04:05:06Z"), displayed.1)
        let pickers = session.store.root?.all { $0.tagName == "DatePicker" } ?? []
        #expect(pickers.count == texts.count)
        for (text, picker) in zip(texts, pickers) {
            let written = dates.read(text, displayed.1).map { dates.write($0, displayed.1) } ?? now
            #expect(picker.controlState == .date(iso8601: written), "\(text)")
        }
        await engine.shutdown()
    }

    @Test("A day has 23, 24 or 25 hours, and not every day has a midnight", arguments: [
        ("Europe/Berlin", "2026-03-29", 23), ("Europe/Berlin", "2026-10-25", 25), ("Europe/Berlin", "2026-12-24", 24),
        ("Africa/Cairo", "2026-04-24", 23), ("America/Sao_Paulo", "2018-11-04", 23),
    ])
    func lengthOfDay(zone: String, day: String, hours: Double) throws {
        let dates = try Self.dates(in: zone)
        let start = try #require(dates.read(day, .day))
        #expect(dates.write(start, .day) == day)
        #expect(dates.endOfDay(start).timeIntervalSince(start) == hours * 3600)
        #expect(dates.write(dates.endOfDay(start).addingTimeInterval(-1), .day) == day)
    }

    @Test("Each time of a day is the same in every time zone, whatever its clocks did in the past", arguments: zones + [
        "Africa/Cairo", "America/St_Johns", "Asia/Tehran", "Australia/Lord_Howe",
    ])
    func times(zone: String) throws {
        let dates = try Self.dates(in: zone)
        for minute in 0..<24 * 60 {
            let time = String(format: "%02d:%02d", minute / 60, minute % 60)
            let date = try #require(dates.read(time, .time))
            #expect(dates.write(date, .time) == time)
            #expect(dates.write(date, .day) == "2001-01-01")
        }
    }

    @Test("A time with seconds always has all three parts", arguments: [
        ("18:30:15", "18:30:15"), ("18:30", "18:30:00"), ("00:04:31.75", "00:04:31"), ("2026-12-24", "00:00:00"),
        ("2026-07-01T17:30:15Z", "19:30:15"), ("18:30:60", nil),
    ])
    func seconds(text: String, written: String?) throws {
        let dates = try Self.dates(in: "Europe/Berlin")
        #expect(dates.read(text, .timeWithSeconds).map { dates.write($0, .timeWithSeconds) } == written)
    }

    @Test("A page can write the ends of a range the wrong way round, and one of them can be wrong")
    func range() throws {
        let dates = try Self.dates(in: "Europe/Berlin")
        let first = dates.read("2026-01-01"), last = dates.read("2026-12-31")
        #expect(dates.range(from: "2026-01-01", to: "2026-12-31", .day) == (first, last))
        #expect(dates.range(from: "2026-12-31", to: "2026-01-01", .day) == (first, last))
        #expect(dates.range(from: "soon", to: "2026-12-31", .day) == (nil, last))
        #expect(dates.range(from: "2026-01-01", to: nil, .day) == (first, nil))
    }
}

#if os(macOS)
import AppKit

extension DateTests {
    private static func page(
        _ vml: String, in zone: String, calendar: Calendar.Identifier = .gregorian, now: Date? = nil
    ) async throws -> ControlPage {
        try await ControlPage(vml, now: now) { user in
            user.timeZone = try #require(TimeZone(identifier: zone))
            user.calendar = Calendar(identifier: calendar)
        }
    }

    @Test("A picker shows the date of the page where the user is, and gives it back like that", arguments: [
        ("", "2026-12-24T18:30", "2026-12-24T23:30:00Z", "2026-12-25T00:30:00Z", "2026-12-24T19:30"),
        ("", "2026-12-24T18:30:00Z", "2026-12-24T18:30:00Z", "2026-12-25T00:30:00Z", "2026-12-24T19:30"),
        ("date", "2026-12-24", "2026-12-24T05:00:00Z", "2026-12-26T04:59:00Z", "2026-12-25"),
        ("[.hourAndMinute]", "18:30", "2001-01-01T23:30:00Z", "2001-01-02T00:45:00Z", "19:45"),
    ])
    func picker(displayed: String, value: String, shown: String, picked: String, result: String) async throws {
        let vml = "<DatePicker displayedComponents='\(displayed)' value='\(value)' />"
        let page = try await Self.page(vml, in: "America/New_York")
        #expect(page.view(NSDatePicker.self)?.dateValue == (try Self.utc(shown)))
        let date = try Self.utc(picked)
        try page.use(NSDatePicker.self) { $0.dateValue = date }
        #expect(page.node.controlState == .date(iso8601: result))
        #expect(await page.value() == .date(iso8601: result))
        #expect(page.view(NSDatePicker.self)?.dateValue == date)
        await page.close()
    }

    @Test("Without a value, a picker shows the moment when it came into the page, and the page knows it")
    func now() async throws {
        let page = try await Self.page("<DatePicker />", in: "Asia/Kolkata", now: Self.utc("2026-12-24T17:30:15Z"))
        #expect(await page.value() == .date(iso8601: "2026-12-24T23:00"))
        #expect(page.view(NSDatePicker.self)?.dateValue == (try Self.utc("2026-12-24T17:30:00Z")))
        await page.close()
    }

    @Test("The user can choose the last day until midnight")
    func lastDay() async throws {
        let vml = "<DatePicker displayedComponents='date' value='2026-10-24' min='2026-10-20' max='2026-10-25' />"
        let page = try await Self.page(vml, in: "Europe/Berlin")
        // Clocks are set back on that day.
        #expect(page.view(NSDatePicker.self)?.minDate == (try Self.utc("2026-10-19T22:00:00Z")))
        #expect(page.view(NSDatePicker.self)?.maxDate == (try Self.utc("2026-10-25T22:59:59Z")))
        let date = try Self.utc("2026-10-25T22:30:00Z")
        try page.use(NSDatePicker.self) { $0.dateValue = date }
        #expect(await page.value() == .date(iso8601: "2026-10-25"))
        await page.close()
    }

    @Test("A page has the Gregorian date, also if the user has another calendar", arguments: [
        Calendar.Identifier.buddhist, .hebrew, .islamicUmmAlQura, .japanese,
    ])
    func otherCalendar(calendar: Calendar.Identifier) async throws {
        let vml = "<DatePicker displayedComponents='.date' value='2026-12-24' />"
        let page = try await Self.page(vml, in: "Asia/Bangkok", calendar: calendar)
        #expect(page.view(NSDatePicker.self)?.calendar?.identifier == calendar)
        let date = try Self.utc("2026-12-31T10:00:00Z")
        try page.use(NSDatePicker.self) { $0.dateValue = date }
        #expect(await page.value() == .date(iso8601: "2026-12-31"))
        await page.close()
    }

    @Test("A date stays the same when the user goes to another time zone")
    func otherTimeZone() async throws {
        let page = try await Self.page("<DatePicker value='2026-12-24T18:30' />", in: "Europe/Berlin")
        #expect(page.view(NSDatePicker.self)?.dateValue == (try Self.utc("2026-12-24T17:30:00Z")))
        page.user.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let moment = try Self.utc("2026-12-24T23:30:00Z")
        #expect(await waitUntil { page.view(NSDatePicker.self)?.dateValue == moment })
        #expect(await page.value() == .date(iso8601: "2026-12-24T18:30"))
        let date = try Self.utc("2026-12-25T00:30:00Z")
        try page.use(NSDatePicker.self) { $0.dateValue = date }
        #expect(await page.value() == .date(iso8601: "2026-12-24T19:30"))
        await page.close()
    }

    @Test("The keyboard goes through a night in which the clock is changed as in an app", arguments: [
        ("2026-10-25T00:30", "2026-10-24T22:30:00Z"), ("2026-03-29T00:30", "2026-03-28T23:30:00Z"),
    ])
    func changedClock(value: String, moment: String) async throws {
        let page = try await Self.page("<DatePicker value='\(value)' />", in: "Europe/Berlin")
        let clock = AppClock(date: try Self.utc(moment))
        let app = HostedWindow(AppPicker(clock: clock, timeZone: page.user.timeZone), size: CGSize(width: 300, height: 100))
        func dates() -> [Date?] {
            app.layout()
            return [page.view(NSDatePicker.self)?.dateValue, app.view(NSDatePicker.self)?.dateValue]
        }
        func press(_ key: KeyEquivalent) {
            page.window.press(key)
            app.press(key)
        }
        for picker in [page.view(NSDatePicker.self), app.view(NSDatePicker.self)] {
            #expect(picker?.window?.makeFirstResponder(picker) == true)
        }
        // Tab goes from the month to the day, the year and the hour.
        for _ in 0..<3 { press(.tab) }
        var seen: [Date?] = []
        for _ in 0..<5 {
            press(.upArrow)
            #expect(dates()[0] == dates()[1])
            seen.append(dates()[1])
        }
        #expect(Set(seen).count == 5, "\(seen)")
        app.close()
        await page.close()
    }

    @MainActor
    @Observable
    fileprivate final class AppClock {
        var date: Date

        init(date: Date) { self.date = date }
    }

    /// The picker of an app.
    private struct AppPicker: View {
        @Bindable var clock: AppClock
        let timeZone: TimeZone

        var body: some View {
            SwiftUI.DatePicker("", selection: $clock.date).environment(\.timeZone, timeZone)
        }
    }
}
#endif
