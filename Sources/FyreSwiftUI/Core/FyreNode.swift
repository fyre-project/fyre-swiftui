import Foundation
import Observation
import SwiftUI
import FyreBridge

/// Lightweight, allocation-free SwiftUI `ForEach` identity for a ``FyreNode``.
enum FyreRenderID: Hashable, Sendable {
    /// The number is the ``FyreNode/viewID``.
    case node(FyreNodeID, duplicateOrdinal: Int = 0)
    case element(tagName: String, explicitID: String, duplicateOrdinal: Int = 0)
    case navigationStack(duplicateOrdinal: Int = 0)

    func withDuplicateOrdinal(_ ordinal: Int) -> FyreRenderID {
        switch self {
        case .node(let nodeID, _):
            return .node(nodeID, duplicateOrdinal: ordinal)
        case .element(let tagName, let explicitID, _):
            return .element(tagName: tagName, explicitID: explicitID, duplicateOrdinal: ordinal)
        case .navigationStack:
            return .navigationStack(duplicateOrdinal: ordinal)
        }
    }

    /// Canonical string representation of this render identifier (used for diagnostics and legacy callers).
    var stringRepresentation: String {
        switch self {
        case .node(let nodeID, let ordinal):
            return ordinal == 0 ? "node:\(nodeID)" : "node:\(nodeID)#dup:\(ordinal)"
        case .element(let tagName, let explicitID, let ordinal):
            return ordinal == 0 ? "el:\(tagName):\(explicitID)" : "el:\(tagName):\(explicitID)#dup:\(ordinal)"
        case .navigationStack(let ordinal):
            return ordinal == 0 ? "el:NavigationStack" : "el:NavigationStack#dup:\(ordinal)"
        }
    }
}

/// What an element holds that is lost when SwiftUI builds its view again.
struct FyreViewState: OptionSet {
    let rawValue: Int

    /// The keyboard, the cursor, or whatever else a control or an element of the app itself may hold.
    static let input = FyreViewState(rawValue: 1 << 0)
    static let scrollPosition = FyreViewState(rawValue: 1 << 1)
    /// How far an element has grown or turned, if it has a ``StyleEffect``.
    static let motion = FyreViewState(rawValue: 1 << 2)
    /// How far an animation without an end has come in something inside.
    static let animation = FyreViewState(rawValue: 1 << 3)

    /// Elements that scroll, or that hold whole pages.
    private static let scrollingElements: Set<String> = [
        "ScrollView", "List", "Form", "Table", "TabView", "NavigationStack", "NavigationSplitView",
        "HSplitView", "VSplitView",
    ]

    /// Elements in which nobody types, scrolls or drags.
    private static let elementsWithoutState: Set<String> = [
        "VStack", "HStack", "ZStack", "LazyVStack", "LazyHStack", "LazyVGrid", "LazyHGrid", "Grid", "GridRow",
        "Group", "WebForm", "GroupBox", "ControlGroup", "Section", "ViewThatFits", "LabeledContent", "GlassEffectContainer",
        "NamespaceContext", "ArrangementView", "Text", "Label", "Image", "AsyncImage", "Color", "Rectangle", "RoundedRectangle",
        "UnevenRoundedRectangle", "ContainerRelativeShape", "Circle", "Ellipse", "Capsule", "Path", "ConcentricRectangle",
        "ButtonBorderShape", "TextInputBorderShape", "EmptyView", "LinearGradient",
        "RadialGradient", "AngularGradient", "EllipticalGradient", "MeshGradient", "Divider", "Spacer", "Gauge",
        "ProgressView", "ContentUnavailableView", "FontFace", "Button", "RenameButton", "SignInWithAppleButton",
        "Link", "HelpLink", "SettingsLink", "Toggle", "Tab", "TabSection", "TableColumn", "TableRow",
        "ToolbarItem", "ToolbarItemGroup", "ToolbarSpacer", "ToolbarTitleMenu",
        "vml", "body", "head", "link", "meta", "title", "script", "style",
    ]

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(tagName: String) {
        if Self.scrollingElements.contains(tagName) {
            self = .scrollPosition
        } else {
            self = Self.elementsWithoutState.contains(tagName) ? [] : .input
        }
    }
}

extension String {
    /// Whether a style has this text somewhere. A long page asks thousands of times, and `contains` takes 50 times as long.
    func mentions(_ text: String) -> Bool {
        var (style, text) = (self, text)
        return style.withUTF8 { style in
            text.withUTF8 { memmem(style.baseAddress, style.count, $0.baseAddress, $0.count) != nil }
        }
    }

    /// Whether a style moves its element all the time. With one of the arguments, an animator or an effect moves it only once.
    var isEndlessAnimation: Bool {
        mentions("repeatForever")
            || (mentions("Animator(") || mentions("symbolEffect(")) && !mentions("trigger:") && !mentions("value:")
    }
}

@MainActor
private extension FyrePreparedModifiers {
    /// Whether one of the ``StyleEffect/modifierNames`` is in it. Bits without a name mean nothing.
    var hasEffect: Bool { rawValue & ((1 << StyleEffect.modifierNames.count) - 1) != 0 }
}

/// An element or a text of a page.
///
/// A view of the app gets its element as a `FyreNode`. When the page changes something that the view has read, SwiftUI draws the view again.
///
/// Only the page changes an element. A view tells the page what the user wants, with ``FyreRenderContext/editControl(_:state:isFinal:)``
/// or ``FyreRenderContext/dispatchCustomEvent(_:name:detail:isFromUser:)``, and shows what the page makes of it.
@Observable
@MainActor
public final class FyreNode: Identifiable {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private static var nextInstanceID: UInt64 = 0
    private static var nextChildIdentityVersion: UInt64 = 0
    private static var nextServerControlSyncRevision: UInt64 = 0

    static func allocateInstanceID() -> UInt64 {
        nextInstanceID &+= 1
        if nextInstanceID == 0 {
            nextInstanceID = 1
        }
        return nextInstanceID
    }

    private static func allocateChildIdentityVersion() -> UInt64 {
        nextChildIdentityVersion &+= 1
        if nextChildIdentityVersion == 0 {
            nextChildIdentityVersion = 1
        }
        return nextChildIdentityVersion
    }

