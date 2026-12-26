import Foundation
import Testing
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@Suite("The names of files from strangers", .oneAtATime)
struct FileNameTests {
    @Test("The user sees what a file really is", arguments: [
        ("invoice.pdf.exe", "application/pdf", "invoice.pdf.exe.pdf"),
        ("invoice.sh", "text/csv", "invoice.sh.csv"),
        ("setup.exe", "application/octet-stream", "setup.exe"),
        ("report", "application/pdf", "report.pdf"),
        ("report", "application/octet-stream", "report"),
        // The end of a version or a year is no ending.
        ("Report 2.1", "application/pdf", "Report 2.1.pdf"),
        ("photo.JPG", "image/jpeg", "photo.JPG"),
        ("table.xyz", "text/csv", "table.xyz"),
    ])
    func endings(name: String, type: String, expected: String) {
        #expect(FyreFileName(name, mimeType: type, in: .current).text == expected)
    }

    @Test("Nothing in a name leads elsewhere, is invisible, or is forbidden on some system", arguments: [
        ("../../x", "x"),
        (#"C:\Windows\a.csv"#, "a.csv"),
        ("invoice\u{202E}fdp.exe", "invoice_fdp.exe"),
        ("\u{2066}a\u{61C}b\u{200F}.csv", "_a_b_.csv"),
        ("a\0b\n\u{1B}c\u{85}.csv", "a_b__c_.csv"),
        ("a\u{200B}b\u{AD}c.csv", "a_b_c.csv"),
        (#"10:30 "a*b" <c>?|.csv"#, "10_30 _a_b_ _c___.csv"),
        (".a.csv. . ", "a.csv"),
        ("..", ""),
        ("files/", ""),
        ("", ""),
    ])
    func cleaning(name: String, expected: String) {
        #expect(FyreFileName.clean(name) == expected)
    }

    @Test("A long name keeps its ending, and no letter is cut in two")
    func longNames() {
        #expect(FyreFileName.clean(String(repeating: "a", count: 300) + ".pdf") == String(repeating: "a", count: 196) + ".pdf")
        #expect(FyreFileName.clean(String(repeating: "€", count: 100) + ".csv") == String(repeating: "€", count: 65) + ".csv")
        // This is no ending, but a name with a dot.
        #expect(FyreFileName.clean("a." + String(repeating: "b", count: 300)) == "a." + String(repeating: "b", count: 198))
    }

    @Test("Without a name, the client has a word of its own, in the language of the app")
    func noName() {
        let german = Locale(identifier: "de")
        #expect(FyreFileName("", mimeType: "application/pdf", in: german).text == "Datei.pdf")
        #expect(FyreFileName("..", mimeType: nil, in: german).text == "Datei")
    }

    @Test("Programs, scripts and HTML never open", arguments: [
        ("a.exe", nil), ("a.sh", nil), ("a.js", nil), ("a.py", nil), ("a.jar", nil), ("a.app", nil), ("a.webloc", nil),
        ("a.html", nil), ("a.xhtml", nil), ("a.webarchive", nil), ("a.svg", nil), ("a.txt", "text/html"), ("a", "text/html"),
    ] as [(String, String?)])
    func neverOpen(name: String, type: String?) {
        #expect(!FyreFileName(name, mimeType: type, in: .current).canOpen)
    }

    #if os(macOS)
    /// Other systems do not know these types, because they run none of them.
    @Test("What opens the Terminal of a Mac never opens there", arguments: ["a.command", "a.terminal", "a.tool"])
    func terminal(name: String) {
        #expect(!FyreFileName(name, mimeType: nil, in: .current).canOpen)
        #expect(FyreFileName(name, mimeType: "text/csv", in: .current).text == "\(name).csv")
    }
    #endif

    @Test("Everything else can open", arguments: ["a.pdf", "a.png", "a.csv", "a.json", "a.zip", "a.docx", "a.txt", "a.mp4", "a"])
    func canOpen(name: String) {
        #expect(FyreFileName(name, mimeType: nil, in: .current).canOpen)
    }
}
