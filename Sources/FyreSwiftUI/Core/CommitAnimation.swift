import SwiftUI
import FyreBridge

extension FyreTabSession {
    /// Applies `commit` in its animation, as `withAnimation` does. With Reduce Motion the changes show at once.
    func applyAnimated(_ commit: RenderCommit) -> FyreNodeStore.ApplyResult {
        guard let animation = animation(of: commit), !clientProfile.reducedMotion else {
            return store.apply(commit)
        }
        return withAnimation(animation) { store.apply(commit) }
    }

    private func animation(of commit: RenderCommit) -> Animation? {
        guard let text = commit.animation else { return nil }
        let syntax = ModifierSyntaxParser.parseExpression(text)
        if let syntax, syntax.isNil { return nil }
        if let animation = syntax.flatMap(Animation.init(syntax:)) { return animation }

        let name = ModifierResolutionIssue.truncateRawSyntax(text)
        FyreDiagnostics.emit(
            severity: .warning,
            category: .modifier,
            code: "FYRE-MOD-002",
            message: "Unknown animation '\(name)' of an update. The update is applied without it.",
            hint: "Use one that the animation(...) modifier takes, such as '.bouncy' or '.easeInOut(duration: 0.3)'.",
            session: self,
            dedupeKey: "commit-animation:\(name)"
        )
        return nil
    }
}
