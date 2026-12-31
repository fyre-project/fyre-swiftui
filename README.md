<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/fyre-project/fyre-brand/main/svg/fyre-lockup-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/fyre-project/fyre-brand/main/svg/fyre-lockup-light.svg" />
    <img alt="fyre" src="https://raw.githubusercontent.com/fyre-project/fyre-brand/main/svg/fyre-lockup-dark.svg" height="64" />
  </picture>
</p>

# Fyre SwiftUI

Fyre shows pages from a server as real SwiftUI views. A page is written in VML, a markup language in which `<List>`, `<Toggle>` and `<NavigationLink>` are SwiftUI's own views, and a style such as `font(.title).padding(8)` is a chain of SwiftUI's own modifiers. So a website can send a native screen to an iPhone, iPad, Mac, Apple TV, Apple Watch or Apple Vision Pro, and change it without a new version of the app.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/garden-iphone-dark.jpg" />
    <img alt="The tasks and beds of a garden in a list, on an iPhone" src="docs/images/garden-iphone.jpg" width="18%" />
  </picture>
  <img alt="The tasks and beds of a garden in a list, on an iPad" src="docs/images/garden-ipad.jpg" width="27%" />
  <img alt="The tasks and beds of a garden in a list, on a Mac" src="docs/images/garden-mac.jpg" width="53%" />
</p>
<p align="center">
  <img alt="The tasks and beds of a garden in a list, on an Apple TV" src="docs/images/garden-tv.jpg" width="39%" />
  <img alt="The tasks and beds of a garden in a list, on an Apple Vision Pro" src="docs/images/garden-vision.jpg" width="39%" />
  <img alt="The tasks and beds of a garden in a list, on an Apple Watch" src="docs/images/garden-watch.jpg" width="18%" />
</p>

This one page is in all of these pictures. Each system draws it in its own way:

```vml
<NavigationStack>
    <List style='navigationTitle("Garden").tint(.green)'>
        <Section>
            <Text template="header">Today</Text>
            <Toggle isOn><Label systemImage="drop.fill">Water the tomatoes</Label></Toggle>
            <Toggle><Label systemImage="scissors">Cut the basil</Label></Toggle>
        </Section>
        <Section>
            <Text template="header">Beds</Text>
            <NavigationLink destination="/tomatoes"><Label systemImage="sun.max.fill">Tomatoes</Label></NavigationLink>
            <NavigationLink destination="/basil"><Label systemImage="leaf.fill">Basil</Label></NavigationLink>
            <NavigationLink destination="/carrots"><Label systemImage="carrot.fill">Carrots</Label></NavigationLink>
        </Section>
        <Section>
            <Text template="header">Rain barrel</Text>
            <ProgressView value="0.62">62 of 100 liters</ProgressView>
        </Section>
    </List>
</NavigationStack>
```

## Quick Start

In Xcode, make a new app. Choose **File > Add Package Dependencies…**, enter `https://github.com/fyre-project/fyre-swiftui` with the branch `main`, and add the libraries **FyreSwiftUI** and **FyreCraneMock** to the app. Then replace the code of the app with this:

```swift
import SwiftUI
import FyreCraneMock
import FyreSwiftUI

@main
struct QuickStartApp: App {
    @State private var engine = FyreEngine(host: QuickStartApp.makeServer())

    var body: some Scene {
        WindowGroup {
            FyreView(url: URL(string: "https://app.example/")!, engine: engine)
        }
    }

    /// Stands in for a server. Each page is a text with SwiftUI's views in it.
    private static func makeServer() -> LocalVMLMockHost {
        let host = LocalVMLMockHost()
        host.registerRoute("/", vml: """
        <NavigationStack>
            <List style='navigationTitle("Planets")'>
                <NavigationLink destination="/mars">
                    <Label systemImage="globe">Mars</Label>
                </NavigationLink>
            </List>
        </NavigationStack>
        """)
        host.registerRoute("/mars", vml: """
        <VStack spacing="12" style='navigationTitle("Mars")'>
            <Image systemName="globe" style="font(.system(size: 80)).foregroundStyle(.red)" />
            <Text style="font(.title2).bold()">The fourth planet</Text>
            <Text style="foregroundStyle(.secondary)">A year there takes 687 days.</Text>
        </VStack>
        """)
        return host
    }
}
```

