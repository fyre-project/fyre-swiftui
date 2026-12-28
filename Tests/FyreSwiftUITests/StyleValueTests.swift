import Symbols
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A value in a style is what SwiftUI makes of the same words. `CoverageTests` checks that a style can write each of them.
@MainActor
@Suite("Values in styles", .oneAtATime)
struct StyleValueTests {
    private func value<Value: SyntaxConvertible>(_ text: String, _ type: Value.Type = Value.self) throws -> Value {
        try #require(ModifierSyntaxParser.parseExpression(text).flatMap(Value.init(syntax:)), "\(text)")
    }

    private func isRefused<Value: SyntaxConvertible>(_ text: String, _ type: Value.Type) -> Bool {
        ModifierSyntaxParser.parseExpression(text).flatMap(Value.init(syntax:)) == nil
    }

    /// Everything inside of a value that cannot be compared itself.
    private func parts(of value: Any) -> String {
        var text = ""
        dump(value, to: &text)
        return text
    }

    @Test func springs() throws {
        #expect(try value(".spring(response: 0.3, dampingFraction: 0.7)") == Animation.spring(response: 0.3, dampingFraction: 0.7))
        #expect(try value(".spring(response: 0.3)") == Animation.spring(response: 0.3))
        #expect(try value(".spring(dampingFraction: 0.7, blendDuration: 0.1)") == Animation.spring(dampingFraction: 0.7, blendDuration: 0.1))
        #expect(try value("Animation.spring(response: 0.3).delay(1)") == Animation.spring(response: 0.3).delay(1))
        #expect(
            try value(".interactiveSpring(response: 0.3, dampingFraction: 0.7, blendDuration: 0.1)")
                == Animation.interactiveSpring(response: 0.3, dampingFraction: 0.7, blendDuration: 0.1)
        )
        #expect(try value(".interactiveSpring(response: 0.3)") == Animation.interactiveSpring(response: 0.3))
        // The two ways to write a spring do not mix.
        for text in [
            ".spring(response: 0.3, bounce: 0.2)", ".spring(response: -1)", ".spring(response: 0.3, response: 0.4)",
            ".interactiveSpring(response: 0.3, extraBounce: 0.2)", ".spring(dampingFraction: x)",
        ] {
            #expect(isRefused(text, Animation.self), "\(text)")
        }
    }

    @Test func curves() throws {
        #expect(try value(".timingCurve(.easeIn, duration: 2)") == Animation.timingCurve(.easeIn, duration: 2))
        #expect(try value(".circularEaseIn.inverse") == UnitCurve.circularEaseIn.inverse)
        let bezier = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0), endControlPoint: .bottomTrailing)
        #expect(try value(".bezier(startControlPoint: UnitPoint(x: 0.2, y: 0), endControlPoint: .bottomTrailing)") == bezier)
        #expect(isRefused(".timingCurve(.easeIn)", Animation.self))
        #expect(isRefused(".bezier(startControlPoint: .top)", UnitCurve.self))
    }

    @Test func scrollTargets() throws {
        func behavior(_ text: String) throws -> ViewAlignedScrollTargetBehavior {
            guard case .viewAligned(let behavior) = try value(text, AnyScrollTargetBehavior.self) else {
                throw ModifierParseError.missingRequiredArgument(modifier: text, argument: "viewAligned")
            }
            return behavior
        }
        #expect(parts(of: try behavior(".viewAligned")) == parts(of: ViewAlignedScrollTargetBehavior()))
        #expect(
            parts(of: try behavior(".viewAligned(limitBehavior: .alwaysByOne)"))
                == parts(of: ViewAlignedScrollTargetBehavior(limitBehavior: .alwaysByOne))
        )
        #expect(
            parts(of: try behavior(".viewAligned(limitBehavior: .never, anchor: .center)"))
                == parts(of: ViewAlignedScrollTargetBehavior(limitBehavior: .never, anchor: .center))
        )
        #expect(parts(of: try behavior(".viewAligned(anchor: nil)")) == parts(of: ViewAlignedScrollTargetBehavior(anchor: nil)))
        #expect(parts(of: try behavior(".viewAligned(anchor: .top)")) != parts(of: try behavior(".viewAligned(anchor: .bottom)")))
        for text in [".viewAligned(limitBehavior: .often)", ".viewAligned(anchor: middle)", ".viewAligned(.center)", ".pages"] {
            #expect(isRefused(text, AnyScrollTargetBehavior.self), "\(text)")
        }
}
