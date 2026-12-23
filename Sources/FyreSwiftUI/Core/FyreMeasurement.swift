import FyreBridge
import SwiftUI

/// Asks the elements of a page where they are.
///
/// SwiftUI computes the position of a view again at every step of a scroll, for each view that has read its position.
/// So no element reads it while nobody asks.
@MainActor
@Observable
final class FyreMeasurement {
    /// Each view on the screen says where it is once for every new number, and after each change until this is `nil`.
    private(set) var request: Int?

    /// Whether somebody wants to know about every change. Otherwise each view only answers ``measure()``.
    @ObservationIgnored
    var isContinuous = false {
        didSet { stopIfNobodyAsks() }
    }

    /// The engine waits for one second. A view that SwiftUI does not update, such as one in the background, never answers.
    @ObservationIgnored
    var patience = Duration.seconds(1)

    @ObservationIgnored
    private var lastRequest = 0
    @ObservationIgnored
    private let views = NSHashTable<TrackedView>.weakObjects()
    /// The views that have not answered yet.
    @ObservationIgnored
    private var missing: Set<ObjectIdentifier> = []
    @ObservationIgnored
    private var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored
    private var timeout: Task<Void, Never>?

    /// Whether all views have answered, and now only report what changes.
    var isFollowing: Bool { isContinuous && waiting.isEmpty }

    /// Returns once every view on the screen has said where it is.
    func measure() async {
        lastRequest += 1
        request = lastRequest
        missing = Set(views.allObjects.map(ObjectIdentifier.init))
        if timeout == nil {
            timeout = Task { [weak self, patience] in
                try? await Task.sleep(for: patience)
                if !Task.isCancelled { self?.finish() }
            }
        }
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            finishIfComplete()
        }
    }

    func add(_ view: TrackedView) {
        views.add(view)
    }

    func remove(_ view: TrackedView) {
        views.remove(view)
        missing.remove(ObjectIdentifier(view))
        finishIfComplete()
    }

    func receiveAnswer(to request: Int, from view: TrackedView) {
        guard request == self.request else { return }
        missing.remove(ObjectIdentifier(view))
        finishIfComplete()
    }

    /// Nobody has to wait any longer.
    func finish() {
        timeout?.cancel()
        timeout = nil
        missing = []
        waiting.forEach { $0.resume() }
        waiting = []
        stopIfNobodyAsks()
    }

    private func finishIfComplete() {
        if missing.isEmpty, !waiting.isEmpty { finish() }
    }

    private func stopIfNobodyAsks() {
        if !isContinuous, waiting.isEmpty, request != nil { request = nil }
    }
}

/// Where one view of an element is.
@MainActor
final class TrackedView {
    /// `nil` while nobody asks.
    var frame: FyreRect?
    var isShown = true

    nonisolated init() {}
}

/// Sits behind a view, and says where that is when the client asks.
struct ViewTracker: View {
    let measurement: FyreMeasurement
    /// Runs after ``TrackedView/frame`` has changed.
    let onMove: (TrackedView) -> Void
    var onAppear: (TrackedView) -> Void = { _ in }
    var onDisappear: (TrackedView) -> Void = { _ in }

    @State private var view = TrackedView()

    private struct Answer: Equatable {
        let request: Int
        let frame: CGRect
    }

    /// Fills its space with nothing. VoiceOver would take a clear color for a part of the element.
    private struct Nothing: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    }

    var body: some View {
        let request = measurement.request
        Nothing {}
            .onGeometryChange(for: Answer?.self) { proxy in
                request.map { Answer(request: $0, frame: proxy.frame(in: .global)) }
            } action: { answer in
                guard let answer else {
                    view.frame = nil
                    return
                }
                if let frame = FyreRect(answer.frame) {
                    view.frame = frame
                    onMove(view)
                }
                measurement.receiveAnswer(to: answer.request, from: view)
            }
            .onAppear {
                view.isShown = true
                measurement.add(view)
                onAppear(view)
            }
            .onDisappear {
                view.isShown = false
                onDisappear(view)
                measurement.remove(view)
            }
    }
}

extension FyreRect {
    /// `nil` if a number of `frame` is infinite or not a number.
    fileprivate init?(_ frame: CGRect) {
        guard [frame.origin.x, frame.origin.y, frame.width, frame.height].allSatisfy(\.isFinite) else { return nil }
        self.init(x: frame.origin.x, y: frame.origin.y, width: frame.width, height: frame.height)
    }
}
