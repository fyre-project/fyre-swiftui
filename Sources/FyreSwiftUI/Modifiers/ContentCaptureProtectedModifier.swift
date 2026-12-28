import SwiftUI

/// Hides the whole screen of an Apple Vision Pro in screenshots, in recordings and from others who see it, as long as the element is on it. The app
/// needs an entitlement of Apple for that. `contentCaptureProtected(false)` turns it off.
///
/// ```vml
/// <Text style="contentCaptureProtected()">Your code is 1815</Text>
/// ```
#if os(visionOS)
enum ContentCaptureProtectedModifier: @unchecked Sendable {
    case contentCaptureProtected(Bool)
}

extension ContentCaptureProtectedModifier: RuntimeViewModifier {
    static var baseName: String { "contentCaptureProtected" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ContentCaptureProtectedModifier")
        let value0: Swift.Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "isProtected", default: true, modifier: "ContentCaptureProtectedModifier")
        self = .contentCaptureProtected(value0)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .contentCaptureProtected(let isProtected):
            _content.contentCaptureProtected(isProtected)
        }
    }
}
#endif
