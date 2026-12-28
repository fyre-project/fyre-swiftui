import Foundation

/// Unique identifier for a browser tab managed by a ``FyreEngineHost``.
public typealias FyreTabID = UInt64

/// Unique identifier for a DOM/VML node within a tab's document tree.
public typealias FyreNodeID = UInt64

/// The structural kind of a node in a ``FyreSubtreeNode`` tree.
public enum FyreNodeKind: UInt8, Sendable, Equatable, Hashable {
    case document
    case element
    case text
    case comment
    case documentType
    case documentFragment
    case template
}

/// Bitmask of interactive and pseudo-class states currently active on a node.
public struct FyreInteractionStates: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let hover = FyreInteractionStates(rawValue: 1 << 0)
    public static let active = FyreInteractionStates(rawValue: 1 << 1)
    public static let focus = FyreInteractionStates(rawValue: 1 << 2)
    public static let focusVisible = FyreInteractionStates(rawValue: 1 << 3)
    public static let disabled = FyreInteractionStates(rawValue: 1 << 4)
    public static let checked = FyreInteractionStates(rawValue: 1 << 5)
}

/// The modifiers that a rule can give an element without a change of the page, for example under the pointer.
/// Bit n stands for the name with index n in ``FyreDialectManifest/preparedModifiers``.
public struct FyrePreparedModifiers: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }
}

/// Typed live control state synchronized between the engine and native UI controls.
public enum FyreControlState: Sendable, Equatable, Codable {
    case none
    case text(value: String, selectionStart: Int? = nil, selectionEnd: Int? = nil)
    case checked(Bool)
    case selection(values: [String])
    case numeric(value: Double, min: Double? = nil, max: Double? = nil, step: Double? = nil)
    case date(iso8601: String)
    case multiDate(iso8601Values: [String])
    case color(cssValue: String)
    /// The files of a control with which the user chooses files, by the `id` of their records.
    case files([String])
    /// The value of a control with a type of its own, written as JSON. Empty for no value.
    case json(String)
}

extension FyreControlState: CustomReflectable {
    /// What `print` and `dump` show. A state does not know its field, so it shows no text: that can be a password.
    public var customMirror: Mirror {
        let value: Any? = switch self {
        case .none: nil
        case .text: "•••"
        case .checked(let isChecked): isChecked
        case .selection(let values): values
        case .numeric(let value, let min, let max, let step): (value: value, min: min, max: max, step: step)
        case .date(let date): date
        case .multiDate(let dates): dates
        case .color(let color): color
        case .files(let ids): ids
        case .json: "•••"
        }
        return Mirror(self, unlabeledChildren: [value].compactMap(\.self), displayStyle: .enum)
    }
}

/// Immutable snapshot of a node and its descendant subtree emitted in a ``RenderCommit``.
///
/// Children are stored inside a reference-counted box with an iterative `deinit` so
/// dropping deeply nested trees (depth 2,000+) on 512 KB cooperative pool threads
/// never triggers recursive destructor stack overflows (`SIGBUS`).
public struct FyreSubtreeNode: Sendable, Equatable {
    private final class ChildrenBox: @unchecked Sendable {
        var children: [FyreSubtreeNode]

        init(_ children: [FyreSubtreeNode]) {
            self.children = children
        }

        deinit {
            guard !children.isEmpty else { return }
            var stack: [ChildrenBox] = []
            var current = children
            children.removeAll(keepingCapacity: false)
            for child in current {
                if let box = child.childrenBox {
                    stack.append(box)
                }
            }
            current.removeAll(keepingCapacity: false)

            while var box = stack.popLast() {
                if isKnownUniquelyReferenced(&box) {
                    var nested = box.children
                    box.children.removeAll(keepingCapacity: false)
                    for child in nested {
                        if let childBox = child.childrenBox {
                            stack.append(childBox)
                        }
                    }
                    nested.removeAll(keepingCapacity: false)
                }
            }
        }
    }

    public let id: FyreNodeID
    public let kind: FyreNodeKind
    public let tagName: String
    public let textValue: String
    public let attributes: [String: String]
    public let controlState: FyreControlState
    public let interactionStates: FyreInteractionStates
    /// Pre-split, `var()`/`attr()`-resolved VSS modifier statements emitted by the engine
    /// (VSS §12.1), or `nil` when styles were not pre-resolved by the engine.
    public let resolvedStyleStatements: [String]?
    /// The modifiers that a rule can give the element while it is there.
    public let preparedModifiers: FyrePreparedModifiers
    private let childrenBox: ChildrenBox?

    public var children: [FyreSubtreeNode] {
        childrenBox?.children ?? []
    }

    public init(
        id: FyreNodeID,
        kind: FyreNodeKind,
        tagName: String = "",
        textValue: String = "",
        attributes: [String: String] = [:],
        controlState: FyreControlState = .none,
        interactionStates: FyreInteractionStates = [],
        resolvedStyleStatements: [String]? = nil,
        preparedModifiers: FyrePreparedModifiers = [],
        children: [FyreSubtreeNode] = []
    ) {
        self.id = id
        self.kind = kind
        self.tagName = tagName
        self.textValue = textValue
        self.attributes = attributes
        self.controlState = controlState
        self.interactionStates = interactionStates
        self.resolvedStyleStatements = resolvedStyleStatements
        self.preparedModifiers = preparedModifiers
        self.childrenBox = children.isEmpty ? nil : ChildrenBox(children)
    }

    /// Iterative equality comparison that avoids call-stack recursion on deep trees.
    public static func == (lhs: FyreSubtreeNode, rhs: FyreSubtreeNode) -> Bool {
        var stack: [(FyreSubtreeNode, FyreSubtreeNode)] = [(lhs, rhs)]
        while let (a, b) = stack.popLast() {
            guard a.id == b.id,
                  a.kind == b.kind,
                  a.tagName == b.tagName,
                  a.textValue == b.textValue,
                  a.attributes == b.attributes,
                  a.controlState == b.controlState,
                  a.interactionStates == b.interactionStates,
                  a.resolvedStyleStatements == b.resolvedStyleStatements,
                  a.preparedModifiers == b.preparedModifiers
            else {
                return false
            }
            if a.childrenBox === b.childrenBox {
                continue
            }
            guard let lhsBox = a.childrenBox, let rhsBox = b.childrenBox else {
                let lhsEmpty = a.childrenBox?.children.isEmpty ?? true
                let rhsEmpty = b.childrenBox?.children.isEmpty ?? true
                if lhsEmpty && rhsEmpty {
                    continue
                }
                return false
            }
            let lhsChildren = lhsBox.children
            let rhsChildren = rhsBox.children
            guard lhsChildren.count == rhsChildren.count else {
                return false
            }
            for index in lhsChildren.indices.reversed() {
                stack.append((lhsChildren[index], rhsChildren[index]))
            }
        }
        return true
    }
}

