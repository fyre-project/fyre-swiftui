#if os(macOS)
import AppKit
#endif
import FyreBridge
import SwiftUI

extension View {
    /// Makes this the scroll view of an element. If another page begins in it, all of it is new, also its position.
    @ViewBuilder
    func scrollContainer(for node: FyreNode) -> some View {
        let container = modifier(FyreScrollContainer(node: node))
        if node.contentGeneration > 0 { container.id(node.contentGeneration) } else { container }
    }
}

/// Lets a scroll view start exactly where the page wants it with `defaultScrollAnchor(_:for: .initialOffset)`.
///
/// SwiftUI only counts the first layout for that. When the bar of a stack gets its height after it, the view stands up to 106 points past its
/// end, or before it. So while the view is new, the same anchor also counts when its size changes.
///
/// This is not as in stock SwiftUI, on purpose: there, a page with a bar stops 52 points past its end on an iPhone (FB26135579).
private struct StartAnchor: ViewModifier {
    let anchors: FyreScrollAnchors
    let isNew: Bool

    func body(content: Content) -> some View {
        if anchors == FyreScrollAnchors() {
            content
        } else {
            content.defaultScrollAnchor(isNew ? anchors.start ?? anchors.sizeChanges : anchors.sizeChanges, for: .sizeChanges)
        }
    }
}

