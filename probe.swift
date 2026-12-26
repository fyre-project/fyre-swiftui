// SwiftUI's own NavigationLink on a Mac, and two ways that have its look but only ask. Plain SwiftUI.
// Prints lines with PROBE. It shows windows, but invisible ones, so it can also run on a Mac that somebody uses.
import AppKit
import SwiftUI

@MainActor func say(_ text: String) { print("PROBE \(text)"); fflush(stdout) }

/// `stock` is the link as an app writes it. `asks` is the older one, whose binding always says `false`. `chosen` has a value, and the list a
/// selection for it.
enum Way: String { case stock, asks, chosen }
/// `tagged` is a list with a selection of its own, which has another type than the links. `client` and `clientSidebar` have the rows of Fyre:
/// each link is in a stack, and the row has the tag.
enum Place: String { case list, sidebar, tagged, client, clientSidebar, form, stack }
struct Page: Hashable { let name: String }
struct Choice: Hashable { let name: String }

@MainActor @Observable final class Model {
    static let shared = Model()
    var way = Way.stock
    var place = Place.list
    var path: [Page] = []
    var choice: Choice?
    var tag: String?
    @ObservationIgnored var log: [String] = []
    @ObservationIgnored private var hasJustHeard = false

    func note(_ text: String) { log.append(text) }
    /// One click can come in two ways in the same moment.
    func hear(_ name: String, _ how: String) {
        note(how)
        guard !hasJustHeard, name != "off" else { return }
        hasJustHeard = true
        Task { hasJustHeard = false }
        note("HEARD \(name)")
    }
}

/// `body` is deprecated, so the link in it gives no warning.
struct AskingLink<Label: View>: View {
    let ask: () -> Void
    @ViewBuilder let label: Label
    @State private var taps = 0

    @available(macOS, deprecated: 13.0)
    var body: some View {
        let _ = taps
        NavigationLink(isActive: Binding(get: { false }, set: { if $0 { taps += 1; ask() } })) { Destination(name: "of the older link") } label: { label }
    }
}


struct Link<Label: View>: View {
    let name: String
    @ViewBuilder let label: Label

    var body: some View {
        switch Model.shared.way {
        case .stock: NavigationLink(value: Page(name: name)) { label }
        case .asks: AskingLink { Model.shared.hear(name, "LINK") } label: { label }
        case .chosen:
            NavigationLink(value: Choice(name: name)) { label }
                .simultaneousGesture(TapGesture().onEnded { Model.shared.hear(name, "TAP") })
                .accessibilityAction { Model.shared.hear(name, "ACTION") }
        }
    }
}

/// A row as Fyre builds it.
struct ClientRow: View {
    let name: String

    var body: some View { _VariadicView.Tree(Root(name: name)) {} }

    struct Root: _VariadicView.ViewRoot {
        let name: String

        func body(children: _VariadicView.Children) -> some View {
            VStack { if children.isEmpty { AnyLayout(VStackLayout()) { Content(name: name) } } else { children } }
                .listRowBackground(nil as Color?).listRowInsets(nil).listItemTint(nil as ListItemTint?).deleteDisabled(false).moveDisabled(false)
                .selectionDisabled(name == "text").tag(Choice(name: name)).itemProvider(nil).zIndex(0).tag("")
        }

        nonisolated static func _viewListCount(inputs: _ViewListCountInputs, body: (_ViewListCountInputs) -> Int?) -> Int? { 1 }
    }
}

struct Content: View {
    let name: String

    var body: some View {
        switch name {
        case "one": Link(name: name) { Text("Order one") }
        case "two": Link(name: name) { Label("Order two", systemImage: "cart") }
        case "off": Link(name: name) { Text("Order off") }.disabled(true)
        default: Text("Only a text")
        }
    }
}

struct Rows: View {
    var body: some View {
        if [.client, .clientSidebar].contains(Model.shared.place) {
            ForEach(["one", "two", "off", "text"], id: \.self) { ClientRow(name: $0) }
        } else {
            rows
        }
    }

