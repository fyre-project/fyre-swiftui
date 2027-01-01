#if !os(watchOS)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
#if canImport(UIKit)
import UIKit
#endif
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Verifies bit-for-bit pixel parity for `<List>` across iPhone widths (390, 393, and 402 points),
/// sub-window framing, and fractional-width / overridden `displayScale` layouts:
///
/// For pages without their own stack or split view, `FyreView` wraps the page in a
/// `SwiftUI.NavigationStack` (`UINavigationController` on iOS; pages with their own stack or columns
/// render via `PageAloneView`). When a `List` or page is framed narrower than its window or device
/// screen (or uses fractional widths / an overridden `displayScale`), stock `NavigationStack` can
/// apply different cell margins or frame snapping than a bare view outside a `NavigationStack`.
///
/// Across every tested width and framing, `session.pageAlone` matches the bare SwiftUI view
/// bit-for-bit and `FyreView` matches the stock `NavigationStack` bit-for-bit (#562).
@MainActor
@Suite("List pixel parity on iPhone widths", .oneAtATime)
struct ListPixelTests {
    private nonisolated static let iphoneWidths = [390.0, 393.0, 402.0]
    private nonisolated static let listHeight = 260.0

    private static let plainListVML = "<List><Text>One</Text><Text>Two</Text><Text>Three</Text></List>"

    private static let structuredListVML = """
    <List><Section><Text template="header">Head</Text><Text>One</Text><HStack><Text>Two</Text><Spacer /><Text>2</Text></HStack></Section>
    <WebForm><Text style="listRowBackground(.yellow)">Three</Text><TextField>Name</TextField></WebForm></List>
    """

    private static var plainStockList: some View {
        List {
            Text("One")
            Text("Two")
            Text("Three")
        }
    }

    private static var structuredStockList: some View {
        List {
            Section {
                Text("One")
                HStack {
                    Text("Two")
                    Spacer()
                    Text("2")
                }
            } header: {
                Text("Head")
            }
            Text("Three").listRowBackground(Color.yellow)
            TextField("Name", text: .constant(""))
        }
    }

    // MARK: - 1. Stock SwiftUI List determinism at 390, 393, and 402 points

    @Test(
        "Stock SwiftUI List draws identically across repeated renders",
        arguments: iphoneWidths
    )
    func stockListMatchesItself(width: Double) async throws {
        let size = CGSize(width: width, height: Self.listHeight)
        let first = try await capture(Self.plainStockList, size: size, colorScheme: .light)
        let second = try await capture(Self.plainStockList, size: size, colorScheme: .light, expected: first.drawing)
        let report = compare(actual: second, expected: first, label: "stock-vs-stock-\(Int(width))pt")
        #expect(second.drawing == first.drawing, "\(report)")
    }

    // MARK: - 2. iPhone-width parity (390, 393, and 402 points)

    @Test(
        "Plain <List> matches bare SwiftUI without NavigationStack and stock NavigationStack with FyreView at iPhone widths",
        arguments: iphoneWidths, [ColorScheme.light, .dark]
    )
    func fyreListMatchesSwiftUI(width: Double, colorScheme: ColorScheme) async throws {
        let size = CGSize(width: width, height: Self.listHeight)
        let mode = "\(Int(width))pt-\(colorScheme == .dark ? "dark" : "light")"
        let bareExpected = try await capture(Self.plainStockList, size: size, colorScheme: colorScheme)
        let navExpected = try await capture(
            NavigationStack { Self.plainStockList.hiddenNavigationBar() }, size: size, colorScheme: colorScheme
        )
        let (fyreActual, aloneActual) = try await withPage(Self.plainListVML) { session in
            let full = try await capture(
                FyreView(session: session), size: size, colorScheme: colorScheme, expected: navExpected.drawing
            )
            let alone = try await capture(
                session.pageAlone, size: size, colorScheme: colorScheme, expected: bareExpected.drawing
            )
            return (full, alone)
        }
        let aloneReport = compare(actual: aloneActual, expected: bareExpected, label: "plain-list-alone-\(mode)")
        let navReport = compare(actual: fyreActual, expected: navExpected, label: "plain-list-nav-\(mode)")
        #expect(aloneActual.drawing.looksLike(bareExpected.drawing), "pageAlone looksLike failed: \(aloneReport)")
        #expect(aloneActual.drawing == bareExpected.drawing, "pageAlone exact pixel diff: \(aloneReport)")
        #expect(fyreActual.drawing.looksLike(navExpected.drawing), "FyreView looksLike failed: \(navReport)")
        #expect(fyreActual.drawing == navExpected.drawing, "FyreView exact pixel diff: \(navReport)")
    }

