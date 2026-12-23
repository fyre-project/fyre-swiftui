//
//  PageBody.swift
//  FyreSwiftUI
//

import SwiftUI

/// The `<body>` of a page. It is no view of its own: it shows its children, in its language and writing direction.
struct PageBody: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    var body: some View {
        let locale = node.attributeValue(for: "lang").flatMap { $0.isEmpty ? nil : Locale(identifier: $0) }
        let direction: LayoutDirection? = node.attributeValue(
            for: "dir", expected: "\"ltr\" or \"rtl\"", session: session
        ) { ["ltr": .leftToRight, "rtl": .rightToLeft][$0] }
        node.childrenViews()
            .transformEnvironment(\.locale) { if let locale { $0 = locale } }
            .transformEnvironment(\.layoutDirection) { if let direction { $0 = direction } }
    }
}
