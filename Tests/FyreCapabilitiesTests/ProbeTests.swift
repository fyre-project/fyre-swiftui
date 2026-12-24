#if os(macOS)
import ObjectiveC
import PhotosUI
import SwiftUI
import Testing
import FyreTestSupport

@MainActor
@Suite("Probe", .oneAtATime)
struct ProbeTests {
    @MainActor
    @Observable
    final class Model {
        var isOpen = false
        var photos: [PhotosPickerItem] = []
        var holds = false
        var lines: [String] = []
    }

    struct Page: View {
        let model: Model
        let count: Int?
        let behavior: PhotosPickerSelectionBehavior

        var body: some View {
            Text("Page").photosPicker(
                isPresented: Binding { model.isOpen } set: { value in
                    model.lines.append("isPresented = \(value)")
                    if value || !model.holds { model.isOpen = value }
                },
                selection: Binding { model.photos } set: { photos in
                    model.lines.append("selection = \(photos.count)")
                    model.photos = photos
                },
                maxSelectionCount: count, selectionBehavior: behavior, matching: .images
            )
        }
    }

    @Test(arguments: [0, 1, 2, 3], [false, true])
    func actions(action: Int, isContinuous: Bool) async throws {
        let selector = NSSelectorFromString("_setupExtension:error:completionHandler:")
        let method = try #require(class_getInstanceMethod(PHPickerViewController.self, selector))
        var connections = 0
        let nothing: @convention(block) (AnyObject, AnyObject?, AnyObject?, AnyObject?) -> Void = { _, _, _, _ in connections += 1 }
        let real = method_setImplementation(method, imp_implementationWithBlock(nothing))
        defer { method_setImplementation(method, real) }

        let model = Model()
        let window = HostedWindow(
            Page(model: model, count: 3, behavior: isContinuous ? .continuous : .default), size: CGSize(width: 300, height: 200)
        )
        #expect(await waitUntil { window.hasAppeared })
        model.isOpen = true
        #expect(await waitUntil { picker(in: window.window.attachedSheet) != nil })
        _ = await waitUntilStill { window.window.attachedSheet?.frame }
        let picker = try #require(picker(in: window.window.attachedSheet))
        model.lines.append("open, tried to connect \(connections) times, views: \(picker.view.subviews.count), size \(picker.view.frame.size)")
        model.holds = true
        finish(picker, with: ["a"], action: action)
        model.lines.append("finished with one photo")
        _ = await waitUntilStill { model.lines.count }
        model.lines.append("sheet is \(window.window.attachedSheet == nil ? "gone" : "there")")
        finish(picker, with: [], action: action)
        model.lines.append("finished with none")
        _ = await waitUntilStill { model.lines.count }
        model.lines.append("sheet is \(window.window.attachedSheet == nil ? "gone" : "there")")
        model.holds = false
        model.isOpen = false
        #expect(await waitUntil { window.window.attachedSheet == nil })
        _ = await waitUntilStill { model.lines.count }
        print("PROBE action \(action), continuous \(isContinuous):\n  " + model.lines.joined(separator: "\n  "))
        window.close()
    }

    private func finish(_ picker: PHPickerViewController, with names: [String], action: Int) {
        let results = names.map { name in
            let provider = NSItemProvider()
            provider.suggestedName = name
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { $0(Data("picture".utf8), nil); return nil }
            let type = NSClassFromString("PHPickerResult") as! NSObject.Type
            let result = type.perform(NSSelectorFromString("alloc")).takeUnretainedValue()
            return result.perform(NSSelectorFromString("_initWithItemProvider:itemIdentifier:"), with: provider, with: name).takeUnretainedValue()
        }
        let finish = NSSelectorFromString("_finishPickingWithResults:action:error:")
        let method = class_getInstanceMethod(PHPickerViewController.self, finish)!
        typealias Finish = @convention(c) (AnyObject, Selector, NSArray, Int, AnyObject?) -> Void
        unsafeBitCast(method_getImplementation(method), to: Finish.self)(picker, finish, results as NSArray, action, nil)
    }

    private func picker(in window: NSWindow?) -> PHPickerViewController? {
        var views = [window?.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let picker = view.nextResponder as? PHPickerViewController { return picker }
            views += view.subviews
        }
        return nil
    }
}
#endif
