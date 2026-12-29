import SwiftUI

extension View {
    /// Whether a view of this type always shows exactly one view.
    ///
    /// SwiftUI finds that out in the same way, from the type alone. An `AnyView` could show anything, so it does not
    /// count as one.
    nonisolated static var isOneView: Bool { showsOneView(self, depth: 0) }

    /// Whether a view of this type can have a style for the list around it, such as `listRowBackground`.
    nonisolated static var hasRowStyle: Bool { hasTrait(self, depth: 0) }
}

/// SwiftUI calls it a trait when a view says something to its container.
private func hasTrait(_ type: Any.Type, depth: Int) -> Bool {
    guard depth < 100 else { return true }
    // `FyreRowStyle` reads what the page says in a style from the element itself.
    if type == ModifierCollection.self { return false }
    if let type = type as? any NestedViews.Type { return type.parts.contains { hasTrait($0, depth: depth + 1) } }
    if type == Never.self { return false }
    if isFromSwiftUI(type) { return String(describing: type).contains(/Trait|ListRow/) }
    if let type = type as? any View.Type { return hasTrait(body(of: type), depth: depth + 1) }
    if let type = type as? any ViewModifier.Type { return hasTrait(body(of: type), depth: depth + 1) }
    return false
}

/// A view that contains itself goes on without an end. So the search stops at some depth.
private func showsOneView(_ type: Any.Type, depth: Int) -> Bool {
    guard depth < 100 else { return false }
    if let type = type as? any CountedViews.Type { return type.showsOne(depth: depth + 1) }
    if type is any AlwaysOneView.Type || type == Never.self || isFromSwiftUI(type) { return true }
    if let type = type as? any View.Type { return showsOneView(body(of: type), depth: depth + 1) }
    if let type = type as? any ViewModifier.Type { return showsOneView(body(of: type), depth: depth + 1) }
    return false
}

private func body<V: View>(of type: V.Type) -> Any.Type { V.Body.self }
private func body<M: ViewModifier>(of type: M.Type) -> Any.Type { M.Body.self }

/// The types of SwiftUI that are not ``CountedViews`` show one view. Their bodies do not tell.
private func isFromSwiftUI(_ type: Any.Type) -> Bool {
    let name = String(reflecting: type)
    return name.hasPrefix("SwiftUI.") || name.hasPrefix("SwiftUICore.")
}

/// A type that can show no view, or several.
private protocol CountedViews {
    static func showsOne(depth: Int) -> Bool
}

extension CountedViews {
    static func showsOne(depth: Int) -> Bool { false }
}

extension AnyView: CountedViews {}
extension EmptyView: CountedViews {}
extension ForEach: CountedViews {}
extension GroupElementsOfContent: CountedViews {}
extension Optional: CountedViews {}
extension SubviewsCollection: CountedViews {}
extension SwiftUI.GridRow: CountedViews {}
extension SwiftUI.Section: CountedViews {}
extension TupleView: CountedViews {}

#if !os(tvOS) && !os(watchOS)
extension OutlineGroup: CountedViews {}
extension SwiftUI.DisclosureGroup: CountedViews {}
#endif

@available(iOS 27, macOS 27, tvOS 27, watchOS 27, visionOS 27, *)
extension TupleContent: CountedViews {}

/// A type that shows the views of these other types, or one of them.
private protocol NestedViews {
    static var parts: [Any.Type] { get }
}

extension SwiftUI.Group: NestedViews {
    static var parts: [Any.Type] { [Content.self] }
}

extension _ConditionalContent: NestedViews {
    static var parts: [Any.Type] { [TrueContent.self, FalseContent.self] }
}

extension ModifiedContent: NestedViews {
    static var parts: [Any.Type] { [Content.self, Modifier.self] }
}

extension SwiftUI.Group: CountedViews {
    static func showsOne(depth: Int) -> Bool { showsOneView(Content.self, depth: depth) }
}

extension _ConditionalContent: CountedViews {
    static func showsOne(depth: Int) -> Bool {
        showsOneView(TrueContent.self, depth: depth) && showsOneView(FalseContent.self, depth: depth)
    }
}

extension ModifiedContent: CountedViews {
    static func showsOne(depth: Int) -> Bool {
        showsOneView(Content.self, depth: depth) && showsOneView(Modifier.self, depth: depth)
    }
}

/// An element that is one view, although its type does not tell. Its style ends in an `AnyView`, or it chooses between
/// several views.
private protocol AlwaysOneView {}

extension AsyncImage: AlwaysOneView {}
extension ImageView: AlwaysOneView {}
extension Link: AlwaysOneView {}
extension NavigationLink: AlwaysOneView {}
extension ShapeView: AlwaysOneView {}
extension TextView: AlwaysOneView {}
