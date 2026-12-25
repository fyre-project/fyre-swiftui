//
//  AsyncImage.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// Displays an image asynchronously loaded from a URL with context-specific `Image` modifiers.
///
/// ## Attributes
/// * `url` / `src` - Image URL to load (absolute or relative to the active tab URL), or the image itself
///   as `data:image/png;base64,...`.
/// * `scale` - Display scale (defaults to `1.0`).
/// * `image` - When used inside a `phase.success` template, renders the loaded `Image`.
/// * `error` - When used inside a `phase.failure` template, renders the error message.
///
/// ## Templates
/// * `phase.empty`
/// * `phase.success`
/// * `phase.failure`
struct AsyncImage: View {
    enum ResolvedURL: Equatable, Sendable {
        case empty
        case valid(URL)
        case invalid(raw: String)
    }

    let node: FyreNode

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.asyncImagePhase) private var phase

    init(node: FyreNode) {
        self.node = node
    }

    private static let detachedImageLoader = FyreImageLoader()

    private var activeModifierParser: ModifierParser? {
        modifierParser ?? fyreContext.modifierParser ?? activeSession?.engine.modifierParser
    }

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var activeImageLoader: FyreImageLoader {
        activeSession?.engine.imageLoader ?? Self.detachedImageLoader
    }

    private var imageContext: FyreNode.FyreURLContext {
        activeSession?.imageContext ?? .image
    }

    @MainActor
    static func resolveURL(
        for node: FyreNode,
        baseURL: URL?,
        context: FyreNode.FyreURLContext = .image
    ) -> ResolvedURL {
        var firstInvalid: String?

        if let rawURL = node.attributeValue(for: "url") {
            let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let resolved = FyreNode.sanitizedURL(from: trimmed, relativeTo: baseURL, context: context) {
                    return .valid(resolved)
                }
                firstInvalid = trimmed
            }
        }

        if let rawSrc = node.attributeValue(for: "src") {
            let trimmed = rawSrc.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let resolved = FyreNode.sanitizedURL(from: trimmed, relativeTo: baseURL, context: context) {
                    return .valid(resolved)
                }
                if firstInvalid == nil {
                    firstInvalid = trimmed
                }
            }
        }

        if let firstInvalid {
            return .invalid(raw: firstInvalid)
        }
        return .empty
    }

    private func resolveScale() -> CGFloat {
        guard let parsed = FyreNumberParsing.parseFiniteDouble(node: node, attribute: "scale", session: activeSession) else {
            return 1.0
        }
        guard parsed > 0, CGFloat(parsed).isFinite else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Ignored non-positive AsyncImage scale=\"\(parsed)\" (must be > 0) — fell back to 1.0.",
                hint: "Provide a positive finite value (> 0) for 'scale' on <AsyncImage>.",
                node: node,
                session: activeSession,
                dedupeKey: "asyncimage-scale:\(node.id):\(parsed)",
                deferSessionRecord: true
            )
            return 1.0
        }
        // The smaller the scale, the larger the image.
        return max(CGFloat(parsed), 0.01)
    }

    private var isImagePlaceholder: Bool {
        node.presenceBool(for: "image")
    }

    private var isErrorPlaceholder: Bool {
        node.presenceBool(for: "error")
    }

    private func parseStyleOnce() -> ParsedModifierCollection? {
        guard node.hasEffectiveStyle else {
            return nil
        }
        let parsed = activeModifierParser?.parse(for: node)
            ?? ModifierParser.parseStatic(for: node)
        if parsed.hasIssues {
            FyreDiagnostics.reportModifierIssues(parsed, style: node.effectiveStyleDescription, on: node, session: activeSession)
        }
        return parsed
    }

    private func splitImageAndViewModifiers(
        from parsed: ParsedModifierCollection?
    ) -> (imageModifiers: [AnyRuntimeImageModifier], viewModifiers: ModifierCollection) {
        guard let parsed else {
            return ([], .empty)
        }
        return parsed.splitImageAndViewModifiers(
            node: node,
            session: activeSession,
            elementName: "<AsyncImage>"
        )
    }

    private func bucketTemplates() -> (empty: [FyreNode], success: [FyreNode], failure: [FyreNode]) {
        var empty: [FyreNode] = []
        var success: [FyreNode] = []
        var failure: [FyreNode] = []
        for child in node.renderableChildren {
            switch child.templateName {
            case "phase.empty":
                empty.append(child)
            case "phase.success":
                success.append(child)
            case "phase.failure":
                failure.append(child)
            default:
                break
            }
        }
        return (empty, success, failure)
    }

    var body: some View {
        let parsedStyle = parseStyleOnce()

        if isImagePlaceholder {
            if case let .success(image) = phase {
                let (modifiedImage, viewModifiers) = parsedStyle?.applyToImage(image) ?? (image, .empty)
                modifiedImage.modifier(viewModifiers.on(node))
            }
        } else if isErrorPlaceholder {
            if case let .failure(error) = phase {
                let errorText = failureText(error)
                let (modifiedText, viewModifiers) = parsedStyle?.applyToText(errorText) ?? (errorText, .empty)
                modifiedText.modifier(viewModifiers.on(node))
            }
        } else {
            let split = splitImageAndViewModifiers(from: parsedStyle)
            let templates = bucketTemplates()
            let page = FyreControlHelpers.pageURL(of: node, in: activeSession)
            let resolvedURL = Self.resolveURL(for: node, baseURL: page, context: imageContext)

            asyncImageContent(
                resolvedURL: resolvedURL,
                page: page,
                pageStart: FyreControlHelpers.files(of: node, in: activeSession)?.start,
                scale: resolveScale(),
                imageModifiers: split.imageModifiers,
                templates: templates
            )
            .modifier(split.viewModifiers.on(node))
        }
    }

    /// What the user reads where an image does not load. The system has its own words for its own errors.
    private func failureText(_ error: any Error) -> SwiftUI.Text {
        let words = switch error {
        case FyreImageLoadError.transportFailed(let message): message
        case is FyreImageLoadError:
            String(.ofClient("The image could not be loaded."), in: activeSession?.appLocale ?? .current)
        default: error.localizedDescription
        }
        return SwiftUI.Text(verbatim: words)
    }

    private func reportUnusableURL(_ address: String, reason: String) {
        FyreDiagnostics.emit(
            code: .attr001,
            message: "Cannot show image URL \"\(address.prefix(200))\" on <AsyncImage> — rendering failure fallback. \(reason)",
            hint: imageContext.rule,
            node: node,
            session: activeSession,
            dedupeKey: "asyncimage-url:\(node.id):\(address.hashValue)",
            deferSessionRecord: true
        )
    }

    /// A `data:` address holds the image itself, so a failure is a mistake in the page and not in the network. The same
    /// goes for an address that is not allowed.
    private func reportUnusableURL(_ url: URL?, error: any Error) {
        guard let url, url.isDataURL || error as? FyreImageLoadError == .refusedAddress else { return }
        reportUnusableURL(url.absoluteString, reason: error.localizedDescription)
    }

    @ViewBuilder
    private func asyncImageContent(
        resolvedURL: ResolvedURL,
        page: URL?,
        pageStart: ContinuousClock.Instant?,
        scale: CGFloat,
        imageModifiers: [AnyRuntimeImageModifier],
        templates: (empty: [FyreNode], success: [FyreNode], failure: [FyreNode])
    ) -> some View {
        switch resolvedURL {
        case let .invalid(raw):
            let _ = reportUnusableURL(raw, reason: "The URL is invalid or disallowed.")
            let error = URLError(.badURL)
            SwiftUI.Group {
                if !templates.failure.isEmpty {
                    ForEach(FyreNode.disambiguatedChildren(templates.failure)) { item in
                        NodeView(node: item.node)
                    }
                } else {
                    failureText(error)
                }
            }
            .environment(\.asyncImagePhase, .failure(error))

        case .empty, .valid:
            let targetURL: URL? = {
                if case let .valid(url) = resolvedURL {
                    return url
                }
                return nil
            }()

            FyreManagedAsyncImage(
                url: targetURL,
                page: page,
                pageStart: pageStart,
                scale: scale,
                loader: activeImageLoader
            ) { phase in
                SwiftUI.Group {
                    switch phase {
                    case .empty:
                        if !templates.empty.isEmpty {
                            ForEach(FyreNode.disambiguatedChildren(templates.empty)) { item in
                                NodeView(node: item.node)
                            }
                        } else {
                            SwiftUI.ProgressView().progressViewStyle(.circular)
                        }
                    case let .success(image):
                        if !templates.success.isEmpty {
                            ForEach(FyreNode.disambiguatedChildren(templates.success)) { item in
                                NodeView(node: item.node)
                            }
                        } else {
                            imageModifiers.reduce(image) { current, mod in
                                mod.imageBody(content: current)
                            }
                        }
                    case let .failure(error):
                        let _ = reportUnusableURL(targetURL, error: error)
                        if !templates.failure.isEmpty {
                            ForEach(FyreNode.disambiguatedChildren(templates.failure)) { item in
                                NodeView(node: item.node)
                            }
                        } else {
                            failureText(error)
                        }
                    @unknown default:
                        EmptyView()
                    }
                }
                .environment(\.asyncImagePhase, phase)
            }
        }
    }
}

