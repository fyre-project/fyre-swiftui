import Foundation
import FyreBridge

/// The fonts that a page can use: its own, and those of the app. Its own go with it.
///
/// As in a browser, each page has its own names for fonts. The pages of a site only share the files.
@MainActor
public final class FyrePageFonts {
    /// Nobody says when a rule of a stylesheet or an element in the `<head>` is gone, and a script can write a new one again
    /// and again. So the page keeps only the last ones.
    private static let maxFontsOutsideBody = 100

    private enum Owner: Hashable {
        /// A `<FontFace>`.
        case element(FyreNodeID)
        /// An `@font-face` in a stylesheet.
        case rule(FyreFontFaceDescriptor)
    }

    /// A font that the engine has named.
    @MainActor
    private final class Font {
        /// The element, or 0 for a rule.
        let nodeID: FyreNodeID
        let descriptor: FyreFontFaceDescriptor
        /// The name that the page has given it, in lower case.
        let family: String
        /// Of two fonts with the same name, weight and style, the one with the higher number counts.
        var number: Int
        /// Whether the client has seen the element. It does not know those in the `<head>`.
        var isInBody = false
        var file: FyreFontFile?
        /// Whether `file` is from its own address. Until that has come, an element keeps the file that it had before.
        var isLoaded = false
        var loading: Task<Void, Never>?
        var hiddenUntil: ContinuousClock.Instant?
        /// Whether the element has heard of its font.
        var isReported = false

        var isRule: Bool { nodeID == 0 }

        /// Everything that a text can call it: what the page says, and the names in the file.
        var names: Set<String> { (file?.names ?? []).union([family]) }

        init(_ payload: FyreFontFacePayload, number: Int) {
            nodeID = payload.nodeID
            descriptor = payload.descriptor
            family = FyreFontRegistry.normalizeFamily(payload.descriptor.family)
            self.number = number
        }

        deinit {
            loading?.cancel()
        }

        func hasSameFace(as other: Font) -> Bool {
            descriptor.weight == other.descriptor.weight && descriptor.style == other.descriptor.style
        }

        /// The font of the file that `name` stands for. Among `relatives`, that has another mark than alone.
        func entry(for name: String, among relatives: [FyreFontFile]) -> FyreFontRegistry.AliasEntry? {
            guard let font = relatives.first(where: { $0.content == file?.content })?.font ?? file?.font else { return nil }
            // In a file with several fonts, this one has a name of its own.
            let own = name == family ? nil : font.postScriptNames.first { FyreFontRegistry.normalizeFamily($0) == name }
            let best = FyreFontRegistry.selectBestPostScriptName(from: font, weight: descriptor.weight, style: descriptor.style)
            return (own ?? best).map {
                FyreFontRegistry.AliasEntry(weight: descriptor.weight, style: descriptor.style, postScriptName: font.mark + $0)
            }
        }
    }

    /// What a name stands for that a text has asked for.
    private struct Known {
        /// None while the text waits for its first font.
        var faces: [FyreFontRegistry.AliasEntry] = []
        /// The other ones that the page has named. They are on their way, and have no name in Core Text yet.
        var missing: [(face: FyreFontRegistry.AliasEntry, hiddenUntil: ContinuousClock.Instant?)] = []
        /// Everything that these fonts can be called.
        let names: Set<String>
        /// Core Text has these files for as long as this is here.
        var family: [FyreFontFile] = []
        /// Whether the page has other fonts by now.
        var isOutdated = false

        /// Whether a text shows nothing, because the one font that it would get is still on its way.
        func hidesText(weight: FyreFontWeight, isItalic: Bool) -> Bool {
            guard !missing.isEmpty else { return false }
            let best = FyreFontRegistry.matchCSSAlias(
                in: faces + missing.map(\.face), targetWeight: weight, targetItalic: isItalic
            )
            return missing.contains { $0.face == best && $0.hiddenUntil.map { ContinuousClock.now < $0 } == true }
        }
    }

