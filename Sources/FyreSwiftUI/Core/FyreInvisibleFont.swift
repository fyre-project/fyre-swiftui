import CoreText
import Foundation

/// Makes a copy of a font that takes the same space, but shows nothing.
///
/// As in a browser, a text has such a font while it waits for its own one:
/// https://www.w3.org/TR/css-fonts-4/#font-display-timeline
enum FyreInvisibleFont {
    /// The tables of the file that say which characters there are, and how much space they take:
    /// https://learn.microsoft.com/typography/opentype/spec/otff
    private static let copiedTables = ["GDEF", "GPOS", "GSUB", "OS/2", "cmap", "head", "hhea", "hmtx", "kern", "post"]

    /// Returns the file of the copy, which has a name and a style of its own, or `nil` if the font is an unusual one.
    static func file(like font: CTFont, name: String, family: String, weight: Int, isItalic: Bool) -> Data? {
        var tables: [String: [UInt8]] = [:]
        for table in copiedTables {
            let tag = table.utf8.reduce(CTFontTableTag(0)) { $0 << 8 | CTFontTableTag($1) }
            tables[table] = CTFontCopyTable(font, tag, []).map { [UInt8]($0 as Data) }
        }
        guard var head = tables["head"], head.count >= 54, var style = tables["OS/2"], style.count >= 64,
              var post = tables["post"], post.count >= 32, name.utf16.count + family.utf16.count < 1_000,
              // All tables can be the same place in the file. So a small file could fill the memory.
              tables.values.reduce(0, { $0 + $1.count }) < 4_000_000
        else {
            return nil
        }

        let isBold = weight == 700
        head.set(short((isBold ? 1 : 0) | (isItalic ? 2 : 0)), at: 44)
        head.set(short(0), at: 50)
        style.set(short(weight), at: 4)
        // This would also say how bold the font is.
        style.set(Array(repeating: 0, count: 10), at: 32)
        // One of the old bits says how high a line is.
        let bits = (isItalic ? 0x01 : 0) | (isBold ? 0x20 : 0)
        style.set([0, style[63] & 0x80 | UInt8(bits == 0 ? 0x40 : bits)], at: 62)
        post = Array(post[..<32])
        post.set(long(0x30000) + long(isItalic ? 0xFFF4_0000 : 0), at: 0)
        (tables["head"], tables["OS/2"], tables["post"]) = (head, style, post)

        // All glyphs are at the same place, and there is no outline.
        let glyphCount = CTFontGetGlyphCount(font)
        tables["loca"] = Array(repeating: 0, count: 2 * (glyphCount + 1))
        tables["glyf"] = Array(repeating: 0, count: 4)
        tables["maxp"] = long(0x10000) + short(glyphCount) + Array(repeating: 0, count: 26)
        tables["name"] = nameTable([1: family, 2: "\(weight)\(isItalic ? " Italic" : "")", 3: name, 4: name, 6: name])
        return file(of: tables)
    }

    private static func nameTable(_ names: [Int: String]) -> [UInt8] {
        var list = [0, names.count, 6 + 12 * names.count].flatMap(short)
        var texts: [UInt8] = []
        for (number, name) in names.sorted(by: { $0.key < $1.key }) {
            let text = name.utf16.flatMap { short(Int($0)) }
            // In English, for Windows.
            list += [3, 1, 0x409, number, text.count, texts.count].flatMap(short)
            texts += text
        }
        return list + texts
    }

    private static func file(of tables: [String: [UInt8]]) -> Data {
        let count = tables.count
        let power = Int.bitWidth - 1 - count.leadingZeroBitCount
        var list = long(0x10000) + [count, 16 << power, power, 16 * (count - 1 << power)].flatMap(short)
        var content: [UInt8] = []
        for (name, table) in tables.sorted(by: { $0.key < $1.key }) {
            let place = [FyreFontNames.checksum(of: table), UInt32(12 + 16 * count + content.count), UInt32(table.count)]
            list += Array(name.utf8) + place.flatMap(long)
            content += table + Array(repeating: 0, count: -table.count & 3)
        }
        return Data(list + content)
    }

    private static func short(_ number: Int) -> [UInt8] { FyreFontNames.bytes(of: UInt16(number)) }
    private static func long(_ number: UInt32) -> [UInt8] { FyreFontNames.bytes(of: number) }
}

private extension [UInt8] {
    mutating func set(_ bytes: [UInt8], at start: Int) {
        replaceSubrange(start..<(start + bytes.count), with: bytes)
    }
}