extension FyreSubtreeNode: CustomReflectable {
    /// What `print` and `dump` show. A node does not know which attribute holds its value, and that can be a password. So a
    /// control only says which attributes it has.
    public var customMirror: Mirror {
        // No attribute holds the files of a control.
        let hasValue = switch controlState {
        case .none, .files: false
        default: true
        }
        return Mirror(self, children: [
            "id": id,
            "kind": kind,
            "tagName": tagName,
            "textValue": textValue,
            "attributes": hasValue ? attributes.mapValues { _ in "•••" } : FyreSecrets().hide(in: attributes, of: tagName),
            "controlState": controlState,
            "interactionStates": interactionStates,
            "resolvedStyleStatements": resolvedStyleStatements as Any,
            "childrenBox": childrenBox as Any,
        ], displayStyle: .struct)
    }
}

/// Target alignment anchor for programmatic `element.scrollIntoView(...)` commands.
public enum FyreScrollAnchor: String, Sendable, Equatable, Hashable {
    case top
    case center
    case bottom
    case leading
    case trailing
    case nearest
}

/// A page as the engine sends it.
public struct FyreDocument: Sendable, Equatable {
    /// A screen from the `<head>` that is shown while the page itself cannot be.
    public struct LifecycleTemplate: Sendable, Equatable {
        public let kind: FyreLifecycleTemplateKind
        public let presentation: FyreLifecyclePresentation
        /// Every element in it has its finished styles, so it needs no stylesheet.
        public let root: FyreSubtreeNode

        public init(
            kind: FyreLifecycleTemplateKind,
            presentation: FyreLifecyclePresentation = .automatic,
            root: FyreSubtreeNode
        ) {
            self.kind = kind
            self.presentation = presentation
            self.root = root
        }
    }

    /// The address of the page. ``lifecycleTemplates`` belong to its site.
    public let url: URL
    public let title: String?
    /// Whether the page did not come from its site just now. Then it changes nothing in the saved screens.
    public let isFromCache: Bool
    /// Whether the screens that were saved for this site before go away.
    public let clearsSavedTemplates: Bool
    public let lifecycleTemplates: [LifecycleTemplate]
    public let root: FyreSubtreeNode

    public init(
        url: URL,
        title: String? = nil,
        isFromCache: Bool = false,
        clearsSavedTemplates: Bool = false,
        lifecycleTemplates: [LifecycleTemplate] = [],
        root: FyreSubtreeNode
    ) {
        self.url = url
        self.title = title
        self.isFromCache = isFromCache
        self.clearsSavedTemplates = clearsSavedTemplates
        self.lifecycleTemplates = lifecycleTemplates
        self.root = root
    }
}

/// Atomic mutation operation applied to a tab's rendered document tree.
public enum RenderOp: Sendable, Equatable {
    case resetDocument(FyreDocument)
    case insertSubtree(parentID: FyreNodeID, previousSiblingID: FyreNodeID?, node: FyreSubtreeNode)
    case removeNode(nodeID: FyreNodeID)
    case setAttribute(nodeID: FyreNodeID, name: String, value: String)
    case removeAttribute(nodeID: FyreNodeID, name: String)
    case setText(nodeID: FyreNodeID, text: String)
    case setControlState(nodeID: FyreNodeID, state: FyreControlState, acknowledgedEditRevision: UInt64 = 0)
    case setFocus(nodeID: FyreNodeID?)
    case setInteractionStates(nodeID: FyreNodeID, states: FyreInteractionStates)
    case scrollTo(nodeID: FyreNodeID, x: Double, y: Double, animated: Bool = false)
    case scrollIntoView(nodeID: FyreNodeID, anchor: FyreScrollAnchor = .center, animated: Bool = false)
    /// Sets pre-split, `var()`/`attr()`-resolved VSS modifier statements on `nodeID` (VSS §12.1).
    case setResolvedStyles(nodeID: FyreNodeID, statements: [String]?)
    /// Sets resolved VSS modifier statements on `nodeID` by indexing into ``RenderCommit/styleTable``.
    case setInternedStyles(nodeID: FyreNodeID, indices: [Int])
    /// Says anew which modifiers a rule can give the element while it is there.
    case setPreparedModifiers(nodeID: FyreNodeID, modifiers: FyrePreparedModifiers)

    /// Replaces the page with elements that have no address, as in a test.
    public static func resetDocument(root: FyreSubtreeNode) -> RenderOp {
        .resetDocument(FyreDocument(url: URL(string: "about:blank")!, root: root))
    }
}

/// Ordered, atomic batch of ``RenderOp`` mutations emitted for a tab.
public struct RenderCommit: Sendable, Equatable {
    public let tabID: FyreTabID
    public let sequence: UInt64
    public let timestampNanoseconds: UInt64
    /// The animation in which the whole commit runs, written as in a style, such as `.bouncy`.
    public let animation: String?
    public let ops: [RenderOp]
    /// Optional interned VSS modifier statement table referenced by ``RenderOp/setInternedStyles(nodeID:indices:)``.
    public let styleTable: [String]

    public init(
        tabID: FyreTabID,
        sequence: UInt64,
        timestampNanoseconds: UInt64 = DispatchTime.now().uptimeNanoseconds,
        animation: String? = nil,
        ops: [RenderOp],
        styleTable: [String] = []
    ) {
        self.tabID = tabID
        self.sequence = sequence
        self.timestampNanoseconds = timestampNanoseconds
        self.animation = animation
        self.ops = ops
        self.styleTable = styleTable
    }
}

/// How the client shows a new entry of the history. Without a hint, it comes in place of the last one, without a transition.
public enum FyrePresentationHint: String, Codable, Sendable, Equatable, Hashable {
    case push
    case replace
    case sheet
    case fullScreenCover
    case popToRoot
}

/// Classification of a navigation lifecycle transition.
public enum FyreNavigationKind: String, Sendable, Equatable, Hashable {
    case committed
    case sameDocumentPush
    case sameDocumentReplace
    case sameDocumentTraverse
}

