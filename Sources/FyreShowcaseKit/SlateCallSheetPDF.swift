import Foundation

/// Pure-Swift `%PDF-1.4` single-page call sheet generator with zero UI or PDF framework dependencies.
enum SlateCallSheetPDF {
    /// Generates a standards-compliant single-page PDF call sheet for `film` and `draft`.
    static func generate(film: SlateFilm, draft: SlateSceneDraft) -> Data {
        let contentStream = buildContentStream(film: film, draft: draft)
        let streamBytes = Data(contentStream.utf8)

        let objects: [String] = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R >> >> >>",
            "<< /Length \(streamBytes.count) >>\nstream\n\(contentStream)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>",
        ]

        var pdf = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        offsets.reserveCapacity(objects.count)

        for (idx, body) in objects.enumerated() {
            offsets.append(pdf.count)
            pdf.append(Data("\(idx + 1) 0 obj\n\(body)\nendobj\n".utf8))
        }

        let xrefOffset = pdf.count
        pdf.append(Data("xref\n0 \(objects.count + 1)\n".utf8))
        pdf.append(Data("0000000000 65535 f \n".utf8))
        for offset in offsets {
            pdf.append(Data("\(tenDigitOffset(offset)) 00000 n \n".utf8))
        }

        pdf.append(Data(
            """
            trailer
            << /Size \(objects.count + 1) /Root 1 0 R >>
            startxref
            \(xrefOffset)
            %%EOF

            """.utf8
        ))

