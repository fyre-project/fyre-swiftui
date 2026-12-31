# AGENTS.md

Engineering guide for **FyreSwiftUI** (`fyre-swiftui`) — a zero-dependency Swift 6 multiplatform SwiftUI rendering runtime for VML (`text/swiftui+vml`) and VSS (`text/swiftui+vss`) across iOS, macOS, tvOS, watchOS and visionOS. It supports the current version of each and the one before it: **26 and later** ([README](README.md#versions-and-compatibility)).

## Package Architecture

`Package.swift` uses `swift-tools-version: 6.4` with **zero external package dependencies** (`dependencies: []`):

| Target / Folder | Role |
| --- | --- |
| `Sources/FyreBridge` | What the client and an engine say to each other: `FyreEngineHost`, `FyreHostDelegate`, and the values that cross them (`RenderCommit`, `RenderOp`, `FyreSubtreeNode`, `FyreInputEvent`, `FyreControlState`, `FyreClientProfile`, `GeometrySnapshot`). Links no engine. Uses `Sendable` value types and `Synchronization.Mutex` with no `@MainActor` coupling. |
| `Sources/FyreCraneMock` | The engine `crane-mock` as a `FyreEngineHost`: `LocalVMLMockHost`, `ProgrammaticMockHost`, the wire codec and the parsers. Only this target uses `CCraneMock`. `FyreSwiftUI` never imports it, because an app can bring another engine. |
| `Sources/FyreSwiftUI` | `@MainActor` + `@Observable` SwiftUI runtime: `FyreEngine`, `FyreTabSession`, `FyreView`, `FyreNodeStore`, `FyreNode`, `NodeView`, `NavigationCoordinator`, `FyreElementRegistry`, `FyreFontRegistry`, `FyreImageLoader`, `FyreDiagnostics`, zero-dependency `ModifierSyntaxParser` + LRU-cached `ModifierParser`, `SyntaxConvertible` converters, hand-written SwiftUI modifiers, and built-in SwiftUI views. |
| `Sources/FyreLocation`, `FyreMotion`, `FyreNotifications` | Opt-in capability bridges isolated from core targets so unused privacy-sensitive Apple frameworks are never linked. |
| `Sources/FyreShowcaseKit` | **Slate** — the multiplatform indie film production & screening showcase app (`ShowcaseController`, `ShowcaseRootView`, `ShowcaseRoute`, `SlateTheme`, `SlateStylesheets`, and platform-tailored VML + VSS pages for iPhone, iPad, Mac, Apple TV, Apple Watch, and Vision Pro). |
| `Sources/FyrePreviewApp` | SwiftPM CLI/desktop showcase runner (`swift run FyrePreviewApp`). |
| `Example/FyreShowcase` | Multiplatform Xcode app & simulator test targets (`FyreShowcaseTests`, `FyreShowcaseWatchTests`, and the iOS UI tests `FyreShowcaseUITests`) generated from `project.yml` via XcodeGen. |
| `Example/FyreStarter` | A package with two small apps, which only see the public API: the starter app, and `QuickStart`, the one in the README. |
| `Vendor` | The engine, `crane-mock`, as an XCFramework. `CraneMock.lock` names its commit and checksums. Never change this folder by hand: `scripts/sync-crane-mock.sh` installs, checks and updates it. |
| `Tests/FyreBridgeTests`, `Tests/FyreSwiftUITests`, `Tests/FyreCapabilitiesTests` | Swift Testing (`Testing`) suites covering hosts, VSS, geometry, parser, modifiers, views, navigation, lifecycle/PWA, capabilities, resiliency, and showcase fixtures. |
| `Tests/FyreOwnEngineTests` | An app with a small engine of its own. It must not depend on `FyreCraneMock` or `FyreTestSupport`. |
| `Tests/FyreLibraryTests` | A small add-on library, and what such libraries need from the client. It is compiled without access to what is `package`. Its code is in the article "Write an Add-on Library". |
| `Tests/PublicAPI` | Everything that an app can use, one declaration in each line. See "Public API". |
| `Tests/FyreRenderingTests` | Draws pages and the same views written in SwiftUI, in light and dark, and compares the pictures. Imports the client as an app does. What a test needs from the inside is in `ClientInternals.swift`. |
| `Tests/FyreTCKTests` | Checks this client against the fixtures of the conformance kit, `fyre-tck`. The `fyre-tck` folder in it is a copy of one commit. Never edit it by hand: `scripts/tck.sh sync` replaces it. |
| `Tests/FyreTestSupport` | Helpers the test targets share (`.oneAtATime`, `waitUntil`, `HostedWindow`, `expectMatch`, `captureDiagnostics`, `processorTime`). A product, because add-on libraries test themselves with it, but no app may link it. It is also compiled into the Xcode test targets: a file that they share imports it in `#if SWIFT_PACKAGE`. A release build of the package builds it, too, so it cannot use `@testable`. What it needs from the inside of the client is `package`. |

## Build, Test & Showcase Commands

```bash
swift build                                      # Build all SwiftPM targets
swift build --target FyreSwiftUI                 # Build a single target
swift test                                       # Run all SwiftPM unit tests (macOS)
swift test -c release                            # Run all SwiftPM unit tests in Release mode
swift test --filter "ModifierParserTests"        # Run a filtered test suite/case
./scripts/lint.sh                                # Check the code with SwiftLint. --fix repairs most of it
./scripts/audit-release.sh                       # Warnings as errors, SwiftLint, and what a release build holds and links
./scripts/build-devices.sh ios                   # Release build for real devices: ios, tvos, watchos, visionos
./scripts/benchmark.sh                           # Time limits, on a Mac that has nothing else to do
./scripts/xcode-project.sh                       # Write FyreShowcase.xcodeproj again, after a change to project.yml or a new file
./scripts/swiftui-coverage.py                    # Write the lists of what SwiftUI has again, after a new Xcode (takes 10 minutes)
./scripts/sync-crane-mock.sh --check             # Check that Vendor holds the engine that its lock file names
./scripts/sync-crane-mock.sh --update            # Move to the newest commit of the engine
./scripts/tck.sh run                             # Let the conformance kit check this client
./scripts/tck.sh sync                            # Copy in the fixtures of the commit that the script names

# Run automated simulator unit/hosting tests across all 5 Apple platforms
./scripts/test-simulators.sh all                 # macOS + iOS + tvOS + watchOS + visionOS
./scripts/test-simulators.sh simulators          # iOS + tvOS + watchOS + visionOS simulators
./scripts/test-simulators.sh ios                 # iOS Simulator (FyreShowcaseTests + FyreShowcaseUITests)
./scripts/test-simulators.sh tvos                # tvOS Simulator (FyreShowcaseTests)
./scripts/test-simulators.sh watchos             # watchOS Simulator (FyreShowcaseWatchTests)
./scripts/test-simulators.sh visionos            # visionOS Simulator (FyreShowcaseTests)
./scripts/test-simulators.sh ipados              # iPad Simulator, with the suites about what is different there (IPAD_SUITES in the script)
./scripts/test-simulators.sh ios@oldest          # The oldest iOS that we support (or ipados@oldest, tvos@oldest, watchos@oldest, visionos@oldest)

# Run the tests of the package three suites at a time, each in a process of its own, in less than half the time of `swift test`
./scripts/test-package.sh build
./scripts/test-package.sh run                    # All, or only some: run FyreSwiftUITests.TypingTests
# The same on a Mac with macOS 26 that has no Xcode 27, like those of GitHub
./scripts/test-package.sh pack                   # On a Mac with Xcode 27: build them, and pack them into .build/package-tests.tgz
./scripts/test-package.sh unpack                 # On the Mac with macOS 26 and that file, in a clone of the same commit. Then `run`

./scripts/limit.sh 45m COMMAND...                # End a command when the time is over, with everything that it has started

# Run the Slate showcase via SwiftPM (macOS)
swift run FyrePreviewApp
swift run FyrePreviewApp --route /production
swift run FyrePreviewApp --route=/composer --theme=cinema

# Build & launch the multiplatform Xcode app across Apple Simulators & macOS
./scripts/run-showcase.sh list                   # List available simulators & min OS compatibility
./scripts/run-showcase.sh macos                  # Native macOS .app bundle
./scripts/run-showcase.sh iphone                 # iPhone Simulator
./scripts/run-showcase.sh ipad                   # iPad Simulator
./scripts/run-showcase.sh vision                 # Apple Vision Pro Simulator
./scripts/run-showcase.sh watch                  # Apple Watch Simulator
./scripts/run-showcase.sh tv                     # Apple TV Simulator
./scripts/run-showcase.sh multi                  # Side-by-side multi-simulator launch
./scripts/run-showcase.sh all                    # Launch across all 5 Apple simulator families
./scripts/run-showcase.sh xcode                  # Open Example/FyreShowcase/FyreShowcase.xcodeproj

# The pictures of the README: look at each one before you commit it
./scripts/screenshots.sh                         # Take all of them again, in simulators and in a window that nobody sees
./scripts/screenshots.sh take iphone             # Only those of one device, after ./scripts/screenshots.sh build
```

## Writing Tests

A test has to pass on a busy machine too, where everything takes ten times as long. The helpers are in `Tests/FyreTestSupport`.

- **Give every suite that tests `FyreSwiftUI` the `.oneAtATime` trait.** These tests share the main actor, the screen, the keyboard focus and `FyreDiagnostics`. The trait lets them run one by one, each with fresh diagnostics. Side by side they would be no faster, and they would disturb each other.
- **Wait for a condition, never for time to pass:** `#expect(await waitUntil { session.store.root != nil })`. Use `waitUntilStill` before clicking on something that may still be moving.
- **Never block a thread to wait for a task**, for example with a semaphore. All tasks together get as many threads as the computer has processors, so on a small one the whole run can hang. Where a callback leaves no other way, use `onOwnThread` in `Tests/FyreBridgeTests`.
- **To find out where an element is, ask first**, as the engine does: `host.emitMeasurement(tabID: session.id, mode: .untilStopped)`. While nobody asks, `session.geometry` only knows the viewport and the scroll positions.
- **To show that something does *not* happen**, send something else after it through the same queue, wait for that, and check that nothing came before it.
- **Never disturb whoever works on the Mac.** With the `.oneAtATime` trait, the test process stays in the background and its windows are transparent. So never call `activate()` or change the activation policy. The process also has a home folder of its own, so an engine in a test does not find what the user or another test has saved. It also has pasteboards of its own, on an iPhone, an iPad and a Vision Pro as well, so what the user has copied stays there. To see what a test copies, use `Clipboard`. The trait takes away the mark for files from the internet, because macOS writes each one into a list of the user, and a `HostedWindow` opens no preview of a file. It refuses every dialog for files, too, unless the test answers it with `answerPanels`.
- **Never show a test the photos of whoever runs it.** With an `EmptyPhotoPicker`, SwiftUI's photo picker opens without them, and the test says what the user chooses.
- **The tests of the package have to build for iPhone, Apple TV and Vision Pro, too.** What a system does not have goes into `#if`. `scripts/test-simulators.sh` builds them there, and macOS runs them.
- **They also run on macOS 26**, with `scripts/test-package.sh`. Ask with `#available(macOS 27, *)` for what came later, and say in a comment what SwiftUI does wrong there.
- **Show a view in a `HostedWindow`, and close it.** A test that leaves a window open fails. Its `send` shows a key to the page before the control gets it, as the system does. Its `movePointer` moves a pointer that only this window hears of, and no window of a test hears of the real one. On an Apple TV, its `moveFocus` does what the remote does. On a Mac, a test calls `waitUntilPressCanLast()` before it holds the mouse down: two seconds after a list, a scroll bar or a text view has had a click, AppKit ends every press in the app. `write`, `slide`, `pick` and the others in `SystemControls.swift` use a control as a user does, on every system. To check what code reports to `FyreDiagnostics`, use `captureDiagnostics`.
- **To check what a page looks like, use `expectMatch`.** It compares the page with the same view written in SwiftUI. That an image exists, or is not blank, proves nothing. `swift test --attachments-path <folder>` saves both pictures of a failed comparison, if the folder exists. `scripts/test-simulators.sh` saves them in `.build/simulator-test-logs`.
- **A bug that the client still has goes into `withKnownIssue("What is wrong (#54)")`**, with the number of its issue. The test fails when the bug is fixed, so nobody forgets to remove the mark.
- **Inside a closure, store a result before you check it:** `let isReady = await waitUntil { … }`, then `#expect(isReady)`. When an enclosing closure holds one closure inside `#expect` or `#require` and another outside, Swift 6.4 can run the code of the first in place of the second, without a warning ([swift#93626](https://github.com/swiftlang/swift/issues/93626), fixed on Swift's `main`). Directly in a test function this does not happen.
- **UI tests (`Example/FyreShowcase/UITests`) use XCTest**, because Swift Testing cannot run them. Run them only in simulators, because they write to the real pasteboard of the device. Give every wait 30 seconds or more, and mark a bug of the client with `XCTExpectFailure`.
- **Time limits only run in `scripts/benchmark.sh`** (the `.benchmark` trait). To catch work that grows too fast with its input, limit its `processorTime` instead.

## Code Style & Concurrency Guidelines

### Imports
Order: System frameworks (`Foundation`, `Observation`, `os`, `SwiftUI`, `Synchronization`, etc.) → Local modules (`FyreBridge`, `FyreCraneMock`, `FyreSwiftUI`, `FyreShowcaseKit`).

### Public API

An app needs a few dozen types, and everything else can change at any time. So a declaration is internal unless an app needs it.

- **`Tests/PublicAPI` lists what is public.** `PublicAPITests` compares it with what the compiler exports. After a change on purpose, `FYRE_WRITE_PUBLIC_API=1 swift test --filter PublicAPITests` writes the lists again.
- **When `Tests/PublicAPI/FyreSwiftUI.txt` changes, build the add-ons with it before the push**, because they take the newest commit of `main`: `FYRE_SWIFTUI=FOLDER swift build --build-tests` in each of their repositories, which the [README](README.md#add-ons) names. `FOLDER` is where your change is.
- **What only another module of this package needs is `package`.**
- **No public type has the name of one of SwiftUI.** `Example/FyreShowcase/Tests/NamesOfSwiftUI.swift` does not compile otherwise.
- **A custom view only reads its element.** `FyreNode` and `FyreNodeStore` have no public setter. A change goes to the page as an event or an edit through the session.
- **The Swift code in the README and in the articles of `FyreSwiftUI.docc` is compiled.** Each example stands word for word in `Example/FyreStarter`, in `SampleTests.swift` or in `CounterEngine.swift`, and `DocumentationTests` compares them. An article explains, and links to the spec for the rules.

### Naming & Type Patterns
- **Types / Protocols**: `PascalCase` (`FyreEngine`, `FyreTabSession`, `FyreNodeStore`, `RuntimeViewModifier`).
- **Variables / Functions / Enum Cases**: `camelCase`.
- **Swift 6 Strict Concurrency**:
  - Mark UI/runtime classes `@MainActor` (`FyreEngine`, `FyreTabSession`, `FyreNodeStore`, `FyreNode`, `FyreElementRegistry`, `ModifierParser`, `ShowcaseController`).
  - Keep `FyreBridge` types actor-agnostic `Sendable`, using `Synchronization.Mutex` for cross-thread shared state (`GeometrySnapshot`, mock hosts). Never invoke caller closures or release caller-owned objects while holding a `Mutex`.
  - Use `@Observable` for reactive SwiftUI state and `final class` for non-inheritable reference types.
  - Start each `@Observable` class of `FyreSwiftUI` with a `FyreObservationRegistrar`. Without it, a view can miss a change that comes right after one with another animation, and shows the old value for good.
  - Let only `NodeContent` read an element. SwiftUI follows an object for every `body` that reads it, and each of them costs time when a page opens and closes. So a modifier or a view gets what it needs of the element in its `init`, and a view without a state of its own is registered with `registerPlainView`. `FollowerTests` counts them.
  - Give an element only one condition, around all that it consists of (`NodeContent.Look`). For SwiftUI, an `if` inside of a modifier is as much work as the modifier itself, and a long page has thousands of elements. A new `Look` may only appear where SwiftUI has to build the view again anyway, because other modifiers come or go.
  - What elements hand on to what is in them goes into `FyreInherited`, and not into an environment value of its own, which each element would have to set.
  - Listen to a value with `onEveryChange(of:)`, `onEveryScrollGeometryChange(for:of:action:)` or `task(every:)`, not with `onChange(of:)`, `onScrollGeometryChange` or `task(id:)`. When a value changes several times in one frame, SwiftUI's own only run for the first two or three, and never for the last one.
  - Ask with `#available` only for what is newer than the oldest version in `Package.swift`. `SupportedVersionsTests` finds the questions that are always true.
  - Use iterative DFS / iterative teardown on DOM trees (`FyreNode`, `FyreSubtreeNode`) to prevent stack overflow on deeply nested documents.
- **SwiftUI Type Collisions**:
  - `FyreSwiftUI` defines internal view structs sharing SwiftUI names (`Text`, `Button`, `Toggle`, `Group`, `List`, `VStack`, etc.).
  - Always qualify the underlying framework type with `SwiftUI.` (e.g., `SwiftUI.Group`, `SwiftUI.Toggle`, `SwiftUI.Text`) inside view implementations.

## VML Markup Rules

### Tag Names (Exact Case-Sensitive PascalCase)
- VML tags match exact SwiftUI type names in **PascalCase**: `<VStack>`, `<HStack>`, `<Text>`, `<Button>`, `<Toggle>`, `<NavigationStack>`, `<ScrollView>`, etc.
- Lowercase tags (e.g., `<vstack>`) are **not** registered; `FyreElementRegistry` emits a non-blocking `FYRE-TAG-002` ("Did you mean `<VStack>`?") diagnostic and degrades gracefully to rendering child nodes.

### Modifiers (`style="..."`)
- SwiftUI modifiers are written in the `style` attribute using SwiftUI dot-chain syntax and parsed at runtime by the zero-dependency `ModifierSyntaxParser` + LRU-cached `ModifierParser`.
- Do **not** invent attributes of your own for view modifiers.

```vml
<!-- Correct -->
<Text style="font(.largeTitle).bold().foregroundStyle(.secondary)">
    Hello World
</Text>

<!-- Incorrect -->
<Text font="largeTitle" bold="true" foregroundStyle="secondary">
    Hello World
</Text>
```

### Named Templates (`template="..."`)
- Use the `template` attribute for named view slots: `<Text template="label">Label</Text>`, `<Text template="header">Section Title</Text>`, `<ScrollView template="destination">...</ScrollView>`, `<VStack template="phase.empty">...</VStack>`.
- Access slotted children in SwiftUI view implementations via `node.children(in: "label")` or `node.childrenViews(in: "label")`.

## Form Controls (`FyreFormControl`)

Every form control has one base, in the client, in an add-on and in an app: `registerFormControl(_:_:valueAlias:…)` of `FyreElementRegistry`, which is public. The client's own controls are registered with it, too, and have no private way. The attribute with the value has the name of SwiftUI (`isOn`, `selection`, `text`), and `value` is an alias of it, so guides, examples and messages write the name of SwiftUI. The base gives each control that alias, `name`, `form`, `disabled`, `required` and `readonly`, the script property `value` (and `checked` for one that is on or off), the events `input` and `change` (a text also `focus`, `blur` and, unless it always has several lines, `submit`), `min`, `max` and `step`, and a role. `readonly` counts as VML 6.5 says, for every control of a type alike: with `.text`, `.date` and `.json`, `isReadOnly` is true and `change(to:)` does nothing, and every other type can still be changed. So a control declares only its type, the attribute that `value` is an alias of (`valueAlias`, such as `isOn`, or `nil` if it is `value` itself), and what only it has:

```swift
registry.registerFormControl("StarRating", .numeric, valueAlias: nil) { rating in StarRating(rating: rating) }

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
    }
}
```

The value comes only from the engine (`rating.value`), never from the attributes. The engine makes it from the attribute or its alias `value`, sends a new one when the page changes them, and reports one that it cannot read. The view tells the page what the user wants with `change(to:)`, and never gets a binding. The engine also gets the value in the form of client-spec 3.4: a date is `2026-12-24T18:30`, in the time zone of the user (`FyreDates`). `FyreElementDescriptor` is for what other elements need, and what only controls need is a parameter of `registerFormControl`. A password says `valueIsSecret: true`, and everything that hides secrets asks the registry for its attributes. `stateAttributes` names what the engine cannot know about a control, such as `axis="vertical"`.

An attribute without a value means true. Read one that is false when it is missing (`disabled`) with `presenceBool(for:)`, and one with a default of its own (`showsIndicators`) with `explicitBool(for:)`. The second one returns `nil` if the attribute is missing or wrong: then use the default that SwiftUI has.

`<WebForm>` sends the values of its controls to a server, as a form in a browser does. The engine gathers, checks, resets and sends them (client-spec 4.5), and the client never does. For the client it is a `<Group>`, so whatever treats a group in its own way asks `FyreNode.isGroup`. The `<Form>` of SwiftUI is something else: it arranges rows.

The files of a form come from the events with a `FyreTransferDetail`, and the client does nothing more for them. The engine keeps the file records, and reads each file in parts with `fyre.files` while it sends the form. So `FyreUserFile` never reads a whole file. Which files a control for files has comes down in its `ControlState`, as the `id`s of their records, so that `reset` and a script reach its view.

An element with `hidden` is not on the screen. The helpers of `FyreNode` leave it out, such as `childrenViews()`, `childNodes(in:)` and `renderableChildren`. Whatever goes through `node.children` itself to show something has to do that, too.

A control that takes text needs the modifier `FyrePageFocus`. Only with it the page can give it the focus, and hears the keys and the composed words in it (`PageKeyboard`). `registerFormControl` gives every control of the type `.text` `FyreToolbarFocus`, without which it has no focus in a toolbar on a Mac. Every other control and every link gets `FyreControlFocus` by itself if its descriptor has a `formRole`, or the `defaultAriaRole` of a button or a link. The manifest then also names `focus` and `blur` among its events. An element of SwiftUI that can have the focus only with the keyboard navigation of the system, such as a button, goes into `FyreControlFocus.buttons`, because the modifier makes long pages open slower.

A button, a toggle or a menu can also stand in a `<ControlGroup>`. Its label is a `ControlLabel`, and the view that makes the control runs again only if it has to (`StableButton`). Otherwise, SwiftUI builds the whole group again, and on Vision Pro its text gets another color.

Always check `session ?? fyreContext.session` (and `node ?? fyreContext.node` in modifiers) so controls and modifiers stay connected across SwiftUI presentation boundaries (sheets, menus, alerts, popovers, toolbars).

## Pages and Stacks

The engine has one history, as a browser. The client shows its pages in native stacks. SwiftUI cannot show a stack inside of another one, so this takes a few parts:

- **`NavigationCoordinator`** knows which pages are in front of each other (`places`), and which ones the user has opened in the stacks inside of a page (`FyreInnerStack`). Views ask it, and never keep a copy. As in a browser, a new page drops the ones after it from the history, but another stack can still show them. So a step of the user names the page to which it leads and those that no stack shows any more (`Move`), and never a number of steps (client-spec 9.1).
- **A native page** is a page of a native stack, a sheet or a cover. A new entry of the history only gets one of its own if the developer has asked for that, for example with a `<NavigationLink>`. Otherwise the entry comes in place, and the native page stands for it, too. So a `StackEntry` has two names: its `id` stays, and its `entryKey` says which entry it shows now. Compare the first one to know where something is, and the second one to know which page it is. For `==`, only the `id` counts, so that SwiftUI keeps the views. A view can therefore have an old copy, and `current(_:)` says what the native page shows now.
- **A link** only sends `activate`, as a button does. The page hears the tap, and the engine then opens the next page or sends an address for the browser (`receiveOpenURL`). The event of the next page names the link (`sourceNodeID`), and that decides in which stack or column the page appears. Two kinds are different: the client opens the view of a `template="destination"` itself, and a link in Markdown, which has no element.
- **`FyreInPlace`** decides which views stay when a page comes in place of another one. Only views stay, and never what the user has done with them: no typed text, no open menu, no "undo".
- **`FyreShownPage`** answers questions about one page: which stacks it has, in which one the user is, and which one of the next page is at the same place.
- **`ClientNavigationStack`** is the stack around every page. A page with stacks or columns of its own stands alone (`FyreLayer`), and what covers it is in another native stack in front of it.
- **`NavigationStack`** is the element. The outermost one of a page stands for the client's stack, so it only shows its children. What shows nothing itself, such as a `<WebForm>`, can be around it. `FyreNodeStore` decides that once, when the stack comes. A message that a script puts next to it changes nothing, or whoever is typing would lose the keyboard.
- **`ShownPath`** is the path of a native stack as SwiftUI gets it: one change at a time, and the next one only when the stack has come to rest (`NativeStack`). While a page or an alert still moves, UIKit drops a new path without a word, SwiftUI takes the next page for the one that goes away, or the app hangs. What closes goes first. The path also knows whether a page in place is the reason for a change that has to wait, so that it does not slide in later. A whole path in place only waits for a slide of the stack itself, not for an alert or for another page in place. A `NavigationStack` asks the update whether it slides, so `ChangesInPlace` is around it, and a `navigationDestination` asks its binding.
- **`StackOfApp`** finds out whether the app has a stack around the `FyreView`. If so, all pages go into that one, each in a `FyreView` of its own. Each opens the next one with `navigationDestination(item:)`, so the page that is further down has to change first.
- **`FyreLeaving`** waits for the engine while a page can ask before the user leaves it, and brings a page back that the user has left too early. `FyreHold` keeps the native stack or sheet where it is meanwhile, and `FyreSurroundings` does the same for what the app has around the tab, with `FyreWindowGuard` for the windows of a Mac. While no page can ask, none of them does anything, so that every way back stays native.
- **`FyreModalPresenter`** shows the sheets and covers that navigations have opened (`modals`). SwiftUI has one sheet for each view, so each of them presents the next one itself.
- **`FyreAlerts`** holds a sheet, a cover or a popover back while an alert opens. SwiftUI would lose it, and every later one, until the app starts again. So everything that opens in front of a page goes through `FyreStylePresentation` or `FyreModalPresenter`, which ask it.
- **`PageBody`** puts the elements at the top of a page one below the other, in a `VStack`. SwiftUI does that by itself almost everywhere, but not for a pushed page on a Mac, nor for a sheet on a watch. So everything that covers the screen needs its own.

After a change to any of them, run `StackHistoryTests`: a hundred users who do whatever comes to their mind, and a simple model that says what they have to see.

## Hand-Maintained Modifiers & `ModifierSyntaxParser`

`FyreSwiftUI` ships **hand-written modifiers** parsed by a zero-dependency lexer/parser (`ModifierSyntax.swift` + `ModifierSyntaxParser.swift`). There is no `SwiftSyntax` dependency and no code-generation step.

### Modifier Protocols

```swift
// Generic SwiftUI View modifier
protocol RuntimeViewModifier: ViewModifier {
    static var baseName: String { get }
    init(syntax: ModifierCall) throws
}

// Text-specific modifier (bold, italic, font, foregroundStyle, etc.)
@MainActor
protocol RuntimeTextModifier {
    static var baseName: String { get }
    init(syntax: ModifierCall) throws
    func textBody(content: SwiftUI.Text) -> SwiftUI.Text
}

// Image-specific modifier (resizable)
@MainActor
protocol RuntimeImageModifier {
    static var baseName: String { get }
    init(syntax: ModifierCall) throws
    var pixels: ImagePixels { get } // `.all` if the image needs each pixel of its file
    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image
}

// Shape-specific modifier (fill, stroke, strokeBorder, trim, boolean ops, etc.)
@MainActor
protocol RuntimeShapeModifier {
    static var baseName: String { get }
    init(syntax: ModifierCall) throws
    func shapeBody<S: SwiftUI.Shape>(content: S) -> ShapeModifierResult
}
```

An app does not see these protocols. It registers any `ViewModifier` with a closure that reads `FyreArguments`, and its modifiers report the same errors as ours.

**Only what is a part of SwiftUI belongs here.** Elements for Swift Charts, MapKit, StoreKit, WebKit and other frameworks come from add-ons in other repositories. They need this package, and only see its public API ([how](Sources/FyreSwiftUI/FyreSwiftUI.docc/WritingALibrary.md)). `FrameworkTests` looks for these imports.

The mark of a chart or the pin on a map is no view. A library registers those with `registerContent` and `registerContentModifier`, all with the type that such parts have in common, and its view gets them from `FyreRenderContext.content(of:in:as:)` (`FyreContent.swift`). The client itself registers none.

### Adding a New Modifier

1. Create `Sources/FyreSwiftUI/Modifiers/<Name>Modifier.swift` conforming to `RuntimeViewModifier` (and `RuntimeTextModifier` / `RuntimeImageModifier` / `RuntimeShapeModifier` where applicable). Its comment says what the modifier does, and shows a short page in a block marked `vml`. `DocumentationTests` loads each page, and `DocCommentTests` checks the ones for other systems than macOS there.
2. Validate arguments strictly using `syntax.validateArguments(allowedLabels:maxUnlabeled:modifier:)`, `syntax.unlabeledArgument(at:)`, and `syntax.argument(named:)`. Guard numeric parameters against `NaN` / `±.infinity` before forwarding to SwiftUI or CoreGraphics.
3. Add any needed `SyntaxConvertible` (`init?(syntax: ModifierExpr)`) converters under `Sources/FyreSwiftUI/Modifiers/SyntaxConvertible/`. If the modifiers of an app could want the type, too, make it a `FyreStyleValue`. `CoverageTests` fails for each value that SwiftUI has and no style can write, unless `[values]` in `SwiftUICoverage.txt` says why. For the words of attributes, such as `alignment="leading"`, `[words]` does the same. List a word that some systems, or versions, do not have in `wordsOfSomeSystems`, and return `nil` for it there: nothing stands in for it, and the author of the page reads that this system does not have it. The same goes for a whole attribute, such as `badge` of a `<Tab>`: leave it out of `observedAttributes` where a system does not have it, and list it in `attributesOfSomeSystems`. `CoverageTests` names the ones that are not there yet.
4. List the arguments that read an attribute by themselves (`NodeAttributeReference`) in `attributeReferences`, or the engine puts the value there and not the name.
5. Register the modifier in `Sources/FyreSwiftUI/Modifiers/ModifierRegistration.swift` (`registerViewModifier`, `registerTextModifier`, `registerImageModifier`, or `registerShapeModifier`) with accurate `#if os(...)` and `#available(...)` guards for all 5 Apple platforms. If all that it does is change the environment, or the look of controls, use `registerInheritedModifier`. A view that opens in a stack then gets it from around the stack, as in SwiftUI (`InheritedModifierTests`).
6. If the modifier talks to the system by itself, and not only through the session, register it as `SystemModifier<…>`. Put such a control into a `SystemControl`. Both do nothing on an offline, loading or error screen (`SystemAccess.swift`).

### Modifiers That Come and Go

SwiftUI builds a view again when the modifiers around it are of other types than before. That closes the keyboard, moves the cursor and resets the scroll position. So `SlottedModifiers` (`StyleSlots.swift`) applies the style of every element that holds a control, a scroll view, an animation without an end or an element of the app itself: each common modifier gets a slot that stays, with a value that changes nothing.

- **To give a modifier a slot**, let a `StyleSlot` take it. Add a new slot to `spareSlots` only if the view then looks the same as without it, and has the same AppKit views. A clear `shadow` fails this.
- **A modifier that only changes the environment** needs no slot of its own. `EnvironmentSlot` takes it, and does what SwiftUI's own modifier does there, as for `bold` and `kerning`.
- **A scale or a rotation moves its view to a whole pixel**, also one that changes nothing, and SwiftUI then rounds the places inside of it once more. Without a scale, everything there would stand up to a pixel beside its place. So a `StyleEffect` that changes nothing has an offset in it, which gives back what SwiftUI has rounded away. In SwiftUI, `rotation3DEffect`, `transformEffect`, `projectionEffect` and `geometryGroup` move a view in the same way.
- **An element asks SwiftUI only once where it stands** (`EffectPlace`), and calculates the offsets of all its effects from that. So a slot that moves what is inside of it, as a padding does, tells `EffectPlaces` by how much, or that only SwiftUI knows. An element also calculates where it will be once the elements around it have given back their part, so that one more layout is enough for a whole page. That happens in the same frame.
- **SwiftUI rounds the size inside of an effect, too.** Whatever stands in the middle there would stand elsewhere. So a frame in the effect gives its content the size that it wants.
- **Only two kinds of elements have a `StyleEffect` from the start**, because it costs time: those with slots, and those that a rule can scale or rotate, for example under the pointer. The engine names the second kind (`FyreNode.preparedModifiers`, client-spec 3.4).
- **When an update scales or rotates any other element**, `FyreNodeStore` first gives it a `StyleEffect` that changes nothing, without an animation. SwiftUI builds the view again for that, and nobody sees it. Then the element can move. It keeps the `StyleEffect` for the way back. What is still moving inside it at that moment jumps to its end once.
- **A modifier without a slot** builds the view again when it comes or goes, as in an app.
- **A built-in element in which nobody types, scrolls or drags** goes into `FyreViewState.elementsWithoutState`, because slots cost time.

### Context-Specific Modifiers

Elements registered with `contextSpecificModifiers: true` (`Text`, `Image`, `AsyncImage`, and the `Shape` elements `Rectangle`, `RoundedRectangle`, `Circle`, `Capsule`, `Ellipse`, `UnevenRoundedRectangle`, `ContainerRelativeShape`, `Path`, `ConcentricRectangle`, `ButtonBorderShape` and `TextInputBorderShape`) handle their own `style`: the modifiers of their type run first, wherever they are written, and then all others. Each group keeps its order (VSS 11):

```vml
<!-- The same as font(.title).bold().padding(10).background(.blue) -->
<Text style="font(.title).padding(10).bold().background(.blue)">
    Hello World
</Text>

<!-- Image resizable() followed by View frame() -->
<Image systemName="star.fill" style="resizable().frame(width: 50, height: 50)" />

<!-- Shape trim() -> stroke() followed by View rotationEffect() and frame() -->
<Circle style="trim(from: 0, to: 0.72).stroke(.blue, lineWidth: 10).rotationEffect(.degrees(-90)).frame(width: 110, height: 110)" />
```

## Unidirectional Attribute Reads (`NodeAttributeReference`)

Fyre enforces strict unidirectional data flow (`client-spec` §7.4). Two-way `$`-prefixed bindings and client-side DOM attribute mutations are forbidden (`FYRE-MOD-004`).

Modifiers whose underlying SwiftUI API accepts a `Binding<T>` (such as `alert(isPresented:)`, `sheet(isPresented:)`, `confirmationDialog(isPresented:)`, `popover(isPresented:)`, `searchable(text:)`) use `NodeAttributeReference<Value>` parsed from one-way `attr(name)` syntax:

```vml
<VStack style='alert("Delete Item?", isPresented: attr(showDeleteAlert), actions: :alertActions)'>
    <Button template="alertActions" role="destructive">
        <Text>Delete</Text>
    </Button>
    <Button id="btn-trigger">
        <Text>Show Alert</Text>
    </Button>
</VStack>
```

- `attr(showDeleteAlert)` parses into `NodeAttributeReference<Bool>(attributeName: "showDeleteAlert")`.
- At runtime, resolve via `isPresented.presentationBinding(node: node, session: session)` (or `.inputBinding` / `.changeBinding`) which reads downward from `node.attributes` and dispatches standard upward DOM `CustomEvent`s (`"dismiss"`, `"input"`, `"change"`) without ever mutating `node.attributes` locally.

## Event-Dispatching Modifiers

Modifiers taking SwiftUI closures (`onTapGesture(perform:)`, `onLongPressGesture(perform:)`, `onAppear(perform:)`, `onDisappear(perform:)`, `onSubmit(action:)`, `refreshable(action:)`, `task(action:)`, etc.) accept an event identifier parsed via `$0.expression.identifierName` and dispatch through `session.dispatchCustomEvent(node.id, name: eventName, detail: ...)`:

```vml
<VStack style="onTapGesture(count: 2, perform: doubleTapped)">
    <Text>Double-tap me</Text>
</VStack>
<List style="refreshable(action: reload)">
    ...
</List>
```

Pass `isFromUser: true` only for an event that follows directly from a tap, a gesture, a key, a menu item or a drop. It lets the page open a file picker or the browser.

The `:hover` of a stylesheet and the `pointerenter` of a script need no modifier: while a page needs the pointer, `PagePointer` looks for the elements under it. Do not put an `onHover` around every element instead, because that makes scrolling a third slower. On a Mac, an `onContinuousHover` around the page is no better: SwiftUI then looks through all views at every move of the pointer, also while no page needs that.

Skip dispatching lifecycle/event callbacks whenever `@Environment(\.fyreIsFrozenSnapshot)` is `true` so frozen swipe-back navigation snapshots never emit duplicate events against the live tab.

## Diagnostics & Fault Isolation (`FyreDiagnostics`)

`FyreSwiftUI` degrades gracefully on malformed VML rather than crashing the host app, emitting structured diagnostics (`FyreDiagnostics.emit(...)`) with stable error codes. The code alone decides how serious a problem is and what it is about: `FyreDiagnosticCode` holds the table of client-spec 11.1.
- `FYRE-TAG-001` / `FYRE-TAG-002`: Unregistered tag / casing mismatch suggestion.
- `FYRE-MOD-001`..`004`: Unknown modifier, invalid argument, modifier of another type of element, or syntax/budget error.
- `FYRE-ATTR-001`: Invalid or non-finite control attribute (sanitized to safe bounds), or an address that is not allowed.
- `FYRE-VIEW-001`: Throwing view builder isolated with children fallback.
- `FYRE-VIEW-002`: Something that SwiftUI cannot show, such as an element that is too deep inside others (`FyreDepth.swift`).
- `FYRE-EVT-001` / `FYRE-EVT-002`: Event payload serialization / input from a stale node, or from an offline, loading or error screen.
- `FYRE-CALL-001`: Refused a call from a page, because it needs a tap or the site is not one of the app's own. Also a modifier that opens a dialog for files in an app without `fyre.filePicker`.
- `FYRE-NAV-003`: Navigation route failure surfaced via a non-blocking banner with Retry/Dismiss. Also a deep link or saved session that was refused, without a banner.
- `FYRE-NAV-004`: A page wanted to leave the app or to load a file without a tap, or the app has named a site that cannot be its own.

Anyone who gets a system log can read what is `.public` in it. Mark everything that comes from a page, a script, a server or a user `.private`, in debug builds too. Of an address, log only `url.schemeAndHost`, or pass it to `emit` as `address:`.

A page must not find out what pages of another origin have loaded. Say for which page you load an image, a model or a font. The page of a view is `FyreControlHelpers.pageURL(of:in:)`, and the fonts that it can use are `FyreControlHelpers.fonts(of:in:engine:)`.

The engine loads every image, font, 3D model and video, because only the engine knows what a page may load. Ask it with `FyreFileUser.load`, for the element that `FyreControlHelpers.fileUser(_:in:)` names, and never with `URLSession`. Only the engine knows how long a file is good for, too. So each page asks for its images, fonts and models again, and shows what the client still has until the answer comes. `FyrePageFiles.start` says when the page has begun, and `FyreFileVersion` which file is still there, so that the server does not send the same one again.

Only the parts of a stream (HLS) are loaded by the player itself, because then it can choose the quality. It only hears of those that the engine allows (`FyreVideoLoader.checked`). On a Mac, it would send the cookies of the app, so the client loads the parts there, too (`FyreVideoLoader.loadsParts`).

An image only gets the pixels that its view needs on the screen. `FyreImageFile` decodes it and keeps the file, so that the client can decode it again when the view gets larger, and the server does not hear of that.

Read an address only with `FyreAddress`, which asks the engine. Then every part of the client agrees on where it leads.

A server or a page can deceive the user with the name of a file. So take it only through `FyreFileName`, and give nobody a file before `FyreFileMark` has marked it.

Only `FyreUserFile` knows where a file of the user is. Give files to a page with `FyrePageFiles`, and send neither an address nor the text of an error, which can name a folder.

Passwords, a `nonce`, the `content` of a `<meta>` and the value of a hidden field go nowhere but to their field and to the engine. Whatever copies, saves or shows an element leaves them out with `FyreSecrets.hide`.
