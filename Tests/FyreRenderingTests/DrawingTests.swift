#if !os(watchOS)
import CoreGraphics
import SwiftUI
import Synchronization
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

@MainActor
@Suite("Comparing drawings", .oneAtATime)
struct DrawingTests {
    /// 20 by 10 white pixels, with a black rectangle somewhere.
    private func drawing(black: CGRect, white: CGFloat = 1, width: Int = 20, scale: CGFloat = 1) throws -> Drawing {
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
        let image = try #require(context.makeImage())
        return try #require(Drawing(image, scale: scale))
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
        #expect(!drawing.looksLike(shifted))
    }

    @Test func aThinLineIsMissing() throws {
        let blank = try drawing(black: .zero)
        let line = try drawing(black: CGRect(x: 0, y: 5, width: 20, height: 1))
        #expect(line.difference(from: blank) == 20 * 255)
        #expect(blank.difference(from: line) == 20 * 255)
    }

    @Test func anotherColor() throws {
        #expect(try !drawing(black: .zero, white: 0.95).looksLike(drawing(black: .zero)))
    }

    @Test func aShadeThatNobodySees() throws {
        #expect(try drawing(black: .zero, white: 250 / 255).looksLike(drawing(black: .zero)))
    }

    /// An iPhone has three pixels per point, so the same difference has more pixels there than on an iPad or a Mac.
    @Test func theLimitFollowsThePixelsPerPoint() throws {
        let blank = try drawing(black: .zero)
        let spot = CGRect(x: 5, y: 5, width: 3, height: 1)
        #expect(try drawing(black: spot, scale: 3).difference(from: blank) == 3 * 255)
        #expect(try drawing(black: spot, scale: 3).looksLike(drawing(black: .zero, scale: 3)))
        #expect(try !drawing(black: spot, scale: 2).looksLike(drawing(black: .zero, scale: 2)))
    }

    #if os(tvOS)
    /// As the first test after the start of the app, it fails if `settledDrawing` does not wait for the usual brightness.
    @Test func brightnessAfterTheStart() async {
        let window = HostedWindow(Text("Black on white"), size: CGSize(width: 320, height: 240))
        defer { window.close() }
        let first = await settledDrawing { window.hasAppeared ? window.draw() : nil }
        #expect(await waitUntil { UIScreen.main.currentEDRHeadroom <= UIScreen.main.potentialEDRHeadroom })
        #expect(first != nil && first == window.draw())
    }
    #endif

    @Test func anotherSize() throws {
        #expect(try drawing(black: .zero).difference(from: drawing(black: .zero, width: 10)) == .max)
    }

    /// On a slow machine, a window stays empty for a while.
    @Test func waitsForTheFirstDrawing() async throws {
        let empty = try drawing(black: .zero)
        let finished = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        let start = ContinuousClock.now
        #expect(await settledDrawing { start.duration(to: .now) < .seconds(1) ? empty : finished } == finished)
    }

    /// To compare two drawings of this size takes more than a second if everything is different. Nothing moves meanwhile.
    @Test func doesNotCountTheTimeOfAComparison() async throws {
        let spot = CGRect(x: 5, y: 3, width: 4, height: 4)
        let first = try drawing(black: spot, width: 8_000)
        let finished = try drawing(black: spot, white: 0.5, width: 8_000)
        var count = 0
        let settled = await settledDrawing(expected: finished) {
            count += 1
            // It needs to see a drawing six times.
            return count <= 6 ? first : finished
        }
        #expect(settled == finished)
    }

    @Test func aDifferenceFailsTheTest() async {
        let issues = Mutex<[String]>([])
        await withKnownIssue {
            await expectMatch(Text("1 of 8").smallAndGrey()) { Text("1 of 3").smallAndGrey() }
        } matching: { issue in
            issues.withLock { $0 += issue.comments.map(\.rawValue) }
            return true
        }
        let found = issues.withLock(\.self)
        #expect(found.count == 2)
        #expect(found.first?.hasSuffix("in light mode") == true)
        #expect(found.last?.hasSuffix("in dark mode") == true)
    }

    #if os(macOS)
    @Test func nothingHasTheFocus() async {
        await expectMatch(FieldWithFocus()) {
            VStack {
                TextField("", text: .constant(""))
                Color.green
            }
        }
    }
    #endif

    @Test func nothingToCompareFailsTheTest() async {
        await withKnownIssue {
            await expectMatch(Color.clear) { Color.clear }
        } matching: {
            $0.comments.first?.rawValue.hasPrefix("There is nothing to compare") == true
        }
    }
}

#if os(macOS)
/// A field that takes the focus. Below it is a color that says whether it has it.
private struct FieldWithFocus: View {
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack {
            TextField("", text: .constant("")).focused($isFocused).onAppear { isFocused = true }
            isFocused ? Color.red : Color.green
        }
    }
}
#endif

extension Text {
    /// Letters in this look differ the least.
    fileprivate func smallAndGrey() -> some View {
        font(.caption).foregroundStyle(.secondary)
    }
}
#endif
