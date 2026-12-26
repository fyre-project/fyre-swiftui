import Foundation
import Synchronization
import FyreBridge

/// The engine of an app that needs no other one. It has a single page: a number, and a button that adds one to it.
final class CounterEngine: FyreEngineHost {
    static let numberID: FyreNodeID = 3
    static let buttonID: FyreNodeID = 5

    private struct State {
        weak var delegate: (any FyreHostDelegate)?
        var count = 0
        var commits: UInt64 = 0
        var screens: [String] = []
    }

    private let state = Mutex(State())

    var delegate: (any FyreHostDelegate)? {
        get { state.withLock { $0.delegate } }
        set { state.withLock { $0.delegate = newValue } }
    }

    /// The screens of the app that the client has wanted to know.
    var screens: [String] { state.withLock { $0.screens } }

    // MARK: - What This Engine Does

    static func address(_ address: String, relativeTo page: URL?) -> FyreAddress? {
        guard let url = URL(string: address, relativeTo: page)?.absoluteURL, let scheme = url.scheme, let host = url.host() else {
            return nil
        }
        return FyreAddress(url: url, scheme: scheme, host: host, port: url.port)
    }

    /// The app does not write its screens in VML, but as plain text.
    func parse(_ text: String, manifest: FyreDialectManifest) -> FyreSubtreeNode {
        state.withLock { $0.screens.append(text) }
        return FyreSubtreeNode(id: 1, kind: .document, children: [
            Self.element(2, "Text", attributes: ["template": "disconnected"], text: text),
        ])
    }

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

    func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async {
        guard case .activate(nodeID: Self.buttonID) = event else { return }
        let count = state.withLock { state in
            state.count += 1
            return state.count
        }
        send(.setText(nodeID: Self.numberID, text: "\(count)"))
    }

    /// The page has no files, so there is nothing to load.
    func loadResource(tabID: FyreTabID, request: FyreResourceRequest) {
        delegate?.hostDidReceiveResource(FyreResourceEvent(id: request.id, tabID: tabID, part: .failure(.noAnswer)))
    }

    private static func element(
        _ id: FyreNodeID, _ name: String, attributes: [String: String] = [:], text: String
    ) -> FyreSubtreeNode {
        FyreSubtreeNode(id: id, kind: .element, tagName: name, attributes: attributes, children: [
            FyreSubtreeNode(id: id + 1, kind: .text, textValue: text),
        ])
    }

    private func send(_ change: RenderOp) {
        let (delegate, sequence) = state.withLock { state in
            state.commits += 1
            return (state.delegate, state.commits)
        }
        delegate?.hostDidEmitCommit(RenderCommit(tabID: 1, sequence: sequence, ops: [change]))
    }

    // MARK: - What It Does Not Need

    func start() async {}
    func shutdown() async {}
    func setSites(_ sites: [String]) async {}
    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async {}
    func navigate(tabID: FyreTabID, url: URL, presentationHint: FyrePresentationHint?) async {}
    func reload(tabID: FyreTabID) async {}
    func retry(tabID: FyreTabID, isFromUser: Bool) async {}
    func stop(tabID: FyreTabID) async {}
    func goHistory(tabID: FyreTabID, delta: Int) async {}
    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {}
    func forgetEntry(tabID: FyreTabID, entryKey: String) async {}
    func requestResync(tabID: FyreTabID) async {}
    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async {}
    func respondToCall(id: UInt64, response: FyreCallResponse) async {}
    func respondToFile(id: UInt64, destination: URL?) async {}
    func retryFile(id: UInt64) async {}
    func cancelResource(id: UInt64) {}
    func checkResources(
        tabID: FyreTabID, nodeID: FyreNodeID, kind: FyreResourceRequest.Kind, baseURL: URL, urls: [URL]
    ) async -> [Bool] { urls.map { _ in false } }
    func notifyLayoutUpdated(tabID: FyreTabID) async {}
    func setVisibility(tabID: FyreTabID, visible: Bool) async {}
    func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async {}
    func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async {}
    func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async {}
    func setNetworkReachability(_ reachability: FyreReachabilityState) async {}
    func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async {}
    func registerDialectManifest(_ manifest: FyreDialectManifest) async {}
    func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async {}
    func flushStorage() async {}
    func registerCapability(_ provider: any FyreCapabilityProvider) async {}
    func unregisterCapability(id: String) async {}
}
