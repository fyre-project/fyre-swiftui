# Write an Add-on Library

How a library brings the elements of another framework to a page, such as maps or charts.

## Overview

FyreSwiftUI has the views and modifiers of SwiftUI. What other frameworks have comes from add-ons, so that an app only links what it uses. An add-on is a library in a Swift package that needs this one, and does nothing without it. It sees what every app sees. So it starts with [views, modifiers and content of its own](doc:ViewsAndModifiers). This article shows what else it needs.

The example is a library for roadmaps. With it, a page can write:

```vml
<Roadmap day="2026-12-24" style="roadmapSymbols([.flag.fill, .star]).roadmapSelection(day: attr(day))">
    <Milestone day="2026-12-01" style="tint(.green)">Version 1</Milestone>
    <Milestone day="2026-12-24" kind="holiday">Christmas Eve</Milestone>
</Roadmap>
```

[All of its code](https://github.com/fyre-project/fyre-swiftui/blob/main/Tests/FyreLibraryTests/Roadmap.swift) has about 120 lines. If your library is for a framework that is there already, take its names for the elements, the modifiers and their arguments. Whoever knows the framework then also knows what to write in a page.

## One Function for the App

The app calls it with its registry, before the engine starts:

```swift
extension FyreElementRegistry {
    /// Lets the pages of your app show roadmaps.
    public func registerRoadmaps() {
        registerView("Roadmap") { node in Roadmap(node: node) }
        registerContent("Milestone") { node, page in try Milestone(node, in: page) }
        registerContentModifier("tint") { arguments in
            let color: Color = try arguments.value(at: 0)
            return { (milestone: Milestone) in milestone.tinted(color) }
        }
        registerViewModifier("roadmapSymbols", isInherited: true) { arguments in try RoadmapSymbols(arguments) }
        registerViewModifier("roadmapSelection", attributeLabels: ["day"]) { arguments in
            RoadmapSelection(chosen: try arguments.value("day"))
        }
    }
}
```

A milestone is no view, but [content](doc:ViewsAndModifiers#Add-Content-That-Is-No-View): the roadmap gets all of them, and draws them itself.

## Read Attributes

An attribute is plain data. A server fills it with a value, or a script does, and neither of them should have to write Swift code. So these are the rules:

- A choice is a word, without a dot: `kind="holiday"`.
- Several words have commas in between: `interactionModes="pan,rotate"`.
- A value with several parts has an attribute for each of them, with the name of the value and a colon in front: `position:latitude="52.52"` and `position:longitude="13.40"`.
- A date is `2026-12-24`, or `2026-12-24T18:30`. ``FyreDateStrategy`` reads it.

``FyreNode/finiteDouble(for:session:)`` reads a number, and ``FyreNode/presenceBool(for:session:)`` what is true or false. For everything else, there is ``FyreNode/attributeValue(for:expected:session:parse:)``:

```swift
@MainActor
init(_ node: FyreNode, in page: FyreRenderContext) throws {
    guard let day = node.attributeValue(for: "day", strategy: FyreDateStrategy()) else { throw MissingDay() }
    self.day = day
    title = node.textContent
    kind = node.attributeValue(
        for: "kind", expected: "\"release\" or \"holiday\"", session: page.session, parse: Kind.init
    ) ?? .release
}
```

If this throws an error, only this milestone is missing. If `kind` is wrong, the milestone is there without it. The author of the page reads both.

> Important: A page can say anything, and some frameworks end the app over a value that makes no sense, such as a latitude of 200. In Swift, whoever writes that finds it at once. In a page, it can come from a server at any time. So look at each value before the framework gets it.

## Read Arguments

In a style, a value is written as in Swift. ``FyreArguments`` reads the types of SwiftUI. For a type of another framework, write an enum with the names that a page can use:

```swift
/// `roadmapSymbols([.flag, .star.fill])`: the symbol of a release, and that of a holiday.
struct RoadmapSymbols: ViewModifier {
    enum Symbol: String { case flag, star, filledFlag = "flag.fill", filledStar = "star.fill" }

    let symbols: [Symbol]

    init(_ arguments: FyreArguments) throws {
        if let list = arguments.listIfPresent(at: 0) {
            symbols = [try list.value(at: 0), try list.value(at: 1)]
        } else {
            symbols = [.flag, .star]
        }
    }

    func body(content: Content) -> some View { content.environment(\.roadmapSymbols, symbols) }
}
```

- **A name with several parts,** such as `.star.fill`, is an enum case with the raw value `"star.fill"`.
- **A list** of your own enums, or of calls, comes from ``FyreArguments/listIfPresent(_:)``. A list of colors or numbers needs only `value`.
- **A call,** such as `.stride(by: 5)`, comes from ``FyreArguments/callIfPresent(_:named:)``. If the style has something else there, look for the next form that the framework allows.
- **An address** is `url: URL(string: "/terms")`, as in SwiftUI. Read its text with `try arguments.callIfPresent("url", named: "URL")?.value("string", as: String.self)`, and call ``FyreRenderContext/url(_:as:)`` in the `body` of the modifier. That returns the whole address, or `nil` if a page may not use it. ``FyreRenderContext/url(for:of:as:)`` does the same for an attribute. A text alone, such as `url: "/terms"`, is no address: in a stylesheet of another server, it would lead to the page and not to that server.
- **`isInherited: true`** in the first example says that this modifier only changes the environment. SwiftUI hands the environment from around a `NavigationStack` to every view in it, and so does the client then.

With `:next` in a style, the page names elements in a template. If your modifier needs content from there and no views, the name is in ``FyreTemplate/name``: `page.content(of: node, in: template.name, as: Milestone.self)`.

## Let the User Choose Something

Where the framework wants a `Binding`, the page names an attribute with `attr(day)`. It says what is chosen, and only the page changes it. When the user chooses something else, the page hears `change`, and decides:

```swift
struct RoadmapSelection: ViewModifier {
    let chosen: FyreAttribute
    @Environment(\.fyreContext) private var page

    func body(content: Content) -> some View {
        let day = chosen.text(in: page).flatMap { try? FyreDateStrategy().parse($0) }
        content.environment(\.chosenDay, Binding { day } set: { chosen.sendChange(to: $0, in: page) })
    }
}
```

The registration names the label of this argument in `attributeLabels`. Without that, the modifier gets what is in the attribute, and cannot know where it comes from.

## Add a Form Control

A control is an element in which people choose a value that a `<WebForm>` sends, such as the lowest and the highest price of a shop:

```vml
<WebForm method="get" action="/shoes">
    <PriceRange name="price" range='{"low": 20, "high": 80}'/>
    <Button type="submit">Show shoes</Button>
</WebForm>
```

[All of its code](https://github.com/fyre-project/fyre-swiftui/blob/main/Tests/FyreLibraryTests/PriceRangeControl.swift) is short. The library registers it with the type of its value, which can be one of its own:

```swift
extension FyreElementRegistry {
    /// Lets the pages of your app ask for a price range.
    public func registerPriceRange() {
        registerFormControl("PriceRange", .json(Prices.self), valueAlias: "range", sendsEachMember: true) { control in
            PriceRangeView(control: control)
        }
    }
}
```

The page writes the value as JSON in `range`, and `value` is an alias of it, as in every form control. A script reads and sets the same text. With `sendsEachMember`, the form sends the fields `price[low]` and `price[high]`, as servers read a structure. Without it, it sends the JSON as `price`.

The view gets the value as the type of the library, or `nil` without one, and tells the page a new one with `change(to:)`. It also says what is wrong with it, as `setValidity()` of a browser does:

```swift
struct PriceRangeView: View {
    let control: FyreFormControl<Prices?>

    private var prices: Prices { control.value ?? Prices(low: 0, high: 100) }

    var body: some View {
        VStack {
            price("Lowest price", \.low)
            price("Highest price", \.high)
        }
        .disabled(control.isReadOnly)
        .onChange(of: control.value, initial: true) {
            control.setValidity(prices.low > prices.high ? "The lowest price is above the highest one." : nil)
        }
    }

    private func price(_ title: String, _ end: WritableKeyPath<Prices, Double>) -> some View {
        HStack {
            Text("\(title): \(prices[keyPath: end], format: .number)")
            Button("Less", systemImage: "minus") { change(end, by: -10) }
            Button("More", systemImage: "plus") { change(end, by: 10) }
        }
    }

    private func change(_ end: WritableKeyPath<Prices, Double>, by step: Double) {
        var prices = prices
        prices[keyPath: end] += step
        control.change(to: prices)
    }
}
```

With `readonly`, the user cannot change a value of your own: `change(to:)` does nothing, and `isReadOnly` says so, so the view disables its buttons. Everything else that a control has comes from the client: `required`, `disabled`, `reset`, the events and the script property `value`. A view of SwiftUI that wants a `Binding` gets one from the value and `change(to:)`.

## Let a Guest Ask the User

A view can have a guest that asks questions by itself, such as a website with `alert()`, `confirm()` and `prompt()`. ``FyreGuestDialogs`` shows them where the dialogs of a script on the page appear:

```swift
/// Something in your view that asks the user by itself, such as a script or a website.
@MainActor
final class Guest {
    let origin = "https://parcels.example"
    private let dialogs = FyreGuestDialogs()

    func confirm(_ message: String, on page: FyreRenderContext) async -> Bool {
        await dialogs.ask(.confirm(message: message), from: origin, on: page) == .accepted(text: nil)
    }
}
```

The title of the dialog is always the host of `origin`, so nobody takes the question for one of the page or of the app. Without a host, no dialog appears, the answer is `.dismissed`, and the author of the page reads why.

The questions of the page come first. From the second one on, the user can block those of this guest, and only these. When the page or the element of your view goes away, or when you cancel the task, the dialog closes by itself with the answer `.dismissed`. If the guest goes earlier, call ``FyreGuestDialogs/close()``.

## What Only Your Library Knows

These are for the `body` of a view or modifier:

- **``FyreRenderContext/report(_:hint:)``** tells the author of the page what your view leaves out, and why. Nobody else can: without it, a part of the page is missing, and the console says nothing.
- **``FyreRenderContext/mayUse(_:)``** says whether the page may use a capability of the app. Ask it before your view shows something that the page could otherwise not find out, such as the place of the user on a map.
- **``FyreRenderContext/isLifecycleScreen``** is true on an offline, loading or error screen. A view that talks to the system by itself, such as one that sells something, has to be disabled there.

## Test It

The library `FyreTestSupport` has the helpers that Fyre uses for its own tests. `expectMatch` draws a page and the same views written in Swift, in light and in dark, and compares the pictures:

```swift
@Test("A page shows the elements of a library with their styles, as the same views in Swift")
func looks() async throws {
    try await expectMatch("""
    <Roadmap day="2026-12-24" style="roadmapSymbols([.flag.fill, .star]).roadmapSelection(day: attr(day))">
        <Milestone day="2026-12-01" style="tint(.green)">Version 1</Milestone>
        <Milestone day="2026-12-24" kind="holiday">Christmas Eve</Milestone>
    </Roadmap>
    """, registry: registry, size: Self.size) {
        HStack(alignment: .top) {
            Button {} label: { Label("Version 1", systemImage: "flag.fill") }.tint(.green)
            Button {} label: { Label("Christmas Eve", systemImage: "star").bold() }.tint(.primary)
        }
    }
}
```

Give each suite the trait `.oneAtATime`, because such tests share the screen. Add `FyreTestSupport` only to test targets, and never to an app. It has no fixed API: any change on `main` can break your tests.