/// Navigation state update emitted by a ``FyreEngineHost``.
public struct FyreNavigationEvent: Sendable, Equatable {
    public let tabID: FyreTabID
    public let kind: FyreNavigationKind
    public let url: URL
    public let title: String?
    public let entryIndex: Int
    public let entryKey: String
    public let presentationHint: FyrePresentationHint?
    /// Whether this is the page that the user has left, with the same elements and the same node IDs.
    public let isRestored: Bool
    /// The link that has led to this new entry, or the button that has sent the form. It belongs to the page before.
    public let sourceNodeID: FyreNodeID?

    public init(
        tabID: FyreTabID,
        kind: FyreNavigationKind,
        url: URL,
        title: String? = nil,
        entryIndex: Int = 0,
        entryKey: String = "",
        presentationHint: FyrePresentationHint? = nil,
        isRestored: Bool = false,
        sourceNodeID: FyreNodeID? = nil
    ) {
        self.tabID = tabID
        self.kind = kind
        self.url = url
        self.title = title
        self.entryIndex = entryIndex
        self.entryKey = entryKey
        self.presentationHint = presentationHint
        self.isRestored = isRestored
        self.sourceNodeID = sourceNodeID
    }
}

/// A tab begins to load a page. The one in front stays until it is there, and the user can still use it.
public struct FyreNavigationStart: Sendable, Equatable {
    public let tabID: FyreTabID
    /// After a redirect, the page has another address than this one.
    public let url: URL
    /// The entry of a step through the history, or of a page that loads again. `nil` for a new page.
    public let entryKey: String?
    /// How the page opens, as in its ``FyreNavigationEvent``.
    public let presentationHint: FyrePresentationHint?
    /// The link that leads to the page, or the button that has sent the form.
    public let sourceNodeID: FyreNodeID?

    public init(
        tabID: FyreTabID,
        url: URL,
        entryKey: String? = nil,
        presentationHint: FyrePresentationHint? = nil,
        sourceNodeID: FyreNodeID? = nil
    ) {
        self.tabID = tabID
        self.url = url
        self.entryKey = entryKey
        self.presentationHint = presentationHint
        self.sourceNodeID = sourceNodeID
    }
}

/// Why a page does not come that a tab has begun to load.
public enum FyreNavigationAbortReason: UInt8, Sendable, Equatable {
    /// Something newer takes its place: another page, a step through the history or another website.
    case superseded
    /// The client or a script has stopped it.
    case stopped
    /// The server has nothing to show.
    case noPage
    /// The server has sent a file, see ``FyreFileOffer``.
    case file
    /// The page cannot load, see ``FyreNavigationFailure``.
    case failure
    /// The server leads to another website, see ``FyreOpenURLRequest``.
    case otherWebsite
}

/// Kind of modal dialog requested by the engine.
public enum FyreDialogKind: Sendable, Equatable {
    case alert(message: String)
    case confirm(message: String)
    case prompt(message: String, defaultText: String)
    /// Whether to leave the page, although changes can be lost. As the next one, this does not come from the page, so the client
    /// asks in its own words.
    case leavePage
    /// Whether to send the data of a form a second time. An order, for example, could then happen twice.
    case sendAgain
}

/// Modal dialog request awaiting a ``FyreDialogResponse`` from the UI layer.
public struct FyreDialogRequest: Sendable, Identifiable, Equatable {
    public let id: UInt64
    public let tabID: FyreTabID
    /// The site that asks, such as `https://app.example`, or `null` for a page without one.
    public let origin: String
    public let kind: FyreDialogKind

    public init(id: UInt64, tabID: FyreTabID, origin: String = "null", kind: FyreDialogKind) {
        self.id = id
        self.tabID = tabID
        self.origin = origin
        self.kind = kind
    }
}

/// User response to a ``FyreDialogRequest``.
public enum FyreDialogResponse: Sendable, Equatable {
    case accepted(text: String?)
    case dismissed
}

/// An address that a page wants to open outside of its tab.
public struct FyreOpenURLRequest: Sendable, Equatable {
    public enum Target: UInt8, Sendable, Equatable {
        case browser
        case newWindow
    }

    public let tabID: FyreTabID
    public let url: URL
    public let target: Target
    /// Whether the user has just tapped or pressed a key.
    public let hasUserActivation: Bool
    /// Every address with the same name comes into the same window. Without a name, each one gets a new window.
    public let windowName: String?
    /// The third argument of `window.open` as the script has written it, such as `width=400,height=600`. Empty if there was none.
    public let windowFeatures: String

    public init(
        tabID: FyreTabID, url: URL, target: Target, hasUserActivation: Bool, windowName: String? = nil, windowFeatures: String = ""
    ) {
        self.tabID = tabID
        self.url = url
        self.target = target
        self.hasUserActivation = hasUserActivation
        self.windowName = windowName
        self.windowFeatures = windowFeatures
    }
}

/// A call from a page to a native function or a capability of the app. Every call gets one ``FyreCallResponse``.
public struct FyreCall: Sendable, Identifiable, Equatable {
    public let id: UInt64
    public let tabID: FyreTabID
    /// The element whose method was called, or `0`.
    public let nodeID: FyreNodeID
    /// The site that calls, such as `https://app.example`, or `null` for a page without one.
    public let origin: String
    /// The address of the page.
    public let url: URL
    /// Whether the user has just tapped or pressed a key.
    public let hasUserActivation: Bool
    /// The name of the native function, or the ID of the capability.
    public let target: String
    /// The method of the capability. Empty for a native function.
    public let method: String
    /// `null` if the page passes nothing.
    public let argumentJSON: String

    public init(
        id: UInt64,
        tabID: FyreTabID,
        nodeID: FyreNodeID = 0,
        origin: String,
        url: URL,
        hasUserActivation: Bool = false,
        target: String,
        method: String = "",
        argumentJSON: String = "null"
    ) {
        self.id = id
        self.tabID = tabID
        self.nodeID = nodeID
        self.origin = origin
        self.url = url
        self.hasUserActivation = hasUserActivation
        self.target = target
        self.method = method
        self.argumentJSON = argumentJSON
    }
}

/// Why a ``FyreCall`` failed. The page gets it as a `DOMException`.
public struct FyreCallError: Error, Sendable, Equatable {
    public enum Name: String, Sendable, Equatable, CaseIterable {
        /// Nothing is registered under this name, or the capability has no such method.
        case notFound = "NotFoundError"
        /// The page may not make this call, or the user or the system has refused.
        case notAllowed = "NotAllowedError"
        /// The argument is not what the call expects.
        case data = "DataError"
        /// The device has no such hardware, or it gives no value right now.
        case notReadable = "NotReadableError"
        /// The native code failed.
        case operation = "OperationError"
    }

