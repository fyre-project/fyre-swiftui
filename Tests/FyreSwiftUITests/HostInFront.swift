import Foundation
import FyreBridge

/// An engine in front of another one, which gets everything that this one does not do itself.
protocol HostInFront: FyreEngineHost {
    associatedtype Inner: FyreEngineHost
    var inner: Inner { get }
}

extension HostInFront {
    static func address(_ address: String, relativeTo page: URL?) -> FyreAddress? { Inner.address(address, relativeTo: page) }

    var delegate: (any FyreHostDelegate)? {
        get { inner.delegate }
        set { inner.delegate = newValue }
    }

    func parse(_ vml: String, manifest: FyreDialectManifest) throws -> FyreSubtreeNode { try inner.parse(vml, manifest: manifest) }
    func start() async throws { try await inner.start() }
    func shutdown() async { await inner.shutdown() }
    func setSites(_ sites: [String]) async { await inner.setSites(sites) }

    func createTab(
        initialURL: URL?, profile: FyreClientProfile?, isScriptClosable: Bool, geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        try await inner.createTab(initialURL: initialURL, profile: profile, isScriptClosable: isScriptClosable, geometry: geometry)
    }

    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async { await inner.closeTab(tabID, promptUnload: promptUnload) }
    func navigate(tabID: FyreTabID, url: URL, presentationHint: FyrePresentationHint?) async {
        await inner.navigate(tabID: tabID, url: url, presentationHint: presentationHint)
    }
    func reload(tabID: FyreTabID) async { await inner.reload(tabID: tabID) }
    func retry(tabID: FyreTabID, isFromUser: Bool) async { await inner.retry(tabID: tabID, isFromUser: isFromUser) }
    func stop(tabID: FyreTabID) async { await inner.stop(tabID: tabID) }
    func goHistory(tabID: FyreTabID, delta: Int) async { await inner.goHistory(tabID: tabID, delta: delta) }
    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async {
        await inner.returnToEntry(tabID: tabID, entryKey: entryKey, url: url, left: left)
    }
    func forgetEntry(tabID: FyreTabID, entryKey: String) async { await inner.forgetEntry(tabID: tabID, entryKey: entryKey) }
    func requestResync(tabID: FyreTabID) async { await inner.requestResync(tabID: tabID) }
    func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async { await inner.dispatchInput(tabID: tabID, event: event) }
    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async {
        await inner.respondToDialog(requestID: requestID, response: response)
    }
    func respondToCall(id: UInt64, response: FyreCallResponse) async { await inner.respondToCall(id: id, response: response) }
    func respondToFile(id: UInt64, destination: URL?) async { await inner.respondToFile(id: id, destination: destination) }
    func retryFile(id: UInt64) async { await inner.retryFile(id: id) }
    func loadResource(tabID: FyreTabID, request: FyreResourceRequest) { inner.loadResource(tabID: tabID, request: request) }
    func cancelResource(id: UInt64) { inner.cancelResource(id: id) }
    func checkResources(
        tabID: FyreTabID, nodeID: FyreNodeID, kind: FyreResourceRequest.Kind, baseURL: URL, urls: [URL]
    ) async -> [Bool] { await inner.checkResources(tabID: tabID, nodeID: nodeID, kind: kind, baseURL: baseURL, urls: urls) }
    func webFrame(tabID: FyreTabID, nodeID: FyreNodeID, url: String) async -> FyreWebFrame? {
        await inner.webFrame(tabID: tabID, nodeID: nodeID, url: url)
    }
    func notifyLayoutUpdated(tabID: FyreTabID) async { await inner.notifyLayoutUpdated(tabID: tabID) }
    func setVisibility(tabID: FyreTabID, visible: Bool) async { await inner.setVisibility(tabID: tabID, visible: visible) }
    func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async { await inner.setViewport(tabID: tabID, metrics: metrics) }
    func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async { await inner.setCSSEnv(tabID: tabID, env: env) }
    func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async {
        await inner.setClientProfile(profile, tabID: tabID)
    }
    func setNetworkReachability(_ reachability: FyreReachabilityState) async { await inner.setNetworkReachability(reachability) }
    func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async { await inner.setDialectCapabilities(capabilities) }
    func registerDialectManifest(_ manifest: FyreDialectManifest) async throws { try await inner.registerDialectManifest(manifest) }
    func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async { await inner.notifyMemoryPressure(level) }
    func flushStorage() async { await inner.flushStorage() }
    func registerCapability(_ provider: any FyreCapabilityProvider) async { await inner.registerCapability(provider) }
    func unregisterCapability(id: String) async { await inner.unregisterCapability(id: id) }
}
