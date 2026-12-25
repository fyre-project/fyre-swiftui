# Fyre Starter

A small app to begin with, for all six systems. All of it is in [FyreStarterApp.swift](Sources/FyreStarter/FyreStarterApp.swift):

- a page with reviews, and a form to write one
- a SwiftUI view of the app in the form, `<StarRating>`
- a modifier of the app around each review, `card(tint: .yellow)`
- the answers to the form, which the app gives itself as long as there is no real server

[QuickStartApp.swift](Sources/QuickStart/QuickStartApp.swift) is the still smaller app in the [README of Fyre](../../README.md).

```bash
swift run --package-path Example/FyreStarter FyreStarter
swift run --package-path Example/FyreStarter QuickStart
```

To make an app of your own from it, copy one of the two files into a new project in Xcode, and add the package as the README of Fyre says. The guides there go on from here.
