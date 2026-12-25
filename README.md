<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/fyre-project/fyre-brand/main/svg/fyre-lockup-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/fyre-project/fyre-brand/main/svg/fyre-lockup-light.svg" />
    <img alt="fyre" src="https://raw.githubusercontent.com/fyre-project/fyre-brand/main/svg/fyre-lockup-dark.svg" height="64" />
  </picture>
</p>

# Fyre SwiftUI

A zero-dependency Swift 6 multiplatform SwiftUI runtime for **VML (`text/swiftui+vml`)** and **View Style Sheets (`text/swiftui+vss` & `text/vss`)** across **iOS 18+, iPadOS 18+, macOS 15+, tvOS 18+, watchOS 11+, and visionOS 2+**.

## Highlights

- **Zero External Dependencies** — Pure Swift 6 (`swift-tools-version: 6.4`) built exclusively on Apple platform frameworks (`SwiftUI`, `Observation`, `Synchronization`, `Foundation`, `CoreText`, `os`).
- **6 Apple Device Families** — Tailored layouts, platform guards, and RFC 9110 `Accept: text/swiftui+vml` environment negotiation across iPhone, iPad, Mac, Apple TV, Apple Watch, and Apple Vision Pro.
- **Full VSS Core Stylesheets** — Supports `<link rel="stylesheet">`, inline `<style>`, `@import`, `@layer`, `@media`, `@supports`, `&` nesting, inheritable `--custom-properties` (`var()`), `attr()`, `reset;`, and interned `RenderCommit.styleTable` diffs.
- **Atomic Tree Diffing** — `FyreNodeStore` applies sequenced `RenderCommit` / `RenderOp` batches (`resetDocument`, `insertSubtree`, `removeSubtree`, `setAttribute`, `removeAttribute`, `setText`, `setControlState`, `setInteractionStates`, `setFocus`, `setInternedStyles`) with fine-grained `@Observable` SwiftUI invalidation.
- **Real SwiftUI Modifiers** — A style such as `font(.title).padding(8)` runs SwiftUI's own modifiers, for views, texts, images and shapes. An app adds views and modifiers of its own with a few lines.
- **Remote Web Fonts, Animations & Media** — Runtime `@font-face` / `<FontFace>` loading via `CoreText`, `<AsyncImage>`, and declarative SwiftUI animation primitives (`KeyframeAnimator`, `PhaseAnimator`, springs, transitions).
- **4-Tier Lifecycle Templates & Offline PWA UX** — Live `<head>` → Persisted `<head>` → App-Bundled → Built-in cascade for `connecting`, `disconnected`, `error`, and `not-found` states.
- **Native Navigation, Sheets & Dialogs** — The history of a tab in SwiftUI's `NavigationStack`, pages that stay as they were until the user comes back, native `.sheet` / `.fullScreenCover` presentations, and `alert()` / `confirm()` / `prompt()` dialogs.
- **Forms as on the Web** — `<WebForm>` sends the values of regular SwiftUI controls to a server, as a form in a browser does, with the Return key, `reset`, and a question before anything is sent a second time.
- **Any Engine** — The client knows its engine only through the protocol `FyreEngineHost`. `crane-mock` is in a module of its own, which an app with another engine does not link.
- **Opt-In Capability Modules** — Separate `FyreLocation`, `FyreMotion`, and `FyreNotifications` packages keep privacy-sensitive frameworks completely out of core app binaries unless explicitly linked.
- **Browser-Grade Fault Isolation** — Unknown tags, casing typos, bad modifier arguments, `NaN`/inverted control ranges, and throwing view builders degrade cleanly while emitting structured `FyreDiagnostics`.

## Package Modules

