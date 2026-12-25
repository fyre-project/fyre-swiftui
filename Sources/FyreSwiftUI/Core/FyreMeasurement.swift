import FyreBridge
import SwiftUI

/// Asks the elements of a page where they are.
///
/// SwiftUI computes the position of a view again at every step of a scroll, for each view that has read its position.
/// So no element reads it while nobody asks.
///
/// SwiftUI does not follow this object. With one view more to follow for each element, a long page would take much longer on macOS 15 and
/// iOS 18. So the views hear of a new question from here.
@MainActor
final class FyreMeasurement {
    /// For a probe that is never merged.
    struct Counts { var walked = 0, heard = 0, bodies = 0, answers = 0, asked = 0 }
    static var counts = Counts()
    var listed: Int { views.allObjects.count }
    var listedRows: Int { rows.allObjects.count }

    /// What each view on the screen has to say.
    struct Question: Equatable {
        /// A view says where it is once for every new number, and after each change until this is `nil`.
        fileprivate(set) var request: Int?
        /// Whether a view hands out its ``TrackedView/proxy``.
        fileprivate(set) var wantsProxy = false
    }

    /// The views in a table on a Mac get it from their ``MeasuredRow`` instead.
    private(set) var question = Question() {
        didSet {
            Self.counts.walked += views.allObjects.count
            views.allObjects.forEach { $0.hear(question) }
        }
    }

    /// Whether the page follows the pointer, and has to know how to find the elements.
    var wantsProxies = false {
        didSet {
            guard wantsProxies != oldValue else { return }
            question.wantsProxy = wantsProxies
            updateRows()
        }
    }

    /// Whether somebody wants to know about every change. Otherwise each view only answers ``measure()``.
    var isContinuous = false {
        didSet { stopIfNobodyAsks() }
    }

    /// The engine waits for one second. A view that SwiftUI does not update, such as one in the background, never answers.
    var patience = Duration.seconds(1)

    private var lastRequest = 0
    /// Without the views in a table on a Mac. After a long scroll, there can be thousands of them, and only a few are on the screen.
    private let views = NSHashTable<TrackedView>.weakObjects()
    /// The rows of tables on a Mac that count as being on the screen.
    private let rows = NSHashTable<MeasuredRow>.weakObjects()
    /// Hears of each of these rows when it has left the screen.
    var onLeave: (MeasuredRow) -> Void = { _ in }
    #if os(macOS)
    private let tables = NSHashTable<FyreTableScroll>.weakObjects()
    #endif
    /// The views that have not answered yet.
    private var missing: Set<ObjectIdentifier> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var timeout: Task<Void, Never>?

    /// Whether all views have answered, and now only report what changes.
    var isFollowing: Bool { isContinuous && waiting.isEmpty }

