#if !os(visionOS)
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Glass", .oneAtATime)
struct GlassTests {
    @Test func glassEffects() async throws {
        guard #available(iOS 26, macOS 26, tvOS 26, *) else { return }
        try await expectMatch("""
        <NamespaceContext id="glass">
            <GlassEffectContainer spacing="20">
                <HStack spacing="12">
                    <Text style='padding(12).glassEffect(.regular.tint(.blue).interactive(), in: .capsule).glassEffectID("play", in: glass).glassEffectUnion(id: "bar", namespace: glass)'>Play</Text>
                    <Text style='padding(12).glassEffect(.clear, in: .circle).glassEffectID("pause", in: glass).glassEffectUnion(id: "bar", namespace: glass)'>Pause</Text>
                    <Text style="padding(12).glassEffect(.identity)">Plain</Text>
                </HStack>
            </GlassEffectContainer>
        </NamespaceContext>
        """) {
            GlassRow()
        }
    }
}

@available(iOS 26, macOS 26, tvOS 26, *)
private struct GlassRow: View {
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 12) {
                Text("Play")
                    .padding(12)
                    .glassEffect(.regular.tint(.blue).interactive(), in: .capsule)
                    .glassEffectID("play", in: glass)
                    .glassEffectUnion(id: "bar", namespace: glass)
                Text("Pause")
                    .padding(12)
                    .glassEffect(.clear, in: .circle)
                    .glassEffectID("pause", in: glass)
                    .glassEffectUnion(id: "bar", namespace: glass)
                Text("Plain")
                    .padding(12)
                    .glassEffect(.identity)
            }
        }
    }
}
#endif
