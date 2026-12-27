import Foundation
import FyreSwiftUI
import SwiftUI

/// The library of the article "Write an Add-on Library". `DocumentationTests` compares both. This target only sees what is public.
extension FyreElementRegistry {
    /// Lets the pages of your app show roadmaps.
    public func registerRoadmaps() {
        registerView("Roadmap") { node in Roadmap(node: node) }
        registerContent("Milestone") { node, page in try Milestone(node, in: page) }
        registerContentModifier("tint") { arguments in
            let color: Color = try arguments.value(at: 0)
            return { (milestone: Milestone) in milestone.tinted(color) }
        }
        registerViewModifier("roadmapSymbols", isInherited: true) { arguments in try RoadmapSymbols(arguments) }
        registerViewModifier("roadmapSelection", attributeLabels: ["day"]) { arguments in
            RoadmapSelection(chosen: try arguments.value("day"))
        }
    }
}

// MARK: - Milestones

struct Milestone {
    enum Kind: String { case release, holiday }

    let title: String
    let day: Date
    let kind: Kind
    private(set) var color = Color.primary

    @MainActor
    init(_ node: FyreNode, in page: FyreRenderContext) throws {
        guard let day = node.attributeValue(for: "day", strategy: FyreDateStrategy()) else { throw MissingDay() }
        self.day = day
        title = node.textContent
        kind = node.attributeValue(
            for: "kind", expected: "\"release\" or \"holiday\"", session: page.session, parse: Kind.init
        ) ?? .release
    }

    func tinted(_ color: Color) -> Milestone {
        var milestone = self
        milestone.color = color
        return milestone
    }
}

struct MissingDay: LocalizedError {
    var errorDescription: String? { "'day' has to be a date, such as 2026-12-26." }
}

// MARK: - The View

struct Roadmap: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page
    @Environment(\.roadmapSymbols) private var symbols
    @Environment(\.chosenDay) private var chosenDay

    var body: some View {
        HStack(alignment: .top) {
            ForEach(page.content(of: node, as: Milestone.self)) { milestone in
                MilestoneButton(milestone: milestone.content, symbols: symbols, chosenDay: chosenDay)
            }
        }
    }
}

struct MilestoneButton: View {
    let milestone: Milestone
    let symbols: [RoadmapSymbols.Symbol]
    let chosenDay: Binding<Date?>

    var body: some View {
        let isChosen = chosenDay.wrappedValue == milestone.day
        Button { chosenDay.wrappedValue = isChosen ? nil : milestone.day } label: {
            Label(milestone.title, systemImage: symbols[milestone.kind == .release ? 0 : 1].rawValue)
                .bold(isChosen)
        }
        .tint(milestone.color)
    }
}

// MARK: - Modifiers

/// `roadmapSymbols([.flag, .star.fill])`: the symbol of a release, and that of a holiday.
struct RoadmapSymbols: ViewModifier {
    enum Symbol: String { case flag, star, filledFlag = "flag.fill", filledStar = "star.fill" }

    let symbols: [Symbol]

    init(_ arguments: FyreArguments) throws {
        if let list = arguments.listIfPresent(at: 0) {
            symbols = [try list.value(at: 0), try list.value(at: 1)]
        } else {
            symbols = [.flag, .star]
        }
    }

    func body(content: Content) -> some View { content.environment(\.roadmapSymbols, symbols) }
}

/// `roadmapSelection(day: attr(day))`
struct RoadmapSelection: ViewModifier {
    let chosen: FyreAttribute
    @Environment(\.fyreContext) private var page

    func body(content: Content) -> some View {
        let day = chosen.text(in: page).flatMap { try? FyreDateStrategy().parse($0) }
        content.environment(\.chosenDay, Binding { day } set: { chosen.sendChange(to: $0, in: page) })
    }
}

// MARK: - Guests

/// Something in your view that asks the user by itself, such as a script or a website.
@MainActor
final class Guest {
    let origin = "https://parcels.example"
    private let dialogs = FyreGuestDialogs()

    func confirm(_ message: String, on page: FyreRenderContext) async -> Bool {
        await dialogs.ask(.confirm(message: message), from: origin, on: page) == .accepted(text: nil)
    }
}

extension EnvironmentValues {
    @Entry var roadmapSymbols: [RoadmapSymbols.Symbol] = [.flag, .star]
    @Entry var chosenDay: Binding<Date?> = .constant(nil)
}