    static func allocateServerControlSyncRevision() -> UInt64 {
        nextServerControlSyncRevision &+= 1
        if nextServerControlSyncRevision == 0 {
            nextServerControlSyncRevision = 1
        }
        return nextServerControlSyncRevision
    }

    public let id: FyreNodeID

    /// Monotonic per-instance identity assigned at initialization, so views can tell
    /// when another node takes the place of this one.
    let instanceID: UInt64

    /// The number by which SwiftUI knows the views of this element: the `id` of the first node that they have shown.
    /// When the user comes back to a page, the engine can send it with new nodes, but the views stay.
    @ObservationIgnored
    var viewID: FyreNodeID

    /// The value of the tab that a `<TabView>` shows.
    @ObservationIgnored
    var shownTab: String?

    /// What the page itself has selected in this `<TabView>`, if that shows another tab, of which the engine has not heard yet.
    @ObservationIgnored
    var stateOfEngine: FyreControlState?

    /// The column of a `<NavigationSplitView>` to which the user has gone. See ``shownColumn``.
    var chosenColumn: NavigationSplitViewColumn?

    /// Whether this `<NavigationStack>` stands for the stack that the client keeps around every page. The ``FyreNodeStore``
    /// decides it once.
    @ObservationIgnored
    var isClientStack: Bool?

    /// Set once `drainRawChildrenForEviction()` removes this node from the live tree so deferred SwiftUI
    /// presentation/ornament/toolbar teardowns do not inspect its emptied `children` and emit false diagnostics.
    @ObservationIgnored
    private(set) var isEvicted = false

    public let kind: FyreNodeKind
    public let tagName: String

    /// Knows which attributes of an element hold a password or another secret.
    @ObservationIgnored
    let secrets: FyreSecrets

    public internal(set) var textValue: String {
        didSet {
            let oldBlank = oldValue.allSatisfy(\.isVMLWhitespace)
            let newBlank = textValue.allSatisfy(\.isVMLWhitespace)
            if oldBlank != newBlank {
                parent?.childIdentityDidChange()
            }
        }
    }
    public internal(set) var attributes: [String: String] {
        didSet {
            var identityChanged = false
            let nextTemplate = attributes["template"]
            if templateName != nextTemplate {
                templateName = nextTemplate
                identityChanged = true
            }
            let nextID = attributes["id"]
            if explicitID != nextID {
                explicitID = nextID
                identityChanged = true
            }
            if identityChanged {
                childIdentityVersion = Self.allocateChildIdentityVersion()
                parent?.childIdentityDidChange()
            }
            let nextStyle = attributes["style"]
            if style != nextStyle {
                style = nextStyle
            }
            let nextHidden = presenceBool(for: "hidden")
            if isHidden != nextHidden {
                isHidden = nextHidden
                parent?.childIdentityDidChange()
            }
            let nextAccessibilitySpec = FyreAccessibilitySpec.parse(from: attributes, tagName: tagName)
            if accessibilitySpec != nextAccessibilitySpec {
                accessibilitySpec = nextAccessibilitySpec
                hasBeenDescribed = hasBeenDescribed || nextAccessibilitySpec.describesElement
                hasBeenLive = hasBeenLive || nextAccessibilitySpec.livePoliteness != .off
            }
            updateIsOff()
            warnAboutBooleans()
            warnAboutMissingAttributes()
        }
    }

    /// Separately tracked `template` attribute so parent containers reading child
    /// template membership do not invalidate when unrelated child attributes change.
    private(set) var templateName: String?

    /// Separately tracked explicit `id` attribute so `stableRenderID` and scroll
    /// anchoring do not subscribe to unrelated attribute mutations.
    public private(set) var explicitID: String?

    /// Separately tracked `style` attribute containing SwiftUI modifier syntax, if present,
    /// so style observers do not invalidate when unrelated attributes change.
    private(set) var style: String?

    /// Pre-split, `var()`/`attr()`-resolved VSS modifier statements emitted by the engine
    /// (VSS §12.1), or `nil` when styles were not pre-resolved by the engine.
    var resolvedStyleStatements: [String]?

    /// The modifiers that a rule can give this element without a change of the page, for example under the pointer.
    var preparedModifiers: FyrePreparedModifiers

    /// Whether the view of this element has room for a scale and a rotation.
    var canGetEffect: Bool { preparedModifiers.hasEffect || keepsRoomForEffect }

    /// Whether the view keeps that room, also if no rule can scale or rotate the element any more: it has been scaled or
    /// rotated, or it has an animation without an end. The ``FyreNodeStore`` sets it.
    var keepsRoomForEffect = false

    /// Whether the style scales or rotates the element now.
    var hasEffect: Bool {
        resolvedStyleStatements?.contains(where: StyleEffect.isIn) ?? style.map(StyleEffect.isIn) ?? false
    }

    /// How many modifiers the engine has resolved. A view that asks is not updated when that changes.
    var numberOfModifiers: Int { _resolvedStyleStatements?.count ?? 0 }

    /// If the view has room for a scale and a rotation, it has that around each of the modifiers.
    var numberOfEffects: Int { _preparedModifiers.hasEffect || _keepsRoomForEffect ? numberOfModifiers + 1 : 0 }

    /// Whether this node has any effective style statements or inline `style="..."` syntax.
    var hasEffectiveStyle: Bool {
        if let statements = resolvedStyleStatements {
            return !statements.isEmpty
        }
        return style.map { !$0.isEmpty } ?? false
    }

    /// Human-readable representation of this node's effective style (pre-resolved VSS
    /// statements joined by `"; "`, or the raw `style` attribute when pre-resolved statements are `nil`).
    var effectiveStyleDescription: String {
        if let statements = resolvedStyleStatements {
            return statements.joined(separator: "; ")
        }
        return style ?? ""
    }

    /// The same as ``isDisabled``. It has a property of its own, so that no view is built again only because the pointer has come to it.
    private var isOff = false

    /// Whether the element has the `hidden` attribute. Then it is not on the screen and takes no space (VML 3.4).
    private(set) var isHidden: Bool

    /// Separately tracked DOM/ARIA accessibility semantics so nodes without ARIA changes
    /// do not re-invalidate on unrelated attribute mutations.
    private(set) var accessibilitySpec: FyreAccessibilitySpec

    /// Whether an ARIA attribute describes the element, or has done so before. A wrong value describes it, too.
    var hasBeenDescribed: Bool