    @ViewBuilder private var rows: some View {
        Link(name: "one") { Text("Order one") }.tag("tag one")
        Link(name: "two") { Label("Order two", systemImage: "cart") }.tag("tag two")
        Link(name: "off") { Text("Order off") }.disabled(true).tag("tag off")
        Text("Only a text").tag("tag text")
    }
}

struct Destination: View {
    let name: String
    var body: some View { Text("Page \(name)").onAppear { Model.shared.note("OPENS \(name)") }.onDisappear { Model.shared.note("CLOSES \(name)") } }
}

struct Window: View {
    @Bindable var model: Model

    @ViewBuilder private var list: some View {
        if Model.shared.way == .chosen {
            List(selection: Binding(get: { Model.shared.choice }, set: { Model.shared.choice = $0; if let name = $0?.name { Model.shared.hear(name, "SELECTION") } })) { Rows() }
        } else {
            List { Rows() }
        }
    }

    var body: some View {
        switch Model.shared.place {
        case .sidebar, .clientSidebar:
            NavigationSplitView { list.navigationDestination(for: Page.self) { Destination(name: $0.name) } } detail: { Text("Detail") }
        default:
            NavigationStack(path: $model.path) {
                Group {
                    switch Model.shared.place {
                    case .form: Form { Rows() }.formStyle(.grouped)
                    case .stack: VStack(alignment: .leading, spacing: 12) { Rows() }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    case .tagged:
                        List(selection: Binding(get: { Model.shared.tag }, set: { Model.shared.tag = $0; Model.shared.note("CHANGE \($0 ?? "nothing")") })) { Rows() }
                    default: list
                    }
                }
                .navigationDestination(for: Page.self) { Destination(name: $0.name) }
            }
        }
    }
}

final class QuietWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

@MainActor final class Stage {
    let window: QuietWindow
    let hosting: NSHostingView<Window>

    init() {
        window = QuietWindow(contentRect: NSRect(x: 60, y: 60, width: 460, height: 420), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        hosting = NSHostingView(rootView: Window(model: Model.shared))
        hosting.sizingOptions = []
        hosting.sceneBridgingOptions = .all
        window.contentView = hosting
        window.orderBack(nil)
    }

    func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)); window.displayIfNeeded() }

    private func all<Kind: NSView>(_ kind: Kind.Type) -> [Kind] {
        var found: [Kind] = [], rest: [NSView] = [hosting]
        while let view = rest.popLast() { if let view = view as? Kind { found.append(view) }; rest += view.subviews }
        return found
    }

    var table: NSTableView? { all(NSTableView.self).first }

    /// VoiceOver finds the elements only while the app thinks that it runs.
    private var elements: [NSObject] {
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        NSApplication.shared.perform(set, with: true, with: "AXEnhancedUserInterface")
        defer { NSApplication.shared.perform(set, with: false, with: "AXEnhancedUserInterface") }
        window.displayIfNeeded()
        var found: [NSObject] = [], rest: [NSObject] = [hosting]
        while let object = rest.popLast(), found.count < 500 {
            found.append(object)
            rest += (read(object, "accessibilityChildren", "AXChildren") as? [NSObject] ?? []).reversed()
        }
        return found
    }

    /// The rows of a table only know the names of attributes, the elements of SwiftUI only the properties.
    private func read(_ object: NSObject, _ property: String, _ attribute: String) -> Any? {
        if object.responds(to: NSSelectorFromString(property)) { return object.value(forKey: property) }
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        return object.responds(to: read) ? object.perform(read, with: attribute)?.takeUnretainedValue() : nil
    }

    private func frame(_ object: NSObject) -> NSRect { (read(object, "accessibilityFrame", "AXFrame") as? NSValue)?.rectValue ?? .zero }

    private func element(_ text: String) -> NSObject? {
        elements.first { object in
            let words = [("accessibilityLabel", "AXDescription"), ("accessibilityValue", "AXValue"), ("accessibilityTitle", "AXTitle")].compactMap { read(object, $0, $1) as? String }
            return words.contains(text) && frame(object).width > 0
        }
    }

    func place(of text: String) -> NSPoint? {
        element(text).map(frame).map { window.convertPoint(fromScreen: NSPoint(x: $0.midX, y: $0.midY)) }
    }

    func pressWithVoiceOver(_ text: String) -> String {
        guard let element = element(text) else { return "is not there" }
        return (element as AnyObject).accessibilityPerformPress?() == true ? "pressed" : "says no"
    }

    private func post(_ type: NSEvent.EventType, _ point: NSPoint) {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1).map { NSApplication.shared.postEvent($0, atStart: false) }
    }

    /// The app takes the events out of its own queue, as real ones.
    func click(_ point: NSPoint) async {
        post(.leftMouseDown, point)
        let timer = Timer(timeInterval: 0.2, repeats: false) { [self] _ in MainActor.assumeIsolated { post(.leftMouseUp, point) } }
        RunLoop.main.add(timer, forMode: .common)
        await wait(1_200)
    }

    func key(_ code: UInt16, _ characters: String) async {
        if let table { window.makeFirstResponder(table) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code).map { NSApplication.shared.postEvent($0, atStart: false) }
        }
        await wait(900)
    }

    func picture() -> NSBitmapImageRep? {
        window.displayIfNeeded()
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        return bitmap
    }

    func close() { window.contentView = nil; window.orderOut(nil) }
}