| Module | Description |
| --- | --- |
| **`FyreBridge`** | The protocol between the client and an engine (`FyreEngineHost`), and the values that cross it, such as `RenderCommit`, `FyreControlState` and `FyreClientProfile`. It links no engine. |
| **`FyreCraneMock`** | The `crane-mock` engine. `LocalVMLMockHost` serves the pages and forms of your app from memory, and `ProgrammaticMockHost` shows what a test sends. |
| **`FyreSwiftUI`** | The client: `FyreEngine`, `FyreView`, `FyreTabSession`, the registry for the views, modifiers, functions and capabilities of an app (`FyreElementRegistry`), and `FyreDiagnostics`. |
| **`FyreLocation`** | Opt-in CoreLocation capability bridge (`PrivacyInfo.xcprivacy`-clean separation from core). |
| **`FyreMotion`** | Opt-in CoreMotion capability bridge. |
| **`FyreNotifications`** | Opt-in UserNotifications capability bridge. |
| **`FyreShowcaseKit`** | Shared **16-screen** interactive multiplatform showcase (`ShowcaseController`, `ShowcaseRootView`, and tailored VML + VSS fixtures for iOS/iPadOS/macOS/visionOS, tvOS, and watchOS). |
| **`FyrePreviewApp`** | SwiftPM executable launching the showcase directly on macOS (`swift run FyrePreviewApp`). |
| **`Example/FyreShowcase`** | Multiplatform Xcode app project (`project.yml` + XcodeGen) targeting iPhone, iPad, Mac, Apple Vision Pro, Apple TV, and Apple Watch with native AppIcons and 3-layer visionOS/tvOS parallax assets. |
| **`Example/FyreStarter`** | Minimal standalone SwiftPM starter app demonstrating bundled lifecycle templates, offline caching, and custom routes. |

## Installation

Add `fyre-swiftui` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/fyre-project/fyre-swiftui.git", branch: "main"),
]
```

### Versions and Compatibility

Version numbers follow [semantic versioning](https://semver.org), but there are no patch versions: a fix comes with the next version. [CHANGELOG.md](CHANGELOG.md) says what changed.

- **Until 1.0, every version may break your code or change how a page looks.** Once 0.1.0 is released, depend on `.upToNextMinor(from: "0.1.0")`. SwiftPM's `from: "0.1.0"` would also accept 0.2.0.
- **You need Swift 6.4 (Xcode 27) or later** and iOS 18, macOS 15, tvOS 18, watchOS 11 or visionOS 2 as the oldest system. A version that needs more than the one before it counts as a breaking change.
- **It is tested** every day on macOS 15 and 27 and in simulators with version 27 of the other systems, and before a release also in simulators with the oldest ones. [CONTRIBUTING.md](CONTRIBUTING.md#what-is-tested-where) says which tests run where.
- **On macOS 15**, nearly all of it works as on newer systems. Long pages open slowly there ([#275](https://github.com/fyre-project/fyre-swiftui/issues/275)), so put many rows into a `<List>` or a `<LazyVStack>`. Also known: a page often cannot put the cursor into a field ([#274](https://github.com/fyre-project/fyre-swiftui/issues/274)), and a scroll view is sometimes in the wrong place ([#276](https://github.com/fyre-project/fyre-swiftui/issues/276), [#277](https://github.com/fyre-project/fyre-swiftui/issues/277)).
- **It follows** VML 2.2.0, VSS 1.2.0 and client-spec 2.0.0.

## Quick Start

### Rendering `text/swiftui+vml` & `text/swiftui+vss`

```swift
import SwiftUI
import FyreCraneMock
import FyreSwiftUI

struct DemoView: View {
    @State private var engine: FyreEngine

    init() {
        let host = LocalVMLMockHost()
        host.registerStylesheet(
            "/styles/app.vss",
            vss: """
            @layer components {
                .hero-title { font(.largeTitle); bold(); foregroundStyle(.blue); }
            }
            """
        )
        host.registerRoute(
            "/hello",
            vml: """
            <!doctype swiftui+vml>
            <vml>
                <head>
                    <title>Hello Fyre</title>
                    <link rel="stylesheet" type="text/swiftui+vss" href="/styles/app.vss" />
                </head>
                <body>
                    <VStack spacing="16" style="padding(24)">
                        <Text class="hero-title">Hello from Fyre</Text>
                        <Button id="btn-greet" style="buttonStyle(.borderedProminent)">
                            <Label systemImage="sparkles">
                                <Text>Tap Me</Text>
                            </Label>
                        </Button>
                    </VStack>
                </body>
            </vml>
            """
        )
        _engine = State(initialValue: FyreEngine(host: host))
    }