    /// Returns once every view on the screen has said where it is.
    func measure() async {
        lastRequest += 1
        question.request = lastRequest
        askRows()
        missing = Set(shownViews.map(ObjectIdentifier.init))
        Self.counts.asked += missing.count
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

    /// The views on the screen, while somebody asks. In a table on a Mac, a row that has left it is not asked any more.
    var shownViews: [TrackedView] {
        let shownRows = rows.allObjects.filter { $0.question == question }
        Self.counts.walked += views.allObjects.count + shownRows.reduce(0) { $0 + $1.views.allObjects.count }
        return ([views] + shownRows.map(\.views)).flatMap(\.allObjects)
    }

    /// Finds out which rows of tables are on the screen now. While views still have to answer, nothing changes.
    func updateRows() {
        if waiting.isEmpty { askRows() }
    }

    /// Asks the rows of tables that are on the screen now, and no others.
    private func askRows() {
        #if os(macOS)
        for row in rows.allObjects where !row.isNeeded() {
            rows.remove(row)
            if row.question != Question() { row.question = Question() }
            onLeave(row)
        }
        // A row that comes back says nothing.
        tables.allObjects.flatMap(\.rowsOnScreen).forEach(rows.add)
        for row in rows.allObjects where row.question != question { row.question = question }
        #endif
    }

    /// Something in this row has said that it is on the screen. It says nothing when the row leaves.
    func noteShown(_ row: MeasuredRow) {
        rows.add(row)
    }

    #if os(macOS)
    /// The row of `table` that shows this `<TableRow>`.
    func row(for node: FyreNode, in table: FyreTableScroll) -> MeasuredRow {
        tables.add(table)
        if let row = node.measuredRow { return row }
        let row = MeasuredRow(node: node, question: question)
        node.measuredRow = row
        return row
    }
    #endif

    func add(_ view: TrackedView) {
        list(of: view).add(view)
        // There can be a new question since SwiftUI has built the view.
        view.hear(view.row?.question ?? question)
    }

    func remove(_ view: TrackedView) {
        list(of: view).remove(view)
        missing.remove(ObjectIdentifier(view))
        finishIfComplete()
    }

    /// The list that `view` is in while SwiftUI shows it.
    private func list(of view: TrackedView) -> NSHashTable<TrackedView> { view.row?.views ?? views }

    /// SwiftUI can also show another row with the same view.
    fileprivate func move(_ view: TrackedView, to row: MeasuredRow?) {
        guard view.row !== row else { return }
        let isListed = list(of: view).contains(view)
        list(of: view).remove(view)
        view.row = row
        if isListed { list(of: view).add(view) }
    }

    func receiveAnswer(to request: Int, from view: TrackedView) {
        Self.counts.answers += 1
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
        // The rows hear that, too. And others can have come while views still had to answer.
        updateRows()
    }
}

/// A row of a table on a Mac. SwiftUI keeps the views of rows that have left the screen, and it would take long to ask
/// them all.
@MainActor
final class MeasuredRow {
    /// Whether the app has shown a table. Without one, nobody has to look for rows.
    private(set) static var isInUse = false

    /// As ``FyreMeasurement/question`` while the row is on the screen, and otherwise nothing.
    fileprivate(set) var question: FyreMeasurement.Question {
        didSet { views.allObjects.forEach { $0.hear(question) } }
    }
    /// The views in it that SwiftUI shows, or that AppKit keeps.
    fileprivate let views = NSHashTable<TrackedView>.weakObjects()
    private(set) weak var node: FyreNode?
    /// Whether the table still needs the row, or does not have it yet.
    var isNeeded: () -> Bool = { true }

    fileprivate init(node: FyreNode, question: FyreMeasurement.Question) {
        self.node = node
        self.question = question
        Self.isInUse = true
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
    fileprivate(set) var row: MeasuredRow?
    /// The question that SwiftUI has built the view with, or is about to.
    private var question = FyreMeasurement.Question()
    /// SwiftUI builds the view again when this changes.
    private var builds: Binding<Int>?

    nonisolated init() {}

    fileprivate func note(_ question: FyreMeasurement.Question, builds: Binding<Int>) {
        self.question = question
        self.builds = builds
    }

    fileprivate func hear(_ question: FyreMeasurement.Question) {
        guard question != self.question else { return }
        FyreMeasurement.counts.heard += 1
        self.question = question
        builds?.wrappedValue += 1
    }
}

/// Sits behind a view, and says where that is when the client asks.
struct ViewTracker: View {
    let measurement: FyreMeasurement
    /// The row of a table that the view is in.
    var row: MeasuredRow?
    /// Runs after ``TrackedView/frame`` has changed.
    let onMove: (TrackedView) -> Void
    var onAppear: (TrackedView) -> Void = { _ in }
    var onDisappear: (TrackedView) -> Void = { _ in }

    @State private var view = TrackedView()
    @State private var builds = 0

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
        let _ = builds
        let _ = FyreMeasurement.counts.bodies += 1
        let question = row?.question ?? measurement.question
        let _ = measurement.move(view, to: row)
        let _ = view.note(question, builds: $builds)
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
