import SwiftUI
import FyreBridge
#if os(iOS) || os(macOS) || os(visionOS)
import QuickLook
#endif
#if os(iOS)
import UIKit
#endif

extension EnvironmentValues {
    /// On a Mac, the preview is a window of its own. The tests turn it off there, so that it disturbs nobody.
    @Entry package var fyreHasPreview = true
}

/// Shows the files that a tab has got from servers: how much of each is there, and the preview.
struct FyreFilePresenter: ViewModifier {
    let session: FyreTabSession
    /// Whether nothing is open above the content.
    let isInFront: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                if isInFront { FyreFileCards(session: session) }
            }
            #if os(iOS) || os(macOS) || os(visionOS)
            .background {
                // The system cannot show a dialog of the page above the preview, so the dialog comes first.
                let isFree = isInFront && session.activeDialog == nil
                FyreFilePreview(session: session, file: isFree ? session.openFile : nil)
            }
            #endif
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
/// The preview of the system. On an iPhone, an iPad and a Vision Pro, the user can also save and share the file there.
private struct FyreFilePreview: View {
    let session: FyreTabSession
    let file: FyreServerFile?

    @Environment(\.fyreHasPreview) private var hasPreview
    @State private var shownFile: URL?

    var body: some View {
        let file = file?.hasPreview == true ? file : nil
        SwiftUI.Color.clear
            .quickLookPreview($shownFile)
            .onEveryChange(of: file?.id, initial: true) { shownFile = hasPreview ? file?.place : nil }
            .onEveryChange(of: shownFile) {
                // The user has closed it. Without a `file`, something else is in front now.
                if shownFile == nil, hasPreview, let file { session.close(file) }
            }
    }
}
#endif

/// The files that the user has to know about, one below the other.
private struct FyreFileCards: View {
    let session: FyreTabSession

    var body: some View {
        let files = session.serverFiles.filter(\.isVisible)
        SwiftUI.VStack(spacing: 8) {
            ForEach(files) { FyreFileCard(file: $0, session: session) }
        }
        .frame(maxWidth: 420)
        .padding(files.isEmpty ? 0 : 16)
        #if os(iOS)
        .modifier(FyreAboveBars(session: session, isNeeded: !files.isEmpty))
        #endif
        .animation(.default, value: files.map(\.id))
    }
}

#if os(iOS)
/// Moves the content up until it covers no tab bar and no toolbar at the bottom of the page.
private struct FyreAboveBars: ViewModifier {
    let session: FyreTabSession
    let isNeeded: Bool

    @State private var lowerEdge: CGFloat = 0
    @State private var barHeight: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, isNeeded ? barHeight : 0)
            .onEveryGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { lowerEdge = $0 }
            .task(every: isNeeded) {
                // Nobody says when a bar comes or goes.
                while isNeeded, !Task.isCancelled {
                    let height = max(0, lowerEdge - (session.window?.lowerEdgeOfPage ?? lowerEdge))
                    if height != barHeight { barHeight = height }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
    }
}

extension UIWindow {
    /// Where the part ends that the page in front can use. Below are its tab bar, its toolbar or a search field. SwiftUI
    /// tells this only to the views inside.
    var lowerEdgeOfPage: CGFloat {
        var front = rootViewController
        while let next = front?.presentedViewController, !next.isBeingDismissed { front = next }
        guard let view = front?.viewIfLoaded else { return bounds.maxY }
        let end = view.convert(view.bounds, to: nil).maxY
        var edges = [end]
        var controllers = [front].compactMap(\.self)
        while let controller = controllers.popLast() {
            controllers += controller.children
            let content = (controller as? UITabBarController)?.selectedViewController
                ?? (controller as? UINavigationController)?.topViewController
            // One that ends further up is only a part of the page.
            guard let view = content?.viewIfLoaded, view.window === self, view.convert(view.bounds, to: nil).maxY >= end else { continue }
            edges.append(view.convert(view.safeAreaLayoutGuide.layoutFrame, to: nil).maxY)
        }
        return edges.min() ?? end
    }
}
#endif

/// The name of a file, how much of it is there, and what the user can do.
private struct FyreFileCard: View {
    let file: FyreServerFile
    let session: FyreTabSession

    var body: some View {
        SwiftUI.HStack(spacing: 12) {
            SwiftUI.VStack(alignment: .leading, spacing: 4) {
                SwiftUI.Text(verbatim: file.name.text).lineLimit(1).truncationMode(.middle)
                if file.state == .loading { progress }
                SwiftUI.Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            action
            SwiftUI.Button(role: .cancel) {
                session.close(file)
            } label: {
                SwiftUI.Label {
                    SwiftUI.Text(verbatim: word(.ofClient("Cancel")))
                } icon: {
                    SwiftUI.Image(systemName: "xmark")
                }
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background {
            // On the whole card, every letter would have a shadow, too.
            SwiftUI.RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial).shadow(radius: 4)
        }
        .onEveryChange(of: file.state, initial: true) {
            // Nobody has to look for a file that has come, or that will not come.
            guard file.state != .loading else { return }
            FyreAccessibilityAnnouncementDispatcher.announce("\(file.name.text), \(message)", politeness: .polite)
        }
    }

    @ViewBuilder
    private var progress: some View {
        if let size = file.offer.size, size > 0 {
            SwiftUI.ProgressView(value: min(1, Double(file.received) / Double(size)))
        } else {
            // Nobody knows how long it takes.
            SwiftUI.ProgressView().progressViewStyle(.linear)
        }
    }

    /// A sheet of the page has the language of the page, and the client speaks that of the app.
    private func word(_ resource: LocalizedStringResource) -> String { String(resource, in: session.appLocale) }

    private var message: String {
        let text = switch file.state {
        case .brokenOff: word(.ofClient("The connection was lost."))
        case .notWritten, .notMoved: word(.ofClient("The file could not be saved. There may not be enough space."))
        case .loading, .waiting, .open: amount
        }
        return [file.otherSite, text].compactMap(\.self).joined(separator: " · ")
    }

    private var amount: String {
        func text(_ bytes: UInt64) -> String {
            Int64(clamping: bytes).formatted(.byteCount(style: .file, spellsOutZero: false).locale(session.appLocale))
        }
        guard file.state == .loading, let size = file.offer.size else { return text(file.received) }
        return word(.ofClient("\(text(file.received)) of \(text(size))"))
    }

    @ViewBuilder
    private var action: some View {
        switch file.state {
        case .waiting, .notMoved:
            SwiftUI.Button(word(.ofClient(file.hasPreview ? "Open" : "Save"))) { session.open(file) }
        case .brokenOff:
            SwiftUI.Button(word(.ofClient("Try Again"))) { session.tryAgain(file) }
        case .loading, .notWritten, .open:
            SwiftUI.EmptyView()
        }
    }
}