/// Lets a `<ScrollView>`, `<List>`, `<Table>` or `<Form>` follow the scroll commands of the page and report its position.
private struct FyreScrollContainer: ViewModifier {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreFormScrolls) private var formScrolls
    @Environment(\.fyreRowPosition) private var rowPosition
    @Environment(\.fyreScrollAnchors) private var anchors

    private struct Position: Equatable {
        let metrics: FyreScrollMetrics
        let topInset: Double
        /// Before its first layout, a scroll view has none.
        var hasSize = true

        /// A list at its start also shows what is above its first row, so that row says nothing.
        var isAtStart: Bool { metrics.offsetX <= 0 && metrics.offsetY <= 0 }
    }

    /// Does not update the view, because it changes at every step of a scroll.
    private final class Movement {
        enum Mover { case user, pageOrClient, layout }

        var position: Position?
        var phase = ScrollPhase.idle
        /// Who moves the view, until it comes to rest.
        var mover: Mover? { didSet { lastMover = mover ?? lastMover } }
        private(set) var lastMover: Mover?
        /// The ``FyreNode/viewID`` of the element that the user can scroll here, and the last command before that. If the
        /// user comes back to the element later, it is where the user has left it.
        var viewID: FyreNodeID?
        var lastCommandBefore: UInt64 = 0
        /// Waits until the view has come to rest.
        var rest: Task<Void, Never>?
        #if !os(macOS)
        /// Where the commands led that came one after another, until the view came to rest. `nil` for an element.
        var places: [CGPoint?] = []
        /// Whether the view has moved since the last command.
        var hasMoved = false
        /// The last command, if it is one that SwiftUI can miss.
        var lastCommand: FyreScrollCommand?
        /// The same, until the animation ends that was running when it came, or that it has begun when it was repeated.
        var commandInAnimation: FyreScrollCommand?

        /// Something newer counts now.
        func forgetLastCommand() {
            lastCommand = nil
            commandInAnimation = nil
        }
        #endif
        /// The last command, if all of its scrolls were over before the view had a size.
        var commandWithoutSize: FyreScrollCommand?
        /// Whether a finger has been on the view since it came, or something else than the layout has moved it.
        var hasLeftStart = false
        #if os(macOS)
        var isInWindow = false
        /// Where the view was when it left the window, until it is back and has come to rest, or somebody scrolls it.
        var placeInWindow: Position?
        #endif
    }

    /// What `<ScrollView scrollPosition="row-20" scrollPositionAnchor="top">` asks for.
    private struct AttributeTarget: Equatable {
        let row: String
        let anchor: UnitPoint?

        @MainActor
        init?(of node: FyreNode, session: FyreTabSession?) {
            guard node.tagName == "ScrollView", let row = node.attributeValue(for: "scrollPosition"), !row.isEmpty else { return nil }
            self.row = row
            anchor = node.words(for: "scrollPositionAnchor", UnitPointParseStrategy(), session: session)
        }
    }

    /// What the page has asked for with `scrollPosition(id:)`. Another element counts as another page.
    private struct RowRequest: Equatable {
        let nodeID: FyreNodeID
        let row: String?
    }

    /// What the page and the scroll view have told each other about rows. Does not update the view.
    private final class RowExchange {
        var request: RowRequest?
        /// Where the attribute of the page has scrolled to. SwiftUI replaces it when the user scrolls.
        var requestedPosition: ScrollPosition?
        /// The row that the page knows of.
        var row: String?
        /// What the page has heard since the user began to scroll. If it writes that into its attribute, it only answers.
        var toldRows: Set<String> = []
        /// Whether the attribute of the page has scrolled last, and not the user or a command.
        var isPlaceOfPage = true
    }

    /// Whether the bar around the view can still get another height, because the view has just come.
    @State private var isNew = true
    @State private var position = ScrollPosition()
    @State private var rowExchange = RowExchange()
    @State private var movement = Movement()
    @State private var lastCommandID: UInt64 = 0
    /// Repeats the last scroll. The next command stops it.
    @State private var repetition: Task<Void, Never>?
    /// Scrolls to the exact place after an animation. A lazy stack only guesses how high the rows on the way are.
    @State private var correction: (() -> Void)?
    #if os(macOS)
    @State private var tableScroll = FyreTableScroll()
    #endif

    /// The session, unless the page is frozen.
    private var liveSession: FyreTabSession? {
        isFrozenSnapshot || fyreContext.isFrozenSnapshot ? nil : session ?? fyreContext.session
    }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                // It is for this scroll view, and not for others inside.
                .environment(\.fyreRowPosition, nil)
                .modifier(StartAnchor(anchors: anchors, isNew: isNew))
                .scrollPosition($position, anchor: rowPosition?.anchor)
                .onEveryChange(of: position) { reportRow() }
                .onEveryScrollGeometryChange(for: Position.self) {
                    Position(
                        metrics: FyreScrollMetrics($0), topInset: $0.contentInsets.top,
                        hasSize: $0.containerSize.width > 0 && $0.containerSize.height > 0
                    )
                } action: { last, position in
                    #if os(macOS)
                    guard !returnToPlace(from: position) else { return }
                    #endif
                    report(position)
                    goToStart(from: last.metrics, to: position.metrics)
                    #if !os(macOS)
                    repeatMissedCommand(from: last, to: position, with: proxy)
                    #endif
                    if position.hasSize, let command = movement.commandWithoutSize {
                        movement.commandWithoutSize = nil
                        scrollByPage()
                        scrollToElement(of: command, with: proxy)
                    }
                }
                .onReturn(to: node, isFrozen: liveSession == nil) {
                    movement.phase = .idle
                    movement.position.map(report)
                }
                .onScrollPhaseChange { oldPhase, newPhase in
                    movement.phase = newPhase
                    if ![.idle, .animating].contains(newPhase) { leaveStart() }
                    movement.rest?.cancel()
                    if newPhase == .idle {
                        rowExchange.toldRows.formIntersection([rowExchange.row].compactMap(\.self))
                        waitForRest(.zero)
                    }
                    guard newPhase != .animating else { return }
                    #if !os(macOS)
                    // SwiftUI misses what comes before the end of an animation, also in an app without pages.
                    let missed = newPhase == .idle ? movement.commandInAnimation : nil
                    movement.commandInAnimation = nil
                    if let missed {
                        if isWhereEarlierCommandLed {
                            repeatCommand(missed, with: proxy)
                        } else {
                            // On version 26, the last step comes after the end.
                            movement.lastCommand = missed
                            movement.hasMoved = false
                        }
                    }
                    #endif
                    if oldPhase == .animating, newPhase == .idle, let correction {
                        scrollByPage()
                        correction()
                    }
                    correction = nil
                }
                .onAppear {
                    Task {
                        // The bar has its place with one of the next frames.
                        try? await Task.sleep(for: .milliseconds(100))
                        isNew = false
                    }
                    if movement.viewID != node.viewID { scrollToAttributeTarget(with: proxy) }
                    scrollToRequestedRow()
                    carryOutCommands(with: proxy, hasJustAppeared: true)
                    #if os(macOS)
                    makeRoomForScrollBar()
                    #endif
                }
                .onEveryChange(of: AttributeTarget(of: node, session: session ?? fyreContext.session)) { scrollToAttributeTarget(with: proxy) }
                .onEveryChange(of: rowRequest) { scrollToRequestedRow() }
                .onEveryChange(of: liveSession?.scrollCommandRevision) { carryOutCommands(with: proxy) }
                #if os(macOS)
                .background {
                    if canLosePlace {
                        FyreWindowWitness { [movement] isInWindow in
                            if movement.isInWindow, !isInWindow { movement.placeInWindow = movement.position }
                            movement.isInWindow = isInWindow
                        }
                    }
                }
                .environment(\.fyreTableScroll, tableScroll)
                .onEveryChange(of: tableScroll.metrics) { _, metrics in
                    metrics.map { report(Position(metrics: $0, topInset: tableScroll.topInset)) }
                    // Rows can come back without moving, for example when the table grows.
                    if let measurement = liveSession?.measurement, measurement.isFollowing || measurement.wantsProxies {
                        measurement.updateRows()
                    }
                }
                #endif
        }
    }

    #if os(macOS)
    /// SwiftUI first lays out a page that is longer than its scroll view as if it had no scroll bar. If the bar is always there, as with a mouse, the
    /// page gets narrower with the next layout. That can come one frame later, and then the user sees the page move to the side. So this does not wait.
    private func makeRoomForScrollBar() {
        guard NSScroller.preferredScrollerStyle == .legacy, node.outermostScrollContainer == nil else { return }
        _ = liveSession?.layOut()
    }
    #endif

    private func report(_ position: Position) {
        let last = movement.position
        if position != last { node.firstRow = nil }
        movement.position = position
        node.topInset = position.topInset
        guard let liveSession, liveSession.store.node(for: node.id) === node else { return }
        // For a form that does not scroll, SwiftUI reports the position of a scroll view inside it.
        if node.tagName == "Form", !formScrolls, node.shownChildren.contains(where: { !$0.outermostScrollContainers.isEmpty }) {
            return
        }
        let isFromUser = isMovedByUser(from: last, to: position)
        // At first, the layout can look like a user.
        if isFromUser, !isNew { movement.hasLeftStart = true }
        liveSession.geometry.updateScroll(node.id, metrics: position.metrics, isFromUser: isFromUser)
        if let row = node.firstRow {
            liveSession.geometry.updateFirstRow(of: node.id, to: row.id)
        } else if movement.phase == .idle {
            waitForRest(.milliseconds(100))
        }
        liveSession.notifyLayoutUpdated()
    }

    /// Whether the user has scrolled from `last` to `position`, and not the page, the client or a new layout.
    private func isMovedByUser(from last: Position?, to position: Position) -> Bool {
        guard var old = last?.metrics else { return false }
        if (old.offsetX, old.offsetY) == (position.metrics.offsetX, position.metrics.offsetY) {
            if movement.mover == nil, movesNext(from: old, to: position.metrics) { movement.mover = .layout }
            return false
        }
        switch movement.phase {
        case .tracking, .interacting, .decelerating:
            return true
        case .animating:
            return false
        default:
            // SwiftUI names no phase for a list and for a tap on the status bar. There, the first step says who it is.
            if hasUserJustScrolled {
                movement.mover = .user
            } else if movement.mover == nil, let last = movement.lastMover, old.isNear(position.metrics) {
                // AppKit ends the animation of a key with steps of half a point, and the last one only comes when the view is at rest.
                return last == .user
            } else if movement.mover == nil, old.isScrolled(toX: old.offsetX, y: old.offsetY) {
                // Nothing else moves a view of the same size, unless a new layout has left it behind the end of its content.
                old.offsetX = position.metrics.offsetX
                old.offsetY = position.metrics.offsetY
                if old == position.metrics { movement.mover = .user }
            }
            return movement.mover == .user
        }
    }

    /// On a Mac, the size of a list does not show this. The list learns on the way how high its rows are, and so gets longer or shorter in
    /// the same step. When the page changes a row, AppKit does both, too.
    private var hasUserJustScrolled: Bool {
        #if os(macOS)
        liveSession?.keyboard.lastScroll.map { $0.duration(to: .now) < .milliseconds(500) } ?? false
        #else
        false
        #endif
    }

    /// Whether the layout moves the view next, which has another size now, but is still at the same place: when the window grows, or when
    /// rows come or go above the screen. A lazy stack can go back and forth then, while it guesses how long its content is.
    private func movesNext(from old: FyreScrollMetrics, to new: FyreScrollMetrics) -> Bool {
        if !node.hasRows { return old != new }
        // A list also gets longer while the user scrolls.
        #if os(macOS)
        return (old.viewportWidth, old.viewportHeight) != (new.viewportWidth, new.viewportHeight)
        #else
        return false
        #endif
    }

    /// Who moves the view from now on. What the user has done before `time` does not count any more.
    private func setMover(_ mover: Movement.Mover?, since time: ContinuousClock.Instant = .now) {
        movement.mover = mover
        #if os(macOS)
        if let keyboard = liveSession?.keyboard, let last = keyboard.lastScroll, last < time { keyboard.lastScroll = nil }
        #endif
    }

    /// The page or the client is going to scroll.
    private func scrollByPage() {
        isNew = false
        leaveStart()
        expectOwnScroll()
    }

    /// The view is where the user or the page wants it from now on.
    private func leaveStart() {
        movement.hasLeftStart = true
        #if os(macOS)
        movement.placeInWindow = nil
        #endif
    }

    /// The next step is not one of the user.
    private func expectOwnScroll() {
        setMover(.pageOrClient)
        waitForRest(.milliseconds(100))
    }

    /// SwiftUI goes back to what `position` has asked for whenever the content or the view gets another size. So a scroll with a
    /// `ScrollViewProxy` has to take that away.
    private func clearPosition() {
        position = rowExchange.request == nil ? ScrollPosition() : ScrollPosition(idType: FyreRenderID.self)
    }

    /// On version 26, SwiftUI forgets `defaultScrollAnchor(_:for: .initialOffset)` as soon as somebody listens to the position, in whatever way. When
    /// the bar of an iPad gets its height, it even goes back to the place from before that, and ``StartAnchor`` does not help. So the view goes to
    /// its start by itself, and that is before the next frame.
    ///
    /// If nobody listens, a view in SwiftUI also goes to the end of content that gets longer, such as a chat with a new message, until a finger or a
    /// script scrolls it. So this does the same.
    private func goToStart(from last: FyreScrollMetrics, to metrics: FyreScrollMetrics) {
        let hasNewContent = (last.contentWidth, last.contentHeight) != (metrics.contentWidth, metrics.contentHeight)
        guard isNew || hasNewContent, !movement.hasLeftStart, scrollsToPositions, let start = anchors.start else { return }
        let x = start.x * max(0, metrics.contentWidth - metrics.viewportWidth)
        let y = start.y * max(0, metrics.contentHeight - metrics.viewportHeight)
        guard !metrics.isScrolled(toX: x, y: y) else { return }
        expectOwnScroll()
        position.scrollTo(x: x, y: y)
    }

    #if os(macOS)
    // MARK: - The way back on macOS 26

    private var canLosePlace: Bool {
        if #available(macOS 27, *) { false } else { scrollsToPositions }
    }

    /// When a page leaves the window, macOS 26 makes its scroll view tiny. A lazy stack then guesses anew how high its rows are, and when the page is
    /// back, SwiftUI goes to the start of the next row if that is near. A view that scrolls to the side even goes to its start. SwiftUI does that in
    /// an app without pages, too. So the view returns to where it was, and that is before the next frame. This says whether it does.
    private func returnToPlace(from now: Position) -> Bool {
        // With an anchor, the view can have a reason to be somewhere else.
        guard let place = movement.placeInWindow?.metrics, movement.phase == .idle, anchors.sizeChanges == nil,
              anchors.start == nil || movement.hasLeftStart else { return false }
        let (x, y) = (place.offsetX, place.offsetY), metrics = now.metrics
        guard x <= max(0, metrics.contentWidth - metrics.viewportWidth), y <= max(0, metrics.contentHeight - metrics.viewportHeight),
              !metrics.isScrolled(toX: x, y: y) else { return false }
        expectOwnScroll()
        position.scrollTo(x: x, y: y)
        return true
    }
    #endif

    // MARK: - The first row

    /// Tells the engine which row is the first one on the screen, once nothing has moved for a while. Not before, because
    /// everything on the screen has to say where it is.
    private func waitForRest(_ duration: Duration) {
        movement.rest?.cancel()
        guard let session = liveSession else { return }
        let start = ContinuousClock.now
        movement.rest = Task {
            await session.sleep(duration)
            guard !Task.isCancelled else { return }
            // The user can have gone on by now, and the view has not said yet that it has moved.
            setMover(nil, since: start)
            #if os(macOS)
            if movement.isInWindow { movement.placeInWindow = nil }
            #else
            if movement.hasMoved, movement.phase == .idle { movement.places = [] }
            #endif
            guard node.hasRows, node.firstRow == nil, movement.position?.isAtStart == false,
                  session.store.node(for: node.id) === node else { return }
            await session.measure()
            guard !Task.isCancelled, session.store.node(for: node.id) === node else { return }
            node.firstRow = node.firstRowOnScreen
            session.geometry.updateFirstRow(of: node.id, to: node.firstRow?.id)
            session.notifyLayoutUpdated()
        }
    }

    // MARK: - The scrollPosition attribute

    private func scrollToAttributeTarget(with proxy: ScrollViewProxy) {
        guard let target = AttributeTarget(of: node, session: session ?? fyreContext.session) else { return }
        #if !os(macOS)
        movement.forgetLastCommand()
        #endif
        scrollByPage()
        clearPosition()
        if let row = node.descendant(withID: target.row) {
            proxy.scrollTo(row, anchor: target.anchor)
        } else {
            // An id that the style of an element sets.
            proxy.scrollTo(target.row, anchor: target.anchor)
        }
    }

    // MARK: - The row of scrollPosition(id:)

    /// `nil` without a `scrollPosition(id:)`, and while nobody can use the page.
    private var rowRequest: RowRequest? {
        liveSession == nil ? nil : rowPosition.map { RowRequest(nodeID: node.id, row: $0.row) }
    }

    private func scrollToRequestedRow() {
        guard let rowPosition, let request = rowRequest else { return }
        let last = rowExchange.request
        rowExchange.request = request
        if last == nil {
            // Now SwiftUI says which row is there. This is the id that every row has in its `ForEach`.
            position = ScrollPosition(idType: FyreRenderID.self)
        } else if last?.nodeID != request.nodeID, !rowExchange.isPlaceOfPage {
            // The user has come back to the page, which stays where it was.
            if let row = rowExchange.row, row != request.row { rowPosition.tell(row) }
            return
        }
        guard let row = request.row, !row.isEmpty, row != last?.row, !rowExchange.toldRows.contains(row) else { return }
        rowExchange.row = row
        rowExchange.toldRows = []
        rowExchange.isPlaceOfPage = true
        repetition?.cancel()
        correction = nil
        movement.commandWithoutSize = nil
        #if !os(macOS)
        movement.forgetLastCommand()
        #endif
        scrollByPage()
        if let target = node.descendant(withID: row) {
            position.scrollTo(id: target.baseRenderID, anchor: rowPosition.anchor)
        } else {
            // An id that the style of an element sets.
            position.scrollTo(id: row, anchor: rowPosition.anchor)
        }
        rowExchange.requestedPosition = position
    }

    /// Tells the page which row the user has scrolled to.
    private func reportRow() {
        guard liveSession != nil, let rowPosition, position != rowExchange.requestedPosition,
              case .element(_, let row, _) = position.viewID(type: FyreRenderID.self), row != rowExchange.row
        else { return }
        rowExchange.row = row
        rowExchange.toldRows.insert(row)
        rowExchange.isPlaceOfPage = false
        rowPosition.tell(row)
    }

    // MARK: - Commands

    private func carryOutCommands(with proxy: ScrollViewProxy, hasJustAppeared: Bool = false) {
        guard let liveSession else { return }
        if movement.viewID != node.viewID {
            movement.viewID = node.viewID
            movement.lastCommandBefore = liveSession.lastScrollCommandID
        }
        // A command that an outer container passes on can come after a newer one. Then the newer one counts.
        for command in liveSession.takeScrollCommands(for: node) where command.id > lastCommandID {
            lastCommandID = command.id
            if command.isForNewViews, command.id > movement.lastCommandBefore {
                // One inside this view can still be new.
                container(insideFor: command, in: liveSession).map { liveSession.pass(command, to: $0) }
                continue
            }
            scrollByPage()
            rowExchange.row = nil
            rowExchange.toldRows = []
            rowExchange.isPlaceOfPage = false
            repetition?.cancel()
            correction = nil
            movement.commandWithoutSize = nil
            #if !os(macOS)
            // A page can send the same command again and again, and nothing moves.
            movement.places = movement.places.suffix(20) + [command.place]
            movement.hasMoved = false
            movement.forgetLastCommand()
            #endif
            let animation: Animation? = command.animated ? .default : nil
            switch command.target {
            case let .offset(_, x, y):
                if y <= 0, !scrollsToPositions, let first = node.firstOfRows {
                    // With its first row at the bottom, a list is at its very start, where the header is, too. Only a row that is higher than
                    // the screen would then show its end.
                    scroll(to: first, anchor: .bottom, animation: animation, with: proxy) {
                        guard movement.position?.isAtStart != true else { return }
                        scroll(to: first, anchor: .top, animation: animation, with: proxy) {}
                    }
                    continue
                }
                withAnimation(animation) { position.scrollTo(x: x, y: y) }
                #if !os(macOS)
                movement.lastCommand = command
                if movement.phase == .animating { movement.commandInAnimation = command }
                #endif
                if animation == nil {
                    // After a scroll to the place where it already is, SwiftUI can miss the next command. And on macOS 26, a view that
                    // has just appeared does not know yet what covers its top. The user cannot have moved that one.
                    let canBeAnywhere = if #available(macOS 27, *) { false } else { hasJustAppeared }
                    scrollAgain(fromAnywhere: canBeAnywhere) {
                        if !$0.isScrolled(toX: x, y: y) { position.scrollTo(x: x, y: y) }
                    }
                }
            case .node:
                #if !os(macOS)
                if command.animated { movement.lastCommand = command }
                #endif
                scrollToElement(of: command, with: proxy)
            }
        }
    }

    #if !os(macOS)
    /// After a scroll to the place where it already is, SwiftUI can miss the next command. ``scrollAgain(fromAnywhere:_:)`` is such a scroll if
    /// SwiftUI has already carried out a command, but not said so yet. Then the view stands where that one led, and not the last one.
    private func repeatMissedCommand(from last: Position, to position: Position, with proxy: ScrollViewProxy) {
        let (old, new) = (last.metrics, position.metrics)
        // Only the first step can still belong to an earlier command.
        guard !movement.hasMoved, (old.offsetX, old.offsetY) != (new.offsetX, new.offsetY) else { return }
        movement.hasMoved = true
        guard movement.phase == .idle, let command = movement.lastCommand, isWhereEarlierCommandLed else { return }
        // While SwiftUI still carries out the earlier one, an animation can end where it has begun.
        if command.animated, command.place != nil { movement.commandInAnimation = command }
        repeatCommand(command, with: proxy)
    }

    /// Otherwise, somebody else has moved the view, such as VoiceOver in the middle of an animation.
    private var isWhereEarlierCommandLed: Bool {
        guard let metrics = movement.position?.metrics else { return false }
        return movement.places.dropLast().contains { place in
            // Nobody knows where an element was.
            place.map { metrics.isScrolled(toX: $0.x, y: $0.y) } ?? (movement.mover != .user)
        }
    }

    private func repeatCommand(_ command: FyreScrollCommand, with proxy: ScrollViewProxy) {
        guard let place = command.place else {
            scrollByPage()
            return scrollToElement(of: command, with: proxy)
        }
        guard movement.position?.metrics.isScrolled(toX: place.x, y: place.y) == false else { return }
        scrollByPage()
        withAnimation(command.animated ? .default : nil) { position.scrollTo(point: place) }
    }
    #endif

    private func scrollToElement(of command: FyreScrollCommand, with proxy: ScrollViewProxy) {
        guard case let .node(nodeID, anchor) = command.target, let liveSession, let target = liveSession.store.node(for: nodeID) else { return }
        clearPosition()
        // The view of a container inside this one may only exist after this one has scrolled to it.
        let inner = container(insideFor: command, in: liveSession)
        scroll(to: inner ?? target, anchor: UnitPoint(anchor), animation: command.animated ? .default : nil, with: proxy) {
            // Before the first layout, SwiftUI does not know where anything is. Then this has to come once more.
            if command.id == lastCommandID, movement.position?.hasSize == false { movement.commandWithoutSize = command }
            inner.map { liveSession.pass(command, to: $0) }
        }
    }

    /// SwiftUI scrolls a list only to its rows. On a Mac, that does not go for a form.
    private var scrollsToPositions: Bool {
        #if os(macOS)
        !["List", "Table"].contains(node.tagName)
        #else
        !node.hasRows
        #endif
    }

    /// The next container on the way to the element of a command.
    private func container(insideFor command: FyreScrollCommand, in session: FyreTabSession) -> FyreNode? {
        guard case .node(let nodeID, _) = command.target, let target = session.store.node(for: nodeID) else { return nil }
        return target.path(in: node).dropLast().first(where: \.isScrollContainer)
    }

    /// On macOS 27.0, a new lazy stack goes back to its start when it has built its first rows. So this scrolls again, but
    /// normally only from there, and not while the user scrolls.
    private func scrollAgain(fromAnywhere: Bool = false, _ scroll: @escaping (FyreScrollMetrics) -> Void) {
        repetition = Task {
            for _ in 0..<2 {
                await Task.yield()
                guard !Task.isCancelled else { return }
                if movement.phase == .idle, let last = movement.position, fromAnywhere || last.isAtStart { scroll(last.metrics) }
            }
        }
    }

    /// Another row of the same stack, at this part of the way to the element of a command. `nil` if SwiftUI has built the row of the element.
    private func detour(to path: [FyreNode], part: Int) -> FyreNode? {
        guard !node.hasRows, movement.position?.hasSize != false,
              let missing = path.first(where: { NodeContent.isMeasured($0) && !$0.lastReportedIsRendered }) else { return nil }
        var stack = missing.parent
        while let next = stack, next !== node, !NodeContent.isMeasured(next) { stack = next.parent }
        // A group or a section has no view of its own, so its rows are those of the stack.
        func rows(of node: FyreNode) -> [FyreNode] {
            node.renderableNonTemplateChildren().flatMap { NodeContent.isMeasured($0) ? [$0] : rows(of: $0) }
        }
        let all = stack.map(rows) ?? []
        guard let index = all.firstIndex(where: { $0 === missing }), index > 0 else { return nil }
        return all[index / part]
    }

    private func scroll(
        to target: FyreNode,
        anchor: UnitPoint?,
        animation: Animation?,
        with proxy: ScrollViewProxy,
        completion: @escaping () -> Void
    ) {
        let path = target.path(in: node) + ([.top, nil].contains(anchor) ? target.pathToFirstRow : [])
        var animation = animation
        #if os(macOS)
        // A list on a Mac guesses the height of rows that it has not built, and an animation then ends somewhere else.
        if node.tagName == "List", !target.lastReportedIsRendered { animation = nil }
        #endif
        let commandID = lastCommandID
        func scroll(completion: @escaping () -> Void = {}) {
            withAnimation(animation, completionCriteria: .logicallyComplete) {
                // First to the row, because SwiftUI ignores an element that it has not built yet.
                for element in path {
                    proxy.scrollTo(element, anchor: anchor)
                }
            } completion: {
                completion()
            }
        }
        /// Once the row has been built, its height and what is inside it are known. All of this happens in one go. A scroll that
        /// comes any later would undo what the user has scrolled in the meantime.
        func scroll(times: Int, completion: @escaping () -> Void) {
            scroll {
                if times > 1, commandID == lastCommandID { scroll(times: times - 1, completion: completion) } else { completion() }
            }
        }
        /// For some heights of its rows, a lazy stack stops before the last ones and never builds them, also in stock SwiftUI. It is then at the
        /// end of what it has guessed as its length. It guesses anew when it has built other rows, so this goes to one of them first. The next
        /// guess can be a bad one, too, but hardly several of them.
        func scrollUntilThere(times: Int, detours: Int = 0, completion: @escaping () -> Void = {}) {
            scroll(times: times) {
                guard commandID == lastCommandID, detours < 4, let row = detour(to: path, part: detours + 2) else { return completion() }
                animation = nil
                withAnimation(nil, completionCriteria: .logicallyComplete) {
                    proxy.scrollTo(row, anchor: anchor)
                } completion: {
                    scrollUntilThere(times: 3, detours: detours + 1, completion: completion)
                }
            }
        }
        #if os(macOS)
        if ["List", "Table"].contains(node.tagName) {
            // They only build the row with their next layout, and SwiftUI does not wait for that.
            Task {
                for _ in 0..<3 where commandID == lastCommandID {
                    scroll()
                    if liveSession?.layOut() != true { await Task.yield() }
                }
                completion()
            }
            return
        }
        #endif
        // The row of a lazy stack needs its id before the first scroll.
        withAnimation(nil, completionCriteria: .logicallyComplete) {
            for element in path { element.isScrollTarget = true }
        } completion: {
            guard commandID == lastCommandID else { return completion() }
            if animation == nil {
                scrollUntilThere(times: 3, completion: completion)
                scrollAgain { _ in scroll() }
            } else {
                scroll(completion: completion)
                correction = { scrollUntilThere(times: 1) }
            }
        }
    }
}

