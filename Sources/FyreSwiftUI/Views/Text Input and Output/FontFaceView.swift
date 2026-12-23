import SwiftUI
import FyreBridge

/// Declarative VML `@font-face` element that loads a remote `https://` (or safe
/// `data:font/...`) font file into `FyreEngine.fontRegistry` as soon as the DOM commit lands
/// (zero layout footprint or stack spacing impact; triggers reactive SwiftUI redraws automatically
/// on completion). The element then gets a `load` event, or `error` if the font cannot be used.
///
/// ## Attributes
/// * `family` — Required CSS font family alias referenced by `font(.custom("...", size: ...))`.
/// * `src` — Required `https://` or safe `data:font/...` URL to a `.ttf`, `.otf`, or `.ttc` font file.
/// * `weight` — Optional CSS weight (`100`–`900`, `regular`, `bold`, `semibold`, etc.; default `regular`).
/// * `fontStyle` — Optional CSS style (`normal`, `italic`, `oblique`; default `normal`).
/// * `display` — Optional CSS `font-display` policy (`swap`, `block`, `fallback`, `optional`, `auto`; default `swap`).
struct FontFaceView: View {
    let node: FyreNode

    var body: some View {
        SwiftUI.EmptyView()
    }

    /// The font as the page describes it, or `nil` if it has no name.
    @MainActor
    static func descriptor(for node: FyreNode) -> FyreFontFaceDescriptor? {
        guard let family = node.attributeValue(for: "family")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !family.isEmpty
        else {
            return nil
        }
        let address = node.attributeValue(for: "src")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let weight = node.attributeValue(for: "weight").flatMap(FyreFontWeight.init(cssValue:)) ?? .regular
        let style = (node.attributeValue(for: "fontStyle") ?? node.attributeValue(for: "font-style"))
            .flatMap(FyreFontStyle.init(cssValue:)) ?? .normal
        let display = node.attributeValue(for: "display").flatMap(FyreFontDisplay.init(cssValue:)) ?? .swap

        return FyreFontFaceDescriptor(
            family: family,
            sourceURL: address.flatMap(URL.init(string:)),
            weight: weight,
            style: style,
            display: display
        )
    }
}
