//
//  PageBody.swift
//  FyreSwiftUI
//

import SwiftUI

/// The `<body>` of a page: its children, one below the other, in its language and writing direction.
///
/// SwiftUI arranges several views on a screen like that by itself. But on a Mac, it puts those of a pushed page on top of each
/// other, and on a watch, a sheet only shows the first one. So everything that covers the screen has a `VStack`.
struct PageBody: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?

    var body: some View {
        let locale = node.attributeValue(for: "lang").flatMap { $0.isEmpty ? nil : Locale(identifier: $0) }
        let direction: LayoutDirection? = node.attributeValue(
            for: "dir", expected: "\"ltr\" or \"rtl\"", session: session
        ) { ["ltr": .leftToRight, "rtl": .rightToLeft][$0] }
        SwiftUI.VStack { node.childrenViews() }
            .transformEnvironment(\.locale) { if let locale { $0 = locale } }
            .transformEnvironment(\.layoutDirection) { if let direction { $0 = direction } }
    }
}
