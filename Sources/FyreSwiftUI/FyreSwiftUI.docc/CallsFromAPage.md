# Capabilities and Native Functions

How the script of a page calls the app, and what the app lets it do.

## Overview

A page reaches the device through the object `fyre`. Some calls are there in every app, and an app can add its own.

> Important: `crane-mock`, the engine that you have for now, runs no scripts. So no page can call anything yet. You can already write your functions, and try them in a test, as shown below.

## What Every Page Can Call

| Call | What it does |
| --- | --- |
| `fyre.clipboard` | Reads and writes the clipboard |
| `fyre.filePicker`, `fyre.files` | Let the user choose a file or a photo, and save one: [Files](doc:Files) |
| `fyre.share` | Opens the share sheet |
| `fyre.haptics` | Plays haptic feedback |

A device without the hardware leaves a call out. So does an app that does not want it:

```swift
engine.registry.unregisterCapability(id: FyreCapabilityID.clipboard)
```

The clipboard, the file picker, saving and sharing only work right after a tap. Only pages of the app's own sites can call the app at all: [Going From Page to Page](doc:Navigation).

## Location, Motion and Notifications

These need a permission of the user, so each one is in a library of its own. Add `FyreLocation`, `FyreMotion` or `FyreNotifications` to the app, and register `FyreLocationProvider()`, `FyreMotionProvider()` or `FyreNotificationProvider()` with `registerCapability(_:)`. The pages can then call `fyre.geolocation`, `fyre.motion` and `fyre.notifications`. For the location, the app also needs `NSLocationWhenInUseUsageDescription` in its `Info.plist`.

## A Function of Your App

```swift
engine.registry.registerFunction("deleteDraft") { call in
    guard call.hasUserActivation else { throw FyreCallError(.notAllowed, "Tap Delete first.") }
    return try drafts.delete(call.argument(as: Int.self))
}
```

A script calls it by its name, and gets the result as soon as the function returns:

```js
const left = await fyre.call("deleteDraft", 5);
```

The argument and the result are JSON, so any `Codable` type works. ``FyrePageCall`` also says which site calls, from which page, and whether the user has just tapped. A `FyreCallError` tells the script why the app refuses. It hears of any other error only that the call has failed.

## Several Methods Together

A capability of your own has a name and methods. Take a name that nobody else has, such as one with your domain:

```swift
struct Scanner: FyreCustomCapability {
    let capabilityID = "com.example.scanner"

    func respond(to call: FyrePageCall) async throws -> (any Encodable)? {
        guard call.method == "scan" else { throw FyreCallError(.notFound, "A scanner can only scan.") }
        return "4006381333931"
    }
}
```

```js
const code = await fyre.capability("com.example.scanner")?.scan();
```

Without the capability, `fyre.capability` returns `undefined`. So a page can find out whether the app has it. Unlike functions, capabilities can come and go while the engine runs.

## Try It Without a Script

In a test, `LocalVMLMockHost` makes the call in the place of a page, and `onCallResponse` hears the answer:

```swift
host.emitCall(FyreCall(
    id: 1, tabID: session.id, origin: "https://app.example", url: page,
    hasUserActivation: true, target: "deleteDraft", argumentJSON: "5"
))
```

[Section 6.4 of the VML specification](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#64-calling-the-app-from-a-script) has the rules, and [section 8.2 of the client specification](https://github.com/fyre-project/client-spec/blob/main/SPEC.md#82-standard-capability-ids-canonical-json-schemas--resource-fetchers) has the arguments and results of all calls.
