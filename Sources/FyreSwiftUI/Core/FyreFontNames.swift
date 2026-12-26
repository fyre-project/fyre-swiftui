import Foundation

/// Gives a font names that nobody else can know.
///
/// Core Text finds a font by its names, and knows each one for the whole app. With its own names, the font of one page
/// would also be there for all others, and could take the place of one with the same names.
///
/// The names are in the table `name` of a font file, and have no influence on how the font looks:
/// https://learn.microsoft.com/typography/opentype/spec/name
struct FyreFontNames {
    /// The numbers of the names that a font is found by. The others say, for example, how bold it is.
    private static let numbers: Set<Int> = [1, 3, 4, 6, 16, 18, 20, 21, 25]
    /// Those of them that name its family.
    private static let familyNumbers: Set<Int> = [1, 16, 21]

    /// The file can be damaged, or made to do harm.
    private let file: [UInt8]

    /// Returns the font with `mark` in front of its names, or `nil` if the file is damaged.
    static func adding(_ mark: String, to font: Data) -> Data? {
        let file = FyreFontNames(file: [UInt8](font))
        return file.replacingNames { face in
            let instanceNames = file.instanceNames(in: face)
            return file.nameTable(in: face) { number, platform, text in
                numbers.contains(number) || instanceNames.contains(number) ? encoded(mark, platform: platform) + text : Array(text)
            }
        }
    }

    /// Returns the font as one of another `family`, or `nil` if the file is damaged. All its other names stay.
    static func moving(_ font: Data, to family: String) -> Data? {
        let file = FyreFontNames(file: [UInt8](font))
        return file.replacingNames { face in
            file.nameTable(in: face) { number, platform, text in
                familyNumbers.contains(number) ? encoded(family, platform: platform) : Array(text)
            }
        }
    }

    /// Returns the font with this name alone, and with the weight and the slant of `face`. `nil` if the file is damaged or a
    /// collection.
    static func renaming(_ font: Data, to name: String, in family: String, as face: FyreFontFace) -> Data? {
        let file = FyreFontNames(file: [UInt8](font))
        guard file.faces == [0], var result = file.replacingNames({ _ in nameTable(name, in: family, as: face) }) else { return nil }
        for table in FyreFontFace.tables {
            // Core Text also takes a font without some of them.
            guard let entry = file.entry(of: table, in: 0) else { continue }
            guard let start = file.offset(at: entry + 8), let count = file.offset(at: entry + 12),
                  let old = file.slice(at: start, count: count), let new = face.table(table, from: Array(old)) else { return nil }
            result.replaceSubrange(start..<(start + count), with: new)
            result.replaceSubrange((entry + 4)..<(entry + 8), with: bytes(of: checksum(of: new)))
        }
        return result
    }

    /// The names of a font that has only this one.
    static func nameTable(_ name: String, in family: String, as face: FyreFontFace) -> [UInt8]? {
        nameTable([(1, family), (2, face.label), (3, name), (4, name), (6, name)].map { number, name in
            // In English, for Windows.
            (key: [3, 1, 0x409, number], text: encoded(name, platform: 3))
        })
    }

    /// Returns a font that has a mark with another one, which is as long.
    static func replacing(_ mark: String, with newMark: String, in font: Data) -> Data {
        var font = font
        for encoding in [String.Encoding.utf8, .utf16BigEndian] {
            guard let old = mark.data(using: encoding), let new = newMark.data(using: encoding) else { continue }
            var end = font.startIndex
            while let place = font.range(of: old, in: end..<font.endIndex) {
                font.replaceSubrange(place, with: new)
                end = place.upperBound
            }
        }
        return font
    }

    /// The font with another table `name` for each of its faces.
    private func replacingNames(_ nameTable: (_ face: Int) -> [UInt8]?) -> Data? {
        guard let faces else { return nil }
        var result = file
        for face in faces {
            // The new table goes to the end of the file. Then all others can stay where they are.
            guard let entry = entry(of: "name", in: face), let table = nameTable(face) else { return nil }
            result += Array(repeating: 0, count: -result.count & 3)
            let place = [Self.checksum(of: table), UInt32(result.count), UInt32(table.count)]
            result.replaceSubrange((entry + 4)..<(entry + 16), with: place.flatMap(Self.bytes))
            result += table
        }
        return Data(result)
    }

