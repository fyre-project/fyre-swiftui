# Views and Modifiers of Your App

How a page uses the SwiftUI code of your app.

## Overview

A page can use views and modifiers of your app like those of SwiftUI. Add them to a ``FyreElementRegistry``, and give it to the engine. Once the engine has started, nothing can be added any more.

## Add a View

The name is the one that a page writes, as in `<SalesChart />`. The view gets its element:

```swift
registry.registerView("SalesChart") { node in SalesChart(node: node) }
```

It reads the element and draws it anew when something changes, but never changes it. What the user does goes to the page, and the page decides what is different then. The modifier below shows how to send it an event.

Its other attributes come from ``FyreNode``, and `childrenViews()` shows its children. An attribute holds data, and never Swift: a number, a word such as `large`, or several with commas in between. `attributeValue(for:expected:session:parse:)` reads it in your own way, and tells the author of the page what you expect when it can't. An address in an attribute can lead anywhere, so read it with ``FyreRenderContext/url(for:of:as:)``, which only returns one that the page may use.

A view that leads to another page is a link. Register it with a ``FyreElementDescriptor``: name the attribute with the address in `linkAttributes`, say with `linkOpens` how the page comes, and call ``FyreRenderContext/activate(_:)`` when the user taps. The engine then opens the address, unless a script of the page stops the tap.

If the closure throws an error, the children of the element take its place, and the rest of the page stays as it is.

## Add a Form Control

A form control is an element in which people choose a value that a `<WebForm>` sends. The app registers it with the type of its value:

```swift
registry.registerFormControl("StarRating", .numeric, valueAlias: nil) { rating in StarRating(rating: rating) }
```

The view gets a ``FyreFormControl``. It has the value of the page, and ``FyreFormControl/change(to:isFinal:)`` tells the page what the user chooses:

```swift
struct StarRating: View {
    let rating: FyreFormControl<Double>

    var body: some View {
        HStack {
            ForEach(1...5, id: \.self) { star in
                Button("\(star) of 5 stars", systemImage: Double(star) <= rating.value ? "star.fill" : "star") {
                    rating.change(to: Double(star))
                }
            }
        }
        .labelStyle(.iconOnly)
    }
}
```

Now a page can write `<StarRating name="stars" value="4"/>`. The control has all that the controls of the client have, because they are registered in the same way:

- The attribute with its value, here `value`, and `name`, `form`, `disabled`, `required` and `readonly`. A number also has `min`, `max` and `step`, and a date `min` and `max`.
- With `readonly`, the user cannot change a text, a date or a `.json` value, and ``FyreFormControl/isReadOnly`` says so. All others can still be changed, as in a browser.
- A `<WebForm>` sends it, checks it, and sets it back with `reset`.
- A script reads and sets `value`, and the page hears `input` and `change`.

There is no binding to the value: the value comes down from the page, and what the user wants goes up. The type says what the view gets:

| Type | The view gets | Such as |
| --- | --- | --- |
| `.text` | `String` | `<TextField>` |
| `.checked` | `Bool` | `<Toggle>` |
| `.selection` | `[String]` | `<Picker>`, `<List>` |
| `.numeric` | `Double` | `<Slider>`, `<Stepper>` |
| `.date` | `Date` | `<DatePicker>` |
| `.multiDate` | `Set<DateComponents>` | `<MultiDatePicker>` |
| `.color` | `Color` | `<ColorPicker>` |
| `.files` | `[URL]` | `<PhotosPicker>` |
| `.json(PriceRange.self)` | `PriceRange?` | a type of your own |

With `.files`, the value is the files that the form would send. No attribute names them, `reset` takes them away, and a script can set the property `files`.

`valueAlias` says which attribute `value` is an alias of. For a `<Toggle>`, that is `isOn`, as in SwiftUI: a page writes `<Toggle isOn="true">`, and `value="true"` means the same. Say `nil` if the attribute is `value` itself, as for a `<Slider>` and these stars.

If the user has entered something that is wrong, say so with ``FyreFormControl/setValidity(_:)``. Then the form does not send. [Write an Add-on Library](doc:WritingALibrary#Add-a-Form-Control) shows this with a value of several parts.

## Add a Modifier

A page writes `card(tint: .yellow)`. The closure reads the arguments, and returns any `ViewModifier`:

```swift
registry.registerViewModifier("card") { arguments in
    Card(tint: try arguments.valueIfPresent("tint") ?? .blue)
}
```

An argument is a value of Swift or SwiftUI (``FyreStyleValue``), or an enum of your own with a `String` as its raw value: `.calm` in a style is then the case with the raw value `"calm"`. If an argument is missing or wrong, or if the closure does not ask for it, the element appears without the modifier, and the author of the page reads why. A stylesheet can ask whether the app has the modifier: `@supports (card())`.

`registerTextModifier`, `registerImageModifier` and `registerShapeModifier` add modifiers that only a text, an image or a shape has.

## Add Content That Is No View

Some views take no views: a chart takes marks, and a map takes pins. If you register such a view, register what stands in it, too. This app has a small chart of its own:

```swift
registry.registerView("SalesChart") { node in SalesChart(node: node) }
registry.registerContent("SalesDay") { node, _ in
    SalesDay(name: node.attributeValue(for: "name") ?? "", orders: node.finiteDouble(for: "orders") ?? 0)
}
registry.registerContentModifier("cornerRadius") { arguments in
    let radius: CGFloat = try arguments.value(at: 0)
    return { (day: SalesDay) in day.withCorners(radius) }
}
```

A `SalesDay` is no view, but says what the chart has to draw. All that stands in the chart has this type, and so the client knows which modifiers it can have:

```swift
struct SalesDay {
    let name: String
    let orders: Double
    var cornerRadius: CGFloat = 0

    func withCorners(_ radius: CGFloat) -> SalesDay { SalesDay(name: name, orders: orders, cornerRadius: radius) }
}
```

The view gets its content by the same type:

```swift
struct SalesChart: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    var body: some View {
        HStack(alignment: .bottom) {
            ForEach(page.content(of: node, as: SalesDay.self)) { day in
                VStack {
                    RoundedRectangle(cornerRadius: day.content.cornerRadius).frame(width: 40, height: 8 * day.content.orders)
                    Text(day.content.name)
                }
            }
        }
    }
}
```

A page then writes:

```vml
<SalesChart>
    <SalesDay name="Monday" orders="12" style="cornerRadius(6)" />
    <SalesDay name="Tuesday" orders="9" />
</SalesChart>
```

When an element changes, the view gets its content anew. If something is wrong with one day, only this one is missing. It is no view, so `:hover` and `aria-label` do nothing on it.

An argument can also be a call, such as the one in `foregroundStyle(by: .value("City", "Berlin"))`. The modifier reads it with ``FyreArguments/callIfPresent(_:named:)``.

## Send an Event

With ``FyreEventName`` the page chooses the name of an event, as in `closable(perform: noteClosed)`:

```swift
registry.registerViewModifier("closable") { arguments in
    Closable(event: try arguments.value("perform"), label: try arguments.valueIfPresent("label"))
}
```

The modifier finds its element in the environment:

```swift
struct Closable: ViewModifier {
    let event: FyreEventName
    let label: String?
    @Environment(FyreNode.self) private var node
    @Environment(\.fyreContext) private var page

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            Button(label ?? "Close", systemImage: "xmark") {
                page.dispatchCustomEvent(node.id, name: event.rawValue, isFromUser: true)
            }
        }
    }
}
```

`isFromUser` says that the event comes straight from a tap. Only then, the page can open the browser or a file.
