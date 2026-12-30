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
        try drawing(black: [black], white: white, width: width, scale: scale)
    }

    private func drawing(black: [CGRect], white: CGFloat = 1, width: Int = 20, scale: CGFloat = 1) throws -> Drawing {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: 10,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // In the colors of a `Drawing`, so that nothing converts them.
        context.setFillColor(CGColor(srgbRed: white, green: white, blue: white, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: 10))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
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

    /// The last two pixels are missing. Together they make 400, which is the limit, or 402.
    @Test(arguments: [(shade: 200.0, isAlike: true), (201, false)])
    func aSmallDifferenceAtTheEnd(shade: Double, isAlike: Bool) throws {
        let complete = try drawing(black: CGRect(x: 18, y: 0, width: 2, height: 1), white: shade / 255)
        let incomplete = try drawing(black: .zero, white: shade / 255)
        #expect(complete.difference(from: incomplete) == 2 * Int(shade))
        #expect(complete.looksLike(incomplete) == isAlike)
        #expect(complete.looksLike(complete))
    }

    /// Two pixels are enough to say that both look different. In a whole window, the rest would take many seconds.
    @Test func aDifferenceEverywhere() throws {
        let white = try drawing(black: .zero)
        let black = try drawing(black: CGRect(x: 0, y: 0, width: 20, height: 10))
        #expect(!white.looksLike(black))
        #expect(white.difference(from: black, upTo: 400) == 2 * 255)
        #expect(white.difference(from: black) == 200 * 255)
    }

    #if os(tvOS)
    /// As the first test after the start of the app, it fails if `settledDrawing` does not wait for the usual brightness.
    @Test func brightnessAfterTheStart() async {
        let window = HostedWindow(Text("Black on white"), size: CGSize(width: 320, height: 240))
        defer { window.close() }
        let first = await settledDrawing { window.hasAppeared ? window.draw() : nil }
        #expect(await waitUntil { sceneOfApp.screen.currentEDRHeadroom <= sceneOfApp.screen.potentialEDRHeadroom })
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

    /// Stripes that sit one pixel to the side take the longest to compare, and nothing moves meanwhile.
    @Test func doesNotCountTheTimeOfAComparison() async throws {
        func stripes(from x: Int) throws -> Drawing {
            let black = stride(from: x, to: 4_000, by: 2).map { CGRect(x: $0, y: 0, width: 1, height: 10) }
            return try drawing(black: black, width: 4_000)
        }
        let first = try stripes(from: 0)
        let finished = try stripes(from: 1)
        var count = 0
        let settled = await settledDrawing(expected: finished) {
            count += 1
            // It needs to see a drawing six times.
            return count <= 6 ? first : finished
        }
        #expect(settled == finished)
    }

    @Test("settledDrawing stops near its timeout and returns the last picture when drawing stalls")
    func stopsAtTimeoutWhenDrawStalls() async throws {
        let finished = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        var calls = 0
        let settled = await settledDrawing(expected: finished, timeout: .milliseconds(80)) {
            calls += 1
            if calls == 1 { return finished }
            // swiftlint:disable:next fixed_wait
            Thread.sleep(forTimeInterval: 0.02)
            return nil
        }
        #expect(settled == finished)
        #expect(calls < 25)
    }

    @Test("settledDrawing finishes initial unchanged checks with ample margin below match patience on macOS")
    func initialUnchangedChecksLeaveMarginBelowMatchPatience() async throws {
        let first = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        let finished = try drawing(black: CGRect(x: 5.4, y: 3.3, width: 4, height: 4))
        var count = 0
        var sixthCheckAt: ContinuousClock.Instant?
        let start = ContinuousClock.now
        let settled = await settledDrawing(expected: finished) {
            count += 1
            if count == 6 { sixthCheckAt = .now }
            return count <= 6 ? first : finished
        }
        #expect(settled == finished)
        #if os(macOS)
        let elapsed = start.duration(to: try #require(sixthCheckAt))
        #expect(elapsed < .milliseconds(50))
        #endif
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
        #expect(found.first?.hasSuffix("(light)") == true)
        #expect(found.last?.hasSuffix("(dark)") == true)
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

    /// On a busy simulator, RenderBox's image provider can time out and return a blank picture while Metal compiles its pipeline.
    @Test func retriesBlankRenderedDrawing() async throws {
        let empty = try drawing(black: .zero)
        let finished = try drawing(black: CGRect(x: 5, y: 3, width: 4, height: 4))
        var attempts = 0
        let result = await renderedDrawing(timeout: .seconds(5), maximumAttempts: 10, retryDelay: .milliseconds(5)) {
            attempts += 1
            switch attempts {
            case 1: return nil
            case 2, 3: return empty
            default: return finished
            }
        }
        #expect(result == finished)
        #expect(attempts == 4)
    }

    @Test func stopsRetryingBlankRenderedDrawingAtAttemptLimit() async throws {
        let empty = try drawing(black: .zero)
        var attempts = 0
        let result = await renderedDrawing(timeout: .seconds(5), maximumAttempts: 3, retryDelay: .milliseconds(5)) {
            attempts += 1
            return empty
        }
        #expect(result == nil)
        #expect(attempts == 3)
    }

    @Test func stopsRetryingBlankRenderedDrawingAtTimeout() async throws {
        let empty = try drawing(black: .zero)
        var attempts = 0
        let result = await renderedDrawing(timeout: .milliseconds(30), maximumAttempts: 200, retryDelay: .milliseconds(5)) {
            attempts += 1
            return empty
        }
        #expect(result == nil)
        #expect(attempts >= 2 && attempts < 200)
    }

    @Test func allowsIntentionalBlankRenderedDrawing() async throws {
        let empty = try drawing(black: .zero)
        var attempts = 0
        let simulated = await renderedDrawing(allowBlank: true, timeout: .seconds(5), maximumAttempts: 5) {
            attempts += 1
            return empty
        }
        #expect(simulated == empty)
        #expect(attempts == 1)

        let rendered = await renderedDrawing(of: Color.clear.frame(width: 20, height: 10), allowBlank: true)
        #expect(rendered?.isBlank == true)
        #expect(rendered?.width == 20)
        #expect(rendered?.height == 10)
    }

    @Test func rendersNonBlankViewWithImageRenderer() async {
        let rendered = await renderedDrawing(of: Rectangle().fill(.red).frame(width: 20, height: 10).padding(4).background(.white))
        #expect(rendered?.isBlank == false)
        #expect(rendered?.width == 28)
        #expect(rendered?.height == 18)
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
