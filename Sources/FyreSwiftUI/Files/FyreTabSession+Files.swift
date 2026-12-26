import Foundation
import FyreBridge

/// The files that servers send to the tab (client-spec 9.6). The engine writes them to the disk, and the page hears nothing of
/// them.
extension FyreTabSession {
    /// The one that the system shows, or that the user chooses a place for.
    var openFile: FyreServerFile? { serverFiles.first { $0.state == .open } }

    private func has(_ file: FyreServerFile) -> Bool { serverFiles.contains { $0 === file } }

    /// A server has answered with a file. It does not wait for long, so the engine hears at once what to do with it.
    func receiveFile(_ offer: FyreFileOffer) {
        // The engine itself ends the files of a closed tab.
        guard !isInvalidated else { return }
        reportMissingPage(String(.ofClient("This address leads to a file."), in: appLocale), at: offer.url)
        guard offer.hasUserActivation else {
            FyreDiagnostics.emit(
                code: .nav004,
                message: "Refused the file '\(offer.name)', because the user has not tapped.",
                hint: "A script can start one file after each tap.",
                address: offer.url,
                session: self
            )
            return refuse(offer)
        }
        // The server has answered, so an error from before is over.
        if hasRenderedBody { clearNavigationError() }
        let handling = engine.onFile?(offer) ?? .show
        if case .refuse = handling { return refuse(offer) }
        let file = FyreServerFile(
            offer,
            handling: handling,
            entryKey: navigation.activeEntryKey,
            otherSite: engine.isOwnSite(offer.url.absoluteString) ? nil : offer.url.host(),
            in: appLocale
        )
        #if os(tvOS) || os(watchOS)
        if case .show = handling {
            showMessage(String(.ofClient("This device cannot open “\(file.name.text)”."), in: appLocale))
            return refuse(offer)
        }
        #endif
        serverFiles.append(file)
        let host = engine.host
        file.perform { [weak self] in
            let place = await FyreFileFolder.shared.place(for: file.name.text)
            file.place = place
            await host.respondToFile(id: file.id, destination: place)
            if place == nil { self?.fail(file, as: .notWritten) }
        }
        Task { [sleep] in
            await sleep(.seconds(1))
            if file.state == .loading { file.isVisible = true }
        }
    }

    private func refuse(_ offer: FyreFileOffer) {
        let host = engine.host
        Task { await host.respondToFile(id: offer.id, destination: nil) }
    }

    /// How much of a file is there.
    func receiveProgress(_ progress: FyreFileProgress) {
        guard let file = serverFiles.first(where: { $0.id == progress.id }) else { return }
        file.received = progress.received
        switch progress.state {
        case .loading: break
        case .complete: finish(file)
        case .brokenOff: fail(file, as: .brokenOff)
        case .notWritten: fail(file, as: .notWritten)
        }
    }

    private func fail(_ file: FyreServerFile, as state: FyreServerFile.State) {
        file.state = state
        file.isVisible = true
    }

    /// All of a file is there. It gets its mark before anybody gets the file.
    private func finish(_ file: FyreServerFile) {
        file.perform { [weak self] in
            guard let place = file.place, self?.has(file) == true else { return }
            let isMarked = await FyreFileMark.set(on: place, from: file.offer.url)
            // The user can have cancelled it in the meantime.
            guard let self, has(file) else { return }
            guard isMarked else { return fail(file, as: .notWritten) }
            if case .take(let action) = file.handling {
                // From now on it belongs to the app, also if the tab closes.
                serverFiles.removeAll { $0 === file }
                await action(place)
                endWithoutPage()
                return await FyreFileFolder.shared.remove(place)
            }
            let isOnItsPage = isMountedInFyreView && file.entryKey == navigation.activeEntryKey
            // The user has to see first that a file comes from another website.
            if isOnItsPage, openFile == nil, file.otherSite == nil {
                show(file)
            } else {
                file.state = .waiting
                file.isVisible = true
            }
        }
    }

    /// The user wants to see or save a file that is there.
    func open(_ file: FyreServerFile) {
        guard [.waiting, .notMoved].contains(file.state) else { return }
        // On a Mac, the preview of another one can still be there.
        if let openFile { close(openFile) }
        show(file)
    }

    /// ``FyreFilePresenter`` shows the preview. For all others, the user chooses a place.
    private func show(_ file: FyreServerFile) {
        file.state = .open
        file.isVisible = false
        guard !file.hasPreview, let place = file.place else { return }
        file.dialog = Task { [id, dialogs = engine.filePickerCoordinator] in
            do {
                _ = try await dialogs.show(.save(place), in: id)
                close(file)
            } catch {
                fail(file, as: .notMoved)
            }
        }
    }

    /// The user wants the rest of a file after a broken connection.
    func tryAgain(_ file: FyreServerFile) {
        guard file.state == .brokenOff else { return }
        file.state = .loading
        let host = engine.host
        file.perform { await host.retryFile(id: file.id) }
    }

    /// The user is done with a file, or does not want it any more.
    func close(_ file: FyreServerFile) {
        serverFiles.removeAll { $0 === file }
        endWithoutPage()
        file.dialog?.cancel()
        let host = engine.host
        file.perform {
            // The engine deletes what is not complete. A complete file belongs to the client.
            if [.loading, .brokenOff].contains(file.state) { await host.respondToFile(id: file.id, destination: nil) }
            // From the preview, the user can have given the file to another app. So it stays until this app starts again.
            if file.state == .open, file.hasPreview { return }
            if let place = file.place { await FyreFileFolder.shared.remove(place) }
        }
    }

    func closeFiles() {
        for file in serverFiles { close(file) }
    }

    /// A window that a script has opened for a file has nothing else to show.
    private func endWithoutPage() {
        if isScriptClosable, !hasRenderedBody, serverFiles.isEmpty { end() }
    }
}