    var body: some View {
        FyreView(url: URL(string: "https://app.example/hello")!, engine: engine)
    }
}
```

### Running the 16-Screen Multiplatform Showcase

Launch directly via SwiftPM on macOS:

```bash
swift run FyrePreviewApp
swift run FyrePreviewApp --route /vss
swift run FyrePreviewApp --route=/benchmark

# Or run the minimal starter app
swift run --package-path Example/FyreStarter
```

Build and launch the multiplatform `.app` across macOS and all Apple Simulators:

```bash
./scripts/run-showcase.sh list       # Inspect available simulators & supported OS versions
./scripts/run-showcase.sh macos      # Build & launch native macOS .app
./scripts/run-showcase.sh iphone     # Build & launch on iPhone Simulator (iOS 18.0+)
./scripts/run-showcase.sh ipad       # Build & launch on iPad Simulator (iOS 18.0+)
./scripts/run-showcase.sh vision     # Build & launch on Apple Vision Pro Simulator (visionOS 2.0+)
./scripts/run-showcase.sh watch      # Build & launch on Apple Watch Simulator (watchOS 11.0+)
./scripts/run-showcase.sh tv         # Build & launch on Apple TV Simulator (tvOS 18.0+)
./scripts/run-showcase.sh multi      # Launch side-by-side on iPhone + iPad (or custom selectors)
./scripts/run-showcase.sh all        # Launch across all 5 Apple simulator families
./scripts/run-showcase.sh xcode      # Open Example/FyreShowcase/FyreShowcase.xcodeproj
```

### Running Tests & Benchmarks

```bash
# macOS SwiftPM test suite (Debug & Release)
swift test
swift test -c release

# Let the conformance kit check this client: first its files, then its tests
./scripts/tck.sh run

# Time limits for parsing and updating a page, on a Mac that has nothing else to do
./scripts/benchmark.sh

# No warnings, nothing from SwiftLint, and no debug code or privacy framework in a release
./scripts/audit-release.sh

# A release build for real devices
./scripts/build-devices.sh ios

# Full multiplatform simulator test suite across macOS + iOS, tvOS, watchOS & visionOS
./scripts/test-simulators.sh all
./scripts/test-simulators.sh simulators
./scripts/test-simulators.sh ios
```

`swift test` needs nothing but this repository. The conformance tests use the fixtures of one release of [fyre-tck](https://github.com/fyre-project/fyre-tck), which are copied into `Tests/FyreTCKTests/fyre-tck`. To move to another release, change the version in `scripts/tck.sh` and run `./scripts/tck.sh sync`. To try fixtures you are still writing, point `FYRE_TCK_DIR` at your checkout of the kit.

## VML Markup Overview

### PascalCase Tags & `style="..."` Modifiers

VML uses exact case-sensitive SwiftUI tag names and applies modifiers via `style="..."` or external/inline VSS stylesheets:

```xml
<ScrollView>
    <VStack alignment="leading" spacing="12" style="padding(20)">
        <Text style="font(.title2).bold().foregroundStyle(.primary)">
            Typography &amp; Layout
        </Text>
        <Text style="font(.body).foregroundStyle(.secondary)">
            Nested <Text style="bold().foregroundStyle(.blue)">Text</Text> spans and
            inline <Image systemName="bolt.fill" /> SF Symbols compose natively.
        </Text>
        <Image systemName="star.fill" style="resizable().scaledToFit().frame(width: 48, height: 48).foregroundStyle(.orange)" />
        <Circle style="trim(from: 0, to: 0.75).stroke(.blue, lineWidth: 8).rotationEffect(.degrees(-90)).frame(width: 80, height: 80)" />
    </VStack>