/// Belongs to an invisible view behind a row of a `<Form>`, or behind a row of a lazy stack that a command goes to.
///
/// On a Mac, SwiftUI finds the row of a form only by this. And if a lazy stack is already at a row, SwiftUI keeps another scroll
/// to the row until the user scrolls, and undoes that. It does not do so for something inside the row. In a lazy stack, only
/// the target has this view, because one behind each row makes scrolling up to 9 % slower.
struct FyreRowID: Hashable {
    let viewID: FyreNodeID

    @MainActor
    static func place(of row: FyreNode) -> some View { Color.clear.id(FyreRowID(viewID: row.viewID)) }
}

@MainActor
extension ScrollViewProxy {
    /// Scrolls to `node` by each id that its view can have. SwiftUI ignores the others.
    func scrollTo(_ node: FyreNode, anchor: UnitPoint?) {
        #if !os(tvOS) && !os(watchOS)
        if node.tagName == "TableRow" {
            scrollTo(Table.rowID(for: node), anchor: anchor)
            return
        }
        #endif
        scrollTo(node.baseRenderID, anchor: anchor)
        if let id = node.explicitID, !id.isEmpty {
            scrollTo(id, anchor: anchor)
        }
        scrollTo(FyreRowID(viewID: node.viewID), anchor: anchor)
    }
}

