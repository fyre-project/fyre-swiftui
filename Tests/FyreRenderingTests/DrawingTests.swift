#if !os(watchOS)
import CoreGraphics
import SwiftUI
import Synchronization
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Comparing drawings", .oneAtATime)
struct DrawingTests {
    /// 20 by 10 white pixels, with a black rectangle somewhere.
    private func drawing(black: CGRect, white: CGFloat = 1, width: Int = 20) throws -> Drawing {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: 10,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: white, green: white, blue: white, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: 10))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(black)
        return try #require(context.makeImage().flatMap(Drawing.init))
    }

    @Test func sameDrawing() throws {
        let drawing = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        #expect(drawing.difference(from: drawing) == 0)
        #expect(!drawing.isBlank)
        #expect(try self.drawing(black: .zero).isBlank)
    }

    @Test func aFractionOfAPixelToTheSide() throws {
        let drawing = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        let shifted = try self.drawing(black: CGRect(x: 5.4, y: 3.3, width: 4, height: 4))
        #expect(drawing != shifted)
        #expect(drawing.difference(from: shifted) == 0)
    }

    @Test func severalPixelsToTheSide() throws {
        let drawing = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        let shifted = try self.drawing(black: CGRect(x: 7, y: 3, width: 4, height: 4))
        #expect(drawing.difference(from: shifted) > 0)
    }

    @Test func aThinLineIsMissing() throws {
        let blank = try drawing(black: .zero)
        let line = try drawing(black: CGRect(x: 0, y: 5, width: 20, height: 1))
        #expect(line.difference(from: blank) == 0.1)
        #expect(blank.difference(from: line) == 0.1)
    }

    @Test func anotherColor() throws {
        let white = try drawing(black: .zero)
        #expect(try drawing(black: .zero, white: 0.98).difference(from: white) == 0)
        #expect(try drawing(black: .zero, white: 0.95).difference(from: white) == 1)
    }

    @Test func anotherSize() throws {
        #expect(try drawing(black: .zero).difference(from: drawing(black: .zero, width: 10)) == 1)
    }

    @Test func aDifferenceFailsTheTest() async {
        let issues = Mutex<[String]>([])
        await withKnownIssue {
            await expectMatch(Text("Save")) { Text("Safe") }
        } matching: { issue in
            issues.withLock { $0 += issue.comments.map(\.rawValue) }
            return true
        }
        let found = issues.withLock(\.self)
        #expect(found.count == 2)
        #expect(found.first?.hasSuffix("differ in light mode") == true)
        #expect(found.last?.hasSuffix("differ in dark mode") == true)
    }

    @Test func nothingToCompareFailsTheTest() async {
        await withKnownIssue {
            await expectMatch(EmptyView()) { EmptyView() }
        } matching: {
            $0.comments.first?.rawValue.hasPrefix("There is nothing to compare") == true
        }
    }
}
#endif
