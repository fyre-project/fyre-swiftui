//
//  AsyncImage.swift
//  FyreSwiftUI
//

import SwiftUI
import Synchronization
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
        let address = node.attributeValue(for: "url")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !address.isEmpty {
            if let resolved = FyreNode.sanitizedURL(from: address, relativeTo: baseURL, context: context) {
                return .valid(resolved)
            }
            return .invalid(raw: address)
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
        node.presenceBool(for: "image", session: activeSession)
    }

    private var isErrorPlaceholder: Bool {
        node.presenceBool(for: "error", session: activeSession)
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
        let _ = node.reportUnknown("src", instead: "url", session: activeSession)
        let parsedStyle = parseStyleOnce()

        if isImagePlaceholder {
            if case let .success(image, scale) = phase {
                let split = splitImageAndViewModifiers(from: parsedStyle)
                show(image, scale: scale, with: split.imageModifiers).modifier(split.viewModifiers.on(node))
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
                user: FyreControlHelpers.fileUser(node, in: activeSession),
                scale: resolveScale(),
                imageModifiers: split.imageModifiers,
                templates: templates
            )
            .modifier(split.viewModifiers.on(node))
        }
    }

    @ViewBuilder
    private func show(_ image: FyreDecodedImage, scale: CGFloat, with modifiers: [AnyRuntimeImageModifier]) -> some View {
        let modified = modifiers.reduce(image.swiftUIImage(scale: scale)) { current, modifier in modifier.imageBody(content: current) }
        if image.file.isSmall {
            modified
        } else {
            MeasuredImage(
                size: ImageSize(file: image.file, halvings: image.halvings),
                pointSize: image.size(scale: scale),
                needsAllPixels: modifiers.needAllPixels,
                loader: activeImageLoader,
                content: modified
            )
        }
    }

    /// Whether a view in `templates` shows the image with all of its pixels.
    private func needAllPixels(_ templates: [FyreNode]) -> Bool {
        var nodes = templates
        while let node = nodes.popLast() {
            guard node.tagName == "AsyncImage", node.presenceBool(for: "image") else {
                nodes += node.renderableChildren
                continue
            }
            let parsed = activeModifierParser?.parse(for: node) ?? ModifierParser.parseStatic(for: node)
            if parsed.modifiers.compactMap(\.imageModifier).needAllPixels { return true }
        }
        return false
    }

    /// What the user reads where an image does not load. The system has its own words for its own errors.
    private func failureText(_ error: any Error) -> SwiftUI.Text {
        SwiftUI.Text(verbatim: error is FyreFileError
            ? String(.ofClient("The image could not be loaded."), in: activeSession?.appLocale ?? .current)
            : error.localizedDescription)
    }

    private func reportUnusableURL(_ address: String, reason: String) {
        FyreDiagnostics.emit(
            code: .attr001,
            message: "Cannot show image URL \"\(address.excerpt(200))\" on <AsyncImage> — rendering failure fallback. \(reason)",
            hint: imageContext.rule,
            node: node,
            session: activeSession,
            dedupeKey: "asyncimage-url:\(node.id):\(address.hashValue)",
            deferSessionRecord: true
        )
    }

    /// A `data:` address holds the image itself, so a failure is a mistake in the page and not in the network. The engine itself says why
    /// a page may not load something.
    private func reportUnusableURL(_ url: URL?, error: any Error) {
        guard let url, url.isDataURL, error as? FyreFileError != .notAllowed else { return }
        reportUnusableURL(url.absoluteString, reason: error.localizedDescription)
    }

    @ViewBuilder
    private func asyncImageContent(
        resolvedURL: ResolvedURL,
        user: FyreFileUser?,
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
                user: user,
                scale: scale,
                loader: activeImageLoader,
                needsAllPixels: templates.success.isEmpty ? imageModifiers.needAllPixels : needAllPixels(templates.success)
            ) { phase, room in
                SwiftUI.Group {
                    switch phase {
                    case .empty:
                        if !templates.empty.isEmpty {
                            ForEach(FyreNode.disambiguatedChildren(templates.empty)) { item in
                                NodeView(node: item.node).onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                                    room.note(ProposedViewSize(size))
                                }
                            }
                        } else {
                            RoomLayout(room: room) { SwiftUI.ProgressView().progressViewStyle(.circular) }
                        }
                    case let .success(image, scale):
                        if !templates.success.isEmpty {
                            ForEach(FyreNode.disambiguatedChildren(templates.success)) { item in
                                NodeView(node: item.node)
                            }
                        } else {
                            show(image, scale: scale, with: imageModifiers)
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
                    }
                }
                .environment(\.asyncImagePhase, phase)
            }
        }
    }
}

