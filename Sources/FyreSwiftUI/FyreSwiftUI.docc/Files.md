# Files

How a page gets files from the user, and how the user gets files from a page.

## Overview

Files go both ways: the user gives a page a photo or a document, and a server sends the user an invoice or an export. None of this needs a permission, and a page never learns where a file is.

## Files for a Page

The simplest way is a form: [Forms and AutoFill](doc:Forms) shows a button that sends what the user has chosen. An element can also take what the user drops or pastes on it, with `dropDestination`, `onDrop` or `pasteDestination`, and on a Mac with `onPasteCommand` and `importableFromServices`.

A script can ask for files, and read them until the tab goes on to another page:

```js
const { files } = await fyre.filePicker.pick({ accept: ["image/*"], multiple: true, source: "photos" });
area.addEventListener("dropped", ({ detail }) => upload(detail.files, detail.text));
```

The event of a drop or a paste comes as soon as everything is there. That can take a moment, for example if another app has to download a film first. If something does not come, `detail.success` is `false`, and the page gets the rest.

The modifiers `fileImporter`, `photosPicker`, `fileExporter` and `fileMover` open the same dialogs when an attribute of the page says so. An Apple Watch only has photos, and an Apple TV has neither. If the app leaves out `fyre.filePicker`, these dialogs do not open, and drops and pastes only bring texts.

## Files From a Server

A server can answer with a file instead of a page, after a link or a form:

```xml
<NavigationLink destination="/invoices/42.pdf">Invoice (PDF)</NavigationLink>
```

The page stays as it is, and the user gets the file. It opens in the preview of the system. On an iPhone, an iPad and a Vision Pro, the user can save or share it from there. A Mac opens the dialog for saving instead if the server sends `Content-Disposition: attachment`, or if the preview has nothing to show. In a sandbox, that dialog needs the entitlement `com.apple.security.files.user-selected.read-write`. An Apple TV and an Apple Watch have no place for files, and say so.

An app can refuse a file, or take it and show it itself:

```swift
engine.onFile = { file in
    guard file.mimeType == "application/pdf" else { return .show }
    return .take { address in library.add(address) }
}
```

The file at this address is deleted when the closure returns. So move it to keep it.

[Section 7.5 of the VML specification](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#75-files-from-a-server) says which answers count as a file.

## Files That a Page Offers

A script can let the user save something that it has made:

```js
await fyre.files.save({ name: "report.csv", text: "a,b" }); // The user chooses where.
```

An element can also offer a text, a web address or a picture of the app: with `draggable`, `onDrag` or `itemProvider`, the user drags it out. On a Mac, `onCopyCommand` and `onCutCommand` copy it, and `exportableToServices` hands it to the Services menu:

```xml
<Text style='focusable().onCopyCommand("Ada Lovelace")'>Ada</Text>
```

> Note: `crane-mock` runs no scripts, so the calls of `fyre` wait for the real engine.
