# Your First Page

What a page looks like, and where it comes from.

## Overview

A page is a text in VML, the View Markup Language. Each element is the SwiftUI view with the same name, and its attributes are the arguments of the view:

```vml
<VStack alignment="leading" spacing="12">
    <Text>Three tasks are left.</Text>
    <Toggle isOn>Show All</Toggle>
</VStack>
```

An attribute holds data, and never Swift, so any server or script can write it: a number, a word such as `leading`, or several with commas in between, such as `axes="horizontal,vertical"`. A list of things with parts is JSON, as in `<LazyVGrid columns='[{"size": {"adaptive": {"minimum": 120}}}]'>`.

An attribute without a value is true: `<Toggle isOn>` is a switch that is on, and `<TextField name="email" required>` is a field that has to be filled in. A script reads an empty text from it. Only an `aria-` attribute without a value means its default.

`style` holds modifiers, written as in Swift:

```vml
<Text style="font(.title2).bold().foregroundStyle(.secondary)">Three tasks are left.</Text>
```

Where a view or a modifier takes more than one view, `template` says which child is which:

```vml
<List>
    <Section>
        <Text template="header">Today</Text>
        <Text>Water the plants</Text>
    </Section>
</List>
```

The [VML specification](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md) has all rules.

## Give the Engine a Page

A ``FyreView`` asks the engine for the page at an address. The engine that loads pages from a website is not ready yet. Until then, `LocalVMLMockHost` from the library FyreCraneMock stands in for the engine and for the server, and gets its pages from your app:

```swift
let host = LocalVMLMockHost()
host.registerRoute("/", vml: "<Text>Hello</Text>")
```

A dynamic route makes the page anew each time. It sees the whole request: the data of a form, the headers, and what the device looks like. So a watch can get a page of its own:

```swift
host.registerDynamicRoute("/greeting") { request in
    let isWatch = request.accept.profile.target == .watchos
    return .vml("<Text>\(isWatch ? "Hello, watch" : "Hello, everybody else")</Text>")
}
```

A real server reads the same from the `Accept` header, for example `text/swiftui+vml; target=watchos`.

## Add a Stylesheet

A stylesheet in VSS gives styles to many elements at once. Its rules look like those of CSS, and each one holds modifiers of SwiftUI:

```swift
host.registerStylesheet("/styles/app.vss", vss: """
.title { font(.title).bold(); }

@media (prefers-color-scheme: dark) {
    .title { foregroundStyle(.yellow); }
}
""")
```

A page with a `<head>` names it there:

```vml
<vml>
    <head>
        <title>Tasks</title>
        <link rel="stylesheet" type="text/swiftui+vss" href="/styles/app.vss" />
    </head>
    <body>
        <Text class="title">Tasks</Text>
    </body>
</vml>
```

The [VSS specification](https://github.com/fyre-project/vss-spec/blob/main/SPEC.md) has all rules.

## Show Images and Videos

An image comes through the engine, too, and so do a web font, a 3D model and a video. A route can answer with any file:

```swift
host.registerDynamicRoute("/logo.png") { _ in FyreRouteResponse(contentType: "image/png", body: logo) }
```

```vml
<AsyncImage src="/logo.png" />
```

Nothing comes from the web until the app wants that:

```swift
host.registerNetwork()
```

This is only for such files, and not for pages. As on the web, the server of a page can forbid them with `Content-Security-Policy`. The parts of a stream (HLS) are the only exception: except on a Mac, the player of the system loads them itself, so nobody checks where their server redirects them to.

## Find a Mistake

If an element, an attribute or a modifier is wrong, Fyre leaves it out and shows the rest of the page. The console of Xcode says what is wrong, with a code such as `FYRE-TAG-002` for a wrong spelling. Your app can hear it, too:

```swift
FyreDiagnostics.onEvent = { event in print(event.compactDescription) }
```

## Show Something Without a Network

While the first page loads, and when it cannot be loaded, Fyre shows a simple screen. The app can bring its own:

```swift
let engine = FyreEngine(host: host, bundledTemplates: """
<ProgressView template="connecting" />
<Text template="disconnected">There is no connection.</Text>
<Text template="error">This page does not open.</Text>
""")
```

A site can also send such screens for its own pages, in the `<head>` ([VML, section 5.3](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#53-lifecycle-template-states--strict-head-scoping)).
