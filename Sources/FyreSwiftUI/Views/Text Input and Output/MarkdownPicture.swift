//
//  MarkdownPicture.swift
//  FyreSwiftUI
//

import Foundation

/// A picture in a rich text. SwiftUI's editor only shows the words that describe it.
struct MarkdownPicture: Hashable {
    /// SwiftUI keeps an attribute that ``MarkdownFormats`` does not have, also when the user moves the words. What the user types never gets it.
    enum Attribute: AttributedStringKey {
        typealias Value = MarkdownPicture

        static let name = "FyreMarkdownPicture"
    }

    let url: URL
    /// How many letters its words have on the page.
    let length: Int
    /// The same picture can be in a text twice.
    let number: Int
}