    public let name: Name
    public let message: String

    public init(_ name: Name, _ message: String) {
        self.name = name
        self.message = message
    }
}

/// The answer to a ``FyreCall``.
public enum FyreCallResponse: Sendable, Equatable {
    case value(json: String)
    case error(FyreCallError)
    /// The page gets an `ArrayBuffer`.
    case bytes(Data)
}

/// A ``FyreDialogRequest`` or a ``FyreCall`` that needs no answer any more, for example because its page is gone.
public struct FyreCancelledRequest: Sendable, Equatable {
    public enum Kind: UInt8, Sendable, Equatable {
        case dialog
        case call
    }

    public let tabID: FyreTabID
    public let kind: Kind
    public let id: UInt64

    public init(tabID: FyreTabID, kind: Kind, id: UInt64) {
        self.tabID = tabID
        self.kind = kind
        self.id = id
    }
}

/// The controls of a form that have a wrong value.
public struct FyreInvalidControls: Sendable, Equatable {
    public struct Control: Sendable, Equatable {
        public let nodeID: FyreNodeID
        /// What to tell the user about it.
        public let message: String

        public init(nodeID: FyreNodeID, message: String) {
            self.nodeID = nodeID
            self.message = message
        }
    }

    public let tabID: FyreTabID
    /// In the order of the page. Without any, the message on the screen goes.
    public let controls: [Control]

    public init(tabID: FyreTabID, controls: [Control]) {
        self.tabID = tabID
        self.controls = controls
    }
}

/// A form with `method="dialog"` closes the sheet or the dialog around it.
public struct FyreDismissal: Sendable, Equatable {
    public let tabID: FyreTabID
    /// The form.
    public let nodeID: FyreNodeID
    /// The `value` of its submit button, if it has one.
    public let returnValue: String?

    public init(tabID: FyreTabID, nodeID: FyreNodeID, returnValue: String? = nil) {
        self.tabID = tabID
        self.nodeID = nodeID
        self.returnValue = returnValue
    }
}

/// A file with which a server has answered instead of a page (client-spec 9.6).
public struct FyreFileOffer: Sendable, Identifiable, Equatable {
    public let id: UInt64
    public let tabID: FyreTabID
    /// Where the file comes from, after all redirects.
    public let url: URL
    /// The name that the server has chosen, or an empty text. It is no path, and has no signs that nobody sees.
    public let name: String
    /// The MIME type, such as `application/pdf`.
    public let mimeType: String
    /// The number of bytes, if the server has said it.
    public let size: UInt64?
    /// Whether the server wants the user to save the file.
    public let isAttachment: Bool
    /// Whether the user had just tapped or pressed a key when the navigation began.
    public let hasUserActivation: Bool

    public init(
        id: UInt64,
        tabID: FyreTabID,
        url: URL,
        name: String,
        mimeType: String,
        size: UInt64? = nil,
        isAttachment: Bool = false,
        hasUserActivation: Bool = true
    ) {
        self.id = id
        self.tabID = tabID
        self.url = url
        self.name = name
        self.mimeType = mimeType
        self.size = size
        self.isAttachment = isAttachment
        self.hasUserActivation = hasUserActivation
    }
}

/// How much of a ``FyreFileOffer`` is on the disk.
public struct FyreFileProgress: Sendable, Equatable {
    public enum State: UInt8, Sendable, Equatable {
        case loading
        case complete
        /// The connection is lost. What has come stays there, and the engine can go on with
        /// ``FyreEngineHost/retryFile(id:)``.
        case brokenOff
        /// The disk is full, for example. Nothing stays there.
        case notWritten
    }

    public let id: UInt64
    public let tabID: FyreTabID
    /// The number of bytes. It gets smaller if the engine has to start again.
    public let received: UInt64
    public let state: State

    public init(id: UInt64, tabID: FyreTabID, received: UInt64, state: State) {
        self.id = id
        self.tabID = tabID
        self.received = received
        self.state = state
    }
}

/// A file that a page shows. The client asks the engine for it, because only the engine knows what the page may load.
public struct FyreResourceRequest: Sendable, Equatable, Identifiable {
    public enum Kind: UInt8, Sendable, Equatable, CaseIterable {
        case image
        case font
        /// A 3D model.
        case model
        /// Also the playlist of a stream (HLS).
        case video
        /// What a playlist names: a part of the stream, a key or another playlist.
        case part
    }

    /// Some of the bytes of a video.
    public struct Range: Sendable, Equatable {
        public let offset: UInt64
        /// `nil` for everything from there on.
        public let length: UInt64?

        public init(offset: UInt64, length: UInt64? = nil) {
            self.offset = offset
            self.length = length
        }
    }

    /// A number of the client. No other file that still loads has it.
    public let id: UInt64
    /// The element that shows the file, or the root of the page for the font of a stylesheet. So the engine knows which page wants it.
    /// `0` stands for a screen of the app.
    public let nodeID: FyreNodeID
    public let kind: Kind
    public let url: URL
    /// The types that the client can use, as in the header `Accept`. An empty text stands for all.
    public let accept: String
    /// A file with more bytes than this ends.
    public let maxBytes: UInt64?
    /// The ``FyreResourceAnswer/version`` of the file that the client still has from this address.
    public let knownVersion: String?
    public let range: Range?

    public init(
        id: UInt64,
        nodeID: FyreNodeID,
        kind: Kind,
        url: URL,
        accept: String = "",
        maxBytes: UInt64? = nil,
        knownVersion: String? = nil,
        range: Range? = nil
    ) {
        self.id = id
        self.nodeID = nodeID
        self.kind = kind
        self.url = url
        self.accept = accept
        self.maxBytes = maxBytes
        self.knownVersion = knownVersion
        self.range = range
    }
}

/// What the client needs to show a website inside of a page. The rules for it are those of an `<iframe>` in a browser.
public struct FyreWebFrame: Sendable, Equatable {
    /// The full address.
    public let url: URL
    /// What the server of the page says about websites inside of it, as in the header `Content-Security-Policy`, such as
    /// `frame-src 'self' https://parcels.example`. The web view checks each redirect and each link inside with it.
    public let policy: String
    /// What the website hears about the page, as in the header `Referrer-Policy`, such as `no-referrer`. Empty if the server says nothing.
    public let referrerPolicy: String

