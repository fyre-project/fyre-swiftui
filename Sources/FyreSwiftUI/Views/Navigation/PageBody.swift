//
//  PageBody.swift
//  FyreSwiftUI
//

import SwiftUI

/// The `<body>` of a page. It is no view of its own: it shows its children, in its language and writing direction.
struct PageBody: View {
    let node: FyreNode

    var body: some View {
        node.childrenViews().modifier(PageLanguage(node: node))
    }
}

/// The language and the writing direction that a `<body>` says with `lang` and `dir`.
struct PageLanguage: ViewModifier {
    let node: FyreNode?

    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    func body(content: Content) -> some View {
        let locale = node?.attributeValue(for: "lang").flatMap { $0.isEmpty ? nil : Locale(identifier: $0) }
        let direction: LayoutDirection? = node?.attributeValue(
            for: "dir", expected: "\"ltr\" or \"rtl\"", session: session
        ) { ["ltr": .leftToRight, "rtl": .rightToLeft][$0] }
        content
            .transformEnvironment(\.locale) { if let locale { $0 = locale } }
            .transformEnvironment(\.layoutDirection) { if let direction { $0 = direction } }
    }
}

/// Applies the `<body>` of a page to a `<NavigationStack>` that is shown without it.
struct PageBodyModifier: ViewModifier {
    let node: FyreNode?

    func body(content: Content) -> some View {
        if let node {
            content.modifier(PageLanguage(node: node)).modifier(FyreUnwrappedElementModifier(node: node))
        } else {
            content
        }
    }
}

extension FyreNode {
    /// The `<body>` of the page with this element.
    var pageBody: FyreNode? {
        let root = root
        return root.tagName == "body" ? root : nil
    }
}