/// What an `<AsyncImage>` shows. In the environment, it also keeps the image, because the loader only knows one that somebody has.
private enum ImagePhase {
    case empty
    case success(FyreDecodedImage, scale: CGFloat)
    case failure(any Error)
}

private extension EnvironmentValues {
    @Entry var asyncImagePhase = ImagePhase.empty
    @Entry var shownImage: ShownImage?
}

/// A size in which the client can decode an image.
private struct ImageSize: Equatable {
    let file: FyreImageFile
    let halvings: Int

    static func == (one: Self, other: Self) -> Bool { one.file === other.file && one.halvings == other.halvings }
}

/// The image that an `<AsyncImage>` has decoded, in the size that its views need.
@MainActor
@Observable
private final class ShownImage {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private(set) var image: FyreDecodedImage?
    @ObservationIgnored let room = Room()
    @ObservationIgnored private var neededSize: ImageSize?
    @ObservationIgnored private var decoding: Task<Void, Never>?

    func show(_ image: FyreDecodedImage, from loader: FyreImageLoader) {
        self.image = image
        decodeAgain(ImageSize(file: image.file, halvings: image.halvings), from: loader)
    }

    func showNothing() {
        image = nil
        decoding?.cancel()
        decoding = nil
    }

    /// A view shows an image of `current` size, and needs it in `size`.
    func need(_ size: ImageSize, of current: ImageSize, from loader: FyreImageLoader) {
        // If the view gets smaller, it can get larger again.
        if let neededSize, neededSize.file === size.file, neededSize.halvings <= size.halvings { return }
        neededSize = size
        let shown = image.flatMap { $0.file === size.file ? ImageSize(file: $0.file, halvings: $0.halvings) : nil }
        decodeAgain(shown ?? current, from: loader)
    }

    /// Decodes the image in the size that the views need, unless it has that size. It stays until then.
    private func decodeAgain(_ current: ImageSize, from loader: FyreImageLoader) {
        decoding?.cancel()
        decoding = nil
        guard let neededSize, neededSize.file === current.file, neededSize.halvings != current.halvings else { return }
        decoding = Task { [weak self] in
            defer { if !Task.isCancelled { self?.decoding = nil } }
            // The view may still be growing. So an image with too many pixels has time.
            if neededSize.halvings > current.halvings { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled, let resized = try? await loader.resize(current.file, halved: neededSize.halvings) else { return }
            if !Task.isCancelled { self?.image = resized }
        }
    }
}

/// How much room there is for an image that is not there yet, in points. An object, so that nothing updates when it changes.
private final class Room: Sendable {
    private let largest = Mutex(CGSize.zero)

    var size: CGSize { largest.withLock { $0 } }

    /// The views around ask a view several times, also how small or large it can be. So the largest offer with an end counts.
    ///
    /// `scaledToFit()` and `scaledToFill()` offer a room with the shape of the `placeholder`, but the image can have another one. Mostly
    /// its width is right, because a page scrolls down. So for the height, the image only gets one pixel for each one on the screen.
    func note(_ offer: ProposedViewSize, for placeholder: CGSize = .zero) {
        var offer = offer.replacingUnspecifiedDimensions(by: .zero)
        guard offer.width.isFinite, offer.height.isFinite else { return }
        let (area, sameArea) = (offer.width * placeholder.height, offer.height * placeholder.width)
        if area > 0, abs(area - sameArea) < area / 100 { offer.height /= FyreImageFile.sharpness }
        largest.withLock { $0 = CGSize(width: max($0.width, offer.width), height: max($0.height, offer.height)) }
    }
}

/// Notes how much room the views around the placeholder of an image offer it. It has a size of its own, but most images have not.
private struct RoomLayout: Layout {
    let room: Room

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let placeholder = subviews.first else { return .zero }
        room.note(proposal, for: placeholder.sizeThatFits(.unspecified))
        return placeholder.sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}

private extension CGSize {
    /// How many pixels of the screen something takes up that has this size in points.
    func pixels(displayScale: CGFloat) -> CGSize {
        #if os(visionOS)
        // People can come close to a window there.
        let scale = 2 * displayScale
        #else
        let scale = displayScale
        #endif
        return CGSize(width: width * scale, height: height * scale)
    }
}

/// An image that says in which size its view needs it.
private struct MeasuredImage: View {
    let size: ImageSize
    let pointSize: CGSize
    let needsAllPixels: Bool
    let loader: FyreImageLoader
    let content: SwiftUI.Image

