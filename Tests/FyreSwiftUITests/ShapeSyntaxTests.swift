import SwiftUI
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

/// Compares outlines. In a picture, SwiftUI draws uneven corners the same in both corner styles.
@MainActor
@Suite("Shapes have the corners of SwiftUI", .oneAtATime)
struct ShapeSyntaxTests {
    private let frame = CGRect(x: 0, y: 0, width: 100, height: 80)

    @Test("In a style", arguments: [
        (".rect(cornerRadius: 20)", AnyShape(.rect(cornerRadius: 20))),
        (".rect(cornerRadius: 20, style: .circular)", AnyShape(.rect(cornerRadius: 20, style: .circular))),
        (".rect(cornerSize: CGSize(width: 30, height: 20))", AnyShape(.rect(cornerSize: CGSize(width: 30, height: 20)))),
        (".rect(cornerRadii: .init(topLeading: 20, bottomTrailing: 30))", AnyShape(.rect(cornerRadii: .init(topLeading: 20, bottomTrailing: 30)))),
        (".rect(topLeadingRadius: 20, bottomTrailingRadius: 30)", AnyShape(.rect(topLeadingRadius: 20, bottomTrailingRadius: 30))),
        (".capsule", AnyShape(.capsule)),
        (".capsule(style: .circular)", AnyShape(.capsule(style: .circular))),
    ])
    func style(syntax: String, expected: AnyShape) throws {
        let expression = try #require(ModifierSyntaxParser.parseExpression(syntax))
        #expect(AnyShape(syntax: expression)?.path(in: frame) == expected.path(in: frame))
        #expect(AnyInsettableShape(syntax: expression)?.path(in: frame) == expected.path(in: frame))
    }

    @Test("Written with the name of the type", arguments: [
        ("RoundedRectangle(cornerRadius: 20)", AnyShape(RoundedRectangle(cornerRadius: 20))),
        ("RoundedRectangle(cornerRadius: 20, style: .circular)", AnyShape(RoundedRectangle(cornerRadius: 20, style: .circular))),
        ("UnevenRoundedRectangle(topLeadingRadius: 20)", AnyShape(UnevenRoundedRectangle(topLeadingRadius: 20))),
        ("Capsule()", AnyShape(Capsule())),
        ("Capsule(style: .circular)", AnyShape(Capsule(style: .circular))),
        ("Circle()", AnyShape(Circle())),
        ("Ellipse()", AnyShape(Ellipse())),
        ("Rectangle()", AnyShape(Rectangle())),
    ])
    func typeName(syntax: String, expected: AnyShape) throws {
        let expression = try #require(ModifierSyntaxParser.parseExpression(syntax))
        #expect(AnyInsettableShape(syntax: expression)?.path(in: frame) == expected.path(in: frame))
    }

    @Test("As an element")
    func element() {
        let node = FyreNode(id: 1, kind: .element, tagName: "Capsule")
        #expect(RoundedRectangle(fyreNode: node).style == RoundedRectangle(cornerRadius: 0).style)
        #expect(UnevenRoundedRectangle(fyreNode: node).style == UnevenRoundedRectangle().style)
        #expect(Capsule(fyreNode: node).style == Capsule().style)
    }
}
