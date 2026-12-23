import Foundation

/// What a loader keeps a file under: its address, and the origin of the page that has asked for it.
///
/// For a page of another origin, it is as if nobody had loaded the file. Otherwise that page could find out what the
/// user has open, or show a file that its own request would not get.
struct FyreDownload: Hashable, Sendable {
    let url: URL
    private let origin: String?

    /// `page` is the address of the page, or `nil` if the app itself asks.
    init(_ url: URL, for page: URL?) {
        self.url = url
        origin = page?.origin
    }
}

extension URL {
    /// The scheme, the host and the port of a page. One without a host, such as `about:blank`, stands for itself.
    var origin: String {
        FyreLifecycleTemplateStore.originKey(for: self) ?? absoluteString
    }
}
