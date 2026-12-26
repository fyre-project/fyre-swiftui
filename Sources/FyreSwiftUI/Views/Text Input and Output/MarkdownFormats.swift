//
//  MarkdownFormats.swift
//  FyreSwiftUI
//

import SwiftUI

/// The formats that Markdown can hold. SwiftUI takes all others out of a text as soon as the user pastes it or chooses one.
@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
struct MarkdownFormats: AttributedTextFormattingDefinition {
    struct Scope: AttributeScope {
        let font: AttributeScopes.SwiftUIAttributes.FontAttribute
        let strikethroughStyle: AttributeScopes.SwiftUIAttributes.StrikethroughStyleAttribute
        let inlinePresentationIntent: AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute
        let link: AttributeScopes.FoundationAttributes.LinkAttribute
        let linkTitle: MarkdownAddress.LinkTitle
        let pictureTitle: MarkdownAddress.PictureTitle
    }

    let fontContext: Font.Context

    var body: some AttributedTextFormattingDefinition<Scope> {
        FontOfThePage(context: fontContext)
        ValueConstraint(for: \.strikethroughStyle, values: [nil, .single], default: .single)
    }

    /// Keeps the font that the page gives the editor, so that only bold, italics and code are left of another one.
    struct FontOfThePage: AttributedTextValueConstraint {
        typealias Scope = MarkdownFormats.Scope
        typealias AttributeKey = AttributeScopes.SwiftUIAttributes.FontAttribute

        let context: Font.Context

        func constrain(_ container: inout Attributes) {
            guard let formats = container.font.map({ InlinePresentationIntent($0, in: context) }) else { return }
            var font = Font.default
            if formats.contains(.stronglyEmphasized) { font = font.bold() }
            if formats.contains(.emphasized) { font = font.italic() }
            if formats.contains(.code) { font = font.monospaced() }
            container.font = formats.isEmpty ? nil : font
        }
    }
}

extension InlinePresentationIntent {
    /// What a font says that the font of the page does not say, too.
    @available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    init(_ font: Font, in context: Font.Context) {
        let (font, page) = (font.resolve(in: context), Font.default.resolve(in: context))
        self = []
        if font.isBold, !page.isBold { insert(.stronglyEmphasized) }
        if font.isItalic, !page.isItalic { insert(.emphasized) }
        if font.isMonospaced, !page.isMonospaced { insert(.code) }
    }
}
