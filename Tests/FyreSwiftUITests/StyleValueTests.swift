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
    private func read<Value: SyntaxConvertible>(_ text: String, _ type: Value.Type) -> Value? {
        guard let expression = ModifierSyntaxParser.parseExpression(text) else { return nil }
        return Value(syntax: expression)
    }

    private func value<Value: SyntaxConvertible>(_ text: String, _ type: Value.Type = Value.self) throws -> Value {
        try #require(read(text, type), "\(text)")
    }

    private func isRefused<Value: SyntaxConvertible>(_ text: String, _ type: Value.Type) -> Bool { read(text, type) == nil }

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

    @Test func transitions() throws {
        let transitions: [(String, AnyTransition)] = [
            (".scale(0.5)", .scale(scale: 0.5)), (".scale(0.5, anchor: .top)", .scale(scale: 0.5, anchor: .top)),
            (".offset(CGSize(width: 10, height: 20))", .offset(CGSize(width: 10, height: 20))),
            (".blurReplace", AnyTransition(.blurReplace)), (".blurReplace(.upUp)", AnyTransition(.blurReplace(.upUp))),
            (".opacity.animation(.easeIn(duration: 1))", .opacity.animation(.easeIn(duration: 1))),
            (".slide.combined(with: .blurReplace)", .slide.combined(with: AnyTransition(.blurReplace))),
            (".symbolEffect", AnyTransition(.symbolEffect)), (".symbolEffect(.automatic)", AnyTransition(.symbolEffect)),
            (".symbolEffect(.appear.up)", AnyTransition(.symbolEffect(.appear.up))),
            (".symbolEffect(.disappear.byLayer)", AnyTransition(.symbolEffect(.disappear.byLayer))),
            (".symbolEffect(.drawOn, options: .speed(2))", AnyTransition(.symbolEffect(.drawOn, options: .speed(2)))),
            (".symbolEffect(.drawOff.reversed)", AnyTransition(.symbolEffect(.drawOff.reversed))),
        ]
        for (text, transition) in transitions {
            #expect(parts(of: try value(text, AnyTransition.self)) == parts(of: transition), "\(text)")
        }
        #expect(parts(of: transitions[3].1) != parts(of: transitions[4].1))
        // A symbol cannot come or go with a bounce.
        for text in [".symbolEffect(.bounce)", ".blurReplace(.sideways)", ".scale(half)", ".opacity.animation(fast)"] {
            #expect(isRefused(text, AnyTransition.self), "\(text)")
        }
    }

    @Test func contentTransitions() throws {
        #expect(try value(".numericText(value: 3)") == ContentTransition.numericText(value: 3))
        #expect(try value(".symbolEffect(.automatic)") == ContentTransition.symbolEffect(.automatic))
        #expect(
            try value(".symbolEffect(.replace.offUp.byLayer, options: .speed(2))")
                == ContentTransition.symbolEffect(.replace.offUp.byLayer, options: .speed(2))
        )
        #expect(
            try value(".symbolEffect(.replace.magic(fallback: .downUp))") == ContentTransition.symbolEffect(.replace.magic(fallback: .downUp))
        )
        #expect(isRefused(".symbolEffect(.bounce)", ContentTransition.self))
        #expect(isRefused(".numericText(value: many)", ContentTransition.self))
    }

    @Test func symbolEffects() throws {
        #expect(try value(".repeat(.continuous)") == SymbolEffectOptions.repeat(.continuous))
        #expect(try value(".speed(2).repeat(.periodic(3, delay: 1))") == SymbolEffectOptions.speed(2).repeat(.periodic(3, delay: 1)))
        #expect(try value(".repeat(.periodic(delay: 1))") == SymbolEffectOptions.repeat(.periodic(delay: 1)))
        #expect(isRefused(".repeat(.periodic(0))", SymbolEffectOptions.self))
        #expect(isRefused(".repeat(.sometimes)", SymbolEffectOptions.self))
        #expect(try value(".drawOff.reversed.individually") == AnySymbolEffect.composed(.drawOff, [.reversed, .individually]))
        #expect(try value("DrawOnSymbolEffect.drawOn") == AnySymbolEffect.composed(.drawOn, []))
        for text in [".drawOn.reversed", ".appear.individually", ".replace", "BounceSymbolEffect.drawOn"] {
            #expect(isRefused(text, AnySymbolEffect.self), "\(text)")
        }
        // With Reduce Motion, a symbol still comes and goes, but without the way in between.
        #expect(try !value(".drawOff", AnySymbolEffect.self).keepsMoving)
    }

    @Test func feedback() throws {
        #expect(try value(".selection(.on)") == SensoryFeedback.selection(.on))
        #expect(try value(".press(.buttonIconOnly)") == SensoryFeedback.press(.buttonIconOnly))
        #expect(try value(".release(.slider)") == SensoryFeedback.release(.slider))
        #expect(isRefused(".release(.button)", SensoryFeedback.self))
    }

    @Test func scrollTransitions() throws {
        let configurations: [(String, ScrollTransitionConfiguration)] = [
            (".interactive(timingCurve: .easeIn)", .interactive(timingCurve: .easeIn)),
            (".animated.threshold(.visible(0.9))", .animated.threshold(.visible(0.9))),
            (".animated(.bouncy).threshold(.centered)", .animated(.bouncy).threshold(.centered)),
            (".interactive.animation(.bouncy)", .interactive.animation(.bouncy)),
            (".animated.threshold(.hidden.inset(by: 20))", .animated.threshold(.hidden.inset(by: 20))),
            (
                ".animated.threshold(.hidden.interpolated(towards: .visible, amount: 0.2))",
                .animated.threshold(.hidden.interpolated(towards: .visible, amount: 0.2))
            ),
        ]
        for (text, configuration) in configurations {
            #expect(parts(of: try value(text, ScrollTransitionConfiguration.self)) == parts(of: configuration), "\(text)")
        }
        #expect(parts(of: configurations[0].1) != parts(of: ScrollTransitionConfiguration.interactive))
        #expect(isRefused(".animated.threshold(.half)", ScrollTransitionConfiguration.self))
    }

    @Test func colorsAndGradients() throws {
        #expect(try value(".red.headroom(2)") == Color.red.headroom(2))
        #expect(try value(".red.headroom(nil)") == Color.red.headroom(nil))
        #expect(try value(".red.exposureAdjust(1).opacity(0.5)") == Color.red.exposureAdjust(1).opacity(0.5))
        #expect(try value(".red.gradient.colorSpace(.perceptual)") == Color.red.gradient.colorSpace(.perceptual))
        #expect(try value(".red.gradient.colorSpace(.device)", AnyGradient.self) != Color.red.gradient.colorSpace(.perceptual))
        #expect(isRefused(".red.gradient.colorSpace(.loud)", AnyGradient.self))
    }

    @Test func spacesAndDirections() throws {
        #expect(try value(".scrollView(axis: .vertical)") == NamedCoordinateSpace.scrollView(axis: .vertical))
        #expect(try value(".scrollView", ParsedCoordinateSpace.self).coordinateSpace == NamedCoordinateSpace.scrollView.coordinateSpace)
        #expect(
            try value(".scrollView(axis: .vertical)", ParsedCoordinateSpace.self).coordinateSpace
                == NamedCoordinateSpace.scrollView(axis: .vertical).coordinateSpace
        )
        #expect(try value(".mirrors(in: .leftToRight)") == LayoutDirectionBehavior.mirrors(in: .leftToRight))
        #expect(try value(".matchWindow") == MaterialActiveAppearance.matchWindow)
        #expect(isRefused(".scrollView(axis: .depth)", NamedCoordinateSpace.self))
    }

    @Test func files() throws {
        #expect(try value("[.epub, .usdz, .css]") == [UTType.epub, .usdz, .css])
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            #expect(try value(".markdown") == UTType.markdown)
        }
        #expect(isRefused(".xpcService", UTType.self))
    }

    /// As everywhere else, a style of another system gives a message. Before, a list took the automatic one without a word.
    @Test func listStyles() {
        #if os(iOS) || os(visionOS)
        let here = ["inset", "sidebar", "grouped", "insetGrouped"], elsewhere = ["bordered", "carousel", "elliptical"]
        #elseif os(macOS)
        let here = ["inset", "sidebar", "bordered"], elsewhere = ["grouped", "insetGrouped", "carousel", "elliptical"]
        #elseif os(tvOS)
        let here = ["grouped"], elsewhere = ["inset", "sidebar", "insetGrouped", "bordered", "carousel", "elliptical"]
        #else
        let here = ["carousel", "elliptical"], elsewhere = ["inset", "sidebar", "grouped", "insetGrouped", "bordered"]
        #endif
        for name in here + ["automatic", "plain"] {
            #expect(ModifierParser.parseStatic("listStyle(.\(name))").issues.isEmpty, "\(name)")
        }
        for name in elsewhere {
            #expect(!ModifierParser.parseStatic("listStyle(.\(name))").issues.isEmpty, "\(name)")
        }
    }

    #if os(macOS)
    @Test func valuesOfMacs() throws {
        #expect(try value(".delete", AccessibilityActionKind.self) == .delete)
        #expect(try value("'showMenu'", AccessibilityActionKind.self) == .showMenu)
        #expect(try value(".alias", DropOperation.self) == .alias)
        #expect(parts(of: try value(".accessoryBar(id: 'filters')", ToolbarPlacement.self)) == parts(of: ToolbarPlacement.accessoryBar(id: "filters")))
        #expect(try value(".window", ContainerBackgroundPlacement.self) == .window)
        #expect(try value("[.focusEffect, .interaction]", ContentShapeKinds.self) == [.focusEffect, .interaction])
    }
    #endif

    #if os(visionOS)
    @Test func valuesOfVisionPros() throws {
        #expect(try value(".systemOverlayAppearance") == Animation.systemOverlayAppearance)
        #expect(try value(".extraLargeTitle2") == Font.extraLargeTitle2)
        #expect(try value(".system(.extraLargeTitle)") == Font.system(.extraLargeTitle))
        #expect(try value("[.depth, .top]", Edge3D.Set.self) == [.depth, .top])
        for (text, anchor) in [
            (".scene(.center)", OrnamentAttachmentAnchor.scene(.center)), (".scene(UnitPoint(x: 0.2, y: 1))", .scene(UnitPoint(x: 0.2, y: 1))),
            (".parent(.topBack)", .parent(.topBack)),
        ] {
            #expect(parts(of: try value(text, OrnamentAttachmentAnchor.self)) == parts(of: anchor), "\(text)")
        }
    }
    #endif
}