    /// Where the list of the tables starts, for each font in the file.
    private var faces: [Int]? {
        guard slice(at: 0, count: 4)?.elementsEqual("ttcf".utf8) == true else { return [0] }
        guard let count = offset(at: 8), count <= 100 else { return nil }
        let faces = (0..<count).compactMap { offset(at: 12 + 4 * $0) }
        return faces.count == count ? faces : nil
    }

    /// Where the list says where a table is.
    private func entry(of table: String, in face: Int) -> Int? {
        let entries = (0..<(short(at: face + 4) ?? 0)).map { face + 12 + 16 * $0 }
        let matches = entries.filter { slice(at: $0, count: 16)?.prefix(4).elementsEqual(table.utf8) == true }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The names in the file, each with a new text.
    private func nameTable(
        in face: Int, changing change: (_ number: Int, _ platform: Int, _ text: ArraySlice<UInt8>) -> [UInt8]
    ) -> [UInt8]? {
        guard let entry = entry(of: "name", in: face), let old = offset(at: entry + 8),
              let count = short(at: old + 2), let texts = short(at: old + 4) else { return nil }
        var names: [(key: [Int], text: [UInt8])] = []
        var size = 0
        for index in 0..<count {
            let fields = (0..<6).compactMap { short(at: old + 6 + 12 * index + 2 * $0) }
            guard fields.count == 6, let text = slice(at: old + texts + fields[5], count: fields[4]) else { return nil }
            // All names can be the same place in the file. So a small file could fill the memory.
            size += text.count
            guard size <= 1_000_000 else { return nil }
            names.append((Array(fields[..<4]), change(fields[3], fields[0], text)))
        }
        // For a font without one of these, Core Text makes up a name from other parts of the file.
        for number in [1, 4, 6] where !names.contains(where: { $0.key[3] == number }) {
            names.append(([3, 1, 0x409, number], change(number, 3, [])))
        }
        return Self.nameTable(names.sorted { $0.key.lexicographicallyPrecedes($1.key) })
    }

    private static func nameTable(_ names: [(key: [Int], text: [UInt8])]) -> [UInt8]? {
        var list: [Int] = [0, names.count, 6 + 12 * names.count]
        var storage: [UInt8] = []
        var places: [[UInt8]: Int] = [:]
        for name in names {
            let place = places[name.text] ?? storage.count
            if places.updateValue(place, forKey: name.text) == nil { storage += name.text }
            list += name.key + [name.text.count, place]
        }
        let shorts = list.compactMap(UInt16.init(exactly:))
        return shorts.count == list.count ? shorts.flatMap(bytes) + storage : nil
    }

    /// The numbers of the names that a variable font has for its bold, light and other instances:
    /// https://learn.microsoft.com/typography/opentype/spec/fvar
    private func instanceNames(in face: Int) -> Set<Int> {
        guard let entry = entry(of: "fvar", in: face), let table = offset(at: entry + 8), let axes = short(at: table + 4),
              let axisCount = short(at: table + 8), let axisSize = short(at: table + 10), axisSize == 20,
              let count = short(at: table + 12), let size = short(at: table + 14), size == 4 * axisCount + 6
        else {
            return []
        }
        let first = table + axes + axisSize * axisCount
        return Set(stride(from: first + size - 2, to: file.count, by: size).prefix(count).compactMap(short))
    }

    private static func encoded(_ name: String, platform: Int) -> [UInt8] {
        platform == 1 ? Array(name.utf8) : name.utf16.flatMap(bytes)
    }

    // MARK: - Numbers in the File

    private func slice(at start: Int, count: Int) -> ArraySlice<UInt8>? {
        start <= file.count - count ? file[start..<(start + count)] : nil
    }

    private func short(at start: Int) -> Int? {
        slice(at: start, count: 2).map { Int($0.first ?? 0) << 8 | Int($0.last ?? 0) }
    }

    /// Where something is in the file. `nil` if it is not inside.
    private func offset(at start: Int) -> Int? {
        guard let bytes = slice(at: start, count: 4) else { return nil }
        return Int(exactly: bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }).flatMap { $0 < file.count ? $0 : nil }
    }

    static func bytes(of number: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: number.bigEndian, Array.init)
    }

    static func checksum(of table: [UInt8]) -> UInt32 {
        table.enumerated().reduce(0) { $0 &+ UInt32($1.element) << UInt32(24 - 8 * ($1.offset % 4)) }
    }
}
