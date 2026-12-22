/// Whether the tests run on visionOS. For a bug that only happens there: `withKnownIssue("…") { … } when: { isVisionOS }`.
public var isVisionOS: Bool {
    #if os(visionOS)
    true
    #else
    false
    #endif
}
