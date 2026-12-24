#if os(macOS)
import Foundation
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Pointer

    @Test("The client says where the pointer is, but only while the page needs to know")
    @MainActor
    func pointerScenarios() async throws {
        let scenarios = try Fixture(contentsOf: Self.fixtures("events/hover.json")).objects("scenarios")
        #expect(scenarios.count == 6)
        for scenario in scenarios {
            let rows = try await Rows(reporters: scenario.numbers("always_reports"))
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await rows.run(step, place: "\(scenario.string("id")), step \(index + 1)")
            }
            await rows.page.close()
        }
    }
}

/// A page with two rows. The first one is element 4, with 5 and 7 in it, and the second one is 6. On the page after it,
/// the numbers are higher by 10.
@MainActor
private final class Rows {
    let page: PageInWindow
    /// The elements with a modifier that reports the pointer by itself.
    private let reporters: [FyreNodeID]
    private var firstID: FyreNodeID = 0
    private var seenInputs = 0

    init(reporters: [FyreNodeID]) async throws {
        self.reporters = reporters
        page = try await PageInWindow()
    }

    func run(_ step: Fixture, place: Comment) async throws {
        if step.has("pointer_is_over") {
            try await page.window.movePointer(to: point(over: step.numbers("pointer_is_over")))
        } else {
            let event = try step.object("receives")
            switch try event.int("event_kind") {
            case 1:
                if try !event.bool("is_copy_of_the_same_page"), page.session.store.root != nil { firstID += 10 }
                page.receive([.resetDocument(root: root)])
            case 12:
                page.session.receiveHoverRequest(try event.bool("is_wanted"))
            default:
                throw Fixture.Problem.field("event_kind", in: "\(place)")
            }
        }
        await page.settle()

        let inputs = page.host.recordedInputs
        let events = inputs.dropFirst(seenInputs).compactMap { input -> String? in
            // The stack around the rows reports, too.
            guard case .hover(let id, let isHovering) = input.event, id >= firstID + 4 else { return nil }
            return "\(id) \(isHovering)"
        }
        seenInputs = inputs.count
        let expected = try step.objects("expected_hover_events").map { event in
            "\(try event.number("node_id")) \(try event.bool("is_hovering"))"
        }
        #expect(events.sorted() == expected.sorted(), place)
    }

    private var root: FyreSubtreeNode {
        func element(
            _ id: FyreNodeID, _ tagName: String, _ style: [String], _ children: [FyreSubtreeNode] = []
        ) -> FyreSubtreeNode {
            FyreSubtreeNode(
                id: firstID + id,
                kind: .element,
                tagName: tagName,
                resolvedStyleStatements: style + (reporters.contains(id) ? ["onHover()"] : []),
                children: children
            )
        }
        let box = ["frame(width: 50, height: 40)", "background(.yellow)"]
        return element(1, "body", [], [
            element(2, "VStack", [], [
                element(4, "HStack", ["frame(width: 200)"], [element(5, "Text", box), element(7, "Text", box)]),
                element(6, "Text", box),
            ]),
        ])
    }

    /// A point that is over exactly these elements, or `nil` for none.
    private func point(over elements: [FyreNodeID]) async throws -> CGPoint? {
        guard !elements.isEmpty else { return nil }
        await page.session.measure()
        let rows: [FyreNodeID] = [firstID + 4, firstID + 5, firstID + 6, firstID + 7]
        let points = stride(from: 5.0, to: 200, by: 10).flatMap { y in
            stride(from: 5.0, to: 300, by: 10).map { CGPoint(x: $0, y: y) }
        }
        let found = points.first { point in
            rows.filter { id in
                page.session.store.node(for: id)?.lastReportedFrame.map { box in
                    CGRect(x: box.x, y: box.y, width: box.width, height: box.height).contains(point)
                } ?? false
            } == elements.sorted()
        }
        let point: CGPoint = try #require(found)
        return point
    }
}
#endif