The app shows a list. A tap on "Mars" opens the second page, with the animation and the back button of the system.

### On a Mac

Every app on a computer also loads a page again with Command-R, has a menu "History", and ends when its last window closes. For this, let each window keep its tab. The imports and `@main` stay as they are:

```swift
private let home = URL(string: "https://app.example/")!

struct QuickStartApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            PageWindow(engine: delegate.engine)
        }
        .commands { PageCommands() }
    }

    // `makeServer()` of above, without `private`.
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = FyreEngine(host: QuickStartApp.makeServer())

    /// The pages that can ask have been asked when the last window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        Task {
            await engine.shutdown()
            app.terminate(nil)
        }
        return false
    }
}

struct PageWindow: View {
    let engine: FyreEngine
    @State private var session: FyreTabSession?

    var body: some View {
        if let session {
            FyreView(session: session)
                .focusedSceneValue(session)
        } else {
            ProgressView()
                .task { session = try? await engine.openTab(url: home) }
        }
    }
}

struct PageCommands: Commands {
    @FocusedValue(FyreTabSession.self) private var session

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Reload") { session?.reload() }.keyboardShortcut("r")
        }
        CommandMenu("History") {
            Button("Back") { session?.goBack() }.keyboardShortcut("[")
            Button("Forward") { session?.goForward() }.keyboardShortcut("]")
            Button("Home") { session?.navigate(to: home) }.keyboardShortcut("h", modifiers: [.command, .shift])
        }
    }
}
```

## What Works Today

- **A page has to come from inside your app for now.** The engine that loads pages from a website is Crane, and it is not ready yet. Until then, `crane-mock` stands in for it, and only knows the pages, stylesheets and answers that your app gives it, as `makeServer()` does above. With the address of your own server, a `FyreView` only shows an error.
- **No script in a page runs yet,** because `crane-mock` has no JavaScript. So these wait for Crane: calls from a page to the app, such as `fyre.call` and `fyre.clipboard`, the question before a page is left (`beforeunload`), and every change that a page makes by itself, such as opening a sheet when the user taps on a button.
- **All else works:** the views and modifiers of SwiftUI, stylesheets, animations, links from page to page, forms, files that a server sends, web fonts, screens for when there is no network, and views and modifiers of your own app. [SwiftUICoverage.txt](Tests/FyreSwiftUITests/SwiftUICoverage.txt) lists what SwiftUI has, and says which names a page cannot use and why.
- **Nothing is released yet.** Every change on `main` can break your code.

## Guides

For people who build an app:

- [Your First Page](Sources/FyreSwiftUI/FyreSwiftUI.docc/FirstPage.md): what a page looks like, and where it comes from
- [Views and Modifiers of Your App](Sources/FyreSwiftUI/FyreSwiftUI.docc/ViewsAndModifiers.md): how a page uses your own SwiftUI code
- [Write an Add-on Library](Sources/FyreSwiftUI/FyreSwiftUI.docc/WritingALibrary.md): how a package brings the elements of another framework to a page
- [Capabilities and Native Functions](Sources/FyreSwiftUI/FyreSwiftUI.docc/CallsFromAPage.md): how a page calls the app
- [An Engine of Your Own](Sources/FyreSwiftUI/FyreSwiftUI.docc/OwnEngine.md): how another engine takes the place of `crane-mock`

For people who write the pages:

- [Forms and AutoFill](Sources/FyreSwiftUI/FyreSwiftUI.docc/Forms.md)
- [Going From Page to Page](Sources/FyreSwiftUI/FyreSwiftUI.docc/Navigation.md)
- [Files](Sources/FyreSwiftUI/FyreSwiftUI.docc/Files.md)

