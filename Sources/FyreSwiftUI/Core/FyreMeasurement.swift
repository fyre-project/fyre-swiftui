import FyreBridge
import SwiftUI

/// Asks the elements of a page where they are.
///
/// SwiftUI computes the position of a view again at every step of a scroll, for each view that has read its position.
/// So no element reads it while nobody asks.
@MainActor
@Observable
final class FyreMeasurement {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// What each view on the screen has to say. This is one property, because every one of them reads it.
    struct Question: Equatable {
        /// A view says where it is once for every new number, and after each change until this is `nil`.
        fileprivate(set) var request: Int?
        /// Whether a view hands out its ``TrackedView/proxy``.
        fileprivate(set) var wantsProxy = false
    }

    private(set) var question = Question()

    /// Whether the page follows the pointer, and has to know how to find the elements.
    @ObservationIgnored
    var wantsProxies = false {
        didSet { if wantsProxies != oldValue { question.wantsProxy = wantsProxies } }
    }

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
        question.request = lastRequest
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

    /// The views on the screen.
    var shownViews: [TrackedView] { views.allObjects }

    func add(_ view: TrackedView) {
        views.add(view)
    }

    func remove(_ view: TrackedView) {
        views.remove(view)
        missing.remove(ObjectIdentifier(view))
        finishIfComplete()
    }

    func receiveAnswer(to request: Int, from view: TrackedView) {
        guard request == question.request else { return }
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
        if !isContinuous, waiting.isEmpty, question.request != nil { question.request = nil }
    }
}

/// Where one view of an element is.
@MainActor
final class TrackedView {
    /// `nil` while nobody asks.
    var frame: FyreRect?
    /// Knows where the view is, also after a scroll. It costs nothing until somebody asks it.
    var proxy: GeometryProxy? {
        didSet { if oldValue == nil, proxy != nil { element?.pointer.lookAgain() } }
    }
    /// What the view is behind.
    var element: PagePointer.Element? {
        didSet { if proxy != nil, element?.node !== oldValue?.node { element?.pointer.lookAgain() } }
    }
    /// What ``PagePointer`` has parsed for the element.
    var pointerStyle: PagePointer.Style?
    /// When a page slides in, the views below it go once it is there.
    var isShown = true {
        didSet { if !isShown { element?.pointer.lookAgain() } }
    }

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

    /// SwiftUI makes it anywhere, but only the main actor gets it.
    private struct Answer: Equatable, @unchecked Sendable {
        let request: Int?
        let frame: CGRect?
        let proxy: GeometryProxy

        /// No answer is like another one, see ``SwiftUI/View/onEveryGeometryChange(for:of:action:)``.
        static func == (first: Answer, second: Answer) -> Bool { false }
    }

    /// Fills its space with nothing. VoiceOver would take a clear color for a part of the element.
    private struct Nothing: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
    }

    var body: some View {
        let question = measurement.question
        Nothing {}
            .onGeometryChange(for: Answer?.self) { proxy in
                guard question != FyreMeasurement.Question() else { return nil }
                let frame = question.request.map { _ in proxy.frame(in: .global) }
                return Answer(request: question.request, frame: frame, proxy: proxy)
            } action: { answer in
                view.proxy = answer?.proxy
                guard let answer, let request = answer.request, let frame = answer.frame else {
                    view.frame = nil
                    return
                }
                if let frame = FyreRect(frame) {
                    view.frame = frame
                    onMove(view)
                }
                measurement.receiveAnswer(to: request, from: view)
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
