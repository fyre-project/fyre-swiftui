import UniformTypeIdentifiers

/// The types of files that a style can name: `.pdf`, `.image`, `.plainText` and the others below, or an identifier such as `"public.jpeg"`.
///
/// ```vml
/// <VStack style="onDrop(of: [.pdf, .image], perform: dropped)">
///     <Text>Drop your bill here</Text>
/// </VStack>
/// ```
extension UTType: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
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

        // Texts and data
        case "epub": self = .epub
        case "flatRTFD": self = .flatRTFD
        case "rtfd": self = .rtfd
        case "delimitedText": self = .delimitedText
        case "css": self = .css
        case "log": self = .log
        case "xmlPropertyList": self = .xmlPropertyList
        case "binaryPropertyList": self = .binaryPropertyList
        case "geoJSON": self = .geoJSON
        case "database": self = .database
        case "font": self = .font
        case "webArchive": self = .webArchive
        case "internetShortcut": self = .internetShortcut
        case "internetLocation": self = .internetLocation

        // Source code
        case "swiftSource": self = .swiftSource
        case "cSource": self = .cSource
        case "cHeader": self = .cHeader
        case "cPlusPlusSource": self = .cPlusPlusSource
        case "cPlusPlusHeader": self = .cPlusPlusHeader
        case "objectiveCSource": self = .objectiveCSource
        case "objectiveCPlusPlusSource": self = .objectiveCPlusPlusSource
        case "assemblyLanguageSource": self = .assemblyLanguageSource
        case "script": self = .script
        case "shellScript": self = .shellScript
        case "pythonScript": self = .pythonScript
        case "rubyScript": self = .rubyScript
        case "perlScript": self = .perlScript
        case "phpScript": self = .phpScript
        case "osaScript": self = .osaScript
        case "makefile": self = .makefile

        // Images
        case "icns": self = .icns
        case "dng": self = .dng
        case "exr": self = .exr
        case "heics": self = .heics
        case "jpegxl": self = .jpegxl
        case "livePhoto": self = .livePhoto

        // Sound and film
        case "ahap": self = .ahap
        case "appleProtectedMPEG4Audio": self = .appleProtectedMPEG4Audio
        case "appleProtectedMPEG4Video": self = .appleProtectedMPEG4Video
        case "audiovisualContent": self = .audiovisualContent
        case "mpeg2TransportStream": self = .mpeg2TransportStream
        case "playlist": self = .playlist
        case "m3uPlaylist": self = .m3uPlaylist

        // Archives
        case "appleArchive": self = .appleArchive
        case "tarArchive": self = .tarArchive
        case "diskImage": self = .diskImage

        // Things in space
        case "threeDContent": self = .threeDContent
        case "usd": self = .usd
        case "usdz": self = .usdz
        case "realityFile": self = .realityFile
        case "sceneKitScene": self = .sceneKitScene
        case "arReferenceObject": self = .arReferenceObject

        // People, certificates and programs
        case "contact": self = .contact
        case "message": self = .message
        case "toDoItem": self = .toDoItem
        case "pkcs12": self = .pkcs12
        case "x509Certificate": self = .x509Certificate
        case "exe": self = .exe
        case "unixExecutable": self = .unixExecutable

        case "markdown":
            guard #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) else { return nil }
            self = .markdown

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