/// Bridges ``FyreImageLoader`` (off-main-actor `ImageIO` decoding, request coalescing,
/// and memory-pressure-evictable LRU caching) into SwiftUI's `AsyncImagePhase` view contract.
@MainActor
private struct FyreManagedAsyncImage<Content: View>: View {
    private struct Request: Equatable {
        let download: FyreDownload
        /// The next page asks for the same image again, unless that is in the address itself.
        let pageStart: ContinuousClock.Instant?
    }

    let url: URL?
    let page: URL?
    let pageStart: ContinuousClock.Instant?
    let scale: CGFloat
    let loader: FyreImageLoader
    @ViewBuilder let content: (AsyncImagePhase) -> Content

    @State private var answer: (request: Request, result: Result<FyreDecodedImage, any Error>)?

    private var request: Request? {
        url.map { Request(download: FyreDownload($0, for: page), pageStart: $0.isDataURL ? nil : pageStart) }
    }

    /// The image from this address. The loader knows whether it can also be one that is older than the page.
    private var image: FyreDecodedImage? {
        guard let url, let request else { return nil }
        if let answer, answer.request == request, case .success(let image) = answer.result { return image }
        return loader.cachedImage(from: url, for: page, since: pageStart)
    }

    private var phase: AsyncImagePhase {
        if let answer, answer.request == request, case .failure(let error) = answer.result { return .failure(error) }
        return image.map { .success($0.swiftUIImage(scale: scale)) } ?? .empty
    }

    var body: some View {
        content(phase).task(every: request) { await load() }
    }

    private func load() async {
        guard let url, let request else { return }
        // The view has only been away.
        if let answer, answer.request == request, case .success = answer.result { return }
        do {
            let image = try await loader.loadImage(from: url, for: page, since: pageStart)
            guard !Task.isCancelled else { return }
            answer = (request, .success(image))
        } catch {
            guard !Task.isCancelled, error.isAnswer || image == nil else { return }
            answer = (request, .failure(error))
        }
    }
}

private extension EnvironmentValues {
    @Entry var asyncImagePhase: AsyncImagePhase = .empty
}
