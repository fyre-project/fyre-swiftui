import CoreText
import Foundation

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
}