    @Test(
        "Structured <List> with Section, WebForm, row background, and TextField matches SwiftUI at iPhone widths",
        arguments: iphoneWidths
    )
    func structuredListMatchesSwiftUI(width: Double) async throws {
        let size = CGSize(width: width, height: Self.listHeight)
        let bareExpected = try await capture(Self.structuredStockList, size: size, colorScheme: .light)
        let navExpected = try await capture(
            NavigationStack { Self.structuredStockList.hiddenNavigationBar() }, size: size, colorScheme: .light
        )
        let (fyreActual, aloneActual) = try await withPage(Self.structuredListVML) { session in
            let full = try await capture(
                FyreView(session: session), size: size, colorScheme: .light, expected: navExpected.drawing
            )
            let alone = try await capture(
                session.pageAlone, size: size, colorScheme: .light, expected: bareExpected.drawing
            )
            return (full, alone)
        }
        let aloneReport = compare(actual: aloneActual, expected: bareExpected, label: "structured-list-alone-\(Int(width))pt")
        let navReport = compare(actual: fyreActual, expected: navExpected, label: "structured-list-nav-\(Int(width))pt")
        #expect(aloneActual.drawing == bareExpected.drawing, "pageAlone: \(aloneReport)")
        #expect(fyreActual.drawing == navExpected.drawing, "FyreView: \(navReport)")
    }

    // MARK: - 3. Sub-window <List> proof (UINavigationController inset-grouped margins)

    @Test("Sub-window <List> matches bare SwiftUI without NavigationStack and stock NavigationStack with FyreView")
    func subWindowListMatchesNavigationStack() async throws {
        let width = 301.0
        let scale = 3.0
        let cases: [(name: String, vml: String, view: AnyView)] = [
            ("plain", Self.plainListVML, AnyView(Self.plainStockList)),
            ("structured", Self.structuredListVML, AnyView(Self.structuredStockList)),
        ]

        for entry in cases {
            let bareStock = VStack { ForEach(0..<1) { _ in entry.view } }
            let stockCapture = try await captureEffectRoom(bareStock, width: width, scale: scale)
            let navStackCapture = try await captureEffectRoom(
                NavigationStack { bareStock.hiddenNavigationBar() },
                width: width, scale: scale
            )
            let (fyreCapture, pageAloneCapture) = try await withPage(entry.vml) { session in
                let full = try await captureEffectRoom(
                    FyreView(session: session), width: width, scale: scale, expected: navStackCapture.drawing
                )
                let alone = try await captureEffectRoom(
                    session.pageAlone, width: width, scale: scale, expected: stockCapture.drawing
                )
                return (full, alone)
            }

            let aloneReport = compare(actual: pageAloneCapture, expected: stockCapture, label: "subwindow-\(entry.name)-alone")
            let navReport = compare(actual: fyreCapture, expected: navStackCapture, label: "subwindow-\(entry.name)-fyreVsNav")
            #expect(pageAloneCapture.drawing == stockCapture.drawing, "\(entry.name) pageAlone vs bare stock: \(aloneReport)")
            #expect(pageAloneCapture.layoutSummary == stockCapture.layoutSummary, "\(entry.name) pageAlone frames: \(aloneReport)")
            #expect(fyreCapture.drawing == navStackCapture.drawing, "\(entry.name) FyreView vs stock NavigationStack: \(navReport)")
            #expect(fyreCapture.layoutSummary == navStackCapture.layoutSummary, "\(entry.name) FyreView vs NavigationStack frames: \(navReport)")
        }
    }

    // MARK: - 4. Fractional-width & displayScale override proof (UINavigationController frame snapping)