    public init(url: URL, policy: String = "", referrerPolicy: String = "") {
        self.url = url
        self.policy = policy
        self.referrerPolicy = referrerPolicy
    }
}

/// What becomes of a ``FyreResourceRequest``: first the answer of the server, then the bytes in pieces, and then the end.
public struct FyreResourceEvent: Sendable, Equatable {
    public enum Part: Sendable, Equatable {
        case answer(FyreResourceAnswer)
        /// The next bytes.
        case bytes(Data)
        /// The file is complete.
        case end
        /// Nothing more comes, and there is no file or only a part of it.
        case failure(FyreResourceFailure)
    }

    public let id: UInt64
    public let tabID: FyreTabID
    public let part: Part

    public init(id: UInt64, tabID: FyreTabID, part: Part) {
        self.id = id
        self.tabID = tabID
        self.part = part
    }
}

/// What a server says about a file before its bytes come.
public struct FyreResourceAnswer: Sendable, Equatable {
    /// Where the file comes from, after all redirects. `nil` for one that is in the address itself.
    public let url: URL?
    /// What it means is up to the client. With 304, the client still has this file, and no bytes come.
    public let status: Int
    /// The MIME type, such as `image/png`, or an empty text.
    public let mimeType: String
    /// The number of bytes of the whole file, if the server has said it.
    public let size: UInt64?
    /// The place of the first byte that comes.
    public let offset: UInt64
    /// What the server calls exactly this file, if it has a name for it.
    public let version: String?
    /// `false` after `Cache-Control: no-store`. Then the client uses the file for no other page.
    public let mayBeKept: Bool

    public init(
        url: URL?,
        status: Int = 200,
        mimeType: String = "",
        size: UInt64? = nil,
        offset: UInt64 = 0,
        version: String? = nil,
        mayBeKept: Bool = true
    ) {
        self.url = url
        self.status = status
        self.mimeType = mimeType
        self.size = size
        self.offset = offset
        self.version = version
        self.mayBeKept = mayBeKept
    }
}

/// Why a file has not come, or not all of it.
public enum FyreResourceFailure: UInt8, Sendable, Equatable {
    /// Nobody answers, or the connection has broken.
    case noAnswer
    /// The page may not load it. The console says why.
    case notAllowed
    /// It has more than ``FyreResourceRequest/maxBytes``.
    case tooLarge
    /// The engine has checked a font and found a mistake in it. The console says where.
    case damaged
}

/// How long the engine wants to know where the elements of a tab are.
public enum FyreMeasurementMode: UInt8, Sendable, Equatable {
    case stop
    case once
    case untilStopped
}

/// Severity level for console messages emitted by a ``FyreEngineHost``.
public enum FyreConsoleLevel: String, Sendable, Equatable {
    case debug
    case log
    case info
    case warning
    case error
}

/// Keyboard modifier flags for ``FyreInputEvent/key(nodeID:key:code:isDown:modifiers:)``.
public struct FyreKeyModifiers: OptionSet, Sendable, Equatable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let shift = FyreKeyModifiers(rawValue: 1 << 0)
    public static let control = FyreKeyModifiers(rawValue: 1 << 1)
    public static let option = FyreKeyModifiers(rawValue: 1 << 2)
    public static let command = FyreKeyModifiers(rawValue: 1 << 3)
    public static let `repeat` = FyreKeyModifiers(rawValue: 1 << 4)
}

/// Composition lifecycle phase for IME text input events.
public enum FyreIMEPhase: String, Sendable, Equatable {
    case start
    case update
    case end
    case cancel
}

/// Strictly unidirectional user interaction event dispatched from the UI layer to a ``FyreEngineHost``
/// (`InputEvent` tags `0..6` on the wire).
public enum FyreInputEvent: Sendable, Equatable {
    case activate(nodeID: FyreNodeID)
    /// `isFinal` says that the user is done with this change, for example by leaving the text field. Without `isFromUser`, the client only says
    /// what a control shows already, such as the tab that has stayed selected from the page before. The page hears no event then.
    case editControl(nodeID: FyreNodeID, state: FyreControlState, editRevision: UInt64 = 0, isFinal: Bool = false, isFromUser: Bool = true)
    /// The view of a form control says that what the user has entered is wrong, as `setValidity()` of a browser does, or with
    /// `nil` that nothing is. A form treats it as a message of `setCustomValidity()`.
    case setValidity(nodeID: FyreNodeID, message: String?)
    case key(nodeID: FyreNodeID?, key: String, code: String, isDown: Bool, modifiers: FyreKeyModifiers)
    case ime(nodeID: FyreNodeID, phase: FyreIMEPhase, text: String)
    case focus(nodeID: FyreNodeID?)
    case hover(nodeID: FyreNodeID, isHovering: Bool)
    /// `isFromUser` says that a tap, a gesture or a key has just caused it.
    case customEvent(nodeID: FyreNodeID, name: String, detailJSON: String?, isFromUser: Bool = false)
}

/// Preferred appearance color scheme reported to the engine.
public enum FyreColorScheme: String, Sendable, Equatable {
    case light
    case dark
}

/// Viewport dimensions and display characteristics for a tab.
public struct FyreViewportMetrics: Sendable, Equatable {
    public var width: Double
    public var height: Double
    public var scaleFactor: Double
    public var refreshRateHz: Double

    public init(
        width: Double = 0,
        height: Double = 0,
        scaleFactor: Double = 1,
        refreshRateHz: Double = 60
    ) {
        self.width = width
        self.height = height
        self.scaleFactor = scaleFactor
        self.refreshRateHz = refreshRateHz
    }
}

/// Physical TRBL CSS Environment Variables Level 1 insets exposed to layout and stylesheets
/// (order on the wire: top, right, bottom, left, keyboard_height).
public struct FyreCSSEnv: Sendable, Equatable {
    public var safeAreaTop: Double
    public var safeAreaRight: Double
    public var safeAreaBottom: Double
    public var safeAreaLeft: Double
    public var keyboardHeight: Double

    public init(
        safeAreaTop: Double = 0,
        safeAreaRight: Double = 0,
        safeAreaBottom: Double = 0,
        safeAreaLeft: Double = 0,
        keyboardHeight: Double = 0
    ) {
        self.safeAreaTop = safeAreaTop
        self.safeAreaRight = safeAreaRight
        self.safeAreaBottom = safeAreaBottom
        self.safeAreaLeft = safeAreaLeft
        self.keyboardHeight = keyboardHeight
    }
}