    @Environment(\.displayScale) private var displayScale
    @Environment(\.shownImage) private var shownImage

    var body: some View {
        SwiftUI.Group {
            if needsAllPixels { content } else { ImageLayout(size: pointSize) { content } }
        }
        // The frame on the screen is also larger when something around the view makes it larger, such as `scaleEffect`.
        // Neither closure captures `self` or `content`, so SwiftUI cannot keep an old large image alive when the size stays the same.
        .onGeometryChange(for: ImageSize.self) { [file = size.file, needsAllPixels, displayScale] geometry in
            let pixels = geometry.frame(in: .global).size.pixels(displayScale: displayScale)
            return ImageSize(file: file, halvings: file.halvings(for: needsAllPixels ? nil : pixels))
        } action: { [shownImage, size, loader] needed in
            shownImage?.need(needed, of: size, from: loader)
        }
    }
}

/// Lays out a stretched image by the size of its file. With fewer pixels, its own size is not exactly the same.
private struct ImageLayout: Layout {
    let size: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: size)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Bridges ``FyreImageLoader`` (off-main-actor `ImageIO` decoding, request coalescing,
/// and memory-pressure-evictable LRU caching) into SwiftUI's `AsyncImagePhase` view contract.
///
/// The image only has as many pixels as the view needs on the screen. If it gets larger there, the image stays until the one with more
/// pixels is decoded.
@MainActor
private struct FyreManagedAsyncImage<Content: View>: View {
    let url: URL?
    let user: FyreFileUser?
    let scale: CGFloat
    let loader: FyreImageLoader
    let needsAllPixels: Bool
    @ViewBuilder let content: (ImagePhase, Room) -> Content

    @Environment(\.displayScale) private var displayScale
    /// What the server has said, and why there is no image if there is none.
    @State private var answer: (request: FyreFileWait, error: (any Error)?)?
    @State private var shown = ShownImage()

    /// The next page asks for the same image again.
    private var request: FyreFileWait? { url.map { FyreFileWait($0, for: user) } }

    /// The image from this address. The loader knows whether it can also be one that is older than the page.
    private var image: FyreDecodedImage? {
        guard let url, let request else { return nil }
        if let answer, answer.request == request { return shown.image }
        // The loader can have no room for it, but it is always the same one.
        if url.isDataURL, let answer, answer.request.download == request.download { return shown.image }
        let cached = loader.cachedImage(from: url, for: user?.page, since: user?.pageStart)
        return cached?.file === shown.image?.file ? shown.image : cached
    }

    private var phase: ImagePhase {
        if let answer, answer.request == request, let error = answer.error { return .failure(error) }
        return image.map { .success($0, scale: scale) } ?? .empty
    }

    var body: some View {
        content(phase, shown.room)
            .environment(\.shownImage, shown)
            .task(every: request) { await load() }
    }

    private func load() async {
        guard let url, let request else { return }
        // The view has only been away.
        if let answer, answer.request == request, answer.error == nil { return }
        do {
            let pixels = needsAllPixels ? nil : shown.room.size.pixels(displayScale: displayScale)
            let image = try await loader.loadImage(from: url, for: user, pixels: pixels)
            guard !Task.isCancelled else { return }
            // If the server still has the same image, that already has the right size.
            if shown.image?.file !== image.file { shown.show(image, from: loader) }
            answer = (request, nil)
        } catch {
            guard !Task.isCancelled, error.isAnswer || image == nil else { return }
            shown.showNothing()
            answer = (request, error)
        }
    }
}