    private let registry: FyreFontRegistry
    /// When the page has begun. It asks again for a font that is older.
    private let start = ContinuousClock.now
    private weak var session: FyreTabSession?
    private var fonts: [Owner: Font] = [:]
    private var lastNumber = 0
    private var knownNames: [String: Known] = [:]
    /// The names whose files get a common mark at the moment.
    private var unfinishedNames: Set<String> = []
    /// The files that could not get one, for example on a full disk, by the name of their family. With another file, the page
    /// tries again.
    private var failedFiles: [String: [URL]] = [:]

    /// Without a `session`, there are only the fonts of the app.
    init(_ registry: FyreFontRegistry, in session: FyreTabSession? = nil) {
        self.registry = registry
        self.session = session
    }

    // MARK: - What a Text Asks

    /// Finds the font for a name as ``FyreFontRegistry/resolveCustomFont(family:weight:isItalic:)`` does, but first among
    /// those of the page. A text that asks draws again when the answer changes.
    public func resolveCustomFont(
        family: String,
        weight: FyreFontWeight = .regular,
        isItalic: Bool = false
    ) -> FyreResolvedCustomFont {
        _ = registry.revision(for: family)
        let known = known(FyreFontRegistry.normalizeFamily(family))
        var font: FyreResolvedCustomFont
        if known.faces.isEmpty {
            font = registry.resolveCustomFont(family: family, weight: weight, isItalic: isItalic)
            // The app itself has a font with this name.
            if font.matchedAlias { return font }
        } else {
            font = FyreFontRegistry.resolvedFont(in: known.faces, weight: weight, isItalic: isItalic)
        }
        if known.hidesText(weight: weight, isItalic: isItalic) { font.shouldHideForBlockDisplay = true }
        return font
    }

    /// The fonts that the page has given this name, or else those with this name in their files.
    private func known(_ name: String) -> Known {
        let known = knownNames[name]
        if let known, !known.isOutdated { return known }
        let given = fonts.values.filter { $0.family == name }
        let loaded = given.filter { $0.file != nil }
        let matches = loaded.isEmpty ? fonts.values.filter { $0.file?.names.contains(name) == true } : loaded
        // A script can ask for any name, so the page only remembers those of its fonts.
        guard !given.isEmpty || !matches.isEmpty else {
            knownNames[name] = nil
            return Known(names: [])
        }

        var winners: [Font] = []
        // An element counts more than a stylesheet, whatever comes last.
        for font in matches.sorted(by: { ($0.isRule ? 0 : 1, $0.number) > ($1.isRule ? 0 : 1, $1.number) })
        where !winners.contains(where: { $0.hasSameFace(as: font) }) {
            winners.append(font)
        }

        let files = files(of: winners, named: name)
        let areAlone = files.count < 2 || failedFiles[name] == files.map(\.content)
        let family = areAlone ? [] : registry.family(files)
        var new = Known(
            faces: winners.reversed().compactMap { $0.entry(for: name, among: family ?? []) },
            names: Set(matches.flatMap(\.names)).union([name]),
            family: family ?? []
        )
        if family == nil {
            registerFamily(files, named: name)
            // Until that is done, the texts keep what they have, also if they still wait. With only some of the files, one in
            // a bold stack would lose its bold font for a moment.
            if let known { (new.faces, new.family) = (known.faces, known.family) }
        }
        new.missing = given.filter { $0.file != nil || $0.loading != nil }.compactMap { font in
            let (weight, style) = (font.descriptor.weight, font.descriptor.style)
            guard !new.faces.contains(where: { $0.weight == weight && $0.style == style }) else { return nil }
            let face = FyreFontRegistry.AliasEntry(weight: weight, style: style, postScriptName: "")
            return (face: face, hiddenUntil: font.hiddenUntil)
        }
        knownNames[name] = new
        return new
    }

    /// The files of these fonts, and those in which Core Text looks for their bold and italic ones. A page can also give each
    /// file of a family a name of its own.
    private func files(of fonts: [Font], named name: String) -> [FyreFontFile] {
        let names = Set(fonts.flatMap { $0.file?.names ?? [] })
        let others = self.fonts.values.filter { $0.family != name && $0.file?.names.isDisjoint(with: names) == false }
        var files: [FyreFontFile] = []
        // Of two files with the same names, Core Text would only take one.
        for file in (fonts + others.sorted { $0.number > $1.number }).compactMap(\.file)
        where files.allSatisfy({ Set($0.font.postScriptNames).isDisjoint(with: file.font.postScriptNames) }) {
            files.append(file)
        }
        return files
    }