extension FyreNode {
    var isScrollContainer: Bool {
        kind == .element && ["ScrollView", "List", "Table", "Form"].contains(tagName)
    }

    /// Whether this container shows rows. SwiftUI cannot scroll all of these to a position.
    var hasRows: Bool { tagName != "ScrollView" }

    /// The outermost element around this one that can scroll.
    var outermostScrollContainer: FyreNode? {
        var container: FyreNode?
        var ancestor = parent
        while let node = ancestor {
            if node.isScrollContainer { container = node }
            ancestor = node.parent
        }
        return container
    }

    /// This element if it can scroll, or else the first ones inside it that can.
    var outermostScrollContainers: [FyreNode] {
        var containers: [FyreNode] = []
        var stack = [self]
        while let node = stack.popLast() {
            if node.isScrollContainer {
                containers.append(node)
            } else {
                stack.append(contentsOf: node.shownChildren.reversed())
            }
        }
        return containers
    }

    /// What this list, table or form begins with.
    fileprivate var firstOfRows: FyreNode? {
        #if !os(tvOS) && !os(watchOS)
        if tagName == "Table" { return Table.resolveRowNodes(in: self).first }
        #endif
        return renderableNonTemplateChildren().first
    }

    /// From a section or a group to its header or else its first row. On a Mac, SwiftUI finds a section in a form only by these.
    fileprivate var pathToFirstRow: [FyreNode] {
        var path: [FyreNode] = []
        var node = self
        while node.tagName == "Section" || node.isGroup,
              let first = node.childNodes(in: "header").first(where: \.isRenderableInContainer) ?? node.renderableNonTemplateChildren().first {
            path.append(first)
            node = first
        }
        return path
    }

