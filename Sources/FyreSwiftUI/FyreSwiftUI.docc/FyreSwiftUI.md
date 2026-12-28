# ``FyreSwiftUI``

Shows pages from a server as SwiftUI views.

## Overview

A ``FyreView`` shows a page that is written in VML, the View Markup Language. The elements of a page are SwiftUI's own views, and its styles are chains of SwiftUI's own modifiers. A ``FyreEngine`` gets the pages from an engine. For now, that is `crane-mock`, and your app gives it the pages.

## Topics

### For People Who Build an App

- <doc:FirstPage>
- <doc:ViewsAndModifiers>
- <doc:WritingALibrary>
- <doc:CallsFromAPage>
- <doc:OwnEngine>

### For People Who Write Pages

- <doc:Forms>
- <doc:Navigation>
- <doc:Files>

### Showing Pages

- ``FyreView``
- ``FyreEngine``
- ``FyreTabSession``

### Views, Modifiers and Functions of an App

- ``FyreElementRegistry``
- ``FyreElementDescriptor``
- ``FyreFormControl``
- ``FyreControlType``
- ``FyreNode``
- ``FyreRenderContext``
- ``FyreArguments``
- ``FyreStyleValue``
- ``FyreAttribute``
- ``FyreTemplate``
- ``FyreEventName``
- ``FyreDateStrategy``
- ``FyreGuestDialogs``
- ``FyrePageCall``
- ``FyreCustomCapability``

### Finding Mistakes

- ``FyreDiagnostics``
- ``FyreDiagnosticEvent``
