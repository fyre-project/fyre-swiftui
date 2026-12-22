// For a bug that not every platform has: `withKnownIssue("…") { … } when: { isVisionOS }`.

public var isMacOS: Bool {
    #if os(macOS)
    true
    #else
    false
    #endif
}

public var isVisionOS: Bool {
    #if os(visionOS)
    true
    #else
    false
    #endif
}