    private func registerFamily(_ files: [FyreFontFile], named name: String) {
        guard unfinishedNames.insert(name).inserted else { return }
        Task { [weak self, registry] in
            let family = try? await registry.registerFamily(files)
            guard let self else { return }
            unfinishedNames.remove(name)
            // Then a text still gets each file alone.
            failedFiles[name] = family == nil ? files.map(\.content) : nil
            // On a closed page, nothing changes any more.
            guard !fonts.isEmpty else { return }
            knownNames[name]?.isOutdated = true
            _ = known(name)
            registry.notifyFamiliesChanged([name])
            withExtendedLifetime(family) {}
        }
    }

    /// The texts with these names look again, and those that can have one of these fonts as their bold one.
    private func change(_ names: Set<String>) {
        let names = names.union(knownNames.filter { !$0.value.names.isDisjoint(with: names) }.keys)
        for name in names { knownNames[name]?.isOutdated = true }
        registry.notifyFamiliesChanged(names)
    }

    /// The same after a font has gone. Perhaps no text asks for its names again, and then Core Text would keep the files.
    private func forget(_ names: Set<String>) {
        change(names)
        for name in names where knownNames[name] != nil {
            let isGone = !fonts.values.contains { $0.family == name || $0.file?.names.contains(name) == true }
            if isGone { (knownNames[name], failedFiles[name]) = (nil, nil) }
        }
    }

    // MARK: - What the Engine Says

    /// Takes a font that the engine has named. `page` is the address of the page.
    func receive(_ payload: FyreFontFacePayload, for page: URL?) {
        // Without a page, the font would be one of the app.
        guard let page = page ?? URL(string: "about:blank") else { return }
        var payload = payload
        // Where the file will be says which one it is. So nobody has to keep the bytes to know them again.
        if let data = payload.data { payload.descriptor.sourceURL = registry.temporaryURL(of: data, for: page.origin) }
        let owner: Owner = payload.nodeID == 0 ? .rule(payload.descriptor) : .element(payload.nodeID)
        lastNumber += 1

        let old = fonts[owner]
        if let old, old.descriptor == payload.descriptor, old.file != nil || old.loading != nil {
            if old.isRule { applyAgain(old) }
            report(old)
            return
        }
        let font = Font(payload, number: old?.number ?? lastNumber)
        font.isInBody = session?.store.node(for: font.nodeID) != nil
        fonts[owner] = font
        if let old, old.descriptor.hasSameName(as: font.descriptor) {
            // The text keeps the old font until the new one is there.
            font.file = old.file
        } else if let old {
            forget(old.names)
        }
        if !font.isInBody { dropOldestFont() }
        load(font, payload, on: page)
    }

    /// Of two rules with the same name, the one that the engine has named last applies, also if it is not new.
    private func applyAgain(_ rule: Font) {
        let isReplaced = fonts.values.contains {
            $0.isRule && $0.number > rule.number && $0.descriptor.hasSameName(as: rule.descriptor)
        }
        guard isReplaced else { return }
        rule.number = lastNumber
        change(rule.names)
    }

    private func dropOldestFont() {
        let outsideBody = fonts.filter { !$0.value.isInBody }
        guard outsideBody.count > Self.maxFontsOutsideBody,
              let oldest = outsideBody.min(by: { $0.value.number < $1.value.number }) else { return }
        fonts[oldest.key] = nil
        forget(oldest.value.names)
    }

    /// Drops the fonts of elements that are gone for good. One that a commit has only moved is still in the page.
    func dropFontsOfMissingElements() {
        guard let store = session?.store else { return }
        for (owner, font) in fonts where !font.isRule {
            if store.node(for: font.nodeID) != nil {
                font.isInBody = true
            } else if font.isInBody {
                fonts[owner] = nil
                forget(font.names)
            }
        }
    }

