import SwiftUI

/// Says how a text or a symbol changes in an animation: `.numericText()`, `.interpolate`, `.opacity`, `.symbolEffect` or `.identity`.
/// `.symbolEffect(.replace.downUp)` says how one symbol takes the place of another.
///
/// ```vml
/// <Text style="contentTransition(.numericText(countsDown: true))">9</Text>
/// ```
enum ContentTransitionModifier: @unchecked Sendable {
    case contentTransition(ContentTransition)
}

extension ContentTransitionModifier: RuntimeViewModifier {
    static var baseName: String { "contentTransition" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ContentTransitionModifier")
        guard let transition = syntax.unlabeledArgument(at: 0).flatMap({ ContentTransition(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ContentTransitionModifier", argument: "transition")
        }
        self = .contentTransition(transition)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .contentTransition(let transition):
            ContentTransitionBody(transition: transition, content: _content)
        }
    }
}

private struct ContentTransitionBody<Content: View>: View {
    let transition: ContentTransition
    let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // `.symbolEffect` moves the symbols even when nothing animates the change.
        content.contentTransition(reduceMotion ? .opacity : transition)
    }
}
