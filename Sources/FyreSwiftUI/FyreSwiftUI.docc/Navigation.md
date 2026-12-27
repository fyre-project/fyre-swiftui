# Going From Page to Page

Which addresses open in the app, how pages stand in front of each other, and what happens when the user leaves one.

## Overview

A `<NavigationLink>` opens the next page. It slides in over the one before, with the back button and the swipe of the system, and the page below stays as it was. A page needs nothing for that:

```xml
<List>
    <NavigationLink destination="/orders/42">Order 42</NavigationLink>
</List>
```

The link looks like SwiftUI's own one. On an iPhone, its row has an arrow at the end. A link to a place on the page, such as `#prices`, or to another website has none, because nothing slides in. `navigationLinkIndicatorVisibility` shows the arrow or hides it, for example for a file. In a list on a Mac, the row stays selected until the user comes back. If the page itself is to say which row that is, give the `<List>` a `selection`.

The page hears the tap first, as a `click`. So the router of a framework can stop it and show the next page itself, which slides in, too.

In every other way, the next page comes in place of the last one, without an animation, as if the app only showed something else. That goes for a form, a redirect, and a script with `location.href` or `pushState`. What both pages have stays on the screen, such as the tabs, a sidebar and the keyboard, and the page begins at its start.

A script can say something else for its next page, with a function of the web:

```js
document.startViewTransition({
  types: ["sheet"],
  update: () => { location.href = "/cart"; }
});
```

- `push` lets the page slide in, as after a `<NavigationLink>`.
- `sheet` and `fullScreenCover` open it in front of the page. Closing it goes back in the history. A page on a sheet can open the next one in the same way, and is still there, as the user has left it, when that one closes.
- `popToRoot` makes it the first page. All others go, for example after a login.

## While a Page Loads

After a push, and with a sheet or a cover, the next screen is there at once, and the page comes into it. Until then, it shows the `connecting` screen of the site, or what the link has for that. A title there does not change when the page comes:

```xml
<NavigationLink destination="/orders/42">
    Order 42
    <ProgressView template="destination" style='navigationTitle("Order 42")' />
</NavigationLink>
```

A page grows out of a picture with `navigationTransition(.zoom(sourceID:in:))`. SwiftUI chooses that when the screen opens, before the page is there. So it belongs on the view that the link has for that time. Then the page also goes back into its picture:

```xml
<NavigationLink destination="/photos/1">
    <Image name="p1" style='matchedTransitionSource(id: "p1", in: photos)' />
    <ProgressView template="destination" style='navigationTransition(.zoom(sourceID: "p1", in: photos))' />
</NavigationLink>
```

If the page cannot load, the screen says why, and has a button to try it again. Going back stops the page.

For a page in place, the last one stays until the next is there, and the user can still use it. The client shows nothing then, because every app does that in its own way. ``FyreTabSession/isLoading`` says when it is time for it, and ``FyreTabSession/stopLoading()`` ends the wait:

```swift
FyreView(session: session)
    .overlay(alignment: .top) {
        if session.isLoading { ProgressView().progressViewStyle(.linear) }
    }
```

