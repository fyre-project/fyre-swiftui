import CoreText
import Foundation

/// The fonts of the app itself. It registers them with Core Text, and SwiftUI finds them by the names in the files.
public final class FontsOfApp {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "fonts-of-app-\(UUID().uuidString)")
    private var files: [URL] = []

    public init() {}

    public func register(_ font: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(files.count).ttf")
        try font.write(to: file)
        var error: Unmanaged<CFError>?
        guard CTFontManagerRegisterFontsForURL(file as CFURL, .process, &error) else {
            throw error?.takeRetainedValue() ?? CocoaError(.fileReadCorruptFile)
        }
        files.append(file)
    }

    public func unregisterAll() {
        for file in files { CTFontManagerUnregisterFontsForURL(file as CFURL, .process, nil) }
        files = []
        try? FileManager.default.removeItem(at: folder)
    }
}

/// A font that only has the letter A, a box of any width.
public enum BoxFont {
    /// `name` has seven letters, like the one in the file. The width is in thousandths of the size. The bold and the italic
    /// font are files of their own, in the same family.
    public static func file(
        named name: String = "Qeorgia", width: UInt16 = 2000, isBold: Bool = false, isItalic: Bool = false
    ) -> Data {
        (isBold ? bold : isItalic ? italic : regular)
            .replacing(bytes([2000]), with: bytes([width]))
            .replacing(bytes("Qeorgia".utf16), with: bytes(name.utf16))
    }

    /// A variable font with all weights from 100 to 900 in one file. An A is as wide as its weight and 600 more. Without
    /// `hasNamedWeights`, the file has no names such as "Bold" for some of them.
    public static func variableFile(named name: String = "Qeorgia", hasNamedWeights: Bool = true) -> Data {
        var file = variable.replacing(bytes("Qeorgia".utf16), with: bytes(name.utf16))
        // How many there are.
        if !hasNamedWeights { file.replaceSubrange(0x1B0..<0x1B2, with: [0, 0]) }
        return file
    }

    private static func bytes(_ numbers: some Sequence<UInt16>) -> [UInt8] {
        numbers.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }

