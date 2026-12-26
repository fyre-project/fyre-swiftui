# An Engine of Your Own

How another engine takes the place of `crane-mock`.

## Overview

The engine loads pages, keeps their elements, runs their scripts and knows the history. The client shows what the engine sends, and tells it what the user does. The two only know each other through the protocol `FyreEngineHost`, which is in the library FyreBridge. So an app can bring any engine:

- a client for a server of yours that sends finished pages and changes
- an engine for tests, with pages that you know
- a whole browser engine, such as Crane

Such an app adds the libraries FyreSwiftUI and FyreBridge, and leaves out FyreCraneMock. Then nothing of the mock is in it.

The code below is from an engine with a single page: a number, and a button that adds one. [All of it](https://github.com/fyre-project/fyre-swiftui/blob/main/Tests/FyreOwnEngineTests/CounterEngine.swift) has about 120 lines.

## Read an Address

The client asks the engine what an address means before it opens or loads anything:

```swift
static func address(_ address: String, relativeTo page: URL?) -> FyreAddress? {
    guard let url = URL(string: address, relativeTo: page)?.absoluteURL, let scheme = url.scheme, let host = url.host() else {
        return nil
    }
    return FyreAddress(url: url, scheme: scheme, host: host, port: url.port)
}
```

> Warning: `URL` is enough here, because this engine makes all addresses itself. An engine that shows pages of others has to read an address exactly as the [URL Standard](https://url.spec.whatwg.org/) says. The client decides with it which sites belong to the app, and the engine what a page may load.

## Open a Tab

The engine says where the tab is, and sends the page as a tree of elements. Each element has a number that stays the same as long as the element is there:

```swift
func createTab(
    initialURL: URL?, profile: FyreClientProfile?, isScriptClosable: Bool, geometry: GeometrySnapshot
) async -> FyreTabID {
    let url = initialURL ?? URL(filePath: "/")
    let page = FyreSubtreeNode(id: 1, kind: .document, children: [
        Self.element(Self.numberID - 1, "Text", text: "0"),
        Self.element(Self.buttonID, "Button", text: "Add One"),
    ])
    delegate?.hostDidEmitNavigation(FyreNavigationEvent(tabID: 1, kind: .committed, url: url, entryKey: "counter"))
    send(.resetDocument(FyreDocument(url: url, title: "Counter", root: page)))
    return 1
}
```

`profile` says what the window looks like, for example whether it is dark. `geometry` knows how large the window is and how far the user has scrolled. To learn where the elements are, the engine asks its delegate with `hostDidRequestMeasurement(tabID:mode:)`, and reads them there.

## Hear the User, and Change the Page

A tap arrives as an event. The engine answers with the changes that follow from it, and never with a whole new page:

```swift
func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async {
    guard case .activate(nodeID: Self.buttonID) = event else { return }
    let count = state.withLock { state in
        state.count += 1
        return state.count
    }
    send(.setText(nodeID: Self.numberID, text: "\(count)"))
}
```

All changes in one commit appear at once. The commits of a tab are numbered, so that the client notices when one is missing. Then it asks for the whole page with `requestResync(tabID:)`:

```swift
private func send(_ change: RenderOp) {
    let (delegate, sequence) = state.withLock { state in
        state.commits += 1
        return (state.delegate, state.commits)
    }
    delegate?.hostDidEmitCommit(RenderCommit(tabID: 1, sequence: sequence, ops: [change]))
}
```

Both sides can call each other on any thread. So protect what the engine knows, for example with a `Mutex`, and do not call the delegate while you hold it.

## Load the Files of a Page

The client never loads an image, a font, a 3D model or a video by itself, because only the engine knows what a page may load. It asks the engine for each of them. The page of this engine has none, so there is nothing to load:

```swift
func loadResource(tabID: FyreTabID, request: FyreResourceRequest) {
    delegate?.hostDidReceiveResource(FyreResourceEvent(id: request.id, tabID: tabID, part: .failure(.noAnswer)))
}
```

Any other engine asks the server, and sends one event after the other: what the server says, the bytes as they come, and the end. If its pages come from a server, that can forbid files, for example with `Content-Security-Policy`. [Section 8.2 of the client specification](https://github.com/fyre-project/client-spec/blob/main/SPEC.md#the-files-of-a-page) has all the rules.

## The Other Methods

`FyreEngineHost` has about 30 more methods, for the history, dialogs, files, stylesheets and calls to the app. The compiler asks for each one. An engine that does not need a method leaves it empty.

The engine also reads the app's own screens for when there is no network, with `parse(_:manifest:)`. They can have any form that the engine understands.

[Section 4 of the client specification](https://github.com/fyre-project/client-spec/blob/main/SPEC.md#4-engine-session-tree-store--wire-bridge-api) says what an engine has to do in each of them.