    /// The first row of this list, table or form that no bar covers. Headers do not count, because they can stay on
    /// screen while their rows scroll.
    ///
    /// While the rows move, nobody asks where they are. Then it is about the first one that SwiftUI has built.
    var firstRowOnScreen: FyreNode? {
        let top = lastReportedFrame.map { $0.y + topInset }
        func isOnScreen(_ node: FyreNode) -> Bool {
            // The row of a table has no view of its own.
            guard NodeContent.isMeasured(node) else { return node.children.contains(where: isOnScreen) }
            guard node.lastReportedIsRendered else { return false }
            guard let top, let frame = node.lastReportedFrame else { return true }
            return frame.y + frame.height > top + 1
        }
        var stack = Array(children.reversed())
        while let node = stack.popLast() {
            let isRow = node.tagName == "TableRow" || NodeContent.isMeasured(node)
            // Most rows of a long list end here.
            if isRow, !isOnScreen(node) { continue }
            if node.templateName == "header" || node.templateName == "footer" { continue }
            if isRow { return node }
            stack.append(contentsOf: node.children.reversed())
        }
        return nil
    }

    /// The first element inside this one with this `id` attribute.
    func descendant(withID id: String) -> FyreNode? {
        var nodes = Array(children.reversed())
        while let node = nodes.popLast() {
            if node.explicitID == id { return node }
            nodes += node.children.reversed()
        }
        return nil
    }

