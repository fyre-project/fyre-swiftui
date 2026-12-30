#if canImport(CoreText)
import CoreText
#endif
import Foundation
import FyreCraneMock
import Synchronization

/// Serves bundled posters, daily video clips, custom typography, and live call sheet PDFs on `LocalVMLMockHost`.
enum SlateAssets {
    static let fontsOrigin = "https://fonts.slate.fyre.local"
    static let mediaOrigin = "https://media.slate.fyre.local"
    static let callSheetPath = "/files/call-sheet-day12.pdf"
    static let dailyClipURL = "https://media.slate.fyre.local/daily-sc14a.mp4"

    static func posterURL(slug: String) -> String {
        "\(mediaOrigin)/posters/\(slug).jpg"
    }

    private struct FontAssetSpec: Sendable {
        let routeName: String
        let bundleName: String
        let fallbackCandidates: [String]
    }

    private static let fontSpecs: [FontAssetSpec] = [
        FontAssetSpec(
            routeName: "editorial-regular.ttf",
            bundleName: "Spectral-Regular",
            fallbackCandidates: ["Georgia", "Baskerville", "Palatino-Roman", "TimesNewRomanPSMT"]
        ),
        FontAssetSpec(
            routeName: "editorial-bold.ttf",
            bundleName: "Spectral-Bold",
            fallbackCandidates: ["Georgia-Bold", "Baskerville-Bold", "Palatino-Bold", "TimesNewRomanPS-BoldMT"]
        ),
        FontAssetSpec(
            routeName: "cinema-semibold.ttf",
            bundleName: "BarlowCondensed-SemiBold",
            fallbackCandidates: ["DINCondensed-Bold", "AvenirNextCondensed-DemiBold", "Futura-CondensedMedium", "HelveticaNeue-CondensedBold"]
        ),
        FontAssetSpec(
            routeName: "cinema-bold.ttf",
            bundleName: "BarlowCondensed-Bold",
            fallbackCandidates: ["DINCondensed-Bold", "AvenirNextCondensed-Bold", "Futura-CondensedExtraBold", "HelveticaNeue-CondensedBold"]
        ),
    ]

    private static let assetCache = Mutex<[String: Data]>([:])

    /// Registers all Slate media, font, and call sheet routes on `host`.
    static func registerRoutes(
        on host: LocalVMLMockHost,
        stateProvider: @escaping @Sendable () -> SlateAppState
    ) {
        // Poster artwork (cross-origin CDN + same-origin aliases)
        for film in SlateCatalog.films {
            let slug = film.id
            let handler: LocalVMLMockHost.RouteHandler = { _ in
                guard let data = loadBundledResource(name: slug, ext: "jpg", subdirectory: "Media") else {
                    return FyreRouteResponse(status: 404, contentType: "")
                }
                return FyreRouteResponse(
                    contentType: "image/jpeg",
                    headers: [
                        "Access-Control-Allow-Origin": "*",
                        "Content-Length": "\(data.count)",
                    ],
                    body: data
                )
            }
            host.registerDynamicRoute(posterURL(slug: slug), handler: handler)
            host.registerDynamicRoute("/media/posters/\(slug).jpg", handler: handler)
        }

        // Daily video clip with full HTTP byte-range (206 Partial Content) support for AVPlayer
        let videoHandler: LocalVMLMockHost.RouteHandler = { request in
            guard let data = loadBundledResource(name: "daily-sc14a", ext: "mp4", subdirectory: "Media") else {
                return FyreRouteResponse(status: 404, contentType: "")
            }
            return videoResponse(for: request, data: data)
        }
        host.registerDynamicRoute(dailyClipURL, handler: videoHandler)
        host.registerDynamicRoute("/media/daily-sc14a.mp4", handler: videoHandler)

        // Custom @font-face font routes (bundled TTFs, offline-cached like stylesheets)
        for spec in fontSpecs {
            host.registerDynamicOfflineCachedRoute("\(fontsOrigin)/\(spec.routeName)") { _ in
                guard let font = loadFontBytes(spec: spec) else {
                    return FyreRouteResponse(status: 404, contentType: "")
                }
                return FyreRouteResponse(
                    contentType: "font/ttf",
                    headers: [
                        "Access-Control-Allow-Origin": "*",
                        "Content-Length": "\(font.count)",
                    ],
                    body: font
                )
            }
        }

        // Live PDF call sheet reflecting current Scene Composer state
        host.registerDynamicRoute(callSheetPath) { _ in
            let state = stateProvider()
            let film = SlateCatalog.film(slug: state.activeFilmSlug)
            let pdfData = SlateCallSheetPDF.generate(film: film, draft: state.sceneDraft)
            return FyreRouteResponse(
                contentType: "application/pdf",
                headers: [
                    "Content-Disposition": #"inline; filename="Slate-Day12-CallSheet.pdf""#,
                    "Content-Length": "\(pdfData.count)",
                ],
                body: pdfData
            )
        }
    }

    // MARK: - Byte-Range Media Delivery

