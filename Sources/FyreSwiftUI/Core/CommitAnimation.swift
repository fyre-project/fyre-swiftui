import SwiftUI
import FyreBridge

extension FyreTabSession {
    /// Makes `changes` in the animation of `commit`, as `withAnimation` does. With Reduce Motion they show at once.
    func animated<Result>(as commit: RenderCommit, _ changes: () -> Result) -> Result {
        guard let animation = animation(of: commit), !clientProfile.reducedMotion else { return changes() }
        return withAnimation(animation, changes)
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