[Section 7 of the VML specification](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#7-navigation-history-modals--multi-window) has all rules.

## The App's Own Sites

An app shows only its own sites: the one of the first address that it opens, and those that you add. Every other website opens in the browser of the system, where the user sees its address. Only the own sites can call the app, and deep links and restored windows open nothing else.

```swift
engine.additionalSites = ["https://shop.example"]
```

A window that is restored can open before any other. So if your app restores windows, name all its sites here. A site needs `https`. `http` only works for a server on the same computer, such as `http://localhost:4000`. That includes the simulators, but not a real iPhone.

`<Link>` always opens the browser, or the app for a `mailto:` or `tel:` address. An app that wants to show websites itself sets SwiftUI's `openURL` around its ``FyreView``. An Apple TV and an Apple Watch have no browser, and show the address instead.

## Pages That the App Opens

A page that your app opens with ``FyreTabSession/navigate(to:presentationHint:)`` comes in place, too, unless you ask for a push:

```swift
session.navigate(to: order, presentationHint: .push)
```

``FyreDeepLinkConfiguration`` has the same parameter for deep links. The first page has no back button, as in every app. To offer a way back from a page that came in place, call ``FyreTabSession/goBack()``. It goes one step back in the history, and ``FyreTabSession/canGoBack`` says whether there is one.

## Stacks

The client has one stack around all pages. If a page has a `<NavigationStack>` as its outermost element, that stands for this one, and gives the page a bar with a title. What shows nothing itself, such as a `<WebForm>`, can be around it. A page can have more stacks inside, for example one in each tab:

```xml
<TabView>
    <Tab title="Inbox" value="inbox"><NavigationStack><List><Text>Mail</Text></List></NavigationStack></Tab>
    <Tab title="Settings" value="settings"><NavigationStack><List><Text>Sound</Text></List></NavigationStack></Tab>
</TabView>
```

If the page of a `<NavigationLink>` has a stack at the same place, it opens in there, and the tabs stay as they are. If not, it covers everything. [Section 7.1](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#the-back-button) says when two stacks are at the same place.

## A Page Inside Your App

A ``FyreView`` can be anywhere in your app: in a window, on a sheet, in a tab, or in a column of a split view. If it is in a `NavigationStack` of the app, all pages go into that one. SwiftUI shows each of them in front of the whole ``FyreView``. So set what your own elements read from the environment around the `NavigationStack`, and not around the ``FyreView``. On an Apple Watch, a ``FyreView`` in a column of a split view needs a `NavigationStack` around it.

## Deep Links, and Pages After a Restart

A deep link opens in a ``FyreView`` that has a ``FyreDeepLinkConfiguration``. With this one, `planets://mars` opens `https://app.example/mars`. The system often ends an app that waits in the background. With `fyreStateRestoration`, the user then finds everything as before: the page, all pages behind it with their sheets and covers, what they have typed, and where they have scrolled to:

```swift
FyreView(session: session, deepLinkConfiguration: FyreDeepLinkConfiguration(
    customSchemeToOrigin: ["planets": URL(string: "https://app.example")!]
))
.fyreStateRestoration(session: session)
```

Both only open pages of the app's own sites. After a restart, only the page in front loads at once, and every other one when the user goes back to it. The scripts of a page find `history.state` and `sessionStorage` again, as in a browser. Passwords, one-time codes and the numbers of cards are never saved.

## Several Windows

On a Mac, an iPad and a Vision Pro, a page can open a window with `window.open`, or with the `target` of a form. Say with a modifier of the ``FyreView`` which scene shows it:

```swift
.fyreWindowOpenSupport(session: session, windowID: "page")
```

```swift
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

A script can also say how a new window should look, as in `window.open("/print", "print", "width=400,height=600")`. ``FyreWindowOpenRequest/features`` has this text, and your app decides what to do with it.

A script can close a window that a script has opened, and no other one. For a window or a sheet of your app that a page may close, pass `isScriptClosable: true` to the ``FyreView``.

## Before the User Leaves a Page

A page can ask before the user leaves it, for example while a form is not saved yet. As on the web, its script cancels the event `beforeunload`. The app then asks in the language of the user, before another page comes in its place, before a step back or a reload, or when a window or a sheet closes. A `<NavigationLink>` asks nothing, because the page stays below the next one. [Section 7.4](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#74-leaving-a-page) has an example, and says when nobody is asked.

If your own code closes a ``FyreView``, for example with a "Done" button on a sheet, let the page ask first:

```swift
guard await engine.closeTab(session, promptUnload: true) else { return }
```

> Note: `crane-mock` runs no scripts, so `document.startViewTransition()`, `window.open`, `window.close()` and `beforeunload` wait for the real engine.
