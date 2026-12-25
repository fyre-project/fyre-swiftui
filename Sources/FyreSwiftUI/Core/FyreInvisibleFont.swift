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

    /// Returns the file of the copy, which has this name alone and looks like `face` to Core Text, or `nil` if the font is an
    /// unusual one.
    static func file(like font: CTFont, named name: String, in family: String, as face: FyreFontFace) -> Data? {
        var tables: [String: [UInt8]] = [:]
        for table in copiedTables {
            let tag = table.utf8.reduce(CTFontTableTag(0)) { $0 << 8 | CTFontTableTag($1) }
            tables[table] = CTFontCopyTable(font, tag, []).map { [UInt8]($0 as Data) }
        }
        for table in FyreFontFace.tables { tables[table] = tables[table].flatMap { face.table(table, from: $0) } }
        guard let head = tables["head"], head.count >= 54, tables["OS/2"] != nil, let post = tables["post"], post.count >= 32,
              // All tables can be the same place in the file. So a small file could fill the memory.
              tables.values.reduce(0, { $0 + $1.count }) < 4_000_000
        else {
            return nil
        }

        // All glyphs are at the same place, and there is no outline.
        let glyphCount = CTFontGetGlyphCount(font)
        tables["head"] = head[..<50] + [0, 0, 0, 0]
        tables["loca"] = Array(repeating: 0, count: 2 * (glyphCount + 1))
        tables["glyf"] = Array(repeating: 0, count: 4)
        tables["maxp"] = long(0x10000) + short(glyphCount) + Array(repeating: 0, count: 26)
        // Without the names of the glyphs.
        tables["post"] = long(0x30000) + post[4..<32]
        tables["name"] = FyreFontNames.nameTable(name, in: family, as: face)
        return file(of: tables)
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