    /// Whether the element is a live region, or was one before. Its view remembers what it has said, so that it does not say that again.
    private(set) var hasBeenLive: Bool

    /// Whether the element has, or once had, the focus of the page while a screen reader was on. The ``FyreNodeStore`` sets it.
    var hasHadFocus = false

    /// How often another page has brought an element with the same `id` to the same place, which has to get a new view. For SwiftUI,
    /// it would be the same one.
    @ObservationIgnored
    private(set) var viewGeneration = 0

    /// The same for what is in a scroll view. The view around it stays then, with all that the style of the element has put there.
    @ObservationIgnored
    private(set) var contentGeneration = 0

    /// What the page has last wanted for the focus, if this element had it then or should get it. The ``FyreNodeStore`` sets it.
    var focusRequest: FyreNodeStore.FocusRequest?

    /// What the engine has found wrong with the control, while the client shows it.
    var wrongValue: FyreWrongValue?

    /// Whether a scroll command has gone to this element or to something inside it, see ``FyreRowID``.
    var isScrollTarget = false

    /// The value of a control, as the page or the user has it now.
    public internal(set) var controlState: FyreControlState
    public internal(set) var interactionStates: FyreInteractionStates {
        didSet { updateIsOff() }
    }

    /// What this element and those inside it hold. It does not shrink when one of them goes, because that would make
    /// SwiftUI build the view again.
    private var viewState: FyreViewState

    /// How deep the element is. If a change decides whether it is drawn, the views that read ``isHidden`` are updated.
    @ObservationIgnored
    private(set) var depth: FyreDepth

    /// What the view of this element has to keep when its style or its ARIA attributes change.
    var stateToKeep: FyreViewState {
        depth.allowsKeepingState ? viewState : []
    }

    /// Monotonically incremented on each local ``FyreTabSession/editControl(_:state:)``
    /// call targeting this node (wrapping `UInt64.max -> 1`).
    var outboundEditRevision: UInt64 = 0

    /// The value, in JSON, that the page has last heard of an attribute, until it changes the attribute itself.
    @ObservationIgnored
    var toldValues: [String: String] = [:]

    /// The hash of the text in a text control before the user has changed it, until the edit ends. This does not keep
    /// the text itself, because that can be a password.
    @ObservationIgnored
    var textHashBeforeEdit: Int?

    /// The user is not done with what the view of a control has last sent, such as during a drag.
    @ObservationIgnored
    var hasUnfinishedEdit = false

    /// The text that a text control holds.
    var typedText: String {
        if case let .text(value, _, _) = controlState { value } else { "" }
    }

    /// What the page or the user has selected in a text control. Without positions, the cursor is at the end.
    var selectedPositions: Range<Int>? {
        guard case let .text(_, start, end) = controlState, let start = start ?? end else { return nil }
        return start..<max(start, end ?? start)
    }

    /// Whether the page has selected something in a text control that does not show it yet.
    @ObservationIgnored
    var hasNewSelection = false

    /// Whether this text control has to show a selection of the page as soon as it has the focus, for example when the user
    /// comes back to the page. What the system selects by itself until then is no news for the page.
    @ObservationIgnored
    var isWaitingForFocus = false

    /// Highest outbound edit revision acknowledged by the engine via `.setControlState`.
    var acknowledgedEditRevision: UInt64 = 0

    /// Monotonically incremented ONLY when ``FyreNodeStore`` applies a server-originated
    /// `.setControlState` or `.resetDocument`.
    var serverControlSyncRevision: UInt64 = 0

    /// Monotonically incremented ONLY when a direct child's `templateName`, `explicitID`, `isHidden`, or
    /// renderable whitespace status changes, giving parent containers O(1) `@Observable`
    /// invalidation instead of O(2N) per-child subscriptions.
    private(set) var childStructureVersion: UInt64 = 0

    /// Raw child storage owned directly so iterative eviction and `deinit` can dismantle
    /// deep subtrees without firing `@Observable` storms or overflowing the call stack.
    @ObservationIgnored
    nonisolated(unsafe) var rawChildren: [FyreNode]

    @ObservationIgnored
    fileprivate var childrenMutationVersion: UInt64 = 0

    @ObservationIgnored
    var childIdentityVersion: UInt64 = 0

    @ObservationIgnored
    nonisolated(unsafe) private var cachedNonTemplateDisambiguated: [DisambiguatedChildNode] = []

    @ObservationIgnored
    private var cachedNonTemplateChildrenVersion: UInt64 = 0

    @ObservationIgnored
    private var cachedNonTemplateStructureVersion: UInt64 = 0

    @ObservationIgnored
    private var hasNonTemplateDisambiguatedCache: Bool = false

    @ObservationIgnored
    nonisolated(unsafe) private var cachedRenderableNonTemplateDisambiguated: [DisambiguatedChildNode] = []

    @ObservationIgnored
    private var cachedRenderableChildrenVersion: UInt64 = 0

    @ObservationIgnored
    private var cachedRenderableStructureVersion: UInt64 = 0

    @ObservationIgnored
    private var hasRenderableNonTemplateDisambiguatedCache: Bool = false

    func childIdentityDidChange() {
        childStructureVersion &+= 1
    }

    public internal(set) var children: [FyreNode] {
        get {
            access(keyPath: \.children)
            return rawChildren
        }
        set {
            withMutation(keyPath: \.children) {
                rawChildren = newValue
                childrenMutationVersion &+= 1
            }
        }
        _modify {
            _$observationRegistrar.willSet(self, keyPath: \.children)
            defer {
                childrenMutationVersion &+= 1
                _$observationRegistrar.didSet(self, keyPath: \.children)
            }
            yield &rawChildren
        }
    }

    /// Where the last child was that somebody has looked for, unless that was at one of the ends.
    @ObservationIgnored
    private var lastFoundIndex = 0

    /// Puts `child` after the one with this ID, or before all others.
    func insertChild(_ child: FyreNode, after previousID: FyreNodeID?) {
        children.insert(child, at: previousID.flatMap(indexOfChild).map { $0 + 1 } ?? 0)
    }

    func removeChild(_ child: FyreNode) {
        if let index = indexOfChild(child.id) { children.remove(at: index) }
    }

