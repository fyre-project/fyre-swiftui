#if os(macOS)
import AppKit
import SwiftUI

/// The dialog of macOS in which the user saves a file. It opens above the window of this view.
///
/// Neither of SwiftUI's two dialogs fits. `fileExporter` first writes a second copy of the whole file, and `fileMover` only
/// lets the user choose a folder.
struct FyreSaveDialog: NSViewRepresentable {
    /// The file that is there already. When it is `nil`, the dialog closes.
    let file: URL?
    /// Gets the place of the saved file, or `nil` if the user has cancelled.
    let onEnd: (Result<URL?, any Error>) -> Void

    func makeNSView(context: Context) -> Opener { Opener() }

    func updateNSView(_ view: Opener, context: Context) {
        view.onEnd = onEnd
        view.file = file
    }

    static func dismantleNSView(_ view: Opener, coordinator: ()) { view.file = nil }

    final class Opener: NSView {
        var onEnd: (Result<URL?, any Error>) -> Void = { _ in }
        var file: URL? {
            didSet {
                if file != oldValue { update() }
            }
        }
        /// It stays until the file is saved, so that no second one opens meanwhile.
        private var panel: NSSavePanel?

        override func viewDidMoveToWindow() { update() }

        private func update() {
            guard let file, let window else { return close() }
            if panel == nil { open(file, above: window) }
        }

        private func close() {
            let panel = panel
            self.panel = nil
            panel?.cancel(nil)
        }

        private func open(_ file: URL, above window: NSWindow) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = file.lastPathComponent
            panel.isExtensionHidden = false
            self.panel = panel
            panel.beginSheetModal(for: window) { [weak self] answer in
                // Otherwise, nobody waits for the answer any more.
                guard let self, self.panel === panel else { return }
                guard answer == .OK, let place = panel.url else { return onEnd(.success(nil)) }
                Task {
                    do {
                        try await Self.save(file, at: place)
                        self.onEnd(.success(place))
                    } catch {
                        self.onEnd(.failure(error))
                    }
                }
            }
        }

        /// On the same disk, both files share their content. So a large one needs no more room, and is there at once.
        nonisolated static func save(_ file: URL, at place: URL) async throws {
            let files = FileManager.default
            guard files.fileExists(atPath: place.path) else { return try files.copyItem(at: file, to: place) }
            // The user has agreed to replace the old file. It only goes when all of the new one is there.
            let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: place, create: true)
            defer { try? files.removeItem(at: folder) }
            let copy = folder.appending(path: place.lastPathComponent)
            try files.copyItem(at: file, to: copy)
            _ = try files.replaceItemAt(place, withItemAt: copy, options: .usingNewMetadataOnly)
        }
    }
}
#endif
