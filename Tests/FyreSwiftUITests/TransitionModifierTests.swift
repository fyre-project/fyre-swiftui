import SwiftUI
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

@MainActor
@Suite("Navigation and glass transitions", .oneAtATime)
struct TransitionModifierTests {
    #if os(macOS)
    /// `FyreRenderingTests` checks the systems that have the transitions.
    @Test(arguments: [
        (#"navigationTransition(.zoom(sourceID: "p1", in: photos))"#, "macOS has no zoom transition"),
        ("navigationTransition(.crossFade)", "macOS has no crossFade transition"),
    ])
    func transitionThatMacOSDoesNotHave(style: String, reason: String) throws {
        let issue = try #require(ModifierParser.parseStatic(style).issues.first)
        #expect(issue.code == "FYRE-MOD-002")
        #expect(issue.message.contains(reason), "\(issue.message)")
    }
    #endif

    @Test(arguments: [
        #"navigationTransition(.zoom)"#,
        #"navigationTransition(.zoom(sourceID: "p1"))"#,
        #"navigationTransition(.zoom("p1", in: photos))"#,
        #"navigationTransition(.zoom(sourceID: "p1", in: photos, extra: 1))"#,
        "navigationTransition(.slide)",
        "navigationTransition()",
    ])
    func unknownNavigationTransition(style: String) throws {
        let issue = try #require(ModifierParser.parseStatic(style).issues.first)
        #expect(issue.code == "FYRE-MOD-002")
        #expect(issue.message.contains("expected .automatic, .zoom(sourceID:in:) or .crossFade"), "\(issue.message)")
    }

    @Test func automaticNavigationTransition() {
        #expect(ModifierParser.parseStatic("navigationTransition(.automatic)").issues.isEmpty)
    }

    #if !os(visionOS)
    @Test func glassTransitions() throws {
        guard #available(iOS 26, macOS 26, tvOS 26, *) else { return }
        let transitions: [(String, SwiftUI.GlassEffectTransition)] = [
            ("identity", .identity), ("materialize", .materialize), ("matchedGeometry", .matchedGeometry),
        ]
        for (name, expected) in transitions {
            let parsed = ModifierParser.parseStatic("glassEffectTransition(.\(name))")
            #expect(parsed.issues.isEmpty)
            guard case .glassEffectTransition(let transition) = parsed.modifiers.first?.viewModifier?.modifier
                as? GlassEffectTransitionModifier
            else {
                Issue.record("glassEffectTransition(.\(name)) has no modifier")
                continue
            }
            #expect(String(reflecting: transition) == String(reflecting: expected))
        }
    }
    #endif
}
