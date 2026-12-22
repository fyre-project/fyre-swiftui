import SwiftUI
import FyreBridge

/// Declarative VML `@font-face` element that loads a remote `https://` (or safe
/// `data:font/...`) font file into `FyreEngine.fontRegistry` as soon as the DOM commit lands
/// (zero layout footprint or stack spacing impact; triggers reactive SwiftUI redraws automatically
/// on completion).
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

    @MainActor
    static func descriptor(
        for node: FyreNode,
        baseURL: URL?,
        session: FyreTabSession? = nil
    ) -> FyreFontFaceDescriptor? {
        guard node.kind == .element,
              node.tagName == "FontFace",
              let rawFamily = node.attributeValue(for: "family")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawFamily.isEmpty
        else {
            return nil
        }
        // The address of the page can arrive after its elements, and then this runs again. Until then it reports nothing.
        guard let resolvedURL = baseURL == nil
            ? FyreNode.sanitizedURL(from: node.attributeValue(for: "src") ?? "", context: .font)
            : node.safeURL(for: "src", relativeTo: baseURL, context: .font, session: session)
        else {
            return nil
        }

        let weight = node.attributeValue(for: "weight").flatMap(FyreFontWeight.init(cssValue:)) ?? .regular
        let style = (node.attributeValue(for: "fontStyle") ?? node.attributeValue(for: "font-style"))
            .flatMap(FyreFontStyle.init(cssValue:)) ?? .normal
        let display = node.attributeValue(for: "display").flatMap(FyreFontDisplay.init(cssValue:)) ?? .swap

        return FyreFontFaceDescriptor(
            family: rawFamily,
            sourceURL: resolvedURL,
            weight: weight,
            style: style,
            display: display
        )
    }
}
