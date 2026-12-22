import ImageIO
import SwiftUI
import Testing
#if canImport(FyreTestSupport)
import FyreTestSupport
#endif

@MainActor
@Suite("Images, gauges and empty states", .oneAtATime)
struct IndicatorTests {
    /// A PNG of 48 by 32 pixels, half red and half blue.
    private nonisolated static let picture = """
    iVBORw0KGgoAAAANSUhEUgAAADAAAAAgCAIAAADbtmxLAAAAOElEQVR42u3OMQ0AMAgAMJRwI2JK5j/owAThalIBjX61In+vCCEhISEh\
    ISEhISEhISEhISGhy9AAPx34akHJey4AAAAASUVORK5CYII=
    """

    @Test func systemImage() async throws {
        try await expectMatch(#"<Image systemName="person.crop.circle.fill" />"#) {
            Image(systemName: "person.crop.circle.fill")
        }
    }

    @Test(arguments: [picture, picture.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "/", with: "%2F")])
    func imageInItsAddress(base64: String) async throws {
        let data = try #require(Data(base64Encoded: Self.picture))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        try await expectMatch(#"<AsyncImage src="data:image/png;base64,\#(base64)" />"#) {
            Image(decorative: image, scale: 1)
        }
    }

    @Test func progressView() async throws {
        try await expectMatch(#"<ProgressView value="0.5" />"#) {
            ProgressView(value: 0.5)
        }
        try await expectMatch(#"<ProgressView value="2.5" total="5" />"#) {
            ProgressView(value: 2.5, total: 5)
        }
    }

    #if !os(tvOS)
    @Test func gauge() async throws {
        try await expectMatch(#"<Gauge value="0.25">25%</Gauge>"#) {
            Gauge(value: 0.25) { Text("25%") }
        }
        try await expectMatch(#"<Gauge value="0.25" lowerBound="0.1" upperBound="2">0.25</Gauge>"#) {
            Gauge(value: 0.25, in: 0.1...2) { Text("0.25") }
        }
    }

    @Test(arguments: [#"<Text template="label">50%</Text>"#, "<Text>50%</Text>"])
    func gaugeWithLabels(label: String) async throws {
        try await expectMatch("""
        <Gauge value="0.5">
            \(label)
            <Text template="currentValueLabel">0.5</Text>
            <Text template="minimumValueLabel">0</Text>
            <Text template="maximumValueLabel">1</Text>
        </Gauge>
        """) {
            Gauge(value: 0.5) {
                Text("50%")
            } currentValueLabel: {
                Text("0.5")
            } minimumValueLabel: {
                Text("0")
            } maximumValueLabel: {
                Text("1")
            }
        }
    }
    #endif

    @Test(arguments: ["<Text>Label</Text>", #"<Text template="label">Label</Text>"#])
    func contentUnavailable(label: String) async throws {
        try await expectMatch("<ContentUnavailableView>\(label)</ContentUnavailableView>") {
            ContentUnavailableView { Text("Label") }
        }
    }

    @Test func contentUnavailableWithActions() async throws {
        try await expectMatch("""
        <ContentUnavailableView>
            <Text>Label</Text>
            <Text template="description">Description</Text>
            <Button template="actions">Action</Button>
        </ContentUnavailableView>
        """) {
            ContentUnavailableView {
                Text("Label")
            } description: {
                Text("Description")
            } actions: {
                Button("Action") {}
            }
        }
    }

    @Test func contentUnavailableForSearch() async throws {
        // The magnifying glass only shows where there is room for it.
        let size = CGSize(width: 640, height: 480)
        try await expectMatch(#"<ContentUnavailableView search="" />"#, size: size) {
            ContentUnavailableView.search
        }
        try await expectMatch(#"<ContentUnavailableView search="query text" />"#, size: size) {
            ContentUnavailableView.search(text: "query text")
        }
    }
}