</ScrollView>
```

### Named Templates, One-Way `attr()` & Events

```xml
<VStack style='alert("Confirm Action?", isPresented: attr(showAlert), actions: :alertActions).onTapGesture(perform: cardTapped)'>
    <Button template="alertActions" role="destructive">
        <Text>Confirm</Text>
    </Button>
    <Text>Tap to dispatch cardTapped</Text>
</VStack>
```

A style names its own events. Modifiers skip the names that the client and the engine use themselves, such as `click` or `popstate`, so that a style can neither press a button nor tell the page that the user has gone back. A modifier of your app reads a name with `FyreEventName` to keep the same rule.

### Forms

`<WebForm>` sends the values of its controls to a server, as a form in a browser does. It draws nothing itself, and the controls and buttons in it are regular SwiftUI views. The `<Form>` of SwiftUI is something else: it arranges rows, and sends nothing.

```xml
<WebForm action="/profile" method="post">
    <Form>
        <TextField name="email" type="email" required="true">Email</TextField>
        <DatePicker name="birthday" displayedComponents="date">Birthday</DatePicker>
        <Button type="submit">Save</Button>
        <Button type="reset">Undo</Button>
    </Form>
</WebForm>
```

Files come from SwiftUI's own pickers. An element with a `name`, and with `fileImporter` or `photosPicker` in its `style` attribute, sends what the user has chosen there, or has dropped or pasted on it:

```xml
<WebForm action="/apply" method="post" enctype="multipart/form-data">
    <Button id="cv" name="cv" style="fileImporter(isPresented: attr(choosing), allowedContentTypes: [.pdf])">
        Choose your CV
    </Button>
    <Button type="submit">Send</Button>
</WebForm>
```

The page opens the picker by setting `choosing`, and shows the names of the files itself. The client hands the engine one part of a file after the other, so a film of several gigabytes never has to fit into the memory.

An element of your app takes part if its `FyreElementDescriptor` says `formRole: .control`. To try a form without a server, let `LocalVMLMockHost` answer it. It takes at most 32 MB for each form:

```swift
host.registerDynamicRoute("/profile") { request in
    let email = request.formData.first { $0.name == "email" }?.value ?? ""
    guard email.hasSuffix("@example.com") else { return .vml(profilePage(problem: "Use your work address."), status: 422) }
    return .redirect(to: "/welcome")
}
```

### Keyboards and AutoFill

The `type` of a `<TextField>` chooses the keyboard: `email`, `tel`, `url`, `number` or `search`. With `email` and `url`, the user also writes without capital letters and autocorrection. `autocomplete` on a field, or else on its `<WebForm>`, says in the words of the [HTML standard](https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#autofill) what the system can suggest, such as a name or a saved password. With `off`, it suggests nothing. A modifier of the page for the same thing wins, such as `keyboardType` or `textContentType`.

```xml
<WebForm action="/session" method="post">
    <TextField name="user" autocomplete="username">User name</TextField>
    <SecureField name="password" autocomplete="current-password">Password</SecureField>
    <Button type="submit">Sign In</Button>