    /// How wide an A is in the font that Core Text has under this name, in thousandths of the size.
    public static func width(ofFontNamed name: String) -> Double {
        let text = NSAttributedString(string: "A", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(name as CFString, 1000, nil),
        ])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil).rounded()
    }

    /// The bold file with other names, and with other numbers where it says that it is bold.
    private static let italic: Data = {
        var file = bold.replacing(bytes("Bold".utf16), with: bytes("Ital".utf16))
        for (place, number) in [(0x12C, 400), (0x166, 0x01), (0xD8, 0x02), (0x27C, 0xFFF4)] as [(Int, UInt16)] {
            file.replaceSubrange(place..<(place + 2), with: bytes([number]))
        }
        return file
    }()

    private static let regular = Data(base64Encoded: """
    AAEAAAAKAIAAAwAgT1MvMkUhSa0AAAEoAAAAYGNtYXAADACUAAABkAAAADRnbHlmTRZi8AAAAcwAAAAwaGVhZC9I1z4AAACsAAAANmhoZWEEsg1K
    AAAA5AAAACRobXR4B9AAAAAAAYgAAAAGbG9jYQAYAAwAAAHEAAAABm1heHAABAAGAAABCAAAACBuYW1lAywTLwAAAfwAAABScG9zdAADAAAAAAJQ
    AAAAIAABAAAAAQAAAuVSx18PPPUAAwPoAAAAAOdRSdEAAAAA51FJ0QAAAAABkAK8AAAAAwACAAAAAAAAAAEAAAMg/zgAAAfQAAAGQAGQAAEAAAAA
    AAAAAAAAAAAAAAABAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwfQAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAAEEAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAAH0AAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAU
    AAQAIAAAAAQABAABAAAAQf//AAAAQf///8AAAQAAAAAAAAAMABgAAAABAAAAAAGQArwAAwAAMREhEQGQArz9RAABAAAAAAGQArwAAwAAMREhEQGQ
    Arz9RAAAAAQANgADAAEECQABAA4AAAADAAEECQACAA4ADgADAAEECQAEAA4AAAADAAEECQAGAA4AAABRAGUAbwByAGcAaQBhAFIAZQBnAHUAbABh
    AHIAAAADAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    """, options: .ignoreUnknownCharacters)!

    private static let bold = Data(base64Encoded: """
    AAEAAAAKAIAAAwAgT1MvMkZNSc0AAAEoAAAAYGNtYXAADACUAAABkAAAADRnbHlmTRZi8AAAAcwAAAAwaGVhZGCnQ5wAAACsAAAANmhoZWEEsg1K
    AAAA5AAAACRobXR4B9AAAAAAAYgAAAAGbG9jYQAYAAwAAAHEAAAABm1heHAABAAGAAABCAAAACBuYW1lBvMXSAAAAfwAAAB8cG9zdAADAAAAAAJ4
    AAAAIAABAAAAAQAAlkJxR18PPPUAAwPoAAAAAAAAAAAAAAAAAAAAAAAAAAABkAK8AAEAAwACAAAAAAAAAAEAAAMg/zgAAAfQAAAGQAGQAAEAAAAA
    AAAAAAAAAAAAAAABAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwfQArwABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAABAAAAAAAAAAAAAAAAPz8/PwAgAEEAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAAH0AAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAU
    AAQAIAAAAAQABAABAAAAQf//AAAAQf///8AAAQAAAAAAAAAMABgAAAABAAAAAAGQArwAAwAAMREhEQGQArz9RAABAAAAAAGQArwAAwAAMREhEQGQ
    Arz9RAAAAAQANgADAAEECQABAA4AAAADAAEECQACAAgADgADAAEECQAEABgAFgADAAEECQAGABgALgBRAGUAbwByAGcAaQBhAEIAbwBsAGQAUQBl
    AG8AcgBnAGkAYQAgAEIAbwBsAGQAUQBlAG8AcgBnAGkAYQAtAEIAbwBsAGQAAwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==
    """, options: .ignoreUnknownCharacters)!

    private static let variable = Data(base64Encoded: """
    AAEAAAAMAIAAAwBASFZBUv29BB0AAADMAAAAQk9TLzJFIUmtAAABEAAAAGBjbWFwAAwAlAAAAXAAAAA0ZnZhcpe7aZIAAAGkAAAAbGdseWZNFmLwAAACEAAA
    ADBoZWFkMi4qBQAAAkAAAAA2aGhlYQSyC1cAAAJ4AAAAJGhtdHgH0AAAAAACnAAAAAhsb2NhABgADAAAAqQAAAAGbWF4cAAEAAYAAAKsAAAAIG5hbWUqEFY5
    AAACzAAAAbBwb3N0AAMAAAAABHwAAAAgAAEAAAAAABQAAAAAAAAAAAAAAAAAAQAAAAwAAQAAABwAAQACAABAAEAAwADAAAAAAAIAAgACAAAAAQH0/tQB9P7U
    AAAAAwfQAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAAEEAQQMg/zgAAAMgAMgAAAAAAAAAAAAA
    AAAAAAAgAAAAAAACAAAAAwAAABQAAwABAAAAFAAEACAAAAAEAAQAAQAAAEH//wAAAEH////AAAEAAAAAAAEAAAAQAAIAAQAUAAkACHdnaHQAZAAAAZAAAAOE
    AAAAAAEAAQEAAABkAAABAgAAAMgAAAEDAAABLAAAAQQAAAGQAAABBQAAAfQAAAEGAAACWAAAAQcAAAK8AAABCAAAAyAAAAEJAAADhAAAAAEAAAAAAZACvAAD
    AAAxESERAZACvP1EAAEAAAAAAZACvAADAAAxESERAZACvP1EAAEAAAABAAAC5VLHXw889QADA+gAAAAA51FJ0QAAAADnUUnRAAAAAAGQArwAAAADAAIAAAAA
    AAAAAQAAAyD/OAAABdwAAAZAAZAAAQAAAAAAAAAAAAAAAAAAAAID6AAAA+gAAAAAAAwAGAAAAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAP
    ALoAAwABBAkAAQAOAAAAAwABBAkAAgAOAA4AAwABBAkAAwAeABwAAwABBAkABAAeADoAAwABBAkABgAeAFgAAwABBAkBAAAMAHYAAwABBAkBAQAIAIIAAwAB
    BAkBAgAUAIoAAwABBAkBAwAKAJ4AAwABBAkBBAAOAKgAAwABBAkBBQAMALYAAwABBAkBBgAQAMIAAwABBAkBBwAIANIAAwABBAkBCAASANoAAwABBAkBCQAK
    AOwAUQBlAG8AcgBnAGkAYQBSAGUAZwB1AGwAYQByAFEAZQBvAHIAZwBpAGEALQBSAGUAZwB1AGwAYQByAFEAZQBvAHIAZwBpAGEAIABSAGUAZwB1AGwAYQBy
    AFEAZQBvAHIAZwBpAGEALQBSAGUAZwB1AGwAYQByAFcAZQBpAGcAaAB0AFQAaABpAG4ARQB4AHQAcgBhAEwAaQBnAGgAdABMAGkAZwBoAHQAUgBlAGcAdQBs
    AGEAcgBNAGUAZABpAHUAbQBTAGUAbQBpAEIAbwBsAGQAQgBvAGwAZABFAHgAdAByAGEAQgBvAGwAZABCAGwAYQBjAGsAAwAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAA==
    """, options: .ignoreUnknownCharacters)!
}