/// System memory pressure notification level.
public enum FyreMemoryPressureLevel: Sendable, Equatable {
    case warning
    case critical
}

/// Platform-independent 2D rectangle in logical viewport points.
public struct FyreRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let zero = FyreRect(x: 0, y: 0, width: 0, height: 0)

    public init(x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Returns `true` when `(px, py)` lies within the half-open bounds `[x, x + width) × [y, y + height)`.
    public func contains(x px: Double, y py: Double) -> Bool {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              px.isFinite, py.isFinite,
              width > 0, height > 0 else {
            return false
        }
        return px >= x && (px - x) < width && py >= y && (py - y) < height
    }
}

/// Where a scroll view is, and how much of its content fits in it.
///
/// The offset is `0` at the start, and the viewport is the part that no bar covers. So a scroll to an offset from here leads
/// to the same place.
public struct FyreScrollMetrics: Sendable, Equatable {
    public var offsetX: Double
    public var offsetY: Double
    public var contentWidth: Double
    public var contentHeight: Double
    public var viewportWidth: Double
    public var viewportHeight: Double

    public init(
        offsetX: Double = 0,
        offsetY: Double = 0,
        contentWidth: Double = 0,
        contentHeight: Double = 0,
        viewportWidth: Double = 0,
        viewportHeight: Double = 0
    ) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.contentWidth = contentWidth
        self.contentHeight = contentHeight
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
    }
}

// MARK: - Remote & CSS @font-face Types

/// CSS Fonts Level 4 numeric font weight (`100`–`900`).
public enum FyreFontWeight: Int, Sendable, Equatable, Hashable, Comparable, CaseIterable {
    case ultraLight = 100
    case thin = 200
    case light = 300
    case regular = 400
    case medium = 500
    case semibold = 600
    case bold = 700
    case heavy = 800
    case black = 900

    public static func < (lhs: FyreFontWeight, rhs: FyreFontWeight) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Parses CSS numeric (`"100"`–`"900"`) or keyword (`"normal"`, `"bold"`, `"semibold"`, etc.) weights.
    public init?(cssValue: String) {
        let token = cssValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let numeric = Int(token) {
            let clamped = min(max(numeric, 100), 900)
            let snapped = ((clamped + 50) / 100) * 100
            self.init(rawValue: min(max(snapped, 100), 900))
            return
        }
        switch token {
        case "ultralight", "ultra-light", "extralight", "extra-light":
            self = .ultraLight
        case "thin":
            self = .thin
        case "light":
            self = .light
        case "normal", "regular", "book":
            self = .regular
        case "medium":
            self = .medium
        case "semibold", "semi-bold", "demibold", "demi-bold":
            self = .semibold
        case "bold":
            self = .bold
        case "heavy", "extrabold", "extra-bold":
            self = .heavy
        case "black", "ultrabold", "ultra-bold":
            self = .black
        default:
            return nil
        }
    }
}

/// CSS `font-style` classification for `@font-face` matching.
public enum FyreFontStyle: String, Sendable, Equatable, Hashable, CaseIterable {
    case normal
    case italic
    case oblique

    public var isSlanted: Bool {
        self == .italic || self == .oblique
    }

    public init?(cssValue: String) {
        let token = cssValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch token {
        case "normal", "upright":
            self = .normal
        case "italic":
            self = .italic
        case "oblique":
            self = .oblique
        default:
            return nil
        }
    }
}

/// CSS `font-display` loading behavior for remote web fonts.
public enum FyreFontDisplay: String, Sendable, Equatable, Hashable, CaseIterable {
    case auto
    case block
    case swap
    case fallback
    case optional

    public init?(cssValue: String) {
        self.init(rawValue: cssValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

/// Declarative CSS `@font-face` descriptor pairing an author-chosen CSS family alias
/// with its weight, style, `font-display` policy, and optional remote source URL.
public struct FyreFontFaceDescriptor: Sendable, Equatable, Hashable {
    public let family: String
    public var sourceURL: URL?
    public let weight: FyreFontWeight
    public let style: FyreFontStyle
    public let display: FyreFontDisplay

    public init(
        family: String,
        sourceURL: URL? = nil,
        weight: FyreFontWeight = .regular,
        style: FyreFontStyle = .normal,
        display: FyreFontDisplay = .swap
    ) {
        self.family = family
        self.sourceURL = sourceURL
        self.weight = weight
        self.style = style
        self.display = display
    }
}

/// Font face declaration emitted by Crane (or a mock host) to the native renderer.
///
/// When ``data`` is provided (e.g. pre-fetched and WOFF/WOFF2-decompressed SFNT bytes from Crane),
/// the renderer registers those bytes immediately; when ``data`` is `nil`, the renderer loads
/// ``descriptor/sourceURL`` with ``FyreEngineHost/loadResource(tabID:request:)``.
public struct FyreFontFacePayload: Sendable, Equatable {
    /// The tab whose page declares the font.
    public let tabID: FyreTabID
    /// Originating `<FontFace>` element node ID (`0` for CSS `@font-face` rules).
    public let nodeID: FyreNodeID
    public var descriptor: FyreFontFaceDescriptor
    public let data: Data?

    public init(
        tabID: FyreTabID,
        nodeID: FyreNodeID = 0,
        descriptor: FyreFontFaceDescriptor,
        data: Data? = nil
    ) {
        self.tabID = tabID
        self.nodeID = nodeID
        self.descriptor = descriptor
        self.data = data
    }
}

// MARK: - VML §3.3 Head Lifecycle Templates & PWA Connection State

/// Lifecycle template relation (`<head><template rel="...">`) defined by VML §3.3.
public enum FyreLifecycleTemplateKind: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case launch
    case connecting
    case disconnected
    case error
}

/// Presentation behavior for `<head>` lifecycle templates when rendered over a tab session.
public enum FyreLifecyclePresentation: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    /// Cold start full-screen; when `body` already exists, floats as a non-blocking overlay.
    case automatic
    /// Explicitly floats over an already-rendered `body`; full-screen on cold start.
    case overlay
    /// Full-screen takeover even when `body` exists, keeping `FyreNodeStore` alive underneath.
    case replace
}

/// Structured navigation failure metadata reported by a ``FyreEngineHost``.
public struct FyreNavigationFailure: Sendable, Equatable, Hashable {
    public let url: URL
    public let message: String
    public let statusCode: Int?
    public let isOffline: Bool