    /// The elements from `ancestor` down to this one, without `ancestor`.
    func path(in ancestor: FyreNode) -> [FyreNode] {
        var path: [FyreNode] = []
        var next: FyreNode? = self
        while let node = next, node !== ancestor {
            path.append(node)
            next = node.parent
        }
        return path.reversed()
    }
}

#if !os(macOS)
private extension FyreScrollCommand {
    /// Where it leads. `nil` for an element.
    var place: CGPoint? {
        guard case let .offset(_, x, y) = target else { return nil }
        return CGPoint(x: x, y: y)
    }
}
#endif

private extension FyreScrollMetrics {
    /// Whether this is the place where a scroll to this position ends. Nothing scrolls beyond the end.
    func isScrolled(toX x: Double, y: Double) -> Bool {
        abs(offsetX - max(min(x, contentWidth - viewportWidth), 0)) < 1
            && abs(offsetY - max(min(y, contentHeight - viewportHeight), 0)) < 1
    }

    /// Whether both places are at most one point apart.
    func isNear(_ other: FyreScrollMetrics) -> Bool {
        abs(offsetX - other.offsetX) <= 1 && abs(offsetY - other.offsetY) <= 1
    }

    init(_ geometry: ScrollGeometry) {
        func finite(_ value: CGFloat) -> Double {
            value.isFinite ? Double(value) : 0
        }
        // SwiftUI measures from the edge of the view, but a scroll to a position ends below the bar that covers the edge.
        let insets = geometry.contentInsets
        self.init(
            offsetX: finite(geometry.contentOffset.x + insets.leading),
            offsetY: finite(geometry.contentOffset.y + insets.top),
            contentWidth: finite(geometry.contentSize.width),
            contentHeight: finite(geometry.contentSize.height),
            viewportWidth: finite(geometry.visibleRect.width - insets.leading - insets.trailing),
            viewportHeight: finite(geometry.visibleRect.height - insets.top - insets.bottom)
        )
    }
}

private extension UnitPoint {
    init?(_ anchor: FyreScrollAnchor) {
        switch anchor {
        case .top: self = .top
        case .center: self = .center
        case .bottom: self = .bottom
        case .leading: self = .leading
        case .trailing: self = .trailing
        case .nearest: return nil
        }
    }
}
