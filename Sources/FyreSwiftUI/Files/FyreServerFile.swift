import Foundation
import Observation
import UniformTypeIdentifiers
import FyreBridge

/// What the app does with a file that a server has sent. See ``FyreEngine/onFile``.
public enum FyreFileHandling {
    /// The user sees the file, or chooses a place for it.
    case show
    /// Nobody gets the file, and the user hears nothing of it.
    case refuse
    /// The app gets the file as soon as it is complete. It is deleted when the function returns, so move it to keep it.
    case take(@MainActor (URL) async -> Void)
}

/// A file that a server has sent, on its way to the user (client-spec 9.6).
@MainActor
@Observable
final class FyreServerFile: Identifiable {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    enum State {
        case loading
        /// It is complete, and opens after a tap.
        case waiting
        /// The system shows it, or the dialog in which the user chooses a place for it.
        case open
        /// The connection is lost.
        case brokenOff
        /// The disk is full, for example. Nothing is left of it.
        case notWritten
        /// It is complete, but not where the user wants to have it.
        case notMoved
    }

    let offer: FyreFileOffer
    let name: FyreFileName
    let handling: FyreFileHandling
    /// The page that the user was on when the file came. On another one, nothing opens by itself.
    let pageID: NavigationCoordinator.StackEntry.ID?
    /// The website that it comes from, if that is none of the app's own. Only the answer to a form can come from there.
    let otherSite: String?

    var state = State.loading
    /// The number of bytes that are there.
    var received: UInt64 = 0
    /// Whether the user sees how it goes. Most files are there at once, and need no message.
    var isVisible = false
    /// Where the file is, once its folder is there.
    @ObservationIgnored var place: URL?
    /// Waits until the user has chosen a place.
    @ObservationIgnored var dialog: Task<Void, Never>?
    /// What the disk and the engine do for it, one after the other.
    @ObservationIgnored private var lastStep: Task<Void, Never>?

    nonisolated var id: UInt64 { offer.id }

    init(
        _ offer: FyreFileOffer, handling: FyreFileHandling, pageID: NavigationCoordinator.StackEntry.ID?, otherSite: String?,
        in appLocale: Locale
    ) {
        self.offer = offer
        self.handling = handling
        self.pageID = pageID
        self.otherSite = otherSite
        name = FyreFileName(offer.name, mimeType: offer.mimeType, in: appLocale)
    }

    /// Whether the system shows what is in it. If not, the user chooses a place for it.
    var hasPreview: Bool {
        #if os(macOS)
        // The preview of a Mac cannot save a file, and shows only a symbol for an archive or an unknown type.
        name.canOpen && !offer.isAttachment && name.type.conforms(to: .content)
        #else
        name.canOpen
        #endif
    }

    func perform(_ step: @escaping @MainActor () async -> Void) {
        let last = lastStep
        lastStep = Task {
            await last?.value
            await step()
        }
    }
}