    @Test("Fractional-width pages match bare SwiftUI without NavigationStack and stock NavigationStack with FyreView")
    func fractionalWidthMatchesNavigationStack() async throws {
        let cardWords = ["Ada", "Grace", "Katherine", "Joan", "Radia"]
        let cardsVML = "<VStack spacing='3.31'>\(cardWords.map { "<VStack spacing='0.73'><Text>\($0)</Text><Text style='font(.caption)'>\($0) was here</Text></VStack>" }.joined())</VStack>"
        let cardsView = VStack(spacing: 3.31) {
            ForEach(cardWords, id: \.self) { word in
                VStack(spacing: 0.73) {
                    Text(word)
                    Text("\(word) was here").font(.caption)
                }
            }
        }
        let bareStock = VStack { ForEach(0..<1) { _ in cardsView } }

        // 301.3 pt is neither a 1/2 nor a 1/3 point multiple; 300 + 1/3 pt mismatches displayScale 2.0 on 3x devices.
        let pairs: [(width: Double, scale: Double)] = [
            (301.3, 3.0),
            (300.0 + 1.0 / 3.0, 2.0),
        ]
        #if os(iOS)
        let hardwareScale = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.scale ?? 0
        #endif

        for (width, scale) in pairs {
            let tag = String(format: "%.3fpt-s%d", width, Int(scale))
            let stockCapture = try await captureEffectRoom(bareStock, width: width, scale: scale)
            let navStackCapture = try await captureEffectRoom(
                NavigationStack { bareStock.hiddenNavigationBar() },
                width: width, scale: scale
            )
            let (fyreCapture, pageAloneCapture) = try await withPage(cardsVML) { session in
                let full = try await captureEffectRoom(
                    FyreView(session: session), width: width, scale: scale, expected: navStackCapture.drawing
                )
                let alone = try await captureEffectRoom(
                    session.pageAlone, width: width, scale: scale, expected: stockCapture.drawing
                )
                return (full, alone)
            }

            let aloneReport = compare(actual: pageAloneCapture, expected: stockCapture, label: "frac-\(tag)-alone")
            let navReport = compare(actual: fyreCapture, expected: navStackCapture, label: "frac-\(tag)-fyreVsNav")
            #expect(pageAloneCapture.drawing == stockCapture.drawing, "\(tag) pageAlone vs bare stock: \(aloneReport)")
            #expect(fyreCapture.drawing == navStackCapture.drawing, "\(tag) FyreView vs stock NavigationStack: \(navReport)")

            #if os(iOS)
            // Stock UINavigationController snaps its hosted root view's UIView.frame to hardware screen scale
            // rather than SwiftUI's overridden displayScale environment.
            if abs(hardwareScale - scale) > 0.01 {
                #expect(
                    navStackCapture.drawing != stockCapture.drawing,
                    "\(tag): expected stock NavigationStack to snap fractional width differently from bare VStack on iOS"
                )
            }
            #endif
        }
    }

    // MARK: - Capture & diff helpers

    private struct Capture {
        let drawing: Drawing
        let layoutSummary: String
    }

    private func withPage<Result>(
        _ vml: String,
        _ body: @MainActor (FyreTabSession) async throws -> Result
    ) async throws -> Result {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: "<vml><body>\(vml)</body></vml>")
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let hasLoaded = await waitUntil { session.hasRenderedBody }
        #expect(hasLoaded)
        let result = try await body(session)
        await engine.shutdown()
        return result
    }

    private func capture(
        _ view: some View,
        size: CGSize,
        colorScheme: ColorScheme,
        expected: Drawing? = nil
    ) async throws -> Capture {
        let hosted = view
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.appearsActive, true)
            .scrollIndicators(.never)
            .hiddenScrollEdgeEffect()
        let window = HostedWindow(hosted, size: size, colorScheme: colorScheme, allowsFocus: false)
        defer { window.close() }
        window.ignoreSafeArea()
        let settled = await settledDrawing(expected: expected, patience: .milliseconds(150)) {
            guard window.hasAppeared else { return nil }
            #if os(macOS)
            window.window.makeFirstResponder(nil)
            #endif
            return window.draw()
        }
        let drawing = try #require(settled)
        #expect(!drawing.isBlank)
        return Capture(drawing: drawing, layoutSummary: describeListGeometry(in: window))
    }

    private func captureEffectRoom(
        _ view: some View,
        width: Double,
        scale: Double,
        expected: Drawing? = nil
    ) async throws -> Capture {
        let hosted = view
            .frame(width: width, height: Self.listHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.layoutDirection, .leftToRight)
            .environment(\.displayScale, scale)
        let window = HostedWindow(hosted, size: CGSize(width: 320, height: Self.listHeight), allowsFocus: false)
        defer { window.close() }
        window.ignoreSafeArea()
        let settled = await settledDrawing(expected: expected, patience: .milliseconds(150)) {
            guard window.hasAppeared else { return nil }
            #if os(macOS)
            window.window.makeFirstResponder(nil)
            #endif
            return window.draw()
        }
        let drawing = try #require(settled)
        #expect(!drawing.isBlank)
        return Capture(drawing: drawing, layoutSummary: describeListGeometry(in: window))
    }

    private func compare(actual: Capture, expected: Capture, label: String) -> String {
        let exact = actual.drawing == expected.drawing
        let diffScore = actual.drawing.difference(from: expected.drawing, upTo: 100_000)
        let looksLike = actual.drawing.looksLike(expected.drawing)
        let framesEqual = actual.layoutSummary == expected.layoutSummary
        guard !exact else {
            return "exact-match (diff=0, framesEqual=\(framesEqual))"
        }
        let pixelInfo = pixelDiffSummary(actual: actual.drawing, expected: expected.drawing)
        let safeLabel = label.replacing(":", with: "")
        if let png = actual.drawing.png {
            Attachment.record(png, named: "\(safeLabel)-actual.png")
        }
        if let png = expected.drawing.png {
            Attachment.record(png, named: "\(safeLabel)-expected.png")
        }
        let frameInfo = framesEqual
            ? "frames=identical"
            : "frames-differ:\n  actual:   \(actual.layoutSummary)\n  expected: \(expected.layoutSummary)"
        return "DIFF looksLike=\(looksLike) score=\(diffScore) \(pixelInfo) \(frameInfo)"
    }

    private func pixelDiffSummary(actual: Drawing, expected: Drawing) -> String {
        guard actual.width == expected.width, actual.height == expected.height else {
            return "size-mismatch \(actual.width)x\(actual.height) vs \(expected.width)x\(expected.height)"
        }
        guard let a = rgbaBytes(of: actual), let b = rgbaBytes(of: expected) else {
            return "png-decode-unavailable"
        }
        let width = actual.width
        let height = actual.height
        var count = 0
        var maxDelta = 0
        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let delta = max(
                    abs(Int(a[offset]) - Int(b[offset])),
                    abs(Int(a[offset + 1]) - Int(b[offset + 1])),
                    abs(Int(a[offset + 2]) - Int(b[offset + 2])),
                    abs(Int(a[offset + 3]) - Int(b[offset + 3]))
                )
                guard delta > 0 else { continue }
                count += 1
                if delta > maxDelta { maxDelta = delta }
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard count > 0 else { return "pixels=0-diff" }
        return "diffPixels=\(count)/\(width * height) maxDelta=\(maxDelta) bbox=(\(minX)...\(maxX),\(minY)...\(maxY))"
    }

    private func rgbaBytes(of drawing: Drawing) -> [UInt8]? {
        guard let png = drawing.png,
              let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress,
                      width: image.width,
                      height: image.height,
                      bitsPerComponent: 8,
                      bytesPerRow: image.width * 4,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return isDrawn ? bytes : nil
    }

    private func describeListGeometry<Content: View>(in window: HostedWindow<Content>) -> String {
        #if canImport(UIKit)
        let root = window.window
        var collections: [UICollectionView] = []
        var cells: [UICollectionViewCell] = []
        var stack: [UIView] = [root]
        while let view = stack.popLast() {
            if let collection = view as? UICollectionView { collections.append(collection) }
            if let cell = view as? UICollectionViewCell { cells.append(cell) }
            stack.append(contentsOf: view.subviews.reversed())
        }
        var parts: [String] = []
        for (index, cv) in collections.enumerated() {
            let frame = cv.convert(cv.bounds, to: root)
            parts.append("CV[\(index)] frame=\(fmt(frame)) margins=\(fmt(cv.directionalLayoutMargins))")
        }
        let sortedCells = cells.sorted {
            $0.convert($0.bounds, to: root).minY < $1.convert($1.bounds, to: root).minY
        }
        for (index, cell) in sortedCells.enumerated() {
            let cellFrame = cell.convert(cell.bounds, to: root)
            parts.append("Cell[\(index)] frame=\(fmt(cellFrame))")
        }
        return parts.isEmpty ? "no-UICollectionView" : parts.joined(separator: " | ")
        #else
        _ = window
        return "non-UIKit"
        #endif
    }

    #if canImport(UIKit)
    private func fmt(_ rect: CGRect) -> String {
        String(format: "(%.3f,%.3f,%.3f,%.3f)", Double(rect.origin.x), Double(rect.origin.y), Double(rect.width), Double(rect.height))
    }

    private func fmt(_ insets: NSDirectionalEdgeInsets) -> String {
        String(format: "(t:%.3f,l:%.3f,b:%.3f,r:%.3f)", Double(insets.top), Double(insets.leading), Double(insets.bottom), Double(insets.trailing))
    }
    #endif
}

private extension View {
    @ViewBuilder
    func hiddenNavigationBar() -> some View {
        #if os(macOS)
        self
        #else
        toolbarVisibility(.hidden, for: .navigationBar)
        #endif
    }

    @ViewBuilder
    func hiddenScrollEdgeEffect() -> some View {
        #if os(iOS) || os(tvOS)
        scrollEdgeEffectHidden()
        #else
        self
        #endif
    }
}
#endif
