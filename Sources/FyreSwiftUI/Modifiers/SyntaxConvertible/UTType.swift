import UniformTypeIdentifiers

/// SyntaxConvertible conformance for UTType.
/// Parses member access expressions like `.pdf`, `.image`, `.plainText`, etc.
///
/// Example usage in markup:
/// ```html
/// <VStack style='fileImporter(isPresented: attr(showPicker), allowedContentTypes: [.pdf, .image])'>
/// ```
extension UTType: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        if let identifier = String(syntax: syntax) {
            self.init(identifier)
            return
        }
        guard let name = syntax.memberName(allowingBase: "UTType") else { return nil }

        switch name {
        // Common document types
        case "pdf": self = .pdf
        case "plainText": self = .plainText
        case "rtf": self = .rtf
        case "html": self = .html
        case "xml": self = .xml
        case "json": self = .json
        case "yaml": self = .yaml
        case "sourceCode": self = .sourceCode
        case "utf8PlainText": self = .utf8PlainText
        case "utf16PlainText": self = .utf16PlainText
        case "commaSeparatedText": self = .commaSeparatedText
        case "tabSeparatedText": self = .tabSeparatedText
        case "utf8TabSeparatedText": self = .utf8TabSeparatedText
        case "text": self = .text
        case "data": self = .data
        case "content": self = .content
        case "item": self = .item

        // Image types
        case "image": self = .image
        case "png": self = .png
        case "jpeg": self = .jpeg
        case "gif": self = .gif
        case "bmp": self = .bmp
        case "ico": self = .ico
        case "rawImage": self = .rawImage
        case "svg": self = .svg
        case "heic": self = .heic
        case "heif": self = .heif
        case "tiff": self = .tiff
        case "webP": self = .webP

        // Audio types
        case "audio": self = .audio
        case "mp3": self = .mp3
        case "mpeg4Audio": self = .mpeg4Audio
        case "wav": self = .wav
        case "aiff": self = .aiff
        case "midi": self = .midi

        // Video types
        case "movie": self = .movie
        case "video": self = .video
        case "mpeg": self = .mpeg
        case "mpeg2Video": self = .mpeg2Video
        case "mpeg4Movie": self = .mpeg4Movie
        case "quickTimeMovie": self = .quickTimeMovie
        case "avi": self = .avi

        // Archive types
        case "archive": self = .archive
        case "gzip": self = .gzip
        case "bz2": self = .bz2
        case "zip": self = .zip

        // Spreadsheet/presentation types
        case "spreadsheet": self = .spreadsheet
        case "presentation": self = .presentation

        // File system types
        case "url": self = .url
        case "fileURL": self = .fileURL
        case "folder": self = .folder
        case "directory": self = .directory
        case "package": self = .package
        case "bundle": self = .bundle
        case "application": self = .application
        case "executable": self = .executable

        // Apple-specific types
        case "propertyList": self = .propertyList
        case "appleScript": self = .appleScript
        case "javaScript": self = .javaScript

        // Email types
        case "emailMessage": self = .emailMessage
        case "vCard": self = .vCard
        case "calendarEvent": self = .calendarEvent

        default:
            return nil
        }
    }
}

// Note: Array conformance for UTType is handled by the generic Array: SyntaxConvertible
// extension in GradientStop.swift since UTType now conforms to SyntaxConvertible.

extension ModifierCall {
    /// The types in the first argument, or in the one with this label, such as `[.png, "public.jpeg"]`.
    func contentTypes(named label: String? = nil, modifier: String) throws -> [UTType] {
        guard let expression = (label.map(argument) ?? unlabeledArgument(at: 0))?.expression else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label ?? "contentTypes")
        }
        guard let types = [UTType](syntax: expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier,
                argument: label ?? "contentTypes",
                reason: "expected a list of types, such as [.png, \"public.jpeg\"]"
            )
        }
        return types
    }
}
