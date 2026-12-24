import SwiftUI

/// Shows nothing, and takes no space. The engine names the font of each `<FontFace>`, also of one in the `<head>`, and
/// ``FyrePageFonts`` loads it for the page. The element then gets a `load` event, or `error` if the font cannot be used.
///
/// ## Attributes
/// * `family` — Required CSS font family alias referenced by `font(.custom("...", size: ...))`.
/// * `src` — Required `https://` or safe `data:font/...` URL to a `.ttf`, `.otf`, or `.ttc` font file.
/// * `weight` — Optional CSS weight (`100`–`900`, `regular`, `bold`, `semibold`, etc.; default `regular`).
/// * `fontStyle` — Optional CSS style (`normal`, `italic`, `oblique`; default `normal`).
/// * `display` — Optional CSS `font-display` policy (`swap`, `block`, `fallback`, `optional`, `auto`; default `swap`).
struct FontFaceView: View {
    var body: some View {
        SwiftUI.EmptyView()
    }
}
