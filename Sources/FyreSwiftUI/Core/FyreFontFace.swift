import FyreBridge

/// The weight and the slant that a page or the app gives a font. Its file can say something else.
struct FyreFontFace: Sendable, Hashable {
    let weight: FyreFontWeight
    let style: FyreFontStyle

    /// Such as `700-italic`.
    var label: String { "\(weight.rawValue)-\(style.rawValue)" }

    /// The number that Core Text gives a font of this weight.
    var weightInCoreText: Double { [-0.6, -0.4, -0.23, 0, 0.2, 0.3, 0.4, 0.6, 0.8][weight.rawValue / 100 - 1] }

    /// The tables of a font file that say both: https://learn.microsoft.com/typography/opentype/spec/otff
    static let tables = ["OS/2", "head", "post"]

    /// Returns one of these tables with this weight and slant, or `nil` if it is too short.
    func table(_ name: String, from old: [UInt8]) -> [UInt8]? {
        let (isBold, isItalic) = (weight == .bold, style.isSlanted)
        var table = old
        func set(_ bytes: [UInt8], at start: Int) {
            table.replaceSubrange(start..<(start + bytes.count), with: bytes)
        }
        switch name {
        case "OS/2":
            guard table.count >= 64 else { return nil }
            // A page cannot name a width, so all have the normal one.
            set(FyreFontNames.bytes(of: UInt16(weight.rawValue)) + [0, 5], at: 4)
            // This would also say how bold the font is.
            set(Array(repeating: 0, count: 10), at: 32)
            // One of the old bits says how high a line is.
            let bits: UInt8 = (isItalic ? 0x01 : 0) | (isBold ? 0x20 : 0)
            set([0, table[63] & 0x80 | (bits == 0 ? 0x40 : bits)], at: 62)
        case "head":
            guard table.count >= 46 else { return nil }
            set([0, (isBold ? 1 : 0) | (isItalic ? 2 : 0)], at: 44)
        default:
            guard table.count >= 8 else { return nil }
            // How far the letters lean: 12 degrees if the font itself does not say it.
            if !isItalic {
                set([0, 0, 0, 0], at: 4)
            } else if table[4..<8].allSatisfy({ $0 == 0 }) {
                set([0xFF, 0xF4, 0, 0], at: 4)
            }
        }
        return table
    }
}

extension FyreFontFaceDescriptor {
    var face: FyreFontFace { FyreFontFace(weight: weight, style: style) }
}
