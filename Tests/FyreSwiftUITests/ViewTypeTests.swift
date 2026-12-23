import SwiftUI
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

/// Before SwiftUI draws a body, it goes through the types in it to count its views. Where a type leads back to itself,
/// iOS 18 and the other systems of its year go round in circles until the app crashes. Newer ones notice that, so
/// there only the types can tell.
@Suite("Types of views", .oneAtATime)
@MainActor
struct ViewTypeTests {
    @Test("A NodeView is inside another one only in a ForEach or an AnyView, which SwiftUI opens when it draws them")
    func nodeViewInNodeView() {
        // Shows the children of an element.
        let children = _typeName(ForEach<[FyreNode.DisambiguatedChildNode], FyreRenderID, NodeView>.self)
        let names = types(from: NodeView.Body.self).map { _typeName($0).replacing(children, with: "ForEach") }
        #expect(names.contains { $0.contains("ForEach") })
        // The shortest name says where it is.
        let found = names.filter { $0.contains("FyreSwiftUI.NodeView") }.min { $0.count < $1.count }
        #expect(found == nil)
    }
}

/// `type` and the types that SwiftUI goes to from there.
private func types(from type: Any.Type) -> [Any.Type] {
    func body<V: View>(of type: V.Type) -> Any.Type { V.Body.self }
    func body<M: ViewModifier>(of type: M.Type) -> Any.Type { M.Body.self }
    var types: [Any.Type] = []
    var next = [type]
    while let type = next.popLast() {
        guard !types.contains(where: { $0 == type }) else { continue }
        types.append(type)
        switch type {
        case let type as any OpenType.Type: next += type.contents
        case let type as any View.Type: next.append(body(of: type))
        case let type as any ViewModifier.Type: next.append(body(of: type))
        default: break
        }
    }
    return types
}

/// A type of SwiftUI that is made of others.
private protocol OpenType {
    static var contents: [Any.Type] { get }
}

extension _ConditionalContent: OpenType {
    static var contents: [Any.Type] { [TrueContent.self, FalseContent.self] }
}

extension ModifiedContent: OpenType {
    static var contents: [Any.Type] { [Content.self, Modifier.self] }
}

extension SwiftUI.Group: OpenType {
    static var contents: [Any.Type] { [Content.self] }
}
