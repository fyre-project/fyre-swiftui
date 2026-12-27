import Charts
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCharts
import FyreCraneMock
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The package for Swift Charts. Each chart of a page looks like the same chart in Swift, and VoiceOver reads the same.
@MainActor
@Suite("Charts", .oneAtATime)
struct ChartTests {
    private let registry: FyreElementRegistry = {
        let registry = FyreElementRegistry.standard()
        registry.registerCharts()
        return registry
    }()

    private static let size = CGSize(width: 320, height: 240)

    private func expect(
        _ page: String, sourceLocation: SourceLocation = #_sourceLocation, @ViewBuilder is chart: () -> some View
    ) async throws {
        try await expectMatch(page, registry: registry, size: Self.size, sourceLocation: sourceLocation, expected: chart)
        #if os(macOS)
        let stock = HostedWindow(chart(), size: Self.size)
        #expect(await waitUntil { stock.hasAppeared && !stock.accessibilityElements.isEmpty }, sourceLocation: sourceLocation)
        let expected = stock.accessibilityElements
        stock.close()
        let (_, engine, session) = try await open(page)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { Self.charts(window.accessibilityElements) == Self.charts(expected) }, """
        VoiceOver reads another chart. Expected:
        \(expected)
        Here:
        \(window.accessibilityElements)
        """, sourceLocation: sourceLocation)
        window.close()
        await engine.shutdown()
        #endif
    }

    #if os(macOS)
    /// The elements without the groups around the chart.
    private static func charts(_ elements: [AccessibilityElement]) -> [AccessibilityElement] {
        guard elements.count == 1, let only = elements.first, only.label == nil, !only.children.isEmpty else { return elements }
        return charts(only.children)
    }
    #endif

    private func open(_ page: String) async throws -> (LocalVMLMockHost, FyreEngine, FyreTabSession) {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: page)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        return (host, engine, session)
    }

    private func day(_ day: Int, hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    // MARK: - Marks

    @Test("Bars: a value on both axes, between two values, in points, side by side and as a share")
    func bars() async throws {
        try await expect("""
        <Chart>
            <BarMark x='.value("Day", "Monday")' y='.value("Orders", 12)'/>
            <BarMark x='.value("Day", "Tuesday")' y='.value("Orders", 19)' width="20"/>
            <BarMark x='.value("Day", "Wednesday")' yStart='.value("Low", 3)' yEnd='.value("High", 7.5)' width=".ratio(0.3)"/>
            <BarMark x='.value("Day", "Thursday")' yStart="10" yEnd="60"/>
        </Chart>
        """) {
            Chart {
                BarMark(x: .value("Day", "Monday"), y: .value("Orders", 12))
                BarMark(x: .value("Day", "Tuesday"), y: .value("Orders", 19), width: 20)
                BarMark(x: .value("Day", "Wednesday"), yStart: .value("Low", 3), yEnd: .value("High", 7.5), width: .ratio(0.3))
                BarMark(x: .value("Day", "Thursday"), yStart: 10, yEnd: 60)
            }
        }
        try await expect("""
        <Chart>
            <BarMark x='.value("Share", 3)' y='.value("Year", "2025")' stacking="normalized" style='foregroundStyle(by: .value("City", "Berlin"))'/>
            <BarMark x='.value("Share", 1)' y='.value("Year", "2025")' stacking="normalized" style='foregroundStyle(by: .value("City", "Paris"))'/>
            <BarMark x='.value("Share", 5)' y='.value("Year", "2026")' style='foregroundStyle(by: .value("City", "Berlin")).position(by: .value("City", "Berlin"))'/>
            <BarMark x='.value("Share", 4)' y='.value("Year", "2026")' style='foregroundStyle(by: .value("City", "Paris")).position(by: .value("City", "Paris"), axis: .vertical, span: .ratio(0.5))'/>
        </Chart>
        """) {
            Chart {
                BarMark(x: .value("Share", 3), y: .value("Year", "2025"), stacking: .normalized).foregroundStyle(by: .value("City", "Berlin"))
                BarMark(x: .value("Share", 1), y: .value("Year", "2025"), stacking: .normalized).foregroundStyle(by: .value("City", "Paris"))
                BarMark(x: .value("Share", 5), y: .value("Year", "2026"))
                    .foregroundStyle(by: .value("City", "Berlin")).position(by: .value("City", "Berlin"))
                BarMark(x: .value("Share", 4), y: .value("Year", "2026"))
                    .foregroundStyle(by: .value("City", "Paris")).position(by: .value("City", "Paris"), axis: .vertical, span: .ratio(0.5))
            }
        }
    }

    @Test("Bars by day and by time, whose values are dates")
    func dates() async throws {
        try await expect("""
        <Chart>
            <BarMark x='.value("Day", "2026-12-24", unit: .day)' y='.value("Orders", 4)'/>
            <BarMark x='.value("Day", "2026-12-26", unit: .day)' y='.value("Orders", 9)'/>
        </Chart>
        """) {
            Chart {
                BarMark(x: .value("Day", day(24), unit: .day), y: .value("Orders", 4))
                BarMark(x: .value("Day", day(26), unit: .day), y: .value("Orders", 9))
            }
        }
        try await expect("""
        <Chart>
            <BarMark xStart='.value("From", Date("2026-12-24T08:00", strategy: .iso8601))' xEnd='.value("To", Date("2026-12-24T17:00", strategy: .iso8601))' y='.value("Who", "Ada")'/>
            <BarMark xStart='.value("From", Date("2026-12-24T12:00", strategy: .iso8601))' xEnd='.value("To", Date("2026-12-24T20:00", strategy: .iso8601))' y='.value("Who", "Ben")'/>
        </Chart>
        """) {
            Chart {
                BarMark(xStart: .value("From", day(24, hour: 8)), xEnd: .value("To", day(24, hour: 17)), y: .value("Who", "Ada"))
                BarMark(xStart: .value("From", day(24, hour: 12)), xEnd: .value("To", day(24, hour: 20)), y: .value("Who", "Ben"))
            }
        }
    }

    @Test("Lines and points, with two series, symbols and curves")
    func lines() async throws {
        let values = [(1.0, 2.0), (2, 5), (3, 1), (4, 6)]
        let berlin = values.map {
            """
            <LineMark x='.value("Week", \($0.0))' y='.value("Orders", \($0.1))' series='.value("City", "Berlin")' style="interpolationMethod(.catmullRom).symbol(.square).symbolSize(80)"/>
            """
        }.joined()
        let paris = values.map {
            """
            <LineMark x='.value("Week", \($0.0))' y='.value("Orders", \($0.1 + 2))' series='.value("City", "Paris")' style="foregroundStyle(.green).lineStyle(StrokeStyle(lineWidth: 4, dash: [6, 3])).interpolationMethod(.stepEnd)"/>
            """
        }.joined()
        try await expect("<Chart>\(berlin)\(paris)</Chart>") {
            Chart {
                ForEach(values, id: \.0) { value in
                    LineMark(x: .value("Week", value.0), y: .value("Orders", value.1), series: .value("City", "Berlin"))
                        .interpolationMethod(.catmullRom).symbol(.square).symbolSize(80)
                }
                ForEach(values, id: \.0) { value in
                    LineMark(x: .value("Week", value.0), y: .value("Orders", value.1 + 2), series: .value("City", "Paris"))
                        .foregroundStyle(.green).lineStyle(StrokeStyle(lineWidth: 4, dash: [6, 3])).interpolationMethod(.stepEnd)
                }
            }
        }
        try await expect("""
        <Chart>
            <PointMark x='.value("Weight", 2)' y='.value("Height", 30)' style='symbol(by: .value("Kind", "Cat")).symbolSize(by: .value("Age", 3))'/>
            <PointMark x='.value("Weight", 5)' y='.value("Height", 60)' style='symbol(by: .value("Kind", "Dog")).symbolSize(by: .value("Age", 9))'/>
            <PointMark x='.value("Weight", 3)' y="20" style="symbol(.circle.strokeBorder(lineWidth: 2)).symbolSize(CGSize(width: 20, height: 20))"/>
            <PointMark x="40" y='.value("Height", 45)' style="symbol(symbol: :star)"><Image template="star" systemName="star"/></PointMark>
        </Chart>
        """) {
            Chart {
                PointMark(x: .value("Weight", 2), y: .value("Height", 30)).symbol(by: .value("Kind", "Cat")).symbolSize(by: .value("Age", 3))
                PointMark(x: .value("Weight", 5), y: .value("Height", 60)).symbol(by: .value("Kind", "Dog")).symbolSize(by: .value("Age", 9))
                PointMark(x: .value("Weight", 3), y: 20)
                    .symbol(.circle.strokeBorder(lineWidth: 2)).symbolSize(CGSize(width: 20, height: 20))
                PointMark(x: 40, y: .value("Height", 45)).symbol { Image(systemName: "star") }
            }
        }
    }

    @Test("Whole numbers have whole values on their axis, and a single other number changes that")
    func numbers() async throws {
        func page(_ values: String...) -> String {
            "<Chart>" + values.map { "<PointMark x='.value(\"Week\", \($0))' y='.value(\"Orders\", \($0))'/>" }.joined() + "</Chart>"
        }
        try await expect(page("1", "2")) {
            Chart([1, 2], id: \.self) { PointMark(x: .value("Week", $0), y: .value("Orders", $0)) }
        }
        try await expect(page("1.0", "2")) {
            Chart([1.0, 2.0], id: \.self) { PointMark(x: .value("Week", $0), y: .value("Orders", $0)) }
        }
        // For Swift Charts of version 26, all numbers of an axis are of the type of the first one. So this axis only has whole values there.
        try await expect(page("1", "2.0")) {
            Chart {
                PointMark(x: .value("Week", 1), y: .value("Orders", 1))
                PointMark(x: .value("Week", 2.0), y: .value("Orders", 2.0))
            }
        }
        if #available(iOS 27, macOS 27, tvOS 27, visionOS 27, *) {
            try await expect(page("1", "2.0")) {
                Chart([1.0, 2.0], id: \.self) { PointMark(x: .value("Week", $0), y: .value("Orders", $0)) }
            }
        }
    }

    @Test("Areas, rules and rectangles")
    func areas() async throws {
        try await expect("""
        <Chart>
            <AreaMark x='.value("Week", 1)' yStart='.value("Low", 1)' yEnd='.value("High", 4)' style="opacity(0.4)"/>
            <AreaMark x='.value("Week", 2)' yStart='.value("Low", 2)' yEnd='.value("High", 7)' style="opacity(0.4)"/>
            <AreaMark x='.value("Week", 3)' yStart='.value("Low", 1)' yEnd='.value("High", 5)' style="opacity(0.4)"/>
            <RuleMark y='.value("Goal", 6)' style="foregroundStyle(.red).annotation(position: .top, alignment: .leading, content: :goal)">
                <Text template="goal">Goal</Text>
            </RuleMark>
            <RuleMark x='.value("Now", 2.5)' yStart='.value("Low", 1)' yEnd='.value("High", 3)' style="lineStyle(StrokeStyle(lineWidth: 3))"/>
            <RectangleMark xStart='.value("From", 1)' xEnd='.value("To", 1.5)' yStart='.value("Low", 5)' yEnd='.value("High", 7)' style="cornerRadius(6).zIndex(-1)"/>
        </Chart>
        """) {
            Chart {
                ForEach([(1, 1, 4), (2, 2, 7), (3, 1, 5)], id: \.0) { week, low, high in
                    AreaMark(x: .value("Week", week), yStart: .value("Low", low), yEnd: .value("High", high)).opacity(0.4)
                }
                RuleMark(y: .value("Goal", 6)).foregroundStyle(.red).annotation(position: .top, alignment: .leading) { Text("Goal") }
                RuleMark(x: .value("Now", 2.5), yStart: .value("Low", 1), yEnd: .value("High", 3)).lineStyle(StrokeStyle(lineWidth: 3))
                RectangleMark(xStart: .value("From", 1), xEnd: .value("To", 1.5), yStart: .value("Low", 5), yEnd: .value("High", 7))
                    .cornerRadius(6).zIndex(-1)
            }
        }
        try await expect("""
        <Chart>
            <AreaMark x='.value("Week", 1)' y='.value("Orders", 3)' stacking="center" series='.value("City", "Berlin")'/>
            <AreaMark x='.value("Week", 2)' y='.value("Orders", 6)' stacking="center" series='.value("City", "Berlin")'/>
            <RectangleMark x='.value("Week", 1.5)' y='.value("Orders", 1)' width="30" height="10" style="foregroundStyle(.orange).blur(radius: 1)"/>
        </Chart>
        """) {
            Chart {
                AreaMark(x: .value("Week", 1), y: .value("Orders", 3), series: .value("City", "Berlin"), stacking: .center)
                AreaMark(x: .value("Week", 2), y: .value("Orders", 6), series: .value("City", "Berlin"), stacking: .center)
                RectangleMark(x: .value("Week", 1.5), y: .value("Orders", 1), width: 30, height: 10).foregroundStyle(.orange).blur(radius: 1)
            }
        }
    }

    @Test("A pie, with a legend and its own colors")
    func sectors() async throws {
        try await expect("""
        <Chart style='chartForegroundStyleScale(domain: ["Cats", "Dogs"], range: [.orange, .teal]).chartLegend(position: .trailing, alignment: .center)'>
            <SectorMark angle='.value("Share", 3)' innerRadius=".ratio(0.5)" angularInset="2" style='foregroundStyle(by: .value("Kind", "Cats")).cornerRadius(4)'/>
            <SectorMark angle='.value("Share", 5)' innerRadius=".ratio(0.5)" angularInset="2" style='foregroundStyle(by: .value("Kind", "Dogs")).cornerRadius(4)'/>
        </Chart>
        """) {
            Chart {
                SectorMark(angle: .value("Share", 3), innerRadius: .ratio(0.5), angularInset: 2)
                    .foregroundStyle(by: .value("Kind", "Cats")).cornerRadius(4)
                SectorMark(angle: .value("Share", 5), innerRadius: .ratio(0.5), angularInset: 2)
                    .foregroundStyle(by: .value("Kind", "Dogs")).cornerRadius(4)
            }
            .chartForegroundStyleScale(domain: ["Cats", "Dogs"], range: [Color.orange, .teal])
            .chartLegend(position: .trailing, alignment: .center)
        }
    }

    @Test("Marks together: one style for all, a mask, and other words for VoiceOver")
    func plots() async throws {
        try await expect("""
        <Chart>
            <Plot style='foregroundStyle(.purple).offset(x: 10).accessibilityLabel("Both").accessibilityValue("much")'>
                <BarMark x='.value("Day", "Monday")' y='.value("Orders", 4)'/>
                <BarMark x='.value("Day", "Tuesday")' y='.value("Orders", 6)' style="shadow(radius: 3, y: 2)"/>
            </Plot>
            <BarMark x='.value("Day", "Wednesday")' y='.value("Orders", 9)' style="clipShape(Capsule()).mask(content: :half)">
                <RectangleMark template="half" xStart="0" xEnd="400" yStart='.value("Low", 0)' yEnd='.value("High", 5)'/>
            </BarMark>
            <BarMark x='.value("Day", "Thursday")' y='.value("Orders", 5)' style="accessibilityHidden(true)"/>
        </Chart>
        """) {
            Chart {
                Plot {
                    BarMark(x: .value("Day", "Monday"), y: .value("Orders", 4))
                    BarMark(x: .value("Day", "Tuesday"), y: .value("Orders", 6)).shadow(radius: 3, y: 2)
                }
                .foregroundStyle(.purple).offset(x: 10).accessibilityLabel("Both").accessibilityValue("much")
                BarMark(x: .value("Day", "Wednesday"), y: .value("Orders", 9)).clipShape(Capsule()).mask {
                    RectangleMark(xStart: 0, xEnd: 400, yStart: .value("Low", 0), yEnd: .value("High", 5))
                }
                BarMark(x: .value("Day", "Thursday"), y: .value("Orders", 5)).accessibilityHidden(true)
            }
        }
    }

    // MARK: - Axes and Scales

    private static let twoBars = """
    <BarMark x='.value("Day", "Monday")' y='.value("Sales", 1200)'/><BarMark x='.value("Day", "Tuesday")' y='.value("Sales", 3400)'/>
    """

    @ChartContentBuilder
    private func twoBars() -> some ChartContent {
        BarMark(x: .value("Day", "Monday"), y: .value("Sales", 1200))
        BarMark(x: .value("Day", "Tuesday"), y: .value("Sales", 3400))
    }

    @Test("An axis is written in the page: its values, lines, ticks and labels")
    func axes() async throws {
        try await expect("""
        <Chart style="chartXAxis(.hidden).chartYAxis(content: :sales).chartYAxisLabel('Sales', position: .leading)">
            \(Self.twoBars)
            <AxisMarks template="sales" position="leading" values="[0, 1500, 3000]">
                <AxisGridLine stroke="StrokeStyle(lineWidth: 1, dash: [2, 4])" style="foregroundStyle(.red)"/>
                <AxisTick length="8"/>
                <AxisValueLabel format=".currency(code: 'EUR').precision(.fractionLength(0))" style="font(.caption2)"/>
            </AxisMarks>
            <AxisMarks template="sales" position="trailing" values="[2000]"><AxisValueLabel><Text>Half</Text></AxisValueLabel></AxisMarks>
        </Chart>
        """) {
            Chart { twoBars() }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 1500, 3000]) {
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(.red)
                        AxisTick(length: 8)
                        AxisValueLabel(format: FloatingPointFormatStyle<Double>.Currency(code: "EUR").precision(.fractionLength(0))).font(.caption2)
                    }
                    AxisMarks(position: .trailing, values: [2000]) { AxisValueLabel { Text("Half") } }
                }
                .chartYAxisLabel("Sales", position: .leading)
        }
        try await expect("""
        <Chart style="chartXAxis(content: :days).chartYAxis(content: :sales).chartXAxisLabel(alignment: .center, content: :title)">
            <LineMark x='.value("Day", "2026-12-01", unit: .day)' y='.value("Sales", 1200)'/>
            <LineMark x='.value("Day", "2026-12-21", unit: .day)' y='.value("Sales", 3400)'/>
            <AxisMarks template="days" values=".stride(by: .day, count: 5)" format=".dateTime.day().month(.narrow)"/>
            <AxisMarks template="sales" values=".automatic(desiredCount: 3)" format=".number.notation(.compactName)" stroke="StrokeStyle(lineWidth: 2)"/>
            <Text template="title" style="bold()">December</Text>
        </Chart>
        """) {
            Chart {
                LineMark(x: .value("Day", day(1), unit: .day), y: .value("Sales", 1200))
                LineMark(x: .value("Day", day(21), unit: .day), y: .value("Sales", 3400))
            }
            .chartXAxis { AxisMarks(format: .dateTime.day().month(.narrow), values: .stride(by: .day, count: 5)) }
            .chartYAxis {
                AxisMarks(
                    format: FloatingPointFormatStyle<Double>().notation(.compactName), values: .automatic(desiredCount: 3),
                    stroke: StrokeStyle(lineWidth: 2)
                )
            }
            .chartXAxisLabel(alignment: .center) { Text("December").bold() }
        }
    }

    /// Swift Charts of version 26 first builds these views without anything from around the chart, to find out how large they are. It shows nothing for
    /// one that is empty then, and never gives more to the labels of an axis.
    private static let viewsInChart = """
    <Chart style="chartXAxis(content: :weeks).chartYAxis(.hidden).chartXAxisLabel(alignment: .center, content: :below).chartYAxisLabel(content: :above).chartLegend(content: :kinds)">
        <RuleMark y='.value("Goal", 3)' style="annotation(position: .top, alignment: .leading, content: :goal)">
            <HStack template="goal"><Image systemName="flag.fill"/><Text style="font(.title3).foregroundStyle(.red)">Goal</Text></HStack>
        </RuleMark>
        <PointMark x='.value("Week", 1)' y='.value("Sales", 1)' style="symbol(symbol: :star)">
            <Image template="star" systemName="star.fill" style="font(.title).foregroundStyle(.orange)"/>
        </PointMark>
        <PointMark x='.value("Week", 3)' y='.value("Sales", 2)' style='foregroundStyle(by: .value("Kind", "Sales"))'/>
        <AxisMarks template="weeks" values="[0, 2]">
            <AxisValueLabel><HStack><Image systemName="calendar"/><Text style="bold().foregroundStyle(.blue)">Week</Text></HStack></AxisValueLabel>
        </AxisMarks>
        <HStack template="below"><Image systemName="star"/><Text style="font(.headline)">Below</Text></HStack>
        <Text template="above" style="font(.headline).foregroundStyle(.green)">Above</Text>
        <Text template="kinds" style="font(.headline)">Kinds</Text>
    </Chart>
    """

    private func viewsInChart(_ text: @escaping (String) -> String = { $0 }) -> some View {
        Chart {
            RuleMark(y: .value("Goal", 3)).annotation(position: .top, alignment: .leading) {
                HStack { Image(systemName: "flag.fill"); Text(text("Goal")).font(.title3).foregroundStyle(.red) }
            }
            PointMark(x: .value("Week", 1), y: .value("Sales", 1))
                .symbol { Image(systemName: "star.fill").font(.title).foregroundStyle(.orange) }
            PointMark(x: .value("Week", 3), y: .value("Sales", 2)).foregroundStyle(by: .value("Kind", "Sales"))
        }
        .chartXAxis {
            AxisMarks(values: [0, 2]) {
                AxisValueLabel { HStack { Image(systemName: "calendar"); Text(text("Week")).bold().foregroundStyle(.blue) } }
            }
        }
        .chartYAxis(.hidden)
        .chartXAxisLabel(alignment: .center) { HStack { Image(systemName: "star"); Text(text("Below")).font(.headline) } }
        .chartYAxisLabel { Text(text("Above")).font(.headline).foregroundStyle(.green) }
        .chartLegend { Text(text("Kinds")).font(.headline) }
    }

    @Test("What a page writes into a chart has its style, and all the room that it needs")
    func views() async throws {
        try await expect(Self.viewsInChart) { viewsInChart() }
    }

    @Test("A text in a chart that a script makes longer gets more room", arguments: ["Goal", "Week", "Below", "Above", "Kinds"])
    func longerTexts(text: String) async throws {
        let (host, engine, session) = try await open(Self.viewsInChart)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared })
        let first = try #require(await settledDrawing { window.draw() })
        let node = try #require(firstNode(in: session.store.root) { $0.textContent == text && $0.children.isEmpty })
        let longer = "\(text) and more"
        host.emitOps(tabID: session.id, ops: [.setText(nodeID: node.id, text: longer)])
        let stock = HostedWindow(viewsInChart { $0 == text ? longer : $0 }, size: Self.size)
        let expected = try #require(await settledDrawing { stock.hasAppeared ? stock.draw() : nil })
        stock.close()
        #expect(expected != first)
        let actual = try #require(await settledDrawing(expected: expected) { window.draw() })
        expectMatch(actual, expected, text)
        window.close()
        await engine.shutdown()
    }

    @Test("Scales say which values an axis covers, and which colors, lines and symbols the values get")
    func scales() async throws {
        try await expect("""
        <Chart style="chartYScale(domain: 0...5000, range: .plotDimension(padding: 10)).chartXScale(domain: ['Tuesday', 'Monday', 'Friday'])">\(Self.twoBars)</Chart>
        """) {
            Chart { twoBars() }
                .chartYScale(domain: 0...5000, range: .plotDimension(padding: 10)).chartXScale(domain: ["Tuesday", "Monday", "Friday"])
        }
        try await expect("""
        <Chart style="chartYScale(domain: 1...10000, type: .log)">
            <PointMark x='.value("Day", "Monday")' y='.value("Sales", 12)'/><PointMark x='.value("Day", "Tuesday")' y='.value("Sales", 3400)'/>
        </Chart>
        """) {
            Chart {
                PointMark(x: .value("Day", "Monday"), y: .value("Sales", 12))
                PointMark(x: .value("Day", "Tuesday"), y: .value("Sales", 3400))
            }
            .chartYScale(domain: 1...10_000, type: .log)
        }
        try await expect("""
        <Chart style="chartYScale(domain: .automatic(includesZero: false, reversed: true)).chartForegroundStyleScale(range: Gradient(colors: [.yellow, .red])).chartSymbolScale(domain: ['a', 'b'], range: [.cross, .diamond]).chartSymbolSizeScale(range: [40, 400]).chartLegend(.hidden)">
            <PointMark x='.value("Week", 1)' y='.value("Sales", 1200)' style='foregroundStyle(by: .value("Heat", 1)).symbol(by: .value("Kind", "a")).symbolSize(by: .value("Size", 1))'/>
            <PointMark x='.value("Week", 2)' y='.value("Sales", 3400)' style='foregroundStyle(by: .value("Heat", 9)).symbol(by: .value("Kind", "b")).symbolSize(by: .value("Size", 5))'/>
        </Chart>
        """) {
            Chart {
                PointMark(x: .value("Week", 1), y: .value("Sales", 1200))
                    .foregroundStyle(by: .value("Heat", 1)).symbol(by: .value("Kind", "a")).symbolSize(by: .value("Size", 1))
                PointMark(x: .value("Week", 2), y: .value("Sales", 3400))
                    .foregroundStyle(by: .value("Heat", 9)).symbol(by: .value("Kind", "b")).symbolSize(by: .value("Size", 5))
            }
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .chartForegroundStyleScale(range: Gradient(colors: [.yellow, .red]))
            .chartSymbolScale(domain: ["a", "b"], range: [BasicChartSymbolShape.cross, .diamond])
            .chartSymbolSizeScale(range: [40, 400])
            .chartLegend(.hidden)
        }
        try await expect("""
        <Chart style="chartLineStyleScale(domain: ['old', 'new'], range: [StrokeStyle(lineWidth: 1), StrokeStyle(lineWidth: 5)])">
            <LineMark x='.value("Week", 1)' y='.value("Sales", 1)' style='lineStyle(by: .value("Kind", "old"))'/>
            <LineMark x='.value("Week", 2)' y='.value("Sales", 3)' style='lineStyle(by: .value("Kind", "old"))'/>
            <LineMark x='.value("Week", 1)' y='.value("Sales", 4)' style='lineStyle(by: .value("Kind", "new"))'/>
            <LineMark x='.value("Week", 2)' y='.value("Sales", 5)' style='lineStyle(by: .value("Kind", "new"))'/>
        </Chart>
        """) {
            Chart {
                LineMark(x: .value("Week", 1), y: .value("Sales", 1)).lineStyle(by: .value("Kind", "old"))
                LineMark(x: .value("Week", 2), y: .value("Sales", 3)).lineStyle(by: .value("Kind", "old"))
                LineMark(x: .value("Week", 1), y: .value("Sales", 4)).lineStyle(by: .value("Kind", "new"))
                LineMark(x: .value("Week", 2), y: .value("Sales", 5)).lineStyle(by: .value("Kind", "new"))
            }
            .chartLineStyleScale(domain: ["old", "new"], range: [StrokeStyle(lineWidth: 1), StrokeStyle(lineWidth: 5)])
        }
    }

    @Test("What stands around several charts counts for all of them, and what is nearer to a chart counts more")
    func surroundings() async throws {
        try await expect("""
        <VStack style="chartXAxis(.hidden).chartYScale(domain: 0...9000)">
            <Chart>\(Self.twoBars)</Chart>
            <Chart style="chartXAxis(.visible).chartYScale(domain: 0...4000).chartYScale(domain: 0...20000)">\(Self.twoBars)</Chart>
        </VStack>
        """) {
            VStack {
                Chart { twoBars() }
                Chart { twoBars() }.chartXAxis(.visible).chartYScale(domain: 0...4000).chartYScale(domain: 0...20_000)
            }
            .chartXAxis(.hidden).chartYScale(domain: 0...9000)
        }
        try await expect("""
        <Chart style="chartYScale(type: .log).chartYScale(domain: 1...100000)">
            <PointMark x='.value("Day", "Monday")' y='.value("Sales", 12)'/><PointMark x='.value("Day", "Tuesday")' y='.value("Sales", 3400)'/>
        </Chart>
        """) {
            Chart {
                PointMark(x: .value("Day", "Monday"), y: .value("Sales", 12))
                PointMark(x: .value("Day", "Tuesday"), y: .value("Sales", 3400))
            }
            .chartYScale(type: .log).chartYScale(domain: 1...100_000)
        }
    }

    @Test("Views behind and in front of the chart, and a legend of the page")
    func layers() async throws {
        try await expect("""
        <Chart style="chartBackground(content: :back).chartOverlay(alignment: .topTrailing, content: :front).chartLegend(position: .top, spacing: 12, content: :legend)">
            \(Self.twoBars)
            <Rectangle template="back" style="fill(.yellow)"/>
            <Text template="front">New</Text>
            <Text template="legend">Both days</Text>
        </Chart>
        """) {
            Chart { twoBars() }
                .chartBackground { _ in Rectangle().fill(.yellow) }
                .chartOverlay(alignment: .topTrailing) { _ in Text("New") }
                .chartLegend(position: .top, spacing: 12) { Text("Both days") }
        }
    }

    @Test("A chart that scrolls begins where the page wants")
    func scrolling() async throws {
        let bars = (1...20).map { "<BarMark x='.value(\"Week\", \($0))' y='.value(\"Sales\", \($0 % 7))'/>" }.joined()
        try await expect("""
        <Chart style="chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 5).chartScrollPosition(initialX: 8).chartScrollTargetBehavior(.valueAligned(unit: 1, majorAlignment: .page))">\(bars)</Chart>
        """) {
            Chart(1...20, id: \.self) { BarMark(x: .value("Week", $0), y: .value("Sales", $0 % 7)) }
                .chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 5).chartScrollPosition(initialX: 8)
                .chartScrollTargetBehavior(.valueAligned(unit: 1, majorAlignment: .page))
        }
    }

    @Test("The page says where a chart that scrolls stands, and hears where the user has scrolled to")
    func scrollPositions() async throws {
        let bars = (1...20).map { "<BarMark x='.value(\"Week\", \($0))' y='.value(\"Sales\", \($0 % 7))'/>" }.joined()
        let told = Mutex<[String]>([])
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <Chart id="chart" week="8" style="chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 5).chartScrollPosition(x: attr(week))">\(bars)</Chart>
        """)
        host.onInput { _, _, event in
            if case .customEvent(_, "change", let detail?, _) = event { told.withLock { $0.append(detail) } }
        }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared && session.hasRenderedBody })
        func expect(week: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            let stock = HostedWindow(
                Chart(1...20, id: \.self) { BarMark(x: .value("Week", $0), y: .value("Sales", $0 % 7)) }
                    .chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 5).chartScrollPosition(x: .constant(week)),
                size: Self.size
            )
            let expected = try #require(await settledDrawing { stock.hasAppeared ? stock.draw() : nil }, sourceLocation: sourceLocation)
            stock.close()
            let actual = try #require(await settledDrawing(expected: expected) { window.draw() }, sourceLocation: sourceLocation)
            #expect(actual.looksLike(expected), "The drawings differ by \(actual.difference(from: expected))", sourceLocation: sourceLocation)
        }
        try await expect(week: 8)
        let chart = try #require(firstMark("Chart", in: session.store.root))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: chart.id, name: "week", value: "3")])
        try await expect(week: 3)
        // The page has asked for this itself.
        #expect(told.withLock(\.self).isEmpty, "\(told.withLock(\.self))")
        #if os(macOS)
        // As two fingers on a trackpad do it. In a plain chart, the same moves change the position, too.
        let stock = Record()
        let plain = HostedWindow(StockScrolling(record: stock), size: Self.size)
        #expect(await waitUntil { plain.hasAppeared })
        _ = await settledDrawing { plain.draw() }
        try await scrollSideways(in: plain)
        #expect(await waitUntil { !stock.values.isEmpty }, "The plain chart does not move either")
        plain.close()
        try await scrollSideways(in: window)
        #expect(await waitUntil { !told.withLock(\.self).isEmpty })
        // It is where the plain chart is, and hears of the places on the way only now and then.
        let last = stock.values.last ?? ""
        #expect(await waitUntil { told.withLock(\.last) == #"{"attribute":"week","value":\#(last)}"# }, "\(told.withLock(\.self)), not \(last)")
        #endif
        window.close()
        await engine.shutdown()
    }

    #if os(macOS)
    private struct StockScrolling: View {
        let record: Record
        @State private var week = 3

        var body: some View {
            Chart(1...20, id: \.self) { BarMark(x: .value("Week", $0), y: .value("Sales", $0 % 7)) }
                .chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 5)
                .chartScrollPosition(x: Binding { week } set: { week = $0; record.values.append("\($0)") })
        }
    }

    private func scrollSideways(in window: HostedWindow<some View>, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        func scrollViews(in view: NSView) -> [NSScrollView] { [view as? NSScrollView].compactMap(\.self) + view.subviews.flatMap(scrollViews) }
        let all = scrollViews(in: window.hosting)
        let scrollView = try #require(
            all.first { ($0.documentView?.frame.width ?? 0) > Self.size.width }, "\(all.map { $0.documentView?.frame ?? .zero })",
            sourceLocation: sourceLocation
        )
        for phase in [1, 2, 2, 2, 4] {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: phase == 4 ? 0 : -60, wheel3: 0)
            event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
            if let event = event.flatMap(NSEvent.init(cgEvent:)) { scrollView.scrollWheel(with: event) }
            // A chart only hears of a move when the run loop turns before the next one.
            _ = await waitUntilStill { scrollView.contentView.bounds.minX }
        }
    }
    #endif

    // MARK: - Mistakes

    @Test("The author of the page reads what is wrong, and only this mark or modifier is missing", arguments: [
        (#"<BarMark y='.value("Orders", 12)' x="Monday"/>"#, "could not parse '.Monday' as ChartValue"),
        (#"<BarMark x='.value("Day")' y='.value("Orders", 12)'/>"#, "value: missing required argument '2'"),
        (#"<BarMark x="10"/>"#, "could not parse '10' as ChartValue"),
        (#"<BarMark/>"#, "BarMark needs an 'x' or a 'y' with a .value(…)."),
        (#"<BarMark x='.value("Day", 1)' yStart='.value("Low", 1)' yEnd="10"/>"#, "both have to be a .value(…), or both a number of points"),
        (#"<BarMark x='.value("Day", 1)' yStart='.value("Low", 1)' yEnd='.value("High", "2")'/>"#, "have to be values of the same type"),
        (#"<LineMark x='.value("Day", "2026-13-01", unit: .day)' y='.value("Orders", 1)'/>"#, "could not parse '\"2026-13-01\"' as PageDate"),
        (#"<LineMark x='.value("Day", 1)'/>"#, "LineMark: missing required argument 'y'"),
        (#"<PointMark x='.value("Day", 1)' y='.value("Orders", 2)' style="symbol(.heart)"/>"#, "could not parse '.heart' as SymbolShape"),
        (#"<Text>Hello</Text>"#, "<Text> cannot stand in <Chart>."),
        (#"<AxisMarks/>"#, "<AxisMarks> cannot stand in <Chart>."),
    ])
    func mistakes(mark: String, message: String) async throws {
        let good = #"<BarMark x='.value("Day", 1)' y='.value("Orders", 3)'/>"#
        let events = try await events(of: "<Chart>\(good)\(mark)</Chart>")
        #expect(events.count == 1 && events.first?.message.contains(message) == true, "\(events.map(\.message))")
    }

    @Test("A modifier with a mistake is left out, and the author reads why", arguments: [
        ("chartYScale(domain: 0...10, type: .log)", "Say a domain that begins above 0"),
        ("chartYScale(domain: 10...0)", "could not parse '10...0' as ScaleValues"),
        ("chartXAxis(content: :none)", "template=\"none\""),
        ("chartXAxis(.nowhere)", "could not parse '.nowhere' as Visibility"),
        ("chartXSelection(value: 5)", "expected an attribute, such as attr(day)"),
    ])
    func wrongModifiers(style: String, message: String) async throws {
        let events = try await events(of: "<Chart style='\(style)'>\(Self.twoBars)</Chart>")
        #expect(events.contains { $0.message.contains(message) }, "\(events.map(\.message))")
    }

    /// macOS 26 ends the app over each of these, and 27.3 over none. So these tests ask for the message, which has to come on every system.
    @Test("What only version 26 does not survive is refused everywhere", arguments: [
        ("chartXScale(type: .linear)", "", "Texts can only have the type .category"),
        ("chartXScale(type: .log)", "", "Texts can only have the type .category"),
        ("chartXScale(type: .power(exponent: 2))", "", "Texts can only have the type .category"),
        ("chartXScale(type: .category)", "<BarMark x='.value(\"Day\", 5)' y='.value(\"Sales\", 1)'/>", "Only texts can have the type .category"),
        ("chartForegroundStyleScale(domain: [\"a\", \"a\"], range: [.red, .blue])", "", "is in the domain twice"),
        ("chartSymbolScale(range: [])", "", "The range has no symbol"),
        ("chartSymbolScale(domain: [\"a\"], range: [])", "", "The range has no symbol"),
        ("chartLineStyleScale(range: [])", "", "The range has no line style"),
        ("chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 5e-324)", "", "times as long as what one can see of it"),
    ])
    func version26(style: String, mark: String, message: String) async throws {
        let events = try await events(of: "<Chart style='\(style)'>\(Self.twoBars)\(mark)</Chart>")
        #expect(events.contains { $0.message.localizedCaseInsensitiveContains(message) }, "\(events.map(\.message))")
    }

    private func events(of page: String) async throws -> [FyreDiagnosticEvent] {
        var events: [FyreDiagnosticEvent] = []
        let observer = FyreDiagnostics.addObserver { if $0.severity != .info { events.append($0) } }
        defer { FyreDiagnostics.removeObserver(observer) }
        let (_, engine, session) = try await open(page)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { !events.isEmpty })
        _ = await waitUntilStill { events.count }
        window.close()
        await engine.shutdown()
        return events
    }

    /// Values that Swift Charts does not survive. Those that never end, such as an axis with a billion values, are small here: if nobody refused them, the
    /// test would be slow, and not fill the memory of the computer.
    private nonisolated static let hostilePages = [
        "<Chart/>", "<Chart style='chartXAxis(content: :none).chartScrollableAxes(.horizontal)'/>",
        "<Chart style='chartYScale(domain: 5...5)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartYScale(domain: []).chartXScale(domain: [\"a\"])'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartYScale(domain: [\"a\", \"a\"])'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", \"a\")'/></Chart>",
        "<Chart><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 5)'/><BarMark x='.value(\"a\", \"text\")' y='.value(\"b\", \"text\")'/></Chart>",
        "<Chart><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 1e300)'/><BarMark x='.value(\"a\", -1e300)' y='.value(\"b\", -1e300)'/></Chart>",
        "<Chart><LineMark x='.value(\"a\", 1)' y='.value(\"b\", 0)'/><LineMark x='.value(\"a\", 2)' y='.value(\"b\", -3)'/></Chart>",
        "<Chart style='chartYScale(type: .log)'><LineMark x='.value(\"a\", 1)' y='.value(\"b\", 0)'/><LineMark x='.value(\"a\", 2)' y='.value(\"b\", -3)'/></Chart>",
        "<Chart style='chartYScale(type: .date)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/></Chart>",
        "<Chart style='chartYScale(type: .category)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/></Chart>",
        "<Chart style='chartXScale(type: .linear)'><BarMark x='.value(\"a\", \"one\")' y='.value(\"b\", 2)'/></Chart>",
        "<Chart style='chartYScale(type: .power(exponent: 0))'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/></Chart>",
        "<Chart style='chartXScale(range: []).chartForegroundStyleScale(range: [])'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)' style='foregroundStyle(by: .value(\"c\", \"d\"))'/></Chart>",
        "<Chart style='chartSymbolScale(domain: [\"a\", \"b\"], range: [.circle])'><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 2)' style='symbol(by: .value(\"c\", \"b\"))'/></Chart>",
        "<Chart style='chartScrollableAxes([.horizontal, .vertical]).chartXVisibleDomain(length: 0).chartYVisibleDomain(length: -5)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/></Chart>",
        "<Chart style='chartScrollableAxes(.horizontal).chartScrollPosition(initialX: \"text\")'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/></Chart>",
        "<Chart><SectorMark angle='.value(\"a\", 0)'/><SectorMark angle='.value(\"a\", -4)' innerRadius='900' outerRadius='-3'/></Chart>",
        "<Chart style='chartYAxis(content: :y)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 1000000)'/><AxisMarks template='y' values='.stride(by: 0)'/></Chart>",
        "<Chart style='chartYAxis(content: :y)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 1000000)'/><AxisMarks template='y' values='.stride(by: -5)'/></Chart>",
        "<Chart style='chartYAxis(content: :y)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 3000)'/><AxisMarks template='y' values='.stride(by: 1)'/></Chart>",
        "<Chart style='chartYAxis(content: :y)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 10)'/><AxisMarks template='y' values='.automatic(desiredCount: 0)'/><AxisMarks template='y' values='.automatic(desiredCount: -3)'/></Chart>",
        "<Chart style='chartYAxis(content: :y)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 10)'/><AxisMarks template='y' values='[\"text\"]'/><AxisMarks template='y' format='.dateTime'/></Chart>",
        "<Chart><LineMark x='.value(\"a\", 1)' y='.value(\"b\", 10)' style='lineStyle(StrokeStyle(lineWidth: -4, dash: [0, 0]))'/><LineMark x='.value(\"a\", 2)' y='.value(\"b\", 1)'/></Chart>",
        "<Chart style='chartXScale(type: .date)'><PointMark x='.value(\"a\", \"2026-12-01\", unit: .day)' y='.value(\"b\", 1)'/><PointMark x='.value(\"a\", \"2026-12-20\", unit: .day)' y='.value(\"b\", 1)'/></Chart>",
        "<Chart style='chartXScale(type: .category)'><PointMark x='.value(\"a\", \"2026-12-01\", unit: .day)' y='.value(\"b\", 1)'/><PointMark x='.value(\"a\", \"2026-12-20\", unit: .day)' y='.value(\"b\", 1)'/></Chart>",
        "<Chart style='chartYScale(type: .log)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartYScale(type: .power(exponent: -1))'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartYScale(type: .symmetricLog(slopeAtZero: 0))'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartYScale(type: .squareRoot)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", -3)'/></Chart>",
        "<Chart style='chartYScale(domain: -5...5, type: .squareRoot)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartYScale(domain: [0, 5, 10])'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartXScale(range: [5])'><BarMark x='.value(\"a\", \"one\")' y='.value(\"b\", 3)'/></Chart>",
        "<Chart style='chartForegroundStyleScale(range: [])'><PointMark x='.value(\"a\", 0)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 1))'/><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 5))'/></Chart>",
        "<Chart style='chartForegroundStyleScale(type: .log)'><PointMark x='.value(\"a\", 0)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 0))'/><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 5))'/></Chart>",
        "<Chart style='chartForegroundStyleScale(type: .category)'><PointMark x='.value(\"a\", 0)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 1))'/><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 5))'/></Chart>",
        "<Chart style='chartForegroundStyleScale(domain: [0, 5, 10], range: [.red, .yellow, .green])'><PointMark x='.value(\"a\", 0)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 1))'/><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1)' style='foregroundStyle(by: .value(\"c\", 5))'/></Chart>",
        "<Chart style='chartSymbolSizeScale(range: [])'><PointMark x='.value(\"a\", 0)' y='.value(\"b\", 1)' style='symbolSize(by: .value(\"c\", 1))'/><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1)' style='symbolSize(by: .value(\"c\", 5))'/></Chart>",
        "<Chart style='chartSymbolSizeScale(type: .date)'><PointMark x='.value(\"a\", 0)' y='.value(\"b\", 1)' style='symbolSize(by: .value(\"c\", 1))'/><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1)' style='symbolSize(by: .value(\"c\", 5))'/></Chart>",
        "<Chart style='chartLegend(.visible)'><SectorMark angle='.value(\"a\", \"text\")'/></Chart>",
        "<Chart style='chartLegend(.visible)'><SectorMark angle='.value(\"a\", \"2026-12-01\", unit: .day)'/></Chart>",
        "<Chart style='chartLegend(.visible)'><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 1e308)'/><PointMark x='.value(\"a\", 2)' y='.value(\"b\", -1e308)'/></Chart>",
        "<Chart style='chartXAxis(content: :x)'><PointMark x='.value(\"a\", \"2026-12-01\", unit: .day)' y='.value(\"b\", 1)'/><PointMark x='.value(\"a\", \"2026-12-20\", unit: .day)' y='.value(\"b\", 1)'/><AxisMarks template='x' values='.stride(by: .quarter)'/></Chart>",
        "<Chart style='chartXAxis(content: :x)'><PointMark x='.value(\"a\", \"2026-12-01\", unit: .day)' y='.value(\"b\", 1)'/><PointMark x='.value(\"a\", \"2026-12-20\", unit: .day)' y='.value(\"b\", 1)'/><AxisMarks template='x' values='.stride(by: .day, count: 0)'/></Chart>",
        "<Chart style='chartXAxis(content: :x)'><PointMark x='.value(\"a\", \"2026-12-01\", unit: .day)' y='.value(\"b\", 1)'/><PointMark x='.value(\"a\", \"2026-12-20\", unit: .day)' y='.value(\"b\", 1)'/><AxisMarks template='x' values='.stride(by: .minute)'/></Chart>",
        "<Chart style='chartXAxis(content: :x)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/><AxisMarks template='x' values='.automatic(desiredCount: 3000)'/></Chart>",
        "<Chart style='chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 0.001)'><BarMark x='.value(\"a\", 1)' y='.value(\"b\", 2)'/><BarMark x='.value(\"a\", 2)' y='.value(\"b\", 5)'/></Chart>",
        "<Chart style='chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 60)'><PointMark x='.value(\"a\", \"2026-12-01\", unit: .day)' y='.value(\"b\", 1)'/><PointMark x='.value(\"a\", \"2026-12-20\", unit: .day)' y='.value(\"b\", 1)'/></Chart>",
        // Swift Charts ends the app if two labels of an axis have the same `id(_:)`. An axis has the one of the page once for each value.
        "<Chart style='chartXAxis(content: :x)'><PointMark x='.value(\"a\", 1)' y='.value(\"b\", 2)' style='annotation(content: :n)'><Text template='n' id='one'>a</Text></PointMark><PointMark x='.value(\"a\", 2)' y='.value(\"b\", 5)' style='annotation(content: :n)'><Text template='n' id='one'>a</Text></PointMark><AxisMarks template='x' values='[1, 2]'><AxisValueLabel><Text id='one'>a</Text></AxisValueLabel></AxisMarks></Chart>",
    ]

    /// Swift Charts ends the app over some of them. A page must not be able to do that.
    @Test("No page can end the app", arguments: hostilePages)
    func survives(page: String) async throws {
        let (_, engine, session) = try await open(page)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared })
        _ = await settledDrawing { window.draw() }
        window.close()
        await engine.shutdown()
    }

    @Test("A value that comes later can also be one that a scale cannot show, and the scale comes back with the next one")
    func laterValues() async throws {
        let style = "chartYScale(type: .log)"
        func mark(_ x: Int, _ y: Int) -> String { "<PointMark x='.value(\"a\", \(x))' y='.value(\"b\", \(y))'/>" }
        let (host, engine, session) = try await open("<Chart style='\(style)'>\(mark(1, 5))\(mark(2, 5000))</Chart>")
        // Without the messages for the author, which would stay in the picture.
        let window = HostedWindow(session.pageAlone, size: Self.size)
        #expect(await waitUntil { window.hasAppeared })
        let first = try #require(await settledDrawing { window.draw() })
        let node = try #require(firstMark("PointMark", in: session.store.root))
        var messages: [String] = []
        let observer = FyreDiagnostics.addObserver { messages.append($0.message) }
        defer { FyreDiagnostics.removeObserver(observer) }
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "y", value: ".value(\"b\", 0)")])
        #expect(await waitUntil { messages.contains { $0.contains("Say a domain that begins above 0") } }, "\(messages)")
        #expect(await settledDrawing { window.draw() } != first)
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "y", value: ".value(\"b\", 5)")])
        #expect(try #require(await settledDrawing(expected: first) { window.draw() }).looksLike(first))
        window.close()
        await engine.shutdown()
    }

    // MARK: - Changes and Choices

    #if os(macOS)
    /// The same moves of the mouse in the chart of a page and in one that is written in Swift.
    @Test("What the user chooses comes to the page as Swift gets it, and the page answers", arguments: [
        "chartXSelection(value: attr(chosen))", "chartYSelection(value: attr(chosen))", "chartAngleSelection(value: attr(chosen))",
    ])
    func choices(style: String) async throws {
        func use(_ window: HostedWindow<some View>, count: () -> Int) async {
            #expect(await waitUntil { window.hasAppeared })
            _ = await settledDrawing { window.draw() }
            for x in [90, 110, 220] {
                window.movePointer(to: CGPoint(x: x, y: 120))
                _ = await waitUntilStill { count() }
            }
            window.drag(from: NSPoint(x: 90, y: 130), along: [NSPoint(x: 150, y: 120), NSPoint(x: 230, y: 90)])
            _ = await waitUntilStill { count() }
            window.movePointer(to: nil)
            _ = await waitUntilStill { count() }
        }
        let isPie = style.hasPrefix("chartAngle")
        let marks = isPie
            ? #"<SectorMark angle='.value("Sales", 1200)'/><SectorMark angle='.value("Sales", 3400)'/>"# : Self.twoBars

        let stock = Record()
        let window = HostedWindow(StockChoice(kind: style, record: stock), size: Self.size)
        await use(window) { stock.values.count }
        window.close()

        let told = Mutex<[String]>([])
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: "<Chart id='chart' style='\(style)'>\(marks)</Chart>")
        host.onInput { host, tab, event in
            guard case .customEvent(let node, "change", let detail?, true) = event,
                  let value = detail.wholeMatch(of: /\{"attribute":"chosen","value":(.*)\}/)?.1 else { return }
            told.withLock { $0.append(String(value)) }
            // The page writes a text without its quotes.
            let text = (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? String(value)
            host.emitOps(tabID: tab, ops: value == "null"
                ? [.removeAttribute(nodeID: node, name: "chosen")] : [.setAttribute(nodeID: node, name: "chosen", value: text)])
        }
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let page = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { session.hasRenderedBody })
        await use(page) { told.withLock(\.count) }
        #expect(!stock.values.isEmpty)
        #expect(told.withLock(\.self) == stock.values)
        page.close()
        await engine.shutdown()
    }

    @MainActor
    private final class Record { var values: [String] = [] }

    private struct StockChoice: View {
        let kind: String
        let record: Record
        @State private var day: String?
        @State private var number: Int?

        var body: some View {
            let chart = Chart {
                if kind.hasPrefix("chartAngle") {
                    SectorMark(angle: .value("Sales", 1200))
                    SectorMark(angle: .value("Sales", 3400))
                } else {
                    BarMark(x: .value("Day", "Monday"), y: .value("Sales", 1200))
                    BarMark(x: .value("Day", "Tuesday"), y: .value("Sales", 3400))
                }
            }
            switch kind.prefix(while: { $0 != ":" }) {
            case "chartXSelection(value": chart.chartXSelection(value: noting($day) { $0 })
            case "chartYSelection(value": chart.chartYSelection(value: noting($number) { $0 })
            default: chart.chartAngleSelection(value: noting($number) { $0 })
            }
        }

        private func noting<Value: Equatable, Sent: Encodable>(_ binding: Binding<Value?>, _ send: @escaping (Value) -> Sent) -> Binding<Value?> {
            Binding { binding.wrappedValue } set: { value in
                guard value != binding.wrappedValue else { return }
                binding.wrappedValue = value
                let json = value.flatMap { try? JSONEncoder().encode(send($0)) }.map { String(decoding: $0, as: UTF8.self) }
                record.values.append(json ?? "null")
            }
        }
    }
    #endif

    @Test("What a script changes moves its bar, and comes to the axis, too")
    func updates() async throws {
        let (host, engine, session) = try await open("<Chart>\(Self.twoBars)</Chart>")
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { window.hasAppeared })
        let first = try #require(await settledDrawing { window.draw() })
        let bar = try #require(firstMark("BarMark", in: session.store.root))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: bar.id, name: "y", value: ".value(\"Sales\", 9000)")])
        let stock = HostedWindow(Chart {
            BarMark(x: .value("Day", "Monday"), y: .value("Sales", 9000))
            BarMark(x: .value("Day", "Tuesday"), y: .value("Sales", 3400))
        }, size: Self.size)
        let expected = try #require(await settledDrawing { stock.draw() })
        stock.close()
        #expect(expected != first)
        let actual = try #require(await settledDrawing(expected: expected) { window.draw() })
        #expect(actual.looksLike(expected))
        window.close()
        await engine.shutdown()
    }

    private func firstMark(_ name: String, in root: FyreNode?) -> FyreNode? {
        firstNode(in: root) { $0.tagName == name }
    }

    private func firstNode(in root: FyreNode?, where matches: @escaping (FyreNode) -> Bool) -> FyreNode? {
        guard let root else { return nil }
        return matches(root) ? root : root.children.lazy.compactMap { firstNode(in: $0, where: matches) }.first
    }

    // MARK: - The Whole Framework

    #if os(macOS)
    /// What Swift Charts has and a page has not.
    private static let leftOut: [String: Set<String>] = [
        "It needs code": ["chartGesture", "chartPlotStyle", "chartXAxisStyle", "chartYAxisStyle"],
        "It takes a whole set of data or a function": [
            "AreaPlot", "BarPlot", "FunctionAreaPlotContent", "FunctionLinePlotContent", "LinePlot", "PointPlot", "RectanglePlot", "RulePlot",
            "SectorPlot",
        ],
        "It belongs to a chart in space": [
            "Chart3D", "chart3DCameraProjection", "chart3DPose", "chart3DRenderingStyle", "chartZAxis", "chartZAxisLabel", "chartZScale",
            "chartZSelection",
        ],
        "Swift Charts makes it itself": [
            "AnyAxisContent", "AnyAxisMark", "AnyChartContent", "BuilderConditional", "BuilderEmpty", "BuilderPair", "BuilderTuple",
            "ChartAxisContent", "ChartModifiedContent", "ChartPlotContent",
        ],
    ]

    /// What `xcrun` says about the SDK for the Mac.
    private nonisolated static func sdk(_ question: String) -> String? {
        let output = Pipe(), process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xcrun")
        process.arguments = ["--sdk", "macosx", question]
        process.standardOutput = output
        process.standardError = Pipe()
        guard (try? process.run()) != nil, let answer = try? output.fileHandleForReading.readToEnd() else { return nil }
        return String(decoding: answer, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    /// Whether this Mac has the names that the client was built with. One with macOS 26 can have an older Xcode, whose Swift Charts has other names
    /// and writes them in another way. Newer ones always have them, so there the test fails if it cannot find them.
    private nonisolated static let hasNames: Bool = {
        if #available(macOS 27, *) { return true }
        return sdk("--show-sdk-version").flatMap { Int($0.prefix { $0 != "." }) } ?? 0 >= 27
    }()

    private nonisolated static func interface() throws -> String {
        let path = try #require(sdk("--show-sdk-path"))
        let module = "System/Library/Frameworks/Charts.framework/Modules/Charts.swiftmodule/arm64e-apple-macos.swiftinterface"
        return try String(contentsOf: URL(filePath: path).appending(path: module), encoding: .utf8)
    }

    /// After a new Xcode, this says what is new in Swift Charts.
    @Test("A page has all names of Swift Charts, or the list says why not", .enabled(if: hasNames, "It needs Xcode 27"))
    func names() throws {
        let parts: Set = ["ChartContent", "AxisContent", "AxisMark", "View"]
        var names: Set<String> = [], type = "", isOld = false
        for line in try Self.interface().split(separator: "\n") {
            if let start = line.firstMatch(of: /^(?:@\S+ )*(?:public )?(?:struct|extension) (?:\w+::)?(\w+)/) { type = String(start.1) }
            if line == "}" { type = "" }
            // A type that is part of a chart, or of an axis.
            let isPart = /(?:struct|extension) (?:Charts::)?(\w+)(?:<.*>)? : (?:Charts|SwiftUICore)::(?:ChartContent|AxisContent|AxisMark|View)\b/
            if let part = line.firstMatch(of: isPart) {
                names.insert(String(part.1))
            }
            if line.contains("@available"), !line.contains("func ") { isOld = line.contains("deprecated") }
            guard let function = line.firstMatch(of: /\bpublic func (\w+)/) else { continue }
            if parts.contains(type), !isOld, !line.contains("deprecated"), !function.1.hasPrefix("_") {
                names.insert(String(function.1))
            }
            isOld = false
        }
        #expect(names.count > 80)
        let ours = registry.registeredElementNames.union(registry.registeredModifierNames), theirs = names.subtracting(ours)
        let known = Self.leftOut.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        #expect(theirs.subtracting(known).sorted() == [], "A page does not have these")
        #expect(known.subtracting(theirs).sorted() == [], "The list is out of date")

        // The other way round: nothing here is a name that Swift Charts does not have.
        let standard = FyreElementRegistry.standard()
        let added = ours.subtracting(standard.registeredElementNames).subtracting(standard.registeredModifierNames)
        #expect(added.subtracting(names).sorted() == [])
    }
    #endif
}
