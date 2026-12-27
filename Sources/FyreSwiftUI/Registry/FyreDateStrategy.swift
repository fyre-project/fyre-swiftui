import Foundation

/// Reads a date as every page writes it, for example in the attributes of a `<DatePicker>`.
///
/// ```swift
/// let start = node.attributeValue(for: "start", strategy: FyreDateStrategy())
/// ```
///
/// That is `2026-12-26T18:30`, with or without seconds and a time zone. Without one, it is in the time zone of the user. A day alone, such as `2026-12-26`, means its
/// first minute. Do not use the ISO 8601 styles of Foundation for this: the one for days also takes `2026-12-26T18:30`, for midnight.
public struct FyreDateStrategy: ParseStrategy {
    public init() {}

    public func parse(_ text: String) throws -> Date {
        guard let date = FyreDates(in: .current).read(text) else {
            throw CocoaError(.formatting, userInfo: [NSDebugDescriptionErrorKey: "'\(text)' is no date, such as 2026-12-26T18:30."])
        }
        return date
    }
}
