import CoreText
import Foundation
import FyreBridge

/// Makes a copy of a font that takes the same space, but shows nothing.
///
/// As in a browser, a text has such a font while it waits for its own one:
/// https://www.w3.org/TR/css-fonts-4/#font-display-timeline
enum FyreInvisibleFont {
    /// Which characters the copy has. For all others, Core Text takes another font, so that the user sees them.
    enum Characters {
        case ofFont, all, none
    }

    // MARK: - Without Any Font

    /// The name of a font for texts whose family has no font yet, or `nil` if the system has not taken it. It takes the space of
    /// the font that SwiftUI shows for a name that nobody knows. SwiftUI itself decides which texts are bold.
    ///
    /// The first text that needs such a font makes it, and it stays for as long as the app runs. It has nothing of a page.
    static func name(hidesRegularTexts: Bool, hidesBoldTexts: Bool) -> String? {
        switch (hidesRegularTexts, hidesBoldTexts) {
        case (true, true): nameForAll
        case (true, false): nameForRegular
        case (false, true): nameForBold
        case (false, false): nil
        }
    }

    /// Core Text reads the files for as long as the app runs.
    private static let folder = FyreFontRegistry.newFolder()
    private static let nameForAll = register(regular: .all, bold: .all)
    private static let nameForRegular = register(regular: .all, bold: .none)
    private static let nameForBold = register(regular: .none, bold: .all)

    private static func register(regular: Characters, bold: Characters) -> String? {
        let family = FyreFontRegistry.newMark()
        let font = CTFontCreateWithName(family as CFString, 0, nil)
        func register(_ characters: Characters, _ weight: FyreFontWeight) -> String? {
            let face = FyreFontFace(weight: weight, style: .normal)
            let name = "\(family)-\(face.label)"
            let fileURL = folder.appending(path: "\(name).ttf")
            guard let copy = file(like: font, named: name, in: family, as: face, with: characters),
                  (try? FyreFontRegistry.write(copy, to: fileURL)) != nil,
                  CTFontManagerRegisterFontsForURL(fileURL as CFURL, .process, nil) else { return nil }
            return name
        }
        guard let name = register(regular, .regular), register(bold, .bold) != nil else { return nil }
        return name
    }

    // MARK: - The File

    /// The tables of the file that say which characters there are, and how much space they take:
    /// https://learn.microsoft.com/typography/opentype/spec/otff
    private static let copiedTables = ["GDEF", "GPOS", "GSUB", "OS/2", "cmap", "head", "hhea", "hmtx", "kern", "post"]

    /// Returns the file of the copy, which has this name alone and looks like `face` to Core Text, or `nil` if the font is an
    /// unusual one.
    static func file(
        like font: CTFont, named name: String, in family: String, as face: FyreFontFace, with characters: Characters = .ofFont
    ) -> Data? {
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

        var glyphCount = CTFontGetGlyphCount(font)
        switch characters {
        case .ofFont:
            break
        case .none:
            // Nobody uses this one.
            tables["cmap"] = characterMap([(range: 0x10FFFD...0x10FFFD, glyph: 0)])
        case .all:
            guard let hhea = tables["hhea"], hhea.count >= 36, glyphCount < 65_000 else { return nil }
            tables["cmap"] = characterMap(of: font, narrow: glyphCount, wide: glyphCount + 1)
            glyphCount += 2
            tables["hhea"] = hhea[..<34] + short(glyphCount)
            let size = CTFontGetUnitsPerEm(font)
            tables["hmtx"] = (widths(of: font) + [size / 2, size]).flatMap { short(Int($0)) + [0, 0] }
        }

        // All glyphs are at the same place, and there is no outline.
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

    // MARK: - All Characters

    /// What the other font does not have, and whether it is as wide as it is high: the letters of other languages, and the
    /// signs of icon fonts. Emoji are not among them, because no text waits for them.
    private static let otherCharacters: [(range: ClosedRange<UInt32>, isWide: Bool)] = [
        (0x530...0x1DFF, false), (0x2C00...0x2DFF, false), (0x2E80...0xD7FF, true), (0xE000...0xFAFF, true),
        (0xFB00...0xFDFF, false), (0xFE70...0xFEFC, false), (0xFF00...0xFFEF, true), (0x20000...0x3FFFF, true),
        (0xF0000...0x10FFFD, true),
    ]

    private static func characterMap(of font: CTFont, narrow: Int, wide: Int) -> [UInt8] {
        // Latin, Greek and Cyrillic letters, and signs.
        let characters = Array(UniChar(0x20)..<0x530) + Array(0x1E00..<0x2C00)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
        let own = zip(characters, glyphs).filter { $0.1 != 0 }.map { (range: UInt32($0)...UInt32($0), glyph: Int($1)) }
        return characterMap(own + otherCharacters.map { (range: $0.range, glyph: $0.isWide ? wide : narrow) })
    }

    /// The table `cmap`. In its format 13, all characters of a range can have the same glyph:
    /// https://learn.microsoft.com/typography/opentype/spec/cmap
    private static func characterMap(_ ranges: [(range: ClosedRange<UInt32>, glyph: Int)]) -> [UInt8] {
        let ranges = ranges.sorted { $0.range.lowerBound < $1.range.lowerBound }
        let list = ranges.flatMap { [$0.range.lowerBound, $0.range.upperBound, UInt32($0.glyph)].flatMap(long) }
        return [0, 1, 0, 4, 0, 12, 13, 0].flatMap(short) + [UInt32(16 + list.count), 0, UInt32(ranges.count)].flatMap(long) + list
    }

    private static func widths(of font: CTFont) -> [UInt32] {
        let font = CTFontCreateCopyWithAttributes(font, CGFloat(CTFontGetUnitsPerEm(font)), nil, nil)
        let glyphs = Array(0..<CGGlyph(CTFontGetGlyphCount(font)))
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        return advances.map { UInt32($0.width.rounded()) }
    }

    private static func short(_ number: Int) -> [UInt8] { FyreFontNames.bytes(of: UInt16(number)) }
    private static func long(_ number: UInt32) -> [UInt8] { FyreFontNames.bytes(of: number) }
}