</WebForm>
```

For saved passwords, the app has to name the website with `webcredentials:` in its associated domains, as Apple explains in [Supporting associated domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains).

A name can have words such as `section-a`, `shipping`, `billing`, `home`, `work` or `mobile` in front, as in `shipping home tel`, and `webauthn` after it. Each one stands for this content type:

| `autocomplete` | `textContentType` |
| --- | --- |
| `name` | `name` |
| `honorific-prefix` | `namePrefix` |
| `given-name` | `givenName` |
| `additional-name` | `middleName` |
| `family-name` | `familyName` |
| `honorific-suffix` | `nameSuffix` |
| `nickname` | `nickname` |
| `username`, or `webauthn` alone | `username` |
| `current-password` | `password` |
| `new-password` | `newPassword` |
| `one-time-code` | `oneTimeCode` |
| `organization-title` | `jobTitle` |
| `organization` | `organizationName` |
| `street-address` | `fullStreetAddress` |
| `address-line1` | `streetAddressLine1` |
| `address-line2` | `streetAddressLine2` |
| `address-level1` | `addressState` |
| `address-level2` | `addressCity` |
| `address-level3` | `sublocality` |
| `country-name` | `countryName` |
| `postal-code` | `postalCode` |
| `cc-name` | `creditCardName` |
| `cc-given-name` | `creditCardGivenName` |
| `cc-additional-name` | `creditCardMiddleName` |
| `cc-family-name` | `creditCardFamilyName` |
| `cc-number` | `creditCardNumber` |
| `cc-exp` | `creditCardExpiration` |
| `cc-exp-month` | `creditCardExpirationMonth` |
| `cc-exp-year` | `creditCardExpirationYear` |
| `cc-csc` | `creditCardSecurityCode` |
| `cc-type` | `creditCardType` |
| `bday` | `birthdate` |
| `bday-day` | `birthdateDay` |
| `bday-month` | `birthdateMonth` |
| `bday-year` | `birthdateYear` |
| `tel` | `telephoneNumber` |
| `email` | `emailAddress` |
| `url` | `URL` |

The other names of the standard have no content type, such as `language` or `tel-national`. An Apple Watch also has none for birthdays, and for a credit card only the one of the number.

### Views and Modifiers of Your App

A page can use the SwiftUI views and modifiers of your app like those of the system. Give them to the registry before the first page opens:

```swift
let registry = FyreElementRegistry.standard()
registry.registerView(
    "StarRating",
    descriptor: FyreElementDescriptor(
        formRole: .control, controlStateSchema: .numeric, valueAttributes: ["value"], jsProperties: ["value"]
    )
) { node in StarRating(node: node) }
registry.registerViewModifier("card") { arguments in
    Card(title: try arguments.value(at: 0), tint: try arguments.valueIfPresent("tint") ?? .blue)
}
let engine = FyreEngine(host: host, registry: registry)
```

```xml
<StarRating name="stars" value="4" style='card("Your review", tint: .orange)' />
```

A view reads its element and never changes it. What the user does goes to the page, and the page decides what is different then. A control sends a new value with `editControl`, as here, and every other view an event with `dispatchCustomEvent`:

```swift
struct StarRating: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page

    private var value: Double {
        if case .numeric(let value, _, _, _) = node.controlState { value } else { 0 }
    }

    var body: some View {
        HStack {
            ForEach(1...5, id: \.self) { star in
                Button("\(star) of 5 stars", systemImage: Double(star) <= value ? "star.fill" : "star") {
                    page.editControl(node.id, state: .numeric(value: Double(star)), isFinal: true)
                }
            }
        }
        .labelStyle(.iconOnly)
    }
}
```

`Card` is a `ViewModifier` like any other. If an argument is missing, wrong or unknown, the element appears without it, and the author of the page reads the same message as for a modifier of SwiftUI. A stylesheet can ask for it with `@supports (card())`.

### Links and the App's Own Sites

An app shows only its own sites: the one of the first address that it opens, and those that you add. Every other website opens in the browser of the system, where the user sees its address. Only the own sites can call the app, and deep links, Handoff and restored windows open nothing else.

```swift
let engine = FyreEngine(host: host)
engine.additionalSites = ["https://shop.example"]
```

If a restored window can open first, name all your sites. A site needs `https`. `http` works only for a server on the same computer, such as `http://localhost:4000`, which includes the simulators but not a real iPhone.

`<NavigationLink>` stays in the app if it leads to one of these sites. `<Link>` always opens the browser, or the app for a `mailto:` or `tel:` address. Both use SwiftUI's `openURL`, so an app that shows websites itself sets that around its `FyreView`. A script, a redirect or `window.open` can open the browser only right after a tap. An Apple TV and an Apple Watch have no browser and show the address instead.

### Going From Page to Page

