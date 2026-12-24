import FyreBridge
import Foundation

extension FyreValidationMessage {
    /// What a control says about a wrong value, in English. These texts are also the keys of their translations.
    /// The engine fills in what stands in braces (client-spec 4.5).
    static let texts = [
        FyreValidationMessage(key: "badInput", text: "Enter a number."),
        FyreValidationMessage(key: "valueMissing", text: "Fill out this field."),
        FyreValidationMessage(key: "valueMissing.checked", text: "Turn this on to continue."),
        FyreValidationMessage(key: "valueMissing.selection", text: "Choose an option."),
        FyreValidationMessage(key: "valueMissing.files", text: "Choose a file."),
        FyreValidationMessage(key: "typeMismatch.email", text: "Enter an email address."),
        FyreValidationMessage(key: "typeMismatch.url", text: "Enter a complete address, such as https://example.com."),
        FyreValidationMessage(key: "patternMismatch", text: "Use the requested format."),
        FyreValidationMessage(key: "patternMismatch.title", text: "Use the requested format: {title}"),
        FyreValidationMessage(key: "tooLong", text: "Too long. Maximum length: {maxlength}. Current length: {length}."),
        FyreValidationMessage(key: "tooShort", text: "Too short. Minimum length: {minlength}. Current length: {length}."),
        FyreValidationMessage(key: "rangeUnderflow", text: "Enter a number that is at least {min}."),
        FyreValidationMessage(key: "rangeOverflow", text: "Enter a number that is at most {max}."),
        FyreValidationMessage(key: "stepMismatch", text: "Enter a number that fits, such as {nearest}."),
    ]

    /// `texts` in the language of the user.
    static func texts(in locale: Locale) -> [FyreValidationMessage] {
        texts.map { message in
            var resource = LocalizedStringResource.ofClient(String.LocalizationValue(message.text))
            resource.locale = locale
            return FyreValidationMessage(key: message.key, text: String(localized: resource))
        }
    }
}