    public init(
        url: URL,
        message: String,
        statusCode: Int? = nil,
        isOffline: Bool = false
    ) {
        self.url = url
        self.message = message
        self.statusCode = statusCode
        self.isOffline = isOffline
    }
}

/// Live connection and loading lifecycle state for a tab session.
public enum FyreConnectionState: Sendable, Equatable, Hashable {
    case launch
    case connecting
    case connected
    case disconnected(reason: String? = nil)
    case error(FyreNavigationFailure)

    /// Corresponding VML §3.3 `<head>` lifecycle template relation, or `nil` when connected.
    public var lifecycleTemplateKind: FyreLifecycleTemplateKind? {
        switch self {
        case .launch:
            return .launch
        case .connecting:
            return .connecting
        case .connected:
            return nil
        case .disconnected:
            return .disconnected
        case .error:
            return .error
        }
    }
}

/// Live device network reachability snapshot forwarded to a ``FyreEngineHost``
/// (used by Crane to drive `navigator.onLine` and `window` `online`/`offline` events).
public struct FyreReachabilityState: Sendable, Equatable, Hashable {
    public let isConnected: Bool
    public let isExpensive: Bool
    public let isConstrained: Bool
    public let interfaceKind: String

    public init(
        isConnected: Bool,
        isExpensive: Bool = false,
        isConstrained: Bool = false,
        interfaceKind: String = "other"
    ) {
        self.isConnected = isConnected
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.interfaceKind = interfaceKind
    }
}

// MARK: - VSS Dialect Capabilities (§9.3)

/// Dialect capability manifest published by a native UI renderer to the VSS engine
/// (e.g., Crane) at session initialization for O(1) local `@supports (...)` evaluation
/// plus optional memoized signature-level probes (VSS §9.3).
public struct FyreDialectCapabilities: Sendable {
    /// Active UI dialect identifier (e.g., `"swiftui"`, `"compose"`).
    public let dialect: String
    /// Exact case-sensitive set of natively supported element tag names.
    public let supportedElements: Set<String>
    /// Exact case-sensitive set of natively supported modifier names.
    public let supportedModifiers: Set<String>
    /// Optional signature-level capability probe invoked when `@supports (<modifier-call>)`
    /// includes arguments (e.g., `tabViewStyle(.sidebarAdaptable)`). Engines MUST memoize results.
    public let supportsModifierSignature: (@Sendable (String) -> Bool)?

    public init(
        dialect: String = "swiftui",
        supportedElements: Set<String> = [],
        supportedModifiers: Set<String> = [],
        supportsModifierSignature: (@Sendable (String) -> Bool)? = nil
    ) {
        self.dialect = dialect
        self.supportedElements = supportedElements
        self.supportedModifiers = supportedModifiers
        self.supportsModifierSignature = supportsModifierSignature
    }
}

// MARK: - VML Dialect Manifest & Custom Element Definitions

/// What an element is in a form (client-spec 4.5).
public enum FyreFormRole: UInt8, Sendable, CaseIterable {
    case none
    /// The form itself, such as `<WebForm>`.
    case form
    /// The form checks its value and sends it.
    case control
    /// With `type="submit"` or `type="reset"`, it sends or resets its form.
    case button
}

/// Typed control-state schema declared for an element with a value in a ``FyreDialectManifest``.
///
/// Raw values are those of `ControlStateSchema` on the wire (`0 = none` through `9 = json`).
public enum FyreControlStateSchema: UInt8, Sendable, Equatable, Hashable, CaseIterable {
    case none = 0
    case text = 1
    case checked = 2
    case selection = 3
    case numeric = 4
    case date = 5
    case multiDate = 6
    case color = 7
    /// The user chooses files with it. They are in no control state, but in the event `change`.
    case files = 8
    /// A value of a type that the app defines, written as JSON.
    case json = 9
}

/// An attribute that says something about its element, such as `axis="vertical"`. The value of a control and selectors like
/// `:checked` follow from these.
public struct FyreStateAttribute: Sendable, Equatable, Hashable {
    /// What the attribute can say.
    public enum State: UInt8, Sendable, CaseIterable {
        case disabled, required
        /// The text can have several lines.
        case multiline
        case checked, selected, multiple, readOnly, placeholder
        /// A date without its time, or a time without its day.
        case dayOnly, timeOnly
        /// A color that cannot be translucent.
        case opaque
        /// A time that also has its seconds. It only counts together with `timeOnly`.
        case seconds
    }

    public let state: State
    /// The name of the attribute. If it is empty, the element is always in this state.
    public let name: String
    /// The value that means the state, in upper or lower case. An attribute such as `aria-selected`, which has to say it,
    /// needs `true`. Without a value, the attribute only has to be there, like `required`, and a placeholder is any text.
    public let value: String?

    public init(_ state: State, _ name: String, value: String? = nil) {
        self.state = state
        self.name = name
        self.value = value
    }
}

/// How the page comes to which a link leads.
public enum FyreLinkOpens: UInt8, Sendable, Equatable, Hashable {
    /// It takes the place of the page with the link, without a transition.
    case inPlace = 0
    case push = 1
    /// It opens outside of the app, also if it belongs to one of the app's own sites.
    case inBrowser = 2
}

/// Complete declarative specification for a single dialect element registered in a
/// ``FyreDialectManifest`` (`ElementDefinitionSpec` on the wire).
public struct FyreElementDefinitionSpec: Sendable, Equatable, Hashable {
    public let tagName: String
    public let observedAttributes: [String]
    /// What the element is in a form.
    public let formRole: FyreFormRole
    /// The element only has this role with one of these attributes, whatever it says. If this is empty, it always has it.
    public let formRoleAttributes: [String]
    public let controlStateSchema: FyreControlStateSchema
    /// The attribute of a form control that `value` is an alias of, such as `isOn`, or an empty string if it is `value` itself.
    public let valueAlias: String
    /// The attributes that hold the value of an element that is no form control, such as `isExpanded`. The first one that the
    /// element has counts, here and below.
    public let valueAttributes: [String]
    /// Those of them that also mean true with their own name, as in `checked="checked"`. Without a value, each attribute means true.
    public let presenceAttributes: [String]
    /// The value of an element that has none of them, as the first one would write it. Without this, it is empty, false or
    /// the lowest number.
    public let defaultValue: String?
    /// Whether the value is a password.
    public let valueIsSecret: Bool
    /// Whether a form sends each member of the value as a field of its own. Only for ``FyreControlStateSchema/json``.
    public let sendsEachMember: Bool
    /// The attributes that hold the lowest value of a number or a date.
    public let minAttributes: [String]
    /// The attributes that hold the highest value of a number or a date.
    public let maxAttributes: [String]
    /// The attributes that hold the distance between two values of a number.
    public let stepAttributes: [String]
    /// The lowest value without any of ``minAttributes``, as they would write it.
    public let defaultMin: String?
    /// The highest value without any of ``maxAttributes``.
    public let defaultMax: String?
    /// The attributes that say something about the element, such as `axis="vertical"`. `disabled` and `aria-disabled` mean
    /// the same for every element without this, and so do `required`, `readonly` and `multiple` for every control.
    public let stateAttributes: [FyreStateAttribute]
    /// The attributes that hold the address of a link. The first one that is not blank counts.
    public let linkAttributes: [String]
    /// With ``FyreLinkOpens/push``, the element is a link without an address, too. Then only a script knows where it leads.
    public let linkOpens: FyreLinkOpens
    /// The attribute that holds where the selection of a text starts, or an empty string.
    public let selectionStartAttribute: String
    /// The attribute that holds where the selection of a text ends, or an empty string.
    public let selectionEndAttribute: String
    public let defaultAriaRole: String
    public let templateSlots: [String]
    public let contextSpecificModifiers: Bool
    public let jsProperties: [String]
    public let jsMethods: [String]
    public let dispatchedEvents: [String]