Every page slides in over the one before, with the back button and the swipe of the platform. A page needs no `<NavigationStack>` for that, and no `<VStack>` around its elements: wherever it opens, those at its top stand one below the other. If a `<NavigationStack>` is around the whole page, there is still only one bar, and its title and style apply to this page only. This is the same inside of an element that shows nothing itself, such as a `<WebForm>` or a `<Group>` around the whole page. A message that a script puts next to it later stands above or below its content, under the bar. On a sheet, a `<NavigationStack>` is always one of its own, and its style applies to all of it. If the next page has one at the same place, it appears in the sheet, too. Otherwise the sheet closes.

A page can have stacks further inside, for example one in each tab:

```xml
<TabView>
    <Tab title="Inbox" value="inbox"><NavigationStack><List>…</List></NavigationStack></Tab>
    <Tab title="Settings" value="settings"><NavigationStack><Form>…</Form></NavigationStack></Tab>
</TabView>
```

If the next page has a `<NavigationStack>` at the same place, it opens in that stack, and the tabs around it stay as they are. A stack is at the same place if it has the same `id`, or else if the same tags and tab values are around it. Every other page covers everything, also the tabs. On iOS, a page that has stacks or columns of its own slides in like any other. On the other platforms it comes and goes without an animation.

An app can show a `FyreView` anywhere: in a window, on a sheet, in a tab, in a column of a split view, or in a `NavigationStack` of its own. There, all pages go into the stack of the app. SwiftUI shows each of them in front of the whole `FyreView`, so set what your own elements read from the environment around the `NavigationStack`, and not around the `FyreView`. On an Apple Watch, a `FyreView` in a column of a split view needs a `NavigationStack` around it.

### Opening a Window

A page can open another one in a window of its own, with `window.open` or with the `target` of a form. Say how such a window looks, and which `FyreView` may open it:

```swift
WindowGroup {
    FyreView(session: session)
        .fyreWindowOpenSupport(session: session, windowID: "page")
}
WindowGroup(id: "page", for: FyreWindowOpenRequest.self) { $request in
    if let request { FyreView(window: request, engine: engine) }
}
```

With `target="_blank"`, each answer gets a new window. A name means one window:

```xml
<WebForm action="/orders/print" target="print">
    <TextField name="number">Order</TextField>
    <Button type="submit">Show</Button>
</WebForm>
```

The first order opens the window, and every other one comes into it and brings it to the front. There, "back" leads to the order before. A name only counts for the pages of one website. A page in such a window can open further ones, too. In an app with a single window, such as on an iPhone, and without `fyreWindowOpenSupport`, the page appears in the tab itself.

### Leaving a Page

A page can ask before the user leaves it, for example while a form is filled in but not saved. As on the web, its script cancels the event `beforeunload`:

```js
const form = document.querySelector("WebForm");
const ask = (event) => event.preventDefault();

form.addEventListener("input", () => window.addEventListener("beforeunload", ask));
form.addEventListener("submit", () => window.removeEventListener("beforeunload", ask));
```

The app then asks in the language of the user before a step back or a reload, and before a sheet or a window closes. A link asks nothing, because the user can come back to a page that another one covers. Where your own code closes a `FyreView`, for example with a "Done" button on a sheet, let the page ask first:

```swift
guard await engine.closeTab(session, promptUnload: true) else { return }
```

With `window.close()`, a script can only close a window that a script has opened, which you show with `FyreView(window: request, engine: engine)`, or one where you pass `isScriptClosable: true`.

### Calls From a Page to the App

Every engine lets its pages use `fyre.clipboard`, `fyre.filePicker`, `fyre.files`, `fyre.share` and `fyre.haptics`, where the device has them. An app can leave one out, add one that asks the user for permission, and add functions of its own:

```swift
engine.registry.unregisterCapability(id: FyreCapabilityID.clipboard)
engine.registry.registerCapability(FyreLocationProvider()) // import FyreLocation
engine.registry.registerFunction("deleteDraft") { call in try await drafts.delete(id: call.argument(as: Int.self)) }
```