Xcode shows them, too, with the reference of the API: **Product > Build Documentation**.

## Examples

```bash
# One file with a page, a form, and a view and a modifier of the app
swift run --package-path Example/FyreStarter FyreStarter

# Slate — an indie film studio & screening showcase app across all 6 Apple OSes
swift run FyrePreviewApp
swift run FyrePreviewApp --route /composer --theme editorial

# The same on an iPhone, an iPad, an Apple TV, an Apple Watch or an Apple Vision Pro
./scripts/run-showcase.sh list
./scripts/run-showcase.sh iphone
```

## Libraries

| Library | What it is for |
| --- | --- |
| `FyreSwiftUI` | `FyreView`, which shows a page, `FyreEngine`, and the registry for the views, modifiers and functions of your app |
| `FyreCraneMock` | The engine that stands in for Crane, with the pages that your app gives it |
| `FyreBridge` | The protocol for an engine, and the values that cross it. An app needs it for a few types, such as `FyreClientProfile` |
| `FyreLocation`, `FyreMotion`, `FyreNotifications` | Let a page ask for the location, the motion of the device, or notifications. An app without them needs no permission for these |
| `FyreTestSupport` | Only for tests: what [an add-on library](Sources/FyreSwiftUI/FyreSwiftUI.docc/WritingALibrary.md#test-it) needs to compare a page with the same views in Swift. Never add it to an app. It can change at any time |

No library needs another package.

### Add-ons

Charts, maps, websites and purchases are no part of SwiftUI. A page gets them from add-ons: libraries in other repositories, which need Fyre SwiftUI and do nothing without it.

| Add-on | What a page can use with it |
| --- | --- |
| [Fyre SwiftUI Charts](https://github.com/fyre-project/fyre-swiftui-charts) | `<Chart>`, with the marks, axes and scales of Swift Charts |
| [Fyre SwiftUI MapKit](https://github.com/fyre-project/fyre-swiftui-mapkit) | `<Map>`, with its markers, lines, shapes and controls |
| [Fyre SwiftUI StoreKit](https://github.com/fyre-project/fyre-swiftui-storekit) | `<ProductView>`, `<StoreView>` and `<SubscriptionStoreView>`, to sell something in the App Store |
| [Fyre SwiftUI WebKit](https://github.com/fyre-project/fyre-swiftui-webkit) | `<WebView>`, which shows a website inside of the page |

You can write one for any other framework ([how](Sources/FyreSwiftUI/FyreSwiftUI.docc/WritingALibrary.md)).

## Versions and Compatibility

Version numbers follow [semantic versioning](https://semver.org), without patch versions. [CHANGELOG.md](CHANGELOG.md) says what changed.

- **Until 1.0, every version may break your code or change how a page looks.**
- **You need Swift 6.4 (Xcode 27) or later.**
- **It supports the current version of iOS, iPadOS, macOS, tvOS, watchOS and visionOS, and the one before it.** Today, these are 27 and 26. When version 28 comes out, the oldest one becomes 27.
- **It is tested** every day on macOS 26 and 27 and in simulators with version 27 of the other systems and with iPadOS 26, and before a release also in simulators with version 26. [CONTRIBUTING.md](CONTRIBUTING.md#what-is-tested-where) says which tests run where.
- **It follows the specs as they are on their `main`:** [VML](https://github.com/fyre-project/vml-spec), the markup, [VSS](https://github.com/fyre-project/vss-spec), the stylesheets, and [the one for clients](https://github.com/fyre-project/client-spec).

## Links

- [Discussions](https://github.com/fyre-project/fyre-swiftui/discussions): questions, bugs and ideas
- [CONTRIBUTING.md](CONTRIBUTING.md): how to report a bug, and the checks that every change has to pass
- [AGENTS.md](AGENTS.md): how the code is organised, and what a test has to look like
- [SECURITY.md](SECURITY.md): how to report a security problem
- [crane-mock](https://github.com/fyre-project/crane-mock): the engine that stands in for Crane
