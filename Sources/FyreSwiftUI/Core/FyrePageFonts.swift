import Foundation
import FyreBridge

/// The fonts that a page can use: its own, and those of the app. Its own go with it.
///
/// As in a browser, each page has its own names for fonts. The pages of a site only share the files.
@MainActor
final class FyrePageFonts {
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
        var isInBlockPeriod: Bool { file == nil && loading != nil && hiddenUntil.map { ContinuousClock.now < $0 } == true }

        /// What the page says about it. As long as it is on its way, it has no name in Core Text.
        var face: FyreFontRegistry.AliasEntry {
            FyreFontRegistry.AliasEntry(weight: descriptor.weight, style: descriptor.style, postScriptName: "")
        }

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
        var family = Family()
        /// Whether no text shows anything until the files are together.
        var waitsForFamily = false
        /// Whether the page has other fonts by now.
        var isOutdated = false

        /// Whether a text shows nothing, because the one font that it would get is still on its way.
        func hidesText(weight: FyreFontWeight, isItalic: Bool) -> Bool {
            if waitsForFamily { return true }
            guard !missing.isEmpty else { return false }
            let best = FyreFontRegistry.matchCSSAlias(
                in: faces + missing.map(\.face), targetWeight: weight, targetItalic: isItalic
            )
            return missing.contains { $0.face == best && $0.hiddenUntil.map { ContinuousClock.now < $0 } == true }
        }
    }

    /// Files that the registry has put together, so that Core Text finds the bold one of them when a stack is bold.
    private struct Family {
        /// Which ones the page wanted.
        var contents: [URL] = []
        /// Core Text has them for as long as this is here. Without any, each file is alone.
        var files: [FyreFontFile] = []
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
    private var willPrepareFamilies = false

    /// Without a `session`, there are only the fonts of the app.
    init(_ registry: FyreFontRegistry, in session: FyreTabSession? = nil) {
        self.registry = registry
        self.session = session
    }

    // MARK: - What a Text Asks

    /// Finds the font for a name as ``FyreFontRegistry/resolveCustomFont(family:weight:isItalic:)`` does, but first among
    /// those of the page. A text that asks draws again when the answer changes.
    func resolveCustomFont(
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

    /// The fonts that the page has given this name, or else those with this name in their files. `made` is what the registry has
    /// just put together for it.
    private func known(_ name: String, made: Family? = nil) -> Known {
        let known = knownNames[name]
        if let known, !known.isOutdated { return known }
        let given = fonts.values.filter { $0.family == name }.sorted { $0.number < $1.number }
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
        let invisible = FyreFontRegistry.invisibleFonts(
            for: given.filter(\.isInBlockPeriod).map(\.face),
            among: winners.compactMap { font in
                font.file.flatMap { file in font.entry(for: name, among: []).map { (face: $0, file: file) } }
            }
        )
        let contents = files.map(\.content) + invisible.map(\.content)
        // One without files could not be made, for example on a full disk. With another file, the page tries again.
        let family = [known?.family, made].compactMap(\.self).first { $0.contents == contents }
            ?? (contents.count < 2 ? [] : registry.family(contents)).map { Family(contents: contents, files: $0) }
        var new = Known(
            faces: winners.reversed().compactMap { $0.entry(for: name, among: family?.files ?? []) }
                + invisible.compactMap { $0.entry(among: family?.files ?? []) },
            names: Set(matches.flatMap(\.names)).union([name]),
            family: family ?? Family()
        )
        if family == nil {
            registerFamily(files, invisible, named: name)
            // Until that is done, the texts keep what they have, also if they still wait. With only some of the files, one in
            // a bold stack would lose its bold font for a moment.
            if let known {
                (new.faces, new.family, new.waitsForFamily) = (known.faces, known.family, known.waitsForFamily)
            } else {
                new.waitsForFamily = given.contains { $0.descriptor.display == .block }
            }
        }
        new.missing = given.filter { $0.file != nil || $0.loading != nil }.compactMap { font in
            let isThere = new.faces.contains { $0.hasSameFace(as: font.face) }
            return isThere ? nil : (face: font.face, hiddenUntil: font.hiddenUntil)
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

    private func registerFamily(
        _ files: [FyreFontFile], _ invisible: [FyreFontRegistry.InvisibleFont], named name: String
    ) {
        guard unfinishedNames.insert(name).inserted else { return }
        Task { [weak self, registry] in
            let made = Family(
                contents: files.map(\.content) + invisible.map(\.content),
                files: (try? await registry.registerFamily(files, invisible)) ?? []
            )
            guard let self else { return }
            unfinishedNames.remove(name)
            // On a closed page, nothing changes any more.
            guard !fonts.isEmpty else { return }
            knownNames[name]?.isOutdated = true
            _ = known(name, made: made)
            registry.notifyFamiliesChanged([name])
        }
    }

    /// Puts files together before the first text asks for them. In a bold stack, it would show the regular font for a moment.
    private func prepareFamilies() {
        guard !willPrepareFamilies else { return }
        willPrepareFamilies = true
        Task { [weak self] in
            guard let self else { return }
            willPrepareFamilies = false
            let newFonts = fonts.values.filter { $0.file != nil && knownNames[$0.family] == nil }
            for (name, fonts) in Dictionary(grouping: newFonts, by: \.family) where fonts.count > 1 { _ = known(name) }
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
            if isGone { knownNames[name] = nil }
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
        for name in knownNames.keys { knownNames[name]?.family = Family() }
    }

    // MARK: - Loading

    private func load(_ font: Font, _ payload: FyreFontFacePayload, on page: URL) {
        do {
            let payload = try checked(payload, on: page)
            if let (file, isNew) = registry.fileInUse(at: payload.descriptor.sourceURL, on: page, since: start) {
                finish(font, with: .success(file))
                if isNew { return }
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
            prepareFamilies()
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