The script of a page calls the function with `await fyre.call("deleteDraft", 5)`. In `call`, the function also finds the site, the address, the element and whether the user has just tapped. To refuse, it throws an error such as `FyreCallError(.notAllowed, "Tap Delete first.")`.

Reading and writing the clipboard, picking and saving a file, sharing, and asking for permission to post notifications only work right after a tap. `FyreLocationProvider` needs `NSLocationWhenInUseUsageDescription` in the `Info.plist` of the app.

### Files

A page gets a file when the user picks one, or drops or pastes one on an element with `dropDestination`, `onDrop` or `pasteDestination`. On a Mac, `onPasteCommand` and `importableFromServices` bring files, too. The page learns the name, the type and the size, but never where the file is. It can read the file until the tab goes on to another page.

```js
const { files } = await fyre.filePicker.pick({ accept: ["image/*"], multiple: true, source: "photos" });
area.addEventListener("dropped", ({ detail }) => upload(detail.files, detail.text));
await fyre.files.save({ name: "report.csv", text: "a,b" }); // The user chooses where.
```

A page can also offer something: `draggable`, `onDrag` and `itemProvider` let the user drag it out, and on a Mac `onCopyCommand` and `onCutCommand` copy it, and `exportableToServices` hands it to the Services menu. That is a text, a web address or a picture of the app, and never a file of the user. After Cut, the page removes the element itself:

```html
<Text id="card-1" style='focusable().onCopyCommand("Ada Lovelace").onCutCommand("Ada Lovelace", perform: wasCut)'>Ada</Text>
```

A server can also answer with a file instead of a page. Then the user gets the file, and the page stays as it is:

```xml
<NavigationLink destination="/invoices/42.pdf">Invoice (PDF)</NavigationLink>

<WebForm action="/export" method="post">
    <Button type="submit">Export All Invoices</Button>
</WebForm>
```

The file opens in the preview of the system. On an iPhone, an iPad and a Vision Pro, the user can save or share it from there. A Mac opens the dialog for saving instead if the server sends `Content-Disposition: attachment`, or if the preview has nothing to show. In a sandbox, that dialog needs the entitlement `com.apple.security.files.user-selected.read-write`. An Apple TV and an Apple Watch have no place for files, and only say so. An app can also refuse a file, or show it itself:

```swift
engine.onFile = { file in
    guard file.mimeType == "application/pdf" else { return .show }
    return .take { address in await library.add(address) }
}
```

None of this needs a permission, also not the photos. The modifiers `fileImporter`, `photosPicker`, `fileExporter` and `fileMover` open the same dialogs when an attribute of the page says so. The photo picker stays open until the chosen photos are there, also if they have to come from iCloud first. SwiftUI's other modifiers for the photo picker change what it shows, such as `photosPickerDisabledCapabilities(.search)`. An Apple Watch only has photos, and no other files. If the app leaves out `fyre.filePicker`, `fyre.files` goes with it: these modifiers do nothing, and drops and pastes only bring texts.

## Specifications & Contributor Guide

- [VML Specification](https://github.com/fyre-project/vml-spec) — View Markup Language
- [VSS Specification](https://github.com/fyre-project/vss-spec) — View Style Sheets
- [crane-mock](https://github.com/fyre-project/crane-mock) — The engine that stands in for the real Crane (`CCraneMock`). `Vendor/CraneMock.lock` names the commit in this repository, and `./scripts/sync-crane-mock.sh` installs, checks or updates it.
- [Fyre Client Specification & Skill](https://github.com/fyre-project/client-spec) — Cross-platform Fyre Client Specification
- [CONTRIBUTING.md](CONTRIBUTING.md) — How to report a bug, the checks every change has to pass, files that come from elsewhere, and how to release a version
- [AGENTS.md](AGENTS.md) — Architecture conventions, Swift 6 concurrency rules, and contributor guidelines
- [SECURITY.md](SECURITY.md) — How to report a security problem