    /// Starts at both ends and next to the last one, because the rows that change in a long list are mostly there.
    private func indexOfChild(_ id: FyreNodeID) -> Int? {
        let end = rawChildren.count
        if rawChildren.last?.id == id { return end - 1 }
        if rawChildren.first?.id == id { return 0 }
        var before = min(lastFoundIndex, end - 1)
        var after = before + 1
        while before >= 0 || after < end {
            for index in [before, after] where rawChildren.indices.contains(index) && rawChildren[index].id == id {
                lastFoundIndex = index
                return index
            }
            before -= 1
            after += 1
        }
        return nil
    }

    @ObservationIgnored
    public internal(set) nonisolated(unsafe) weak var parent: FyreNode?

    /// What shows this element on the screen, the newest one last. While SwiftUI replaces a view, there are several.
    @ObservationIgnored
    var renderStates: [ShownElement.Views] = []

    #if os(macOS)
    /// If this is a `<TableRow>` that has been on the screen.
    @ObservationIgnored
    var measuredRow: MeasuredRow?
    #endif

    /// Pre-order DFS paint position within the live document tree (maintained by ``FyreNodeStore``).
    @ObservationIgnored
    var treePaintOrder: Int = 0

    /// Where this node was when somebody last asked. ``FyreTabSession/measure()`` brings it up to date.
    @ObservationIgnored
    var lastReportedFrame: FyreRect?

    /// Whether this node is on the screen. An element without a view of its own, or in a table on a Mac, only knows it when
    /// somebody has asked.
    @ObservationIgnored
    var lastReportedIsRendered: Bool = false

    /// How much a bar or the header of a table covers at the top of this scroll container.
    @ObservationIgnored
    var topInset: Double = 0

    /// The first row of this list, table or form on the screen. `nil` at its start, and until it has come to rest.
    @ObservationIgnored
    weak var firstRow: FyreNode?

    /// Last inherited + explicit `zIndex` base order reported for this node.
    @ObservationIgnored
    var lastReportedZOrderBase: Int = 0

    /// Last rendered text string reported for this node, if any.
    @ObservationIgnored
    var lastReportedRenderedText: String?

    /// Creates a `FyreNode` directly from explicit property values.
    init(
        id: FyreNodeID,
        kind: FyreNodeKind,
        tagName: String = "",
        textValue: String = "",
        attributes: [String: String] = [:],
        controlState: FyreControlState = .none,
        interactionStates: FyreInteractionStates = [],
        resolvedStyleStatements: [String]? = nil,
        preparedModifiers: FyrePreparedModifiers = [],
        children: [FyreNode] = [],
        parent: FyreNode? = nil,
        secrets: FyreSecrets = FyreSecrets()
    ) {
        self.id = id
        self.secrets = secrets
        self.viewID = id
        self.instanceID = Self.allocateInstanceID()
        self.kind = kind
        self.tagName = tagName
        self.textValue = textValue
        self.attributes = attributes
        self.templateName = attributes["template"]
        self.explicitID = attributes["id"]
        self.style = attributes["style"]
        self.resolvedStyleStatements = resolvedStyleStatements
        self.preparedModifiers = preparedModifiers
        self.isHidden = false
        let accessibilitySpec = FyreAccessibilitySpec.parse(from: attributes, tagName: tagName)
        self.accessibilitySpec = accessibilitySpec
        self.hasBeenDescribed = accessibilitySpec.describesElement
        self.hasBeenLive = accessibilitySpec.livePoliteness != .off
        self.controlState = controlState
        self.interactionStates = interactionStates
        self.rawChildren = children
        self.parent = parent
        self.depth = FyreDepth(page: id)
        self.viewState = children.reduce(into: kind == .element ? FyreViewState(tagName: tagName) : []) {
            $0.formUnion($1.viewState)
        }

        self.hasNewSelection = selectedPositions != nil

        for child in self.rawChildren {
            child.parent = self
        }
        depth = FyreDepth(of: self)
        addViewStateToAncestors()
        updateIsOff()
        if attributes["hidden"] != nil {
            isHidden = presenceBool(for: "hidden")
        }
        warnAboutBooleans()
        warnAboutMissingAttributes()
    }

    /// Tells the author about a value that is neither true nor false, of an attribute that no view of one element reads. Accessibility
    /// leaves such a value out, and a control only asks about `readonly` when the user writes.
    private func warnAboutBooleans() {
        guard !attributes.isEmpty else { return }
        for name in ["aria-hidden", "aria-disabled", "aria-selected", "aria-expanded"] {
            _ = explicitBool(for: name)
        }
        _ = presenceBool(for: "readonly")
    }