        return pdf
    }

    // MARK: - Page Layout Stream

    private static func buildContentStream(film: SlateFilm, draft: SlateSceneDraft) -> String {
        let safeHex = SlateCatalog.sanitizedHex(draft.gradeTintHex)
        let tintRGB = rgbComponents(fromHex: safeHex)
        let ndStopText = formatNDStop(draft.ndStop)
        let takeSummary = draft.circleTake ? "\(draft.takeCount) (Circle Take)" : "\(draft.takeCount)"
        let pickupSummary = draft.pickupDates.isEmpty ? "None scheduled" : draft.pickupDates.joined(separator: ", ")
        let wrappedNotes = wrapLines(draft.directorNotes, maxColumns: 76, maxLines: 12)

        var commands: [String] = []

        // Top editorial rule
        commands.append("\(tintRGB) rg 48 756 516 4 re f")

        // Masthead
        commands.append(textCommand(
            font: "/F1", size: 10, x: 48, y: 734, color: "0.35 0.39 0.44",
            text: "NORTHLIGHT PICTURES  |  PRODUCTION CALL SHEET"
        ))
        commands.append(textCommand(
            font: "/F3", size: 10, x: 48, y: 718, color: "0.42 0.46 0.50",
            text: "DAY 12  |  CALL \(draft.callTimeISO)  |  \(film.status)"
        ))

        // Film title & production credits
        commands.append(textCommand(
            font: "/F1", size: 24, x: 48, y: 682, color: "0.08 0.09 0.11",
            text: film.title
        ))
        commands.append(textCommand(
            font: "/F2", size: 11, x: 48, y: 660, color: "0.28 0.32 0.36",
            text: "Directed by \(film.director)  |  \(film.format) (\(film.aspectRatio))  |  \(film.location)"
        ))

        // Divider
        commands.append("0.82 0.84 0.87 RG 0.75 w 48 644 m 564 644 l S")

        // Active scene header
        commands.append(textCommand(
            font: "/F3", size: 11, x: 48, y: 620, color: tintRGB,
            text: "SCENE \(draft.sceneCode)"
        ))
        commands.append(textCommand(
            font: "/F1", size: 18, x: 48, y: 596, color: "0.08 0.09 0.11",
            text: draft.title
        ))

        // Technical specification rows (two columns)
        let specRows: [(leftLabel: String, leftValue: String, rightLabel: String, rightValue: String)] = [
            ("CAMERA RIG", draft.cameraRig, "LIGHTING SETUP", draft.lightingSetup),
            ("ND STOP", ndStopText, "TAKE COUNT", takeSummary),
            ("CALL TIME", draft.callTimeISO, "GRADE TINT", safeHex),
            ("PICK-UP DATES", pickupSummary, "SCOUT PHOTOS", "\(draft.scoutPhotoCount) attached"),
            ("CINEMATOGRAPHER", film.cinematographer, "SCREENING", film.screeningTime),
        ]

        var rowY = 556
        for (rowIndex, row) in specRows.enumerated() {
            commands.append(textCommand(
                font: "/F1", size: 8, x: 48, y: rowY, color: "0.42 0.46 0.50",
                text: row.leftLabel
            ))
            commands.append(textCommand(
                font: "/F2", size: 11, x: 48, y: rowY - 14, color: "0.10 0.12 0.14",
                text: row.leftValue
            ))

            commands.append(textCommand(
                font: "/F1", size: 8, x: 320, y: rowY, color: "0.42 0.46 0.50",
                text: row.rightLabel
            ))
            if rowIndex == 2 {
                // Color swatch next to grade tint hex readout
                commands.append("\(tintRGB) rg 320 \(rowY - 16) 14 11 re f")
                commands.append("0.70 0.72 0.75 RG 0.5 w 320 \(rowY - 16) 14 11 re S")
                commands.append(textCommand(
                    font: "/F3", size: 11, x: 342, y: rowY - 14, color: "0.10 0.12 0.14",
                    text: row.rightValue
                ))
            }
            else {
                commands.append(textCommand(
                    font: "/F2", size: 11, x: 320, y: rowY - 14, color: "0.10 0.12 0.14",
                    text: row.rightValue
                ))
            }
            rowY -= 38
        }

        // Divider before Director Notes
        commands.append("0.82 0.84 0.87 RG 0.75 w 48 358 m 564 358 l S")

        // Director notes section
        commands.append(textCommand(
            font: "/F1", size: 10, x: 48, y: 334, color: "0.35 0.39 0.44",
            text: "DIRECTOR NOTES"
        ))

        var noteY = 312
        for line in wrappedNotes {
            commands.append(textCommand(
                font: "/F2", size: 11, x: 48, y: noteY, color: "0.10 0.12 0.14",
                text: line
            ))
            noteY -= 16
        }

        // Footer
        commands.append("0.86 0.88 0.90 RG 0.5 w 48 84 m 564 84 l S")
        commands.append(textCommand(
            font: "/F3", size: 9, x: 48, y: 66, color: "0.45 0.49 0.53",
            text: "SLATE STUDIO DESK  |  NORTHLIGHT PICTURES  |  \(film.id.uppercased())"
        ))

        return commands.joined(separator: "\n")
    }

    private static func textCommand(
        font: String,
        size: Int,
        x: Int,
        y: Int,
        color: String,
        text: String
    ) -> String {
        let escaped = escapePDFString(text)
        return "BT \(color) rg \(font) \(size) Tf \(x) \(y) Td (\(escaped)) Tj ET"
    }

    // MARK: - Formatting & Escaping Helpers

    /// Escapes a string into a safe 7-bit ASCII PDF literal string (handling `\`, `(`, `)`).
    static func escapePDFString(_ raw: String) -> String {
        let normalized = foldToASCII(raw)
        var result = ""
        result.reserveCapacity(normalized.count + 8)
        for scalar in normalized.unicodeScalars {
            switch scalar.value {
            case 0x5C: // backslash
                result.append("\\\\")
            case 0x28: // (
                result.append("\\(")
            case 0x29: // )
                result.append("\\)")
            case 0x20...0x7E:
                result.unicodeScalars.append(scalar)
            case 0x09, 0x0A, 0x0D:
                result.append(" ")
            default:
                continue
            }
        }
        return result
    }

    private static func foldToASCII(_ raw: String) -> String {
        var preMapped = ""
        preMapped.reserveCapacity(raw.count)
        for ch in raw {
            switch ch {
            case "\u{00B7}": // middle dot
                preMapped.append("-")
            case "\u{2014}": // em dash
                preMapped.append("--")
            case "\u{2013}": // en dash
                preMapped.append("-")
            case "\u{2018}", "\u{2019}":
                preMapped.append("'")
            case "\u{201C}", "\u{201D}":
                preMapped.append("\"")
            case "\u{2026}":
                preMapped.append("...")
            case "ø":
                preMapped.append("o")
            case "Ø":
                preMapped.append("O")
            case "æ":
                preMapped.append("ae")
            case "Æ":
                preMapped.append("AE")
            case "ß":
                preMapped.append("ss")
            default:
                preMapped.append(ch)
            }
        }
        return preMapped.decomposedStringWithCanonicalMapping
    }

    private static func wrapLines(_ raw: String, maxColumns: Int, maxLines: Int) -> [String] {
        let paragraphs = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        var lines: [String] = []
        for paragraph in paragraphs {
            let words = paragraph.split(whereSeparator: \.isWhitespace).map(String.init)
            if words.isEmpty {
                lines.append("")
                continue
            }
            var current = ""
            for word in words {
                if current.isEmpty {
                    current = word
                }
                else if current.count + 1 + word.count <= maxColumns {
                    current += " " + word
                }
                else {
                    lines.append(current)
                    current = word
                    if lines.count >= maxLines {
                        return lines
                    }
                }
            }
            if !current.isEmpty {
                lines.append(current)
            }
            if lines.count >= maxLines {
                return Array(lines.prefix(maxLines))
            }
        }
        return lines.isEmpty ? ["No director notes recorded."] : lines
    }

    private static func formatNDStop(_ value: Double) -> String {
        let tenths = Int((value * 10.0).rounded())
        let whole = tenths / 10
        let frac = abs(tenths % 10)
        return "ND \(whole).\(frac)"
    }

    private static func rgbComponents(fromHex hex: String) -> String {
        let digits = Array(hex.dropFirst())
        let red: Int
        let green: Int
        let blue: Int

        if digits.count == 3 || digits.count == 4 {
            red = (hexNibble(digits[0]) ?? 0) * 17
            green = (hexNibble(digits[1]) ?? 0) * 17
            blue = (hexNibble(digits[2]) ?? 0) * 17
        }
        else if digits.count == 6 || digits.count == 8 {
            red = ((hexNibble(digits[0]) ?? 0) << 4) | (hexNibble(digits[1]) ?? 0)
            green = ((hexNibble(digits[2]) ?? 0) << 4) | (hexNibble(digits[3]) ?? 0)
            blue = ((hexNibble(digits[4]) ?? 0) << 4) | (hexNibble(digits[5]) ?? 0)
        }
        else {
            red = 46
            green = 74
            blue = 98
        }

        return "\(formatUnitChannel(red)) \(formatUnitChannel(green)) \(formatUnitChannel(blue))"
    }

    private static func hexNibble(_ character: Character) -> Int? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case 48...57:
            return Int(ascii - 48)
        case 65...70:
            return Int(ascii - 55)
        case 97...102:
            return Int(ascii - 87)
        default:
            return nil
        }
    }

    private static func formatUnitChannel(_ byte: Int) -> String {
        let scaled = Int((Double(byte) / 255.0 * 1000.0).rounded())
        let whole = scaled / 1000
        let frac = scaled % 1000
        let fracString: String
        if frac < 10 {
            fracString = "00\(frac)"
        }
        else if frac < 100 {
            fracString = "0\(frac)"
        }
        else {
            fracString = "\(frac)"
        }
        return "\(whole).\(fracString)"
    }

    private static func tenDigitOffset(_ value: Int) -> String {
        let raw = String(value)
        if raw.count >= 10 { return raw }
        return String(repeating: "0", count: 10 - raw.count) + raw
    }
}