    private static func videoResponse(for request: FyreRouteRequest, data: Data) -> FyreRouteResponse {
        let total = data.count
        let etag = "\"slate-daily-sc14a\""
        let rangeHeader = request.headers.first {
            $0.key.caseInsensitiveCompare("Range") == .orderedSame
        }?.value

        guard let rangeHeader else {
            return FyreRouteResponse(
                status: 200,
                contentType: "video/mp4",
                headers: [
                    "Access-Control-Allow-Origin": "*",
                    "Accept-Ranges": "bytes",
                    "Content-Length": "\(total)",
                    "ETag": etag,
                ],
                body: data
            )
        }

        guard let byteRange = parseByteRange(rangeHeader, totalLength: total) else {
            return FyreRouteResponse(
                status: 416,
                contentType: "video/mp4",
                headers: [
                    "Access-Control-Allow-Origin": "*",
                    "Accept-Ranges": "bytes",
                    "Content-Range": "bytes */\(total)",
                    "ETag": etag,
                ]
            )
        }

        let part = data.subdata(in: byteRange.lowerBound..<(byteRange.upperBound + 1))
        return FyreRouteResponse(
            status: 206,
            contentType: "video/mp4",
            headers: [
                "Access-Control-Allow-Origin": "*",
                "Accept-Ranges": "bytes",
                "Content-Range": "bytes \(byteRange.lowerBound)-\(byteRange.upperBound)/\(total)",
                "Content-Length": "\(part.count)",
                "ETag": etag,
            ],
            body: part
        )
    }

    private static func parseByteRange(_ header: String, totalLength: Int) -> ClosedRange<Int>? {
        guard totalLength > 0 else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }

        let specList = trimmed.dropFirst(6)
        let firstSpec = specList.split(separator: ",", maxSplits: 1).first ?? specList
        let bounds = firstSpec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }

        let startPart = bounds[0].trimmingCharacters(in: .whitespaces)
        let endPart = bounds[1].trimmingCharacters(in: .whitespaces)

        if startPart.isEmpty {
            guard let suffixLength = Int(endPart), suffixLength > 0 else { return nil }
            let start = max(0, totalLength - suffixLength)
            return start...(totalLength - 1)
        }

        guard let start = Int(startPart), start >= 0, start < totalLength else { return nil }
        if endPart.isEmpty {
            return start...(totalLength - 1)
        }
        guard let requestedEnd = Int(endPart), requestedEnd >= start else { return nil }
        return start...min(requestedEnd, totalLength - 1)
    }

    // MARK: - Resilient Resource Loading

    private static func loadFontBytes(spec: FontAssetSpec) -> Data? {
        if let bundled = loadBundledResource(name: spec.bundleName, ext: "ttf", subdirectory: "Fonts") {
            return bundled
        }
        let cacheKey = "fallback-font/\(spec.routeName)"
        if let cached = assetCache.withLock({ $0[cacheKey] }) {
            return cached
        }
        guard let systemFont = loadInstalledFontBytes(candidates: spec.fallbackCandidates) else {
            return nil
        }
        assetCache.withLock { $0[cacheKey] = systemFont }
        return systemFont
    }

    private static func loadBundledResource(
        name: String,
        ext: String,
        subdirectory: String
    ) -> Data? {
        let cacheKey = "\(subdirectory)/\(name).\(ext)"
        if let cached = assetCache.withLock({ $0[cacheKey] }) {
            return cached
        }

        for candidate in candidateResourceURLs(name: name, ext: ext, subdirectory: subdirectory) {
            let path = candidate.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: path),
                  let data = try? Data(contentsOf: candidate),
                  !data.isEmpty
            else {
                continue
            }
            assetCache.withLock { $0[cacheKey] = data }
            return data
        }
        return nil
    }

    private static func candidateResourceURLs(
        name: String,
        ext: String,
        subdirectory: String
    ) -> [URL] {
        var candidates: [URL] = []
        let bundles = [Bundle.module, Bundle.main]
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Resources/\(subdirectory)") {
                candidates.append(url)
            }
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
                candidates.append(url)
            }
            if let url = bundle.url(forResource: name, withExtension: ext) {
                candidates.append(url)
            }
            if let resourceURL = bundle.resourceURL {
                candidates.append(resourceURL.appending(path: "Resources/\(subdirectory)/\(name).\(ext)"))
                candidates.append(resourceURL.appending(path: "\(subdirectory)/\(name).\(ext)"))
                candidates.append(resourceURL.appending(path: "\(name).\(ext)"))
            }
        }
        return candidates
    }

    private static func loadInstalledFontBytes(candidates: [String]) -> Data? {
        #if canImport(CoreText)
        for name in candidates {
            let ctFont = CTFontCreateWithName(name as CFString, 16, nil)
            let resolvedPS = CTFontCopyPostScriptName(ctFont) as String
            guard resolvedPS.lowercased().contains(name.prefix(5).lowercased()) else {
                continue
            }
            guard let fontURL = CTFontCopyAttribute(ctFont, kCTFontURLAttribute) as? URL,
                  fontURL.isFileURL,
                  let data = try? Data(contentsOf: fontURL),
                  !data.isEmpty
            else {
                continue
            }
            return data
        }
        #endif
        return nil
    }
}
