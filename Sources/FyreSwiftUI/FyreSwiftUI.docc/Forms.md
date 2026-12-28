# Forms and AutoFill

How a page sends what the user enters to a server.

## Overview

A `<WebForm>` sends the values of its controls to a server, as a form in a browser does, and needs no script for it. It draws nothing itself. The controls and buttons in it are regular SwiftUI views:

```vml
<WebForm action="/profile" method="post">
    <Form>
        <TextField name="email" type="email" required>Email</TextField>
        <DatePicker name="birthday" displayedComponents="date">Birthday</DatePicker>
        <Button type="submit">Save</Button>
        <Button type="reset">Undo</Button>
    </Form>
</WebForm>
```

The `<Form>` in it is SwiftUI's own: it arranges rows, and sends nothing. A control needs a `name` to be sent. If a value is wrong, Fyre sends nothing, goes to the control, and says in the language of the user what is wrong.

[Section 6.5 of the VML specification](https://github.com/fyre-project/vml-spec/blob/main/SPEC.md#65-forms) says what each control sends, how values are checked, and what is different from a browser.

## Answer a Form

The server answers with a page, as on the web. Until pages come from a real server, `LocalVMLMockHost` in the app takes its place:

```swift
host.registerDynamicRoute("/profile") { request in
    let email = request.formData.first { $0.name == "email" }?.value ?? ""
    guard email.hasSuffix("@example.com") else {
        return .vml(profilePage(problem: "Use your work address."), status: 422)
    }
    return .redirect(to: "/welcome")
}
```

After a redirect, the user can load the next page again without sending the form a second time.

## Send Files

A `<PhotosPicker>` with a `name` sends the photos that the user has chosen. A button with a `name`, and with `fileImporter` in its `style`, does the same with other files:

```vml
<WebForm action="/apply" method="post" enctype="multipart/form-data">
    <PhotosPicker name="portrait" matching="images">Choose a Photo</PhotosPicker>
    <Button name="cv" choosing="false" style="fileImporter(isPresented: attr(choosing), allowedContentTypes: [.pdf])">
        Choose Your CV
    </Button>
    <Button type="submit">Send</Button>
</WebForm>
```

The photos need no script. The dialog for files opens when a script sets the attribute `choosing`, and the script shows the names of the files. A file that the user drops or pastes on the button counts, too, without a script. A file can be larger than the memory of the device.

## Choose the Keyboard

The `type` of a `<TextField>` chooses the keyboard: `email`, `tel`, `url`, `number` or `search`. With `email` and `url`, the user also writes without capital letters and autocorrection. If the page has a modifier for the same thing, such as `keyboardType`, the modifier wins.

## Move the Focus

`autofocus` says which control has the focus when the page opens, and a script moves it with `focus()`. On an Apple TV, both work for every control and link. On a Mac, an iPhone and an iPad, a text field or a date picker can always have the focus. A button, a link or a toggle can have it on a Mac while the user has turned on "Keyboard navigation" in the system settings, and never on an iPhone or an iPad, also not with "Full Keyboard Access".

## Let the System Fill In

`autocomplete` says what a field is for. The system then suggests a name, an address, a code from a message, or a saved password:

```vml
<WebForm action="/session" method="post">
    <TextField name="user" autocomplete="username">User Name</TextField>
    <SecureField name="password" autocomplete="current-password">Password</SecureField>
    <Button type="submit">Sign In</Button>
</WebForm>
```

On the `<WebForm>`, it counts for all fields without one of their own. `off` turns it off. For saved passwords, the app has to name the website with `webcredentials:` in its associated domains, as Apple explains in [Supporting associated domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains).

The names are those of the [HTML standard](https://html.spec.whatwg.org/multipage/form-control-infrastructure.html#autofill), also with words such as `shipping` or `work` in front. Each one stands for a `textContentType` of SwiftUI:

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

## Controls of Your App

A control of your app takes part in a form as those of the client do, once you have registered it as a form control: [Views and Modifiers of Your App](doc:ViewsAndModifiers#Add-a-Form-Control).