    /// Tells the author about each attribute that this element only has on other systems, or in newer versions. The view does not read it, and
    /// some elements, such as `<Tab>`, have no view.
    private func warnAboutMissingAttributes() {
        guard !attributes.isEmpty, let missing = FyreDiagnostics.pageBeingRead?.engine.registry.missingAttributes[tagName] else { return }
        for name in missing {
            // Nothing is missing if the attribute asks for nothing.
            guard let raw = attributes[name], name == "disabled" ? presenceBool(for: name) : !raw.isEmpty else { continue }
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Ignored \(name)=\"\(raw)\", because <\(tagName)> has no such attribute on \(FyreTargetPlatform.runningSystem).",
                hint: "Write it only for the systems that have it.",
                node: self,
                dedupeKey: "attr-missing:\(id):\(name)",
                deferSessionRecord: true
            )
        }
    }

    /// Puts this element under another one, which does not hear about it.
    func move(to newParent: FyreNode?) {
        parent = newParent
        addViewStateToAncestors()
    }

    /// Counts how deep this node is now. The one around it has to know its own depth already.
    /// After a change of styles, `onlyStyles` takes much less time.
    func updateDepth(onlyStyles: Bool = false) {
        let previous = depth
        let next = onlyStyles ? previous.countingModifiers(of: self) : FyreDepth(of: self)
        guard next != previous else { return }
        // The view only has to know near the limit. Counted from the start of a sheet, nothing is deeper than this.
        if previous.isTooDeep() || next.isTooDeep() {
            // Each view of an element reads this one. To observe one property more would take time on every page.
            withMutation(keyPath: \.isHidden) { depth = next }
        } else {
            depth = next
        }
    }

    var hasEndlessAnimation: Bool {
        resolvedStyleStatements?.contains(where: \.isEndlessAnimation) ?? style?.isEndlessAnimation ?? false
    }

    /// Lets the element and those around it, up to `root`, keep their views. In a new view, its animation would start again.
    func keepAnimation(in root: FyreNode) {
        keepsRoomForEffect = true
        var node = self
        while node !== root, let parent = node.parent, !parent.viewState.contains(.animation) {
            parent.viewState.insert(.animation)
            node = parent
        }
    }

    private func addViewStateToAncestors() {
        var ancestor = parent
        while let current = ancestor, !current.viewState.isSuperset(of: viewState) {
            current.viewState.formUnion(viewState)
            ancestor = current.parent
        }
    }

    deinit {
        cachedNonTemplateDisambiguated.removeAll(keepingCapacity: false)
        cachedRenderableNonTemplateDisambiguated.removeAll(keepingCapacity: false)
        guard !rawChildren.isEmpty else { return }
        var stack: [FyreNode] = []
        stack.append(contentsOf: rawChildren)
        rawChildren.removeAll(keepingCapacity: false)

        while var current = stack.popLast() {
            if isKnownUniquelyReferenced(&current) {
                current.parent = nil
                current.cachedNonTemplateDisambiguated.removeAll(keepingCapacity: false)
                current.cachedRenderableNonTemplateDisambiguated.removeAll(keepingCapacity: false)
                if !current.rawChildren.isEmpty {
                    stack.append(contentsOf: current.rawChildren)
                    current.rawChildren.removeAll(keepingCapacity: false)
                }
            }
        }
    }

    /// Creates a node from an engine ``FyreSubtreeNode``, but not its children.
    convenience init(withoutChildren subtree: FyreSubtreeNode, parent: FyreNode? = nil, secrets: FyreSecrets) {
        self.init(
            id: subtree.id,
            kind: subtree.kind,
            tagName: subtree.tagName,
            textValue: subtree.textValue,
            attributes: subtree.attributes,
            controlState: subtree.controlState,
            interactionStates: subtree.interactionStates,
            resolvedStyleStatements: subtree.resolvedStyleStatements,
            preparedModifiers: subtree.preparedModifiers,
            parent: parent,
            secrets: secrets
        )
    }

    /// Creates a `FyreNode` iteratively from an engine ``FyreSubtreeNode``,
    /// wiring all `parent` back-links across the subtree without call-stack recursion.
    convenience init(subtree: FyreSubtreeNode, parent: FyreNode? = nil, secrets: FyreSecrets = FyreSecrets()) {
        self.init(withoutChildren: subtree, parent: parent, secrets: secrets)

        let rootSubtreeChildren = subtree.children
        if !rootSubtreeChildren.isEmpty {
            var stack: [(node: FyreNode, subtreeChildren: [FyreSubtreeNode])] = [
                (self, rootSubtreeChildren),
            ]
            while let (currentNode, subtreeChildren) = stack.popLast() {
                var builtChildren: [FyreNode] = []
                builtChildren.reserveCapacity(subtreeChildren.count)
                for childSubtree in subtreeChildren {
                    let childNode = FyreNode(withoutChildren: childSubtree, parent: currentNode, secrets: secrets)
                    builtChildren.append(childNode)
                    let grandChildren = childSubtree.children
                    if !grandChildren.isEmpty {
                        stack.append((childNode, grandChildren))
                    }
                }
                currentNode.rawChildren = builtChildren
                currentNode.childrenMutationVersion &+= 1
            }
        }
    }

    func bumpServerControlSyncRevision() {
        serverControlSyncRevision = Self.allocateServerControlSyncRevision()
    }

    /// Collects readable announcement text for `aria-live` regions (explicit `aria-label`,
    /// or flattened non-comment descendant text nodes skipping `aria-hidden="true"` subtrees).
    var liveRegionAnnouncementText: String {
        if let label = accessibilitySpec.label {
            return label
        }
        var parts: [String] = []
        var stack: [FyreNode] = [self]
        while let current = stack.popLast() {
            switch current.kind {
            case .text:
                let trimmed = current.textValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    parts.append(trimmed)
                }
            case .element, .document, .documentFragment:
                if current !== self, current.isHidden || current.accessibilitySpec.hidden == true {
                    continue
                }
                if let label = current.accessibilitySpec.label, current !== self {
                    parts.append(label)
                    continue
                }
                for child in current.children.reversed() {
                    stack.append(child)
                }
            case .comment, .template, .documentType:
                break
            }
        }
        return parts.joined(separator: " ")
    }

    /// The outermost node of the page with this one.
    var root: FyreNode {
        var root = self
        while let parent = root.parent { root = parent }
        return root
    }

    /// All nodes of the page with this root.
    var nodesOfPage: [FyreNodeID: FyreNode] {
        var nodes: [FyreNodeID: FyreNode] = [:]
        var stack = [self]
        while let node = stack.popLast() {
            nodes[node.id] = node
            stack += node.rawChildren
        }
        return nodes
    }

    // MARK: - Layout

    var isList: Bool { tagName == "List" || tagName == "Table" }

    /// Whether this element only holds others: a `<Group>`, or a `<WebForm>`, which is a group with values to send.
    var isGroup: Bool { tagName == "Group" || tagName == "WebForm" }

    /// The nearest element around this one that has no view of its own. It is as large as what it shows.
    var enclosingElementWithoutView: FyreNode? {
        var ancestor = parent
        while let current = ancestor, current.isGroup { ancestor = current.parent }
        guard let ancestor else { return nil }
        switch ancestor.tagName {
        case "Tab", "TableRow", "ToolbarItem", "ToolbarItemGroup":
            return ancestor
        case "Section":
            var owner = ancestor.parent
            while let current = owner, current.isGroup { owner = current.parent }
            return owner?.tagName == "Picker" ? ancestor : nil
        default:
            return nil
        }
    }

    /// The row of a table on a Mac that this element is in.
    var enclosingMeasuredRow: MeasuredRow? {
        #if os(macOS)
        guard MeasuredRow.isInUse else { return nil }
        var next: FyreNode? = self
        while let node = next {
            if let row = node.measuredRow { return row }
            next = node.parent
        }
        #endif
        return nil
    }

    /// The box around everything on the screen that this element shows.
    var frameAroundChildren: FyreRect? {
        var frame = CGRect.null
        // The label of a tab is in the tab bar, away from what the tab shows.
        var stack = rawChildren.filter { $0.templateName != "label" }
        while let child = stack.popLast() {
            if child.isGroup {
                stack += child.rawChildren
            } else if child.lastReportedIsRendered, let next = child.lastReportedFrame, next.width > 0, next.height > 0 {
                frame = frame.union(CGRect(x: next.x, y: next.y, width: next.width, height: next.height))
            }
        }
        guard !frame.isNull else { return nil }
        return FyreRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
    }

    // MARK: - Exact Case-Sensitive Attribute Helpers

    /// Sets `name` to `value` if changed, returning `true` when a mutation occurred.
    @discardableResult
    func setAttribute(_ name: String, value: String) -> Bool {
        guard attributes[name] != value else { return false }
        attributes[name] = value
        toldValues[name] = nil
        return true
    }

    /// Removes `name` if present, returning `true` when a mutation occurred.
    @discardableResult
    func removeAttribute(_ name: String) -> Bool {
        guard attributes[name] != nil else { return false }
        attributes.removeValue(forKey: name)
        toldValues[name] = nil
        return true
    }

    /// Whether this node is disabled via engine interaction state, `disabled` or `aria-disabled`.
    public var isDisabled: Bool { isOff }

    private func updateIsOff() {
        let next = interactionStates.contains(.disabled) || presenceBool(for: "disabled") || accessibilitySpec.disabled == true
        if isOff != next { isOff = next }
    }

    private static let controlsWithValue: Set<String> = [
        "TextField", "SecureField", "TextEditor", "Toggle", "Slider", "Stepper", "Picker", "DatePicker",
        "MultiDatePicker", "ColorPicker",
    ]

    /// Whether VoiceOver reads the value of a control here, such as the text in a field, or the state of a checkbox.
    var showsValueOfControl: Bool {
        guard accessibilitySpec.toggleState == nil else { return true }
        var stack = [self]
        while let node = stack.popLast() {
            if Self.controlsWithValue.contains(node.tagName) { return true }
            stack += node.shownChildren
        }
        return false
    }

    /// Returns the exact case-sensitive attribute value for `name`.
    public func attributeValue(for name: String) -> String? {
        attributes[name]
    }

    /// Whether an attribute holds a password or another secret. For `attr()`, it does not exist (VSS 8.3).
    func isSecret(_ name: String) -> Bool {
        secrets.contains(name, of: tagName, attributes: attributes)
    }

    /// Parses the exact case-sensitive attribute value for `name` using `strategy`.
    public func attributeValue<V, S: ParseStrategy>(
        for name: String,
        strategy: S
    ) -> V? where S.ParseInput == String, S.ParseOutput == V {
        attributes[name].flatMap { try? strategy.parse($0) }
    }

    /// The text of this node and its descendants, without the ones that are hidden (iterative, stack-safe).
    public var textContent: String {
        if kind == .text {
            return textValue
        }
        var result = ""
        var stack: [FyreNode] = shownChildren.reversed()
        while let current = stack.popLast() {
            if current.kind == .text {
                result.append(current.textValue)
            } else {
                stack.append(contentsOf: current.shownChildren.reversed())
            }
        }
        return result
    }

    // MARK: - Child & Template Helpers

    /// `<EmptyView>` shows nothing, so a list has no row for it, and a tab view has no tab.
    var isEmptyView: Bool {
        kind == .element && tagName == "EmptyView"
    }

    /// The child nodes that are not hidden.
    ///
    /// Reads `_isHidden`, which SwiftUI does not follow for each child, because `childStructureVersion` changes with it.
    var shownChildren: [FyreNode] {
        _ = childStructureVersion
        return children.contains { $0._isHidden } ? children.filter { !$0._isHidden } : children
    }

    /// Whether this element or one around it is hidden.
    var isInHiddenElement: Bool {
        var next: FyreNode? = self
        while let node = next {
            if node.isHidden { return true }
            next = node.parent
        }
        return false
    }

    /// The child nodes that a container shows, with or without a `template` attribute.
    var renderableChildren: [FyreNode] {
        shownChildren.filter(\.isRenderableInContainer)
    }

    /// Returns child nodes that do not declare a `template` attribute and are not hidden.
    public func nonTemplateChildren() -> [FyreNode] {
        shownChildren.filter { $0.templateName == nil }
    }

    /// Returns non-template child nodes that produce visible render output, excluding `.comment`, `.template`,
    /// whitespace-only `.text` and hidden nodes, and elements such as `<style>`.
    func renderableNonTemplateChildren() -> [FyreNode] {
        renderableChildren.filter { $0.templateName == nil }
    }

    /// Returns child nodes matching `template` that are not hidden, optionally including untemplated
    /// children when `default` is `true`.
    public func childNodes(in template: String, default: Bool = false) -> [FyreNode] {
        shownChildren.filter {
            $0.templateName == template || (`default` && $0.templateName == nil)
        }
    }

    /// Returns `true` if any direct child that is not hidden matches `template` (or has no `template`
    /// attribute when `default` is `true`).
    public func hasTemplate(_ template: String, default: Bool = false) -> Bool {
        shownChildren.contains {
            $0.templateName == template || (`default` && $0.templateName == nil)
        }
    }

    /// Lightweight, allocation-free render identity preserving structural SwiftUI view
    /// identity (such as `<NavigationStack>` or elements with an explicit `id="..."`).
    var baseRenderID: FyreRenderID {
        if kind == .element, let explicitID, !explicitID.isEmpty {
            return .element(tagName: tagName, explicitID: explicitID, duplicateOrdinal: 0)
        }
        if kind == .element, tagName == "NavigationStack" {
            return .navigationStack(duplicateOrdinal: 0)
        }
        return .node(viewID, duplicateOrdinal: 0)
    }

    /// Stable SwiftUI `ForEach` identity that preserves structural view identity
    /// (such as `<NavigationStack>` or elements with an explicit `id="..."` attribute)
    /// across `resetDocument` navigations so SwiftUI animates stack pushes instead of
    /// tearing down and recreating the `NavigationStack`.
    var stableRenderID: String {
        baseRenderID.stringRepresentation
    }

    /// A sibling node paired with a guaranteed-unique ``FyreRenderID`` for `ForEach`.
    struct DisambiguatedChildNode: Identifiable {
        let node: FyreNode
        let id: FyreRenderID

        /// Canonical string rendering of ``id`` (preserved for diagnostics and legacy callers).
        var renderID: String {
            id.stringRepresentation
        }
    }

    /// Disambiguates sibling nodes using per-key duplicate occurrence counts rather than
    /// sibling indices so inserting or removing unrelated siblings preserves identity.
    static func disambiguatedChildren(_ nodes: [FyreNode]) -> [DisambiguatedChildNode] {
        guard !nodes.isEmpty else { return [] }
        if nodes.count == 1 {
            let only = nodes[0]
            return [DisambiguatedChildNode(node: only, id: only.baseRenderID)]
        }

        var seenCounts: [FyreRenderID: Int] = [:]
        seenCounts.reserveCapacity(nodes.count)
        var result: [DisambiguatedChildNode] = []
        result.reserveCapacity(nodes.count)

        for child in nodes {
            let baseID = child.baseRenderID
            let ordinal = seenCounts[baseID, default: 0]
            seenCounts[baseID] = ordinal + 1
            let resolved = ordinal == 0 ? baseID : baseID.withDuplicateOrdinal(ordinal)
            result.append(DisambiguatedChildNode(node: child, id: resolved))
        }
        return result
    }

    /// Returns disambiguated non-template children with O(1) `@Observable` tracking
    /// (subscribing only to `children` and `childStructureVersion` on this parent node),
    /// eliminating O(2N) per-child observation fan-out on large virtualized lists.
    func disambiguatedNonTemplateChildren() -> [DisambiguatedChildNode] {
        let currentChildren = self.children
        let structureVersion = self.childStructureVersion

        if hasNonTemplateDisambiguatedCache,
           cachedNonTemplateChildrenVersion == childrenMutationVersion,
           cachedNonTemplateStructureVersion == structureVersion
        {
            return cachedNonTemplateDisambiguated
        }

        var nonTemplate: [FyreNode] = []
        nonTemplate.reserveCapacity(currentChildren.count)
        for child in currentChildren where child.templateName == nil {
            nonTemplate.append(child)
        }
        // A hidden child still counts for the ids, so that hiding it does not change those of the others.
        let computed = Self.disambiguatedChildren(nonTemplate).filter { !$0.node._isHidden }
        cachedNonTemplateDisambiguated = computed
        cachedNonTemplateChildrenVersion = childrenMutationVersion
        cachedNonTemplateStructureVersion = structureVersion
        hasNonTemplateDisambiguatedCache = true
        return computed
    }

    /// Returns disambiguated renderable non-template children (excluding `.comment`, `.template`,
    /// whitespace-only `.text` nodes, and elements such as `<style>` and `<EmptyView>`) with O(1) cached lookup and O(1) `@Observable`
    /// tracking.
    func disambiguatedRenderableNonTemplateChildren() -> [DisambiguatedChildNode] {
        let currentChildren = self.children
        let structureVersion = self.childStructureVersion

        if hasRenderableNonTemplateDisambiguatedCache,
           cachedRenderableChildrenVersion == childrenMutationVersion,
           cachedRenderableStructureVersion == structureVersion
        {
            return cachedRenderableNonTemplateDisambiguated
        }

        let renderable = currentChildren.filter { $0.templateName == nil && $0.isRenderableInContainer }
        let computed = Self.disambiguatedChildren(renderable).filter { !$0.node._isHidden && !$0.node.isEmptyView }
        cachedRenderableNonTemplateDisambiguated = computed
        cachedRenderableChildrenVersion = childrenMutationVersion
        cachedRenderableStructureVersion = structureVersion
        hasRenderableNonTemplateDisambiguatedCache = true
        return computed
    }

    /// Renders all non-template child nodes via ``NodeView`` with disambiguated sibling IDs.
    @ViewBuilder
    public func childrenViews() -> some View {
        ChildViews(nodes: disambiguatedNonTemplateChildren())
    }

    /// Renders child nodes belonging to `template` (and optionally untemplated
    /// children when `default` is `true`) via ``NodeView`` with disambiguated sibling IDs.
    @ViewBuilder
    public func childrenViews(in template: String, default: Bool = false) -> some View {
        ChildViews(nodes: Self.disambiguatedChildren(childNodes(in: template, default: `default`)))
    }

    // MARK: - Teardown, Views & Copies

    /// Detaches raw children and clears internal caches without emitting `@Observable`
    /// notifications on already-evicted nodes.
    func drainRawChildrenForEviction() -> [FyreNode] {
        isEvicted = true
        parent = nil
        cachedNonTemplateDisambiguated.removeAll(keepingCapacity: false)
        hasNonTemplateDisambiguatedCache = false
        cachedRenderableNonTemplateDisambiguated.removeAll(keepingCapacity: false)
        hasRenderableNonTemplateDisambiguatedCache = false
        guard !rawChildren.isEmpty else { return [] }
        var drained: [FyreNode] = []
        swap(&drained, &rawChildren)
        return drained
    }

    /// Iteratively clears raw `children` and `parent` links across this subtree so ARC
    /// deallocation of deeply nested trees never overflows the call stack or triggers
    /// O(N) `@Observable` notification storms on evicted subtrees.
    func unlinkSubtreeIteratively() {
        var stack: [FyreNode] = [self]
        while let current = stack.popLast() {
            let detached = current.drainRawChildrenForEviction()
            if !detached.isEmpty {
                stack.append(contentsOf: detached)
            }
        }
    }

    /// What an element has in common with the same one on another copy of the page.
    private struct Element: Hashable {
        let kind: FyreNodeKind
        let tagName: String
        let explicitID: String?

        @MainActor
        init(_ node: FyreNode) {
            kind = node.kind
            tagName = node.tagName
            // A page has only one.
            explicitID = node.tagName == "body" ? nil : node.explicitID
        }
    }

    /// Takes over the views of `previous`, which is an earlier copy of the same page. Every element that is on both keeps
    /// its view, and with it the scroll position, the keyboard and whatever else SwiftUI holds for it.
    ///
    /// Two elements are the same if their parents are, if they have the same kind, tag and `id`, and if as many such
    /// elements come before them.
    ///
    /// `content` gets each `<NavigationStack>` of that copy. It returns the one whose elements are the same as those in the
    /// new one, or `nil` if there is none. If `previous` is not a copy but another page, `keeping` says what stays of the view of an
    /// element that is at the same place there.
    func takeViews(
        from previous: FyreNode, inStack content: (FyreNode) -> FyreNode? = { $0 },
        keeping: (_ node: FyreNode, _ previous: FyreNode) -> KeptView = { _, _ in .all }
    ) {
        guard Element(self) == Element(previous) else { return }
        var stack = [(node: self, previous: previous)]
        while let (node, previous) = stack.popLast() {
            let kept = keeping(node, previous)
            guard kept != .nothing else {
                node.viewGeneration = previous.viewGeneration + 1
                continue
            }
            node.takeView(of: previous)
            if kept == .style { node.contentGeneration += 1 }
            let isStack = previous.tagName == "NavigationStack"
            // The engine can have kept the page. Then it still has its nodes.
            guard let previous = isStack ? content(previous) : previous, previous !== node,
                  !node.rawChildren.isEmpty, !previous.rawChildren.isEmpty else { continue }
            var candidates = Dictionary(grouping: previous.rawChildren.reversed(), by: Element.init)
            for child in node.rawChildren where kept == .all || child.templateName != nil {
                if let match = candidates[Element(child)]?.popLast() {
                    stack.append((child, match))
                }
            }
            node.childIdentityDidChange()
        }
    }

    /// What the next page can have of the view of an element.
    enum KeptView {
        case all
        /// The view of a scroll view goes, and all that scrolls in it. What the style has put around it stays, such as a search field, the
        /// title and the buttons in the bar.
        case style
        case nothing
    }

    /// Lets this page get views of its own.
    func forgetViews() {
        guard viewID != id else { return }
        for node in nodesOfPage.values { node.viewID = node.id }
    }

    /// Lets this copy of a page get views of its own, because the page still has its views further below.
    func takeNewViews() {
        let nodes = nodesOfPage.values
        // Without a value, a tab is known by its view.
        let shownTabs = nodes.compactMap { $0.tagName == "TabView" ? TabView.shownTabNode(of: $0) : nil }
        // No engine gives such a high number to an element.
        for node in nodes { node.viewID = ~node.instanceID }
        shownTabs.forEach { $0.selectTabs() }
    }

    func isSameElement(as other: FyreNode) -> Bool { Element(self) == Element(other) }

    func takeView(of previous: FyreNode) {
        viewID = previous.viewID
        viewGeneration = previous.viewGeneration
        contentGeneration = previous.contentGeneration
        // What the view is built from may only grow, or SwiftUI builds it again. If an element of another page holds nothing, that does no
        // harm. With the room for the state of the last page, it would only take more time.
        if id == previous.id || !viewState.isEmpty { viewState.formUnion(previous.viewState) }
        hasBeenDescribed = hasBeenDescribed || previous.hasBeenDescribed
        hasBeenLive = hasBeenLive || previous.hasBeenLive
        hasHadFocus = hasHadFocus || previous.hasHadFocus
        // The engine has sent the page again. The user keeps what is selected in a text that is still the same.
        if id != previous.id, typedText == previous.typedText { hasNewSelection = false }
        // The depth of an element on another page has been counted without that room.
        if id == previous.id {
            keepsRoomForEffect = previous.keepsRoomForEffect
            hasUnfinishedEdit = previous.hasUnfinishedEdit
        }
        takeChoice(of: previous)
    }

    /// The user stays in the same tab and the same column, unless this page asks for another one than the page before it.
    func takeChoice(of previous: FyreNode) {
        if tagName == "TabView" {
            shownTab = previous.shownTab
            if attributes["selection"] == previous.attributes["selection"], controlState != previous.controlState {
                stateOfEngine = stateOfEngine ?? controlState
                controlState = previous.controlState
            }
        } else if tagName == "NavigationSplitView", [nil, previous.preferredColumn].contains(preferredColumn) {
            shownColumn = previous.shownColumn
        }
    }

    /// The same page in new nodes, which have the same views.
    func copy() -> FyreNode {
        let copy = copyWithoutChildren(parent: nil)
        var stack = [(original: self, copy: copy)]
        while let (original, copy) = stack.popLast() {
            copy.rawChildren = original.rawChildren.map { child in
                let childCopy = child.copyWithoutChildren(parent: copy)
                stack.append((child, childCopy))
                return childCopy
            }
        }
        return copy
    }

    func copyWithoutChildren(parent: FyreNode?) -> FyreNode {
        let copy = FyreNode(
            id: id,
            kind: kind,
            tagName: tagName,
            textValue: textValue,
            attributes: attributes,
            controlState: controlState,
            interactionStates: interactionStates,
            resolvedStyleStatements: resolvedStyleStatements,
            preparedModifiers: preparedModifiers,
            parent: parent,
            secrets: secrets
        )
        copy.takeView(of: self)
        copy.isClientStack = isClientStack
        copy.treePaintOrder = treePaintOrder
        copy.outboundEditRevision = outboundEditRevision
        copy.acknowledgedEditRevision = acknowledgedEditRevision
        copy.serverControlSyncRevision = serverControlSyncRevision
        copy.textHashBeforeEdit = textHashBeforeEdit
        copy.toldValues = toldValues
        return copy
    }

    /// Forgets the password or another secret in this element. A field shows as many dots as before.
    func hideSecrets() {
        let hiddenState = secrets.hide(in: controlState, of: tagName, attributes: attributes)
        if controlState != hiddenState { controlState = hiddenState }
        let hiddenAttributes = attributesWithoutSecrets
        if attributes != hiddenAttributes { attributes = hiddenAttributes }
        textHashBeforeEdit = nil
    }

    private var attributesWithoutSecrets: [String: String] {
        secrets.hide(in: attributes, of: tagName)
    }
}

extension FyreNode: CustomReflectable {
    /// What `dump` and the debugger show.
    public nonisolated var customMirror: Mirror {
        guard Thread.isMainThread else { return Mirror(self, children: ["id": id, "tagName": tagName]) }
        let (attributes, controlState, textValue) = MainActor.assumeIsolated {
            (attributesWithoutSecrets, controlState, textValue)
        }
        return Mirror(self, children: [
            "id": id,
            "kind": kind,
            "tagName": tagName,
            "textValue": textValue,
            "attributes": attributes,
            "controlState": controlState,
            "children": rawChildren,
        ])
    }
}

extension Character {
    /// Whether VML counts this as white space. A non-breaking space is a text like any other.
    var isVMLWhitespace: Bool { isASCII && isWhitespace }
}
