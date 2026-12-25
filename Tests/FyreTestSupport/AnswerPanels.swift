#if os(macOS)
import AppKit
import ObjectiveC
import Testing

/// Answers every panel at once, without showing it: with `files`, or with "Cancel" if there are none.
/// Returns a function that brings the real panel back.
///
/// Only ever cancel the panel of a `fileMover`. SwiftUI asks the real panel for the place, so the file would end up in
/// the Documents folder of whoever runs the test.
@MainActor
public func answerPanels(
    with files: [URL],
    onShow: @escaping (NSSavePanel, NSWindow) -> Void = { _, _ in }
) throws -> () -> Void {
    let show: @convention(block) (NSSavePanel, NSWindow, @escaping @convention(block) (Int) -> Void) -> Void = { panel, window, answer in
        onShow(panel, window)
        let response: NSApplication.ModalResponse = files.isEmpty ? .cancel : .OK
        DispatchQueue.main.async { answer(response.rawValue) }
    }
    // SwiftUI does not read the public `urls`.
    let pickedFiles: @convention(block) (NSOpenPanel) -> NSArray = { _ in files as NSArray }
    let savedFile: @convention(block) (NSSavePanel) -> NSURL? = { _ in files.first as NSURL? }

    let restorers = [
        try replace(#selector(NSSavePanel.beginSheetModal(for:completionHandler:)), of: NSSavePanel.self, by: show),
        try replace(NSSelectorFromString("_securityScopedURLs"), of: NSOpenPanel.self, by: pickedFiles),
        try replace(#selector(getter: NSSavePanel.url), of: NSSavePanel.self, by: savedFile),
        try replace(NSSelectorFromString("_securityScopedURL"), of: NSSavePanel.self, by: savedFile),
    ]
    return { for restore in restorers { restore() } }
}

/// Cancels a panel for files that no test has expected, and lets the test fail. Otherwise, it would open in front of
/// whoever works on this Mac.
@MainActor
func refusePanels() {
    guard !refusesPanels else { return }
    refusesPanels = true
    let cancel = NSApplication.ModalResponse.cancel.rawValue
    func refuse(_ panel: NSSavePanel) { Issue.record("A panel would have opened: \(panel.className). Use answerPanels.") }
    let show: @convention(block) (NSSavePanel, NSWindow, @escaping @convention(block) (Int) -> Void) -> Void = { panel, _, answer in
        refuse(panel)
        DispatchQueue.main.async { answer(cancel) }
    }
    let showAlone: @convention(block) (NSSavePanel, @escaping @convention(block) (Int) -> Void) -> Void = { panel, answer in
        refuse(panel)
        DispatchQueue.main.async { answer(cancel) }
    }
    let run: @convention(block) (NSSavePanel) -> Int = { panel in
        refuse(panel)
        return cancel
    }
    _ = try? replace(#selector(NSSavePanel.beginSheetModal(for:completionHandler:)), of: NSSavePanel.self, by: show)
    _ = try? replace(#selector(NSSavePanel.begin(completionHandler:)), of: NSSavePanel.self, by: showAlone)
    _ = try? replace(#selector(NSSavePanel.runModal), of: NSSavePanel.self, by: run)
}

@MainActor private var refusesPanels = false

private func replace(_ selector: Selector, of type: AnyClass, by block: Any) throws -> () -> Void {
    let method = try #require(class_getInstanceMethod(type, selector))
    let real = method_setImplementation(method, imp_implementationWithBlock(block))
    return { method_setImplementation(method, real) }
}
#endif
