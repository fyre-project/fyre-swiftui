import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Advanced SwiftUI Animations & Motion Tests", .oneAtATime)
@MainActor
struct AnimationModifiersTests {
    @Test("Parses chained Animation timings, interpolatingSpring, timingCurve, and rejects invalid arguments")
    func parsesChainedAnimationsAndCurves() {
        let parser = ModifierParser(registry: .standard())
        let validStyles = [
            "animation(.spring(duration: 0.5, bounce: 0.3).delay(0.12), value: tick)",
            "animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: tick)",
            "animation(.linear(duration: 0.4).repeatCount(3, autoreverses: false).speed(1.5), value: tick)",
            "animation(.interpolatingSpring(mass: 1.0, stiffness: 140, damping: 8, initialVelocity: 2), value: tick)",
            "animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.9), value: tick)",
        ]
        for style in validStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }

        let invalidStyles = [
            "animation(.linear(duration: 0.5).speed(0), value: tick)",
            "animation(.linear(duration: 0.5).delay(-0.2), value: tick)",
            "animation(.linear(duration: 0.5).repeatCount(0), value: tick)",
            "animation(.interpolatingSpring(stiffness: -10, damping: 5), value: tick)",
        ]
        for style in invalidStyles {
            let parsed = parser.parse(style)
            #expect(!parsed.issues.isEmpty, "Expected invalid style to fail: \(style)")
        }
    }

    @Test("An update with an unknown animation is reported and applied without it", arguments: [
        (".linear(duration: 0.5).delay(1)", false),
        ("nil", false),
        (".wobbly", true),
        (".bouncy, value: step", true),
        ("", true),
    ])
    func animationOfAnUpdate(animation: String, isUnknown: Bool) async throws {
        let engine = FyreEngine(host: ProgrammaticMockHost())
        let session = try await engine.openTab()
        let root = FyreSubtreeNode(id: 1, kind: .element, tagName: "Text")
        let events = await captureDiagnostics {
            session.receiveCommit(
                RenderCommit(tabID: session.id, sequence: 1, animation: animation, ops: [.resetDocument(root: root)])
            )
        }
        #expect(events.map(\.code) == (isUnknown ? ["FYRE-MOD-002"] : []))
        #expect(session.store.root?.tagName == "Text")
        await engine.shutdown()
    }

    @Test("Parses ContentTransition.numericText and rich AnyTransition combinations")
    func parsesNumericTextAndRichTransitions() {
        let parser = ModifierParser(registry: .standard())
        let validStyles = [
            "contentTransition(.numericText)",
            "contentTransition(.numericText())",
            "contentTransition(.numericText(countsDown: true))",
            "transition(.blurReplace)",
            "transition(.move(edge: .bottom).combined(with: .opacity))",
            "transition(.push(from: .trailing))",
            "transition(.scale(scale: 0.75, anchor: .topLeading))",
            "transition(.offset(x: 0, y: 24))",
            "transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .scale(scale: 0.8).combined(with: .opacity)))",
        ]
        for style in validStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }
    }

    @Test("Parses and renders PhaseAnimatorModifier and KeyframeAnimatorModifier cleanly")
    func parsesAndRendersPhaseAndKeyframeAnimators() {
        let parser = ModifierParser(registry: .standard())
        let validStyles = [
            "phaseAnimator(.float)",
            "phaseAnimator(.heartbeat)",
            "phaseAnimator(.breatheGlow)",
            "phaseAnimator(.orbit)",
            "phaseAnimator(.tilt3D)",
            "phaseAnimator(.pulse, trigger: step)",
            "keyframeAnimator(.jellyBounce, trigger: tick)",
            "keyframeAnimator(.shakeError, trigger: tick)",
            "keyframeAnimator(.cardFlip3D, trigger: tick)",
            "keyframeAnimator(.elasticPop, trigger: tick)",
            "keyframeAnimator(.rocketLaunch, trigger: tick)",
            "keyframeAnimator(.jellyBounce, repeating: true)",
        ]
        for style in validStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }

        // Reject mutually exclusive trigger + repeating on keyframeAnimator
        let conflicting = parser.parse("keyframeAnimator(.jellyBounce, trigger: tick, repeating: true)")
        #expect(!conflicting.issues.isEmpty)
    }

    @Test("Parses and evaluates declarative custom keyframeAnimator tracks with strict bounds and Reduce Motion")
    func parsesAndEvaluatesCustomKeyframeAnimator() throws {
        let parser = ModifierParser(registry: .standard())

        let validStyles = [
            """
            keyframeAnimator(
              keyframes: [
                keyframe(offsetY: -24, scaleX: 1.12, scaleY: 0.9, rotation: 8, rotation3DY: 0, opacity: 1, duration: 0.18, curve: .spring(duration: 0.2, bounce: 0.4)),
                keyframe(offsetY: 0, scaleX: 1.0, scaleY: 1.0, rotation: 0, opacity: 1, duration: 0.25, curve: .cubic)
              ],
              trigger: tick
            )
            """,
            "keyframeAnimator(keyframes: [keyframe(offsetX: 12, scale: 1.2, rotation: .degrees(15), duration: 0.2, curve: .linear), keyframe(offsetX: 0, scale: 1.0, curve: .move)], repeating: true)",
            "keyframeAnimator(keyframes: [keyframe(opacity: 0.3, duration: 0.15, curve: .cubic), keyframe(opacity: 1.0, duration: 0.2, curve: .spring)], repeating: false)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: -10, duration: 0.2, curve: .bouncy)], trigger: attr(bounceTick))",
            "keyframeAnimator(keyframes: [keyframe(rotation3DY: 180, duration: 0.4, curve: .smooth)])",
        ]

        for style in validStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }

        // Verify exact parsed step values and real SwiftUI KeyframeTimeline evaluation
        let customCall = try #require(
            ModifierSyntaxParser.parseChains(
                from: """
                keyframeAnimator(
                  keyframes: [
                    keyframe(offsetX: 16, curve: .move),
                    keyframe(offsetX: 32, offsetY: -24, scaleX: 1.12, scaleY: 0.9, rotation: 8, rotation3DY: 45, opacity: 0.6, duration: 0.2, curve: .linear),
                    keyframe(offsetY: 0, scale: 1.0, rotation: 0, rotation3DY: 0, opacity: 1.0, duration: 0.3, curve: .spring(duration: 0.25, bounce: 0.35))
                  ],
                  trigger: tick
                )
                """
            ).calls.first
        )
        let modifier = try KeyframeAnimatorModifier(syntax: customCall)
        guard case .customTriggered(let steps, let trigger) = modifier else {
            Issue.record("Expected .customTriggered, got \(modifier)")
            return
        }
        #expect(trigger.attributeName == "tick")
        #expect(steps.count == 3)
        #expect(steps[0].offsetX == 16)
        #expect(steps[0].curve == .move)
        #expect(steps[1].offsetX == 32)
        #expect(steps[1].offsetY == -24)
        #expect(steps[1].scaleX == 1.12)
        #expect(steps[1].scaleY == 0.9)
        #expect(steps[1].rotation == 8)
        #expect(steps[1].rotation3DY == 45)
        #expect(steps[1].opacity == 0.6)
        #expect(steps[1].duration == 0.2)
        #expect(steps[1].curve == .linear)
        #expect(steps[2].scaleX == 1.0)
        #expect(steps[2].scaleY == 1.0)
        #expect(steps[2].curve == .spring(duration: 0.25, bounce: 0.35))

        let timeline = KeyframeAnimatorModifier.makeTimeline(steps: steps, reduceMotion: false)
        #expect(abs(timeline.duration - 0.5) < 0.001)
        let startValues = timeline.value(time: 0.0)
        #expect(abs(startValues.offsetX - 16.0) < 0.5)
        let midFirst = timeline.value(time: 0.1)
        #expect(abs(midFirst.offsetX - 24.0) < 0.5)
        #expect(abs(midFirst.offsetY - (-12.0)) < 0.5)
        #expect(abs(midFirst.opacity - 0.8) < 0.05)
        let endValues = timeline.value(time: timeline.duration)
        #expect(abs(endValues.offsetX - 32.0) < 0.5)
        #expect(abs(endValues.opacity - 1.0) < 0.05)

        // Verify Reduce Motion synthesizes a gentle fade when no explicit opacity was provided
        let motionOnlySteps = [
            KeyframeAnimatorModifier.KeyframeStep(offsetY: -24, duration: 0.2, curve: .linear),
            KeyframeAnimatorModifier.KeyframeStep(offsetY: 0, duration: 0.2, curve: .linear),
        ]
        let reducedTimeline = KeyframeAnimatorModifier.makeTimeline(steps: motionOnlySteps, reduceMotion: true)
        let reducedMid = reducedTimeline.value(time: 0.2)
        #expect(reducedMid.opacity < 0.85)
        #expect(reducedMid.opacity >= 0.45)

        // Max cap: 32 keyframes accepted, 33 keyframes rejected
        let thirtyTwo = (0..<32).map { _ in "keyframe(offsetY: 4, duration: 0.1)" }.joined(separator: ", ")
        let valid32 = parser.parse("keyframeAnimator(keyframes: [\(thirtyTwo)], repeating: true)")
        #expect(valid32.issues.isEmpty, "Expected 32 keyframes to pass: \(valid32.issues)")

        let thirtyThree = (0..<33).map { _ in "keyframe(offsetY: 4, duration: 0.1)" }.joined(separator: ", ")
        let invalid33 = parser.parse("keyframeAnimator(keyframes: [\(thirtyThree)], repeating: true)")
        #expect(!invalid33.issues.isEmpty, "Expected 33 keyframes to be rejected")

        // Adversarial invalid bounds
        let invalidStyles = [
            "keyframeAnimator(keyframes: [], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: NaN, duration: 0.2)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetX: .infinity, duration: 0.2)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, duration: 0)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, duration: -0.2)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, duration: .infinity)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(scale: -1, duration: 0.2)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(opacity: NaN, duration: 0.2)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, curve: .spring(duration: -0.1, bounce: 0.3))], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, curve: .spring(duration: 0.2, bounce: .infinity))], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, curve: .bogus)], trigger: tick)",
            "keyframeAnimator(keyframes: [keyframe(offsetY: 10, duration: 0.2)], trigger: tick, repeating: true)",
            "keyframeAnimator(keyframes: keyframe(offsetY: 10, duration: 0.2), trigger: tick)",
        ]
        for style in invalidStyles {
            let parsed = parser.parse(style)
            #expect(!parsed.issues.isEmpty, "Expected invalid keyframeAnimator to fail: \(style)")
        }
    }

    @Test("Parses declarative custom phaseAnimator phases with strict bounds and animations")
    func parsesCustomPhaseAnimator() throws {
        let parser = ModifierParser(registry: .standard())

        let validStyles = [
            """
            phaseAnimator(
              phases: [
                phase(scale: 1.0, opacity: 0.7, offsetY: 0, rotation: 0),
                phase(scale: 1.08, opacity: 1.0, offsetY: -8, rotation: 4, animation: .spring(duration: 0.4, bounce: 0.35))
              ],
              trigger: step
            )
            """,
            "phaseAnimator(phases: [phase(scaleX: 0.95, scaleY: 1.05, opacity: 0.8, offsetX: -6, blur: 2, hueRotation: 25), phase(scale: 1.0, opacity: 1.0, offsetX: 6, rotation3DY: 18, blur: 0, hueRotation: 0, animation: .easeInOut(duration: 0.5).delay(0.1))])",
            "phaseAnimator(phases: [phase(), phase(opacity: 0.5, animation: nil)], trigger: attr(pulse))",
        ]

        for style in validStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }

        // Verify parsed PhaseStep fields
        let call = try #require(
            ModifierSyntaxParser.parseChains(
                from: """
                phaseAnimator(
                  phases: [
                    phase(scale: 1.0, opacity: 1.5, offsetY: 0, rotation: 0),
                    phase(scaleX: 1.1, scaleY: 0.9, opacity: -0.2, offsetX: 12, offsetY: -8, rotation: 15, rotation3DY: 30, blur: 4, hueRotation: 45, animation: .spring(duration: 0.4, bounce: 0.35))
                  ],
                  trigger: step
                )
                """
            ).calls.first
        )
        let modifier = try PhaseAnimatorModifier(syntax: call)
        guard case .customTriggered(let phases, let trigger) = modifier else {
            Issue.record("Expected .customTriggered, got \(modifier)")
            return
        }
        #expect(trigger.attributeName == "step")
        #expect(phases.count == 2)
        #expect(phases[0].opacity == 1.0) // clamped from 1.5
        #expect(phases[0].animation == .default)
        #expect(phases[1].scaleX == 1.1)
        #expect(phases[1].scaleY == 0.9)
        #expect(phases[1].opacity == 0.0) // clamped from -0.2
        #expect(phases[1].offsetX == 12)
        #expect(phases[1].offsetY == -8)
        #expect(phases[1].rotation == 15)
        #expect(phases[1].rotation3DY == 30)
        #expect(phases[1].blur == 4)
        #expect(phases[1].hueRotation == 45)
        #expect(phases[1].animation == .spring(duration: 0.4, bounce: 0.35))

        // Cap at 32 phases: 32 accepted, 33 rejected
        let thirtyTwo = (0..<32).map { _ in "phase(opacity: 1)" }.joined(separator: ", ")
        let valid32 = parser.parse("phaseAnimator(phases: [\(thirtyTwo)])")
        #expect(valid32.issues.isEmpty, "Expected 32 phases to pass: \(valid32.issues)")

        let thirtyThree = (0..<33).map { _ in "phase(opacity: 1)" }.joined(separator: ", ")
        let invalid33 = parser.parse("phaseAnimator(phases: [\(thirtyThree)])")
        #expect(!invalid33.issues.isEmpty, "Expected 33 phases to be rejected")

        // Adversarial invalid bounds
        let invalidStyles = [
            "phaseAnimator(phases: [])",
            "phaseAnimator(phases: [phase(scale: 1.0)])",
            "phaseAnimator(phases: [phase(scale: NaN), phase(scale: 1.0)])",
            "phaseAnimator(phases: [phase(offsetY: .infinity), phase(offsetY: 0)])",
            "phaseAnimator(phases: [phase(blur: -3), phase(blur: 0)])",
            "phaseAnimator(phases: [phase(scale: -0.5), phase(scale: 1.0)])",
            "phaseAnimator(phases: [phase(opacity: .infinity), phase(opacity: 1.0)])",
            "phaseAnimator(phases: [phase(animation: .linear(duration: -1)), phase()])",
            "phaseAnimator(phases: phase(scale: 1.0))",
        ]
        for style in invalidStyles {
            let parsed = parser.parse(style)
            #expect(!parsed.issues.isEmpty, "Expected invalid phaseAnimator to fail: \(style)")
        }
    }

    @Test("Parses and resolves declarative custom scrollTransition effects with bounds and Reduce Motion")
    func parsesAndResolvesCustomScrollTransition() throws {
        let parser = ModifierParser(registry: .standard())

        let validStyles = [
            "scrollTransition()",
            "scrollTransition(.interactive)",
            "scrollTransition(.animated, axis: .horizontal)",
            "scrollTransition(.identity, axis: .vertical)",
            "scrollTransition(opacity: 0.2, scale: 0.9)",
            "scrollTransition(.interactive, axis: .horizontal, opacity: 0.3, scale: 0.85, offsetY: 24, rotation: 8, blur: 4)",
            "scrollTransition(.animated(.spring(duration: 0.35, bounce: 0.25)), offsetX: -16, hueRotation: 30)",
            "scrollTransition(.interactive, topLeading: phase(opacity: 0.2, scale: 0.85, offsetY: -20, rotation: -6), bottomTrailing: phase(opacity: 0.4, scale: 0.9, offsetY: 20, rotation: 6, blur: 3))",
            "scrollTransition(.interactive, topLeading: phase(opacity: 0.3, blur: 5))",
        ]

        for style in validStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }

        // Verify symmetric resolution across phases and Reduce Motion
        let symCall = try #require(
            ModifierSyntaxParser.parseChains(
                from: "scrollTransition(.interactive, axis: .horizontal, opacity: 0.3, scale: 0.85, offsetY: 24, rotation: 8, blur: 4, hueRotation: 20)"
            ).calls.first
        )
        let symModifier = try ScrollTransitionModifier(syntax: symCall)
        guard case .customScrollTransition(_, let axis, let effect) = symModifier else {
            Issue.record("Expected .customScrollTransition, got \(symModifier)")
            return
        }
        #expect(axis == .horizontal)

        let idVals = ScrollTransitionModifier.resolvedValues(for: .identity, effect: effect, reduceMotion: false)
        #expect(idVals == .identity)

        let topVals = ScrollTransitionModifier.resolvedValues(for: .topLeading, effect: effect, reduceMotion: false)
        #expect(abs(topVals.opacity - 0.3) < 0.001)
        #expect(abs(topVals.scaleX - 0.85) < 0.001)
        #expect(abs(topVals.offsetY - (-24.0)) < 0.001)
        #expect(abs(topVals.rotation - (-8.0)) < 0.001)
        #expect(abs(topVals.blur - 4.0) < 0.001)
        #expect(abs(topVals.hueRotation - (-20.0)) < 0.001)

        let bottomVals = ScrollTransitionModifier.resolvedValues(for: .bottomTrailing, effect: effect, reduceMotion: false)
        #expect(abs(bottomVals.offsetY - 24.0) < 0.001)
        #expect(abs(bottomVals.rotation - 8.0) < 0.001)

        let reducedTop = ScrollTransitionModifier.resolvedValues(for: .topLeading, effect: effect, reduceMotion: true)
        #expect(reducedTop.scaleX == 1.0)
        #expect(reducedTop.scaleY == 1.0)
        #expect(reducedTop.offsetX == 0.0)
        #expect(reducedTop.offsetY == 0.0)
        #expect(reducedTop.rotation == 0.0)
        #expect(reducedTop.blur == 0.0)
        #expect(reducedTop.opacity >= 0.35 && reducedTop.opacity < 1.0)

        // Verify asymmetric resolution
        let asymCall = try #require(
            ModifierSyntaxParser.parseChains(
                from: "scrollTransition(.interactive, topLeading: phase(opacity: 0.2, offsetY: -30), bottomTrailing: phase(opacity: 0.6, offsetY: 15, scale: 0.92))"
            ).calls.first
        )
        let asymModifier = try ScrollTransitionModifier(syntax: asymCall)
        guard case .customScrollTransition(_, _, let asymEffect) = asymModifier else {
            Issue.record("Expected asymmetric .customScrollTransition")
            return
        }
        let asymTop = ScrollTransitionModifier.resolvedValues(for: .topLeading, effect: asymEffect, reduceMotion: false)
        #expect(asymTop.opacity == 0.2)
        #expect(asymTop.offsetY == -30)
        #expect(asymTop.scaleX == 1.0)
        let asymBottom = ScrollTransitionModifier.resolvedValues(for: .bottomTrailing, effect: asymEffect, reduceMotion: false)
        #expect(asymBottom.opacity == 0.6)
        #expect(asymBottom.offsetY == 15)
        #expect(asymBottom.scaleX == 0.92)

        // Opacity clamping on finite out-of-range values
        let clampedCall = try #require(
            ModifierSyntaxParser.parseChains(from: "scrollTransition(opacity: -0.5)").calls.first
        )
        let clampedMod = try ScrollTransitionModifier(syntax: clampedCall)
        if case .customScrollTransition(_, _, .symmetric(let vals)) = clampedMod {
            #expect(vals.opacity == 0.0)
        } else {
            Issue.record("Expected symmetric customScrollTransition")
        }

        // Adversarial invalid bounds
        let invalidStyles = [
            "scrollTransition(scale: 0)",
            "scrollTransition(scale: -0.5)",
            "scrollTransition(scale: NaN)",
            "scrollTransition(scale: .infinity)",
            "scrollTransition(blur: -1)",
            "scrollTransition(blur: NaN)",
            "scrollTransition(blur: .infinity)",
            "scrollTransition(opacity: NaN)",
            "scrollTransition(opacity: .infinity)",
            "scrollTransition(offsetY: .infinity)",
            "scrollTransition(rotation: NaN)",
            "scrollTransition(.interactive, opacity: 0.5, topLeading: phase(opacity: 0.2))",
            "scrollTransition(.interactive, topLeading: .interactive)",
            "scrollTransition(.interactive, topLeading: phase(scale: 0))",
        ]
        for style in invalidStyles {
            let parsed = parser.parse(style)
            #expect(!parsed.issues.isEmpty, "Expected invalid scrollTransition to fail: \(style)")
        }
    }

    @Test("Parses qualified base names for Alignment, ContentMode, AnyTextEditorStyle, and AnyNavigationViewStyle")
    func parsesQualifiedBaseNameSyntaxConvertibles() throws {
        // 1. Alignment (including SwiftUI.Alignment, HorizontalAlignment, VerticalAlignment)
        let alignmentExpectations: [(String, Alignment)] = [
            (".leading", .leading),
            ("Alignment.leading", .leading),
            ("SwiftUI.Alignment.leading", .leading),
            ("Alignment.topTrailing", .topTrailing),
            ("SwiftUI.Alignment.bottomLeading", .bottomLeading),
            ("HorizontalAlignment.leading", .leading),
            ("SwiftUI.HorizontalAlignment.trailing", .trailing),
            ("VerticalAlignment.center", .center),
            ("SwiftUI.VerticalAlignment.top", .top),
            ("VerticalAlignment.firstTextBaseline", .centerFirstTextBaseline),
        ]
        for (source, expected) in alignmentExpectations {
            let expr = try #require(ModifierSyntaxParser.parseExpression(source))
            #expect(Alignment(syntax: expr) == expected, "Failed parsing Alignment from \(source)")
        }
        for bad in ["Color.leading", "HorizontalAlignment.top", "VerticalAlignment.leading"] {
            let expr = try #require(ModifierSyntaxParser.parseExpression(bad))
            #expect(Alignment(syntax: expr) == nil, "Expected invalid Alignment to fail: \(bad)")
        }

        // 2. ContentMode
        let contentModeExpectations: [(String, ContentMode)] = [
            (".fit", .fit),
            (".fill", .fill),
            ("ContentMode.fit", .fit),
            ("ContentMode.fill", .fill),
            ("SwiftUI.ContentMode.fit", .fit),
            ("SwiftUI.ContentMode.fill", .fill),
        ]
        for (source, expected) in contentModeExpectations {
            let expr = try #require(ModifierSyntaxParser.parseExpression(source))
            #expect(ContentMode(syntax: expr) == expected, "Failed parsing ContentMode from \(source)")
        }
        let badContentMode = try #require(ModifierSyntaxParser.parseExpression("Color.fit"))
        #expect(ContentMode(syntax: badContentMode) == nil)

        // 3. AnyTextEditorStyle
        #if !os(tvOS) && !os(watchOS)
        let validTextEditorStyles = [
            ".automatic",
            ".plain",
            "TextEditorStyle.automatic",
            "TextEditorStyle.plain",
            "SwiftUI.TextEditorStyle.plain",
            "AutomaticTextEditorStyle()",
            "PlainTextEditorStyle()",
            "SwiftUI.PlainTextEditorStyle()",
            "PlainTextEditorStyle.init()",
        ]
        for source in validTextEditorStyles {
            let expr = try #require(ModifierSyntaxParser.parseExpression(source))
            #expect(AnyTextEditorStyle(syntax: expr) != nil, "Failed parsing AnyTextEditorStyle from \(source)")
        }
        for bad in ["Color.plain", "PlainTextEditorStyle(1)", "UnknownTextEditorStyle()"] {
            let expr = try #require(ModifierSyntaxParser.parseExpression(bad))
            #expect(AnyTextEditorStyle(syntax: expr) == nil, "Expected invalid AnyTextEditorStyle to fail: \(bad)")
        }
        #endif

        // 4. AnyNavigationViewStyle
        var validNavStyles = [
            ".automatic",
            "NavigationViewStyle.automatic",
            "SwiftUI.NavigationViewStyle.automatic",
            "AutomaticNavigationViewStyle()",
            "DefaultNavigationViewStyle()",
            "SwiftUI.AutomaticNavigationViewStyle()",
        ]
        #if os(iOS) || os(macOS) || os(visionOS)
        validNavStyles.append(contentsOf: [
            ".columns",
            "NavigationViewStyle.columns",
            "ColumnsNavigationViewStyle()",
            "ColumnNavigationViewStyle()",
            "DoubleColumnNavigationViewStyle()",
            "SwiftUI.DoubleColumnNavigationViewStyle()",
        ])
        #endif
        #if !os(macOS)
        validNavStyles.append(contentsOf: [
            ".stack",
            "NavigationViewStyle.stack",
            "StackNavigationViewStyle()",
            "SwiftUI.StackNavigationViewStyle()",
        ])
        #endif
        for source in validNavStyles {
            let expr = try #require(ModifierSyntaxParser.parseExpression(source))
            #expect(AnyNavigationViewStyle(syntax: expr) != nil, "Failed parsing AnyNavigationViewStyle from \(source)")
        }
        for bad in ["Color.automatic", "AutomaticNavigationViewStyle(1)", "UnknownNavigationViewStyle()"] {
            let expr = try #require(ModifierSyntaxParser.parseExpression(bad))
            #expect(AnyNavigationViewStyle(syntax: expr) == nil, "Expected invalid AnyNavigationViewStyle to fail: \(bad)")
        }

        // End-to-end ModifierParser integration check
        let parser = ModifierParser(registry: .standard())
        var endToEndStyles = [
            "frame(width: 100, alignment: Alignment.leading)",
            "frame(width: 100, alignment: SwiftUI.Alignment.topTrailing)",
            "frame(width: 100, alignment: HorizontalAlignment.leading)",
            "frame(width: 100, alignment: VerticalAlignment.center)",
            "aspectRatio(contentMode: ContentMode.fit)",
            "aspectRatio(contentMode: SwiftUI.ContentMode.fill)",
            "navigationViewStyle(AutomaticNavigationViewStyle())",
            "navigationViewStyle(NavigationViewStyle.automatic)",
        ]
        #if !os(tvOS) && !os(watchOS)
        endToEndStyles.append(contentsOf: [
            "textEditorStyle(AutomaticTextEditorStyle())",
            "textEditorStyle(PlainTextEditorStyle())",
            "textEditorStyle(TextEditorStyle.plain)",
            "textEditorStyle(.plain)",
        ])
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        endToEndStyles.append(contentsOf: [
            "navigationViewStyle(ColumnsNavigationViewStyle())",
            "navigationViewStyle(DoubleColumnNavigationViewStyle())",
        ])
        #endif
        #if !os(macOS)
        endToEndStyles.append("navigationViewStyle(StackNavigationViewStyle())")
        #endif
        for style in endToEndStyles {
            let parsed = parser.parse(style)
            #expect(parsed.issues.isEmpty, "Unexpected issue in \(style): \(parsed.issues)")
            #expect(parsed.modifiers.count == 1)
        }
    }

    #if !os(tvOS)
    private struct AnimationPageState: Sendable {
        var activeTab = "springs"
        var heroExpanded = false
        var raceFinished = false
        var raceTick = 0
        var waveLifted = false
        var waveTick = 0
        var keyframeTicks: [String: Int] = [:]
        var odometerValue = 1_024
        var odometerTick = 0
        var cardFlipped = false
        var symbolTick = 0
    }

    private nonisolated static func findSubtreeElement(_ elementID: String, in root: FyreSubtreeNode) -> FyreSubtreeNode? {
        var stack: [FyreSubtreeNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .element && current.attributes["id"] == elementID {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    private nonisolated static func makeHeroCardSubtree(expanded: Bool, host: LocalVMLMockHost, tabID: FyreTabID) -> FyreSubtreeNode? {
        func alloc() -> FyreNodeID? { host.allocateNodeID(in: tabID) }
        guard let cardID = alloc(), let titleID = alloc(), let titleTextID = alloc(),
              let buttonID = alloc(), let buttonTextWrapperID = alloc(), let buttonTextID = alloc()
        else {
            return nil
        }
        let titleNode = FyreSubtreeNode(
            id: titleID,
            kind: .element,
            tagName: "Text",
            attributes: ["style": #"font(.headline).matchedGeometryEffect(id: "heroTitle", in: animHero)"#],
            children: [FyreSubtreeNode(id: titleTextID, kind: .text, textValue: "Matched Geometry Hero")]
        )
        let toggleButton = FyreSubtreeNode(
            id: buttonID,
            kind: .element,
            tagName: "Button",
            attributes: ["id": "btn-anim-hero-toggle", "style": "buttonStyle(.borderedProminent).controlSize(.small)"],
            children: [
                FyreSubtreeNode(
                    id: buttonTextWrapperID,
                    kind: .element,
                    tagName: "Text",
                    children: [FyreSubtreeNode(id: buttonTextID, kind: .text, textValue: expanded ? "Collapse" : "Expand")]
                ),
            ]
        )
        return FyreSubtreeNode(
            id: cardID,
            kind: .element,
            tagName: expanded ? "VStack" : "HStack",
            attributes: [
                "id": "anim-hero-card",
                "spacing": expanded ? "14" : "12",
                "style": #"padding(16).background(.indigo.opacity(0.16), in: .rect(cornerRadius: 18)).matchedGeometryEffect(id: "heroBackdrop", in: animHero).transition(.blurReplace)"#,
            ],
            children: [titleNode, toggleButton]
        )
    }

    @Test("Animations & Motion VML page renders with zero diagnostics and executes every atomic RenderOp interaction")
    func animationsInteractiveFlow() async throws {
        let pageVML = """
        <ScrollView id="animations-scroll">
          <VStack alignment="leading" spacing="18" style="padding(16)">
            <NamespaceContext id="animHero">
              <HStack id="anim-tab-bar" activeTab="springs" spacing="6" style="padding(4).animation(.spring(duration: 0.45, bounce: 0.28), value: activeTab)">
                <ZStack id="anim-tab-slot-springs">
                  <RoundedRectangle id="anim-tab-pill" cornerRadius="10" cornerStyle="continuous" style='fill(.blue.opacity(0.22)).matchedGeometryEffect(id: "activePill", in: animHero)' />
                  <Button id="btn-anim-tab-springs" style="buttonStyle(.plain)">
                    <Text>Springs</Text>
                  </Button>
                </ZStack>
                <ZStack id="anim-tab-slot-keyframes">
                  <Button id="btn-anim-tab-keyframes" style="buttonStyle(.plain)">
                    <Text>Keyframes</Text>
                  </Button>
                </ZStack>
              </HStack>

              <VStack id="anim-hero-stage" spacing="0">
                <HStack id="anim-hero-card" spacing="12" style='padding(14).background(.indigo.opacity(0.12), in: .rect(cornerRadius: 16)).matchedGeometryEffect(id: "heroBackdrop", in: animHero).transition(.blurReplace)'>
                  <Text style='font(.headline).matchedGeometryEffect(id: "heroTitle", in: animHero)'>Matched Geometry Hero</Text>
                  <Button id="btn-anim-hero-toggle" style="buttonStyle(.borderedProminent).controlSize(.small)">
                    <Text>Expand</Text>
                  </Button>
                </HStack>
              </VStack>
            </NamespaceContext>

            <HStack spacing="12">
              <Circle id="anim-race-orb-bouncy" raceTick="0" style="fill(.orange).frame(width: 24, height: 24).scaleEffect(1.0).offset(x: 0, y: 0).animation(.bouncy(duration: 0.85, extraBounce: 0.34), value: raceTick)" />
              <Button id="btn-anim-race" style="buttonStyle(.borderedProminent).controlSize(.small)">
                <Text>Run Race</Text>
              </Button>
              <Circle id="anim-wave-dot-4" waveTick="0" style="fill(.pink).frame(width: 18, height: 18).scaleEffect(0.92).offset(x: 0, y: 0).animation(.spring(duration: 0.55, bounce: 0.45).delay(0.28), value: waveTick)" />
              <Button id="btn-anim-wave" style="buttonStyle(.bordered).controlSize(.small)">
                <Text>Ripple</Text>
              </Button>
            </HStack>

            <HStack spacing="12">
              <ZStack id="anim-kf-jelly" tick="0" style="frame(width: 52, height: 52).keyframeAnimator(.jellyBounce, trigger: tick)">
                <Image systemName="drop.fill" />
              </ZStack>
              <ZStack id="anim-kf-rocket" tick="0" style="frame(width: 52, height: 52).keyframeAnimator(.rocketLaunch, trigger: tick)">
                <Image systemName="flame.fill" />
              </ZStack>
              <Button id="btn-anim-kf-all" style="buttonStyle(.borderedProminent).controlSize(.small)">
                <Text>Fire All</Text>
              </Button>
            </HStack>

            <HStack spacing="12">
              <Image systemName="paperplane.fill" style="phaseAnimator(.float)" />
              <Text id="anim-odometer" odometerTick="0" style="font(Font.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText()).animation(.snappy(duration: 0.38), value: odometerTick)">1,024</Text>
              <Button id="btn-anim-odo-add" style="buttonStyle(.borderedProminent).controlSize(.small)">
                <Text>+137</Text>
              </Button>
            </HStack>

            <HStack spacing="12">
              <ZStack>
                <VStack id="anim-flip-front" flipped="false" style="padding(12).rotation3DEffect(.degrees(0), axis: (x: 0, y: 1, z: 0), perspective: 0.45).opacity(1.0).animation(.spring(duration: 0.65, bounce: 0.24), value: flipped)">
                  <Text>FRONT</Text>
                </VStack>
                <VStack id="anim-flip-back" flipped="false" style="padding(12).rotation3DEffect(.degrees(-180), axis: (x: 0, y: 1, z: 0), perspective: 0.45).opacity(0.0).animation(.spring(duration: 0.65, bounce: 0.24), value: flipped)">
                  <Text>BACK</Text>
                </VStack>
              </ZStack>
              <Button id="btn-anim-flip-card" style="buttonStyle(.borderedProminent).controlSize(.small)">
                <Text>Flip Card</Text>
              </Button>
              <Image id="anim-sym-wiggle" symTick="0" systemName="bell.badge.fill" style="symbolEffect(.wiggle.clockwise, value: symTick)" />
              <Button id="btn-anim-sym-pulse" style="buttonStyle(.bordered).controlSize(.small)">
                <Text>Pulse</Text>
              </Button>
            </HStack>

            <ScrollView axes="horizontal" showsIndicators="false">
              <HStack spacing="12">
                <VStack style="padding(12).frame(width: 180, height: 90).scrollTransition(.interactive, axis: .horizontal)">
                  <Text>Scroll Card</Text>
                </VStack>
              </HStack>
            </ScrollView>
          </VStack>
        </ScrollView>
        """

        let host = LocalVMLMockHost()
        host.registerRoute("/animations", vml: pageVML)
        let stateBox = Mutex(AnimationPageState())

        host.onInput { host, tabID, event in
            guard case .activate(let nodeID) = event,
                  let root = host.currentRoot(for: tabID)
            else {
                return
            }

            func findByID(_ id: String) -> FyreSubtreeNode? {
                Self.findSubtreeElement(id, in: root)
            }

            func elementID(for targetID: FyreNodeID) -> String? {
                var stack: [FyreSubtreeNode] = [root]
                while let current = stack.popLast() {
                    if current.id == targetID { return current.attributes["id"] }
                    stack.append(contentsOf: current.children)
                }
                return nil
            }

            guard let tappedID = elementID(for: nodeID) else { return }

            switch tappedID {
            case "btn-anim-tab-keyframes":
                guard let slot = findByID("anim-tab-slot-keyframes"),
                      let tabBar = findByID("anim-tab-bar"),
                      let pillID = host.allocateNodeID(in: tabID)
                else {
                    return
                }
                stateBox.withLock { $0.activeTab = "keyframes" }
                var ops: [RenderOp] = []
                if let existingPill = findByID("anim-tab-pill") {
                    ops.append(.removeNode(nodeID: existingPill.id))
                }
                let newPill = FyreSubtreeNode(
                    id: pillID,
                    kind: .element,
                    tagName: "RoundedRectangle",
                    attributes: [
                        "id": "anim-tab-pill",
                        "cornerRadius": "10",
                        "cornerStyle": "continuous",
                        "style": #"fill(.purple.opacity(0.22)).matchedGeometryEffect(id: "activePill", in: animHero)"#,
                    ]
                )
                ops.append(.insertSubtree(parentID: slot.id, previousSiblingID: nil, node: newPill))
                ops.append(.setAttribute(nodeID: tabBar.id, name: "activeTab", value: "keyframes"))
                host.emitOps(tabID: tabID, ops: ops)

            case "btn-anim-hero-toggle":
                guard let stage = findByID("anim-hero-stage") else { return }
                let expanded = stateBox.withLock { state -> Bool in
                    state.heroExpanded.toggle()
                    return state.heroExpanded
                }
                guard let nextCard = Self.makeHeroCardSubtree(expanded: expanded, host: host, tabID: tabID) else {
                    return
                }
                var ops: [RenderOp] = []
                if let existingCard = findByID("anim-hero-card") {
                    ops.append(.removeNode(nodeID: existingCard.id))
                }
                ops.append(.insertSubtree(parentID: stage.id, previousSiblingID: nil, node: nextCard))
                host.emitOps(tabID: tabID, ops: ops, animation: ".spring(duration: 0.52, bounce: 0.22)")

            case "btn-anim-race":
                guard let orb = findByID("anim-race-orb-bouncy") else { return }
                let (finished, tick) = stateBox.withLock { state -> (Bool, Int) in
                    state.raceFinished.toggle()
                    state.raceTick += 1
                    return (state.raceFinished, state.raceTick)
                }
                let offset = finished ? 180 : 0
                let scale = finished ? "1.18" : "1.0"
                let style = "fill(.orange).frame(width: 24, height: 24).scaleEffect(\(scale)).offset(x: \(offset), y: 0).animation(.bouncy(duration: 0.85, extraBounce: 0.34), value: raceTick)"
                host.emitOps(tabID: tabID, ops: [
                    .setAttribute(nodeID: orb.id, name: "style", value: style),
                    .setAttribute(nodeID: orb.id, name: "raceTick", value: "\(tick)"),
                ])

            case "btn-anim-wave":
                guard let dot = findByID("anim-wave-dot-4") else { return }
                let (lifted, tick) = stateBox.withLock { state -> (Bool, Int) in
                    state.waveLifted.toggle()
                    state.waveTick += 1
                    return (state.waveLifted, state.waveTick)
                }
                let yOffset = lifted ? -18 : 0
                let scale = lifted ? "1.24" : "0.92"
                let style = "fill(.pink).frame(width: 18, height: 18).scaleEffect(\(scale)).offset(x: 0, y: \(yOffset)).animation(.spring(duration: 0.55, bounce: 0.45).delay(0.28), value: waveTick)"
                host.emitOps(tabID: tabID, ops: [
                    .setAttribute(nodeID: dot.id, name: "style", value: style),
                    .setAttribute(nodeID: dot.id, name: "waveTick", value: "\(tick)"),
                ])

            case "btn-anim-kf-all":
                let ticks = stateBox.withLock { state -> [(String, Int)] in
                    ["anim-kf-jelly", "anim-kf-rocket"].map { id in
                        let next = (state.keyframeTicks[id] ?? 0) + 1
                        state.keyframeTicks[id] = next
                        return (id, next)
                    }
                }
                let ops: [RenderOp] = ticks.compactMap { id, tick in
                    findByID(id).map { .setAttribute(nodeID: $0.id, name: "tick", value: "\(tick)") }
                }
                host.emitOps(tabID: tabID, ops: ops)

            case "btn-anim-odo-add":
                guard let odo = findByID("anim-odometer"),
                      let textChild = odo.children.first(where: { $0.kind == .text })
                else {
                    return
                }
                let (value, tick) = stateBox.withLock { state -> (Int, Int) in
                    state.odometerValue += 137
                    state.odometerTick += 1
                    return (state.odometerValue, state.odometerTick)
                }
                host.emitOps(tabID: tabID, ops: [
                    .setText(nodeID: textChild.id, text: value.formatted(.number)),
                    .setAttribute(nodeID: odo.id, name: "odometerTick", value: "\(tick)"),
                ])

            case "btn-anim-flip-card":
                guard let front = findByID("anim-flip-front"), let back = findByID("anim-flip-back") else { return }
                let flipped = stateBox.withLock { state -> Bool in
                    state.cardFlipped.toggle()
                    return state.cardFlipped
                }
                let flag = flipped ? "true" : "false"
                let frontAngle = flipped ? 180 : 0
                let backAngle = flipped ? 0 : -180
                let frontStyle = "padding(12).rotation3DEffect(.degrees(\(frontAngle)), axis: (x: 0, y: 1, z: 0), perspective: 0.45).opacity(\(flipped ? "0.0" : "1.0")).animation(.spring(duration: 0.65, bounce: 0.24), value: flipped)"
                let backStyle = "padding(12).rotation3DEffect(.degrees(\(backAngle)), axis: (x: 0, y: 1, z: 0), perspective: 0.45).opacity(\(flipped ? "1.0" : "0.0")).animation(.spring(duration: 0.65, bounce: 0.24), value: flipped)"
                host.emitOps(tabID: tabID, ops: [
                    .setAttribute(nodeID: front.id, name: "style", value: frontStyle),
                    .setAttribute(nodeID: front.id, name: "flipped", value: flag),
                    .setAttribute(nodeID: back.id, name: "style", value: backStyle),
                    .setAttribute(nodeID: back.id, name: "flipped", value: flag),
                ])

            case "btn-anim-sym-pulse":
                guard let sym = findByID("anim-sym-wiggle") else { return }
                let tick = stateBox.withLock { state -> Int in
                    state.symbolTick += 1
                    return state.symbolTick
                }
                host.emitOps(tabID: tabID, ops: [.setAttribute(nodeID: sym.id, name: "symTick", value: "\(tick)")])

            default:
                break
            }
        }

        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/animations"))
        #expect(await waitUntil { session.store.root != nil })

        #if os(macOS)
        let window = HostedWindow(
            FyreView(session: session).frame(width: 640, height: 640),
            size: CGSize(width: 640, height: 640)
        )
        defer { window.close() }
        #expect(await waitUntil { window.hasAppeared })
        #endif

        #expect(
            session.debugDiagnostics.isEmpty,
            "Animations page emitted initial diagnostics: \(session.debugDiagnostics.map(\.message))"
        )

        func findNode(_ elementID: String) -> FyreNode? {
            session.store.root?.descendant(withID: elementID)
        }

        func activate(_ elementID: String, until condition: @MainActor () -> Bool) async throws {
            let node = try #require(findNode(elementID), "Missing element '\(elementID)'")
            session.activate(node.id)
            let updated = await waitUntil(condition: condition)
            #expect(updated == true, "Condition not met after activating '\(elementID)'")
        }

        // 1. Matched geometry tab switch preserves NamespaceContext and moves pill
        try await activate("btn-anim-tab-keyframes") {
            findNode("anim-tab-bar")?.attributes["activeTab"] == "keyframes" && findNode("anim-tab-pill") != nil
        }

        // 2. Hero card expand & collapse morphs via atomic removeNode + insertSubtree
        try await activate("btn-anim-hero-toggle") {
            findNode("anim-hero-card")?.tagName == "VStack"
        }
        try await activate("btn-anim-hero-toggle") {
            findNode("anim-hero-card")?.tagName == "HStack"
        }

        // 3. Spring race + staggered wave
        try await activate("btn-anim-race") {
            findNode("anim-race-orb-bouncy")?.attributes["raceTick"] == "1"
        }
        try await activate("btn-anim-wave") {
            findNode("anim-wave-dot-4")?.attributes["waveTick"] == "1"
        }

        // 4. Multi-track KeyframeAnimator triggers
        try await activate("btn-anim-kf-all") {
            findNode("anim-kf-jelly")?.attributes["tick"] == "1"
                && findNode("anim-kf-rocket")?.attributes["tick"] == "1"
        }

        // 5. Rolling numericText odometer
        try await activate("btn-anim-odo-add") {
            findNode("anim-odometer")?.attributes["odometerTick"] == "1"
        }
        let odoText = findNode("anim-odometer")?.children.filter { $0.kind == .text }.map(\.textValue).joined()
        #expect(odoText == 1161.formatted())

        // 6. 3D card flip + symbol effects pulse
        try await activate("btn-anim-flip-card") {
            findNode("anim-flip-front")?.attributes["flipped"] == "true"
        }
        try await activate("btn-anim-sym-pulse") {
            findNode("anim-sym-wiggle")?.attributes["symTick"] == "1"
        }

        #if os(macOS)
        window.layout()
        await Task.yield()
        #endif

        #expect(
            session.debugDiagnostics.isEmpty,
            "Animations interactions emitted diagnostics: \(session.debugDiagnostics.map(\.message))"
        )

        await engine.shutdown()
    }
    #endif
}