func difference(_ one: NSBitmapImageRep?, _ two: NSBitmapImageRep?) -> String {
    guard let one, let two, one.pixelsWide == two.pixelsWide, one.pixelsHigh == two.pixelsHigh, let a = one.bitmapData, let b = two.bitmapData else { return "nothing to compare" }
    let size = one.bytesPerRow * one.pixelsHigh, step = one.bitsPerPixel / 8
    return "\(stride(from: 0, to: size, by: step).count { i in (0..<3).contains { abs(Int(a[i + $0]) - Int(b[i + $0])) > 8 } }) pixels differ"
}

@main @MainActor struct Main {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { await run() }
        NSApplication.shared.run()
    }

    static func take() -> String { defer { Model.shared.log = [] }; return Model.shared.log.isEmpty ? "nothing" : Model.shared.log.joined(separator: ", ") }

    static func run() async {
        say(ProcessInfo.processInfo.operatingSystemVersionString)
        for (place, ways) in [(.list, [.stock, .chosen, .asks]), (.sidebar, [.stock, .chosen]), (.tagged, [.stock, .chosen]), (.client, [.stock, .chosen]), (.clientSidebar, [.stock, .chosen]), (.form, [.stock, .asks]), (.stack, [.stock, .asks])] as [(Place, [Way])] {
            var stock: NSBitmapImageRep?
            for way in ways {
                (Model.shared.place, Model.shared.way, Model.shared.path, Model.shared.choice, Model.shared.tag) = (place, way, [], nil, nil)
                let stage = Stage()
                await stage.wait(1_000)
                let rest = stage.picture()
                if way == .stock { stock = rest }
                say("== \(place) \(way): at rest \(way == .stock ? "" : difference(rest, stock))")
                _ = take()
                /// A page that has opened closes again.
                func report(_ what: String) async {
                    say("   \(what): \(take()), path \(Model.shared.path.count)")
                    if !Model.shared.path.isEmpty { Model.shared.path = []; await stage.wait(1_000); _ = take() }
                }
                if stage.table != nil {
                    await stage.key(125, "\u{f701}")
                    await report("key down before a click, row \(stage.table?.selectedRow ?? -1)")
                }
                for text in ["Order one", "Order one", "Order two", "Order off", "Only a text"] {
                    guard let point = stage.place(of: text) else { say("   \(text) is not there"); continue }
                    await stage.click(point)
                    await report("click on \(text)")
                }
                if stage.table != nil {
                    for (name, code, characters) in [("up", 126, "\u{f700}"), ("up", 126, "\u{f700}"), ("up", 126, "\u{f700}"), ("down", 125, "\u{f701}")] as [(String, UInt16, String)] {
                        await stage.key(code, characters)
                        await report("key \(name), row \(stage.table?.selectedRow ?? -1)")
                    }
                }
                let answer = stage.pressWithVoiceOver("Order two")
                await stage.wait(800)
                await report("VoiceOver on Order two \(answer)")
                stage.close()
            }
        }
        say("end")
        exit(0)
    }
}