    /// Lets go of all files, because the tab is closed. The texts keep their names, so that nothing changes while they go.
    func close() {
        fonts.removeAll()
        for name in knownNames.keys { knownNames[name]?.family = [] }
    }

    // MARK: - Loading

    private func load(_ font: Font, _ payload: FyreFontFacePayload, on page: URL) {
        do {
            let payload = try checked(payload, on: page)
            let address = payload.descriptor.sourceURL
            if let file = registry.fileInUse(at: address, on: page) {
                finish(font, with: .success(file))
                guard registry.fileInUse(at: address, on: page, since: start) == nil else { return }
            }
            font.loading = Task { [weak self, weak font, registry, start] in
                let result: Result<FyreFontFile, any Error>
                do {
                    result = .success(try await registry.loadFile(for: payload, on: page, since: start))
                } catch {
                    result = .failure(error)
                }
                guard !Task.isCancelled, let self, let font else { return }
                finish(font, with: result)
            }
            if font.descriptor.display == .block, font.file == nil { hideText(of: font) }
        } catch {
            finish(font, with: .failure(error))
        }
    }

    /// Throws if nobody could use the font, or if the page may not load it from its address.
    private func checked(_ payload: FyreFontFacePayload, on page: URL) throws -> FyreFontFacePayload {
        guard !FyreFontRegistry.normalizeFamily(payload.descriptor.family).isEmpty else {
            FyreDiagnostics.emit(
                code: .font001,
                message: "A font has no name.",
                hint: "Give each <FontFace> a family, and each @font-face a font-family.",
                session: session
            )
            throw FyreFontRegistrationError.missingFamily
        }
        guard payload.data == nil, let address = payload.descriptor.sourceURL else { return payload }
        guard let url = FyreNode.sanitizedURL(from: address.absoluteString, relativeTo: page, context: .font) else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Refused the address of the font '\(payload.descriptor.family)'.",
                hint: FyreNode.FyreURLContext.font.rule,
                address: address,
                session: session
            )
            throw FyreFontRegistrationError.refusedAddress
        }
        var payload = payload
        payload.descriptor.sourceURL = url
        return payload
    }

    private func finish(_ font: Font, with result: Result<FyreFontFile, any Error>) {
        let oldNames = font.names
        font.loading = nil
        switch result {
        case .success(let file):
            if font.isLoaded, font.file?.font == file.font { return }
            font.file = file
            font.isLoaded = true
            report(font)
        case .failure(let error):
            if font.isLoaded, !error.isAnswer { return }
            font.file = nil
            font.isLoaded = false
            font.hiddenUntil = nil
            report(font, error: error)
        }
        change(oldNames.union(font.names))
    }

    /// Tells the element that its font is there, or why it is not. A covered page is silent (client-spec 5.4). When it comes
    /// back, the engine names all its fonts again.
    private func report(_ font: Font, error: (any Error)? = nil) {
        guard !font.isRule, !font.isReported, font.isLoaded || font.loading == nil,
              let session, session.pageFiles.fonts === self else { return }
        font.isReported = true
        var detail = ["family": font.descriptor.family]
        if let error {
            detail["message"] = error.localizedDescription
        } else {
            detail["postScriptName"] = font.file?.font.postScriptNames.first ?? ""
        }
        session.dispatchCustomEvent(font.nodeID, name: error == nil ? "load" : "error", detail: detail)
    }

    /// Shows nothing in place of a text for a moment, so that it does not appear in another font first.
    private func hideText(of font: Font) {
        let end = ContinuousClock.now + registry.blockDisplayTimeout
        font.hiddenUntil = end
        change([font.family])
        Task { [weak self, weak font] in
            try? await Task.sleep(until: end)
            if let font, font.loading != nil { self?.change([font.family]) }
        }
    }
}

private extension FyreFontFaceDescriptor {
    /// Whether a text that uses one of them would use the other one, too.
    func hasSameName(as other: Self) -> Bool {
        family == other.family && weight == other.weight && style == other.style
    }
}