    public init(
        tagName: String,
        observedAttributes: [String] = [],
        formRole: FyreFormRole = .none,
        formRoleAttributes: [String] = [],
        controlStateSchema: FyreControlStateSchema = .none,
        valueAlias: String = "",
        valueAttributes: [String] = [],
        presenceAttributes: [String] = [],
        defaultValue: String? = nil,
        valueIsSecret: Bool = false,
        sendsEachMember: Bool = false,
        minAttributes: [String] = [],
        maxAttributes: [String] = [],
        stepAttributes: [String] = [],
        defaultMin: String? = nil,
        defaultMax: String? = nil,
        stateAttributes: [FyreStateAttribute] = [],
        linkAttributes: [String] = [],
        linkOpens: FyreLinkOpens = .inPlace,
        selectionStartAttribute: String = "",
        selectionEndAttribute: String = "",
        defaultAriaRole: String = "",
        templateSlots: [String] = [],
        contextSpecificModifiers: Bool = false,
        jsProperties: [String] = [],
        jsMethods: [String] = [],
        dispatchedEvents: [String] = []
    ) {
        self.tagName = tagName
        self.observedAttributes = observedAttributes
        self.formRole = formRole
        self.formRoleAttributes = formRoleAttributes
        self.controlStateSchema = controlStateSchema
        self.valueAlias = valueAlias
        self.valueAttributes = valueAttributes
        self.presenceAttributes = presenceAttributes
        self.defaultValue = defaultValue
        self.valueIsSecret = valueIsSecret
        self.sendsEachMember = sendsEachMember
        self.minAttributes = minAttributes
        self.maxAttributes = maxAttributes
        self.stepAttributes = stepAttributes
        self.defaultMin = defaultMin
        self.defaultMax = defaultMax
        self.stateAttributes = stateAttributes
        self.linkAttributes = linkAttributes
        self.linkOpens = linkOpens
        self.selectionStartAttribute = selectionStartAttribute
        self.selectionEndAttribute = selectionEndAttribute
        self.defaultAriaRole = defaultAriaRole
        self.templateSlots = templateSlots
        self.contextSpecificModifiers = contextSpecificModifiers
        self.jsProperties = jsProperties
        self.jsMethods = jsMethods
        self.dispatchedEvents = dispatchedEvents
    }

    /// The attributes that hold the value, the first of them counts. A form control has it in one attribute and its alias `value`.
    package var valueNames: [String] {
        formRole == .control ? (valueAlias.isEmpty ? [] : [valueAlias]) + ["value"] : valueAttributes
    }
}

/// What to say about a wrong value of a control, in the language of the user (client-spec 4.5).
public struct FyreValidationMessage: Sendable, Equatable, Hashable {
    /// What is wrong, such as `tooShort`.
    public let key: String
    /// The engine replaces the names in braces, as in `Use at least {minlength} characters.`
    public let text: String

    public init(key: String, text: String) {
        self.key = key
        self.text = text
    }
}

/// Complete boot-time or runtime-updated dialect manifest published by a native Fyre renderer
/// to the engine host (`DialectManifest` on the wire).
public struct FyreDialectManifest: Sendable, Equatable, Hashable {
    public let dialect: String
    public let contentType: String
    public let vssMediaType: String
    public let elements: [FyreElementDefinitionSpec]
    public let modifiers: [String]
    /// The arguments of modifiers that take the name of an attribute, such as `sheet.isPresented` or `focused.0`.
    /// There the engine leaves `attr(…)` as it is written.
    public let attributeReferences: [String]
    /// The modifiers that the client can only apply smoothly if it has prepared the element from the start, at most 8.
    /// ``FyrePreparedModifiers`` refers to them by their index.
    public let preparedModifiers: [String]
    /// The modifiers with which the user chooses files for an element, such as `fileImporter`.
    public let fileModifiers: [String]
    public let nativeFunctions: [String]
    public let capabilityIDs: [String]
    public let validationMessages: [FyreValidationMessage]

    public init(
        dialect: String = "swiftui",
        contentType: String = "text/swiftui+vml",
        vssMediaType: String = "text/swiftui+vss",
        elements: [FyreElementDefinitionSpec] = [],
        modifiers: [String] = [],
        attributeReferences: [String] = [],
        preparedModifiers: [String] = [],
        fileModifiers: [String] = [],
        nativeFunctions: [String] = [],
        capabilityIDs: [String] = [],
        validationMessages: [FyreValidationMessage] = []
    ) {
        self.dialect = dialect
        self.contentType = contentType
        self.vssMediaType = vssMediaType
        self.elements = elements
        self.modifiers = modifiers
        self.attributeReferences = attributeReferences
        self.preparedModifiers = preparedModifiers
        self.fileModifiers = fileModifiers
        self.nativeFunctions = nativeFunctions
        self.capabilityIDs = capabilityIDs
        self.validationMessages = validationMessages
    }
}
