#if os(iOS) || os(macOS)
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Borders of text fields", .oneAtATime)
struct TextInputShapeTests {
    @Test func borderShape() async throws {
        guard #available(iOS 27, macOS 27, *) else { return }
        try await expectMatch("""
        <VStack spacing="12">
            <TextField prompt="Name" style="textFieldStyle(.roundedBorder).textInputBorderShape(.capsule)"/>
            <TextField prompt="City" style="textFieldStyle(.roundedBorder).textInputBorderShape(.roundedRectangle)"/>
        </VStack>
        """) {
            BorderShapeFields()
        }
    }
}

@available(iOS 27, macOS 27, *)
private struct BorderShapeFields: View {
    var body: some View {
        VStack(spacing: 12) {
            TextField("", text: .constant(""), prompt: Text("Name")).textFieldStyle(.roundedBorder).textInputBorderShape(.capsule)
            TextField("", text: .constant(""), prompt: Text("City")).textFieldStyle(.roundedBorder).textInputBorderShape(.roundedRectangle)
        }
    }
}
#endif
