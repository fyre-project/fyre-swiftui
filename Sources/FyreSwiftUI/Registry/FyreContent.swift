import SwiftUI
import FyreBridge

/// An element that is no view but a part of one, such as a mark in a chart.
///
/// A view gets them from ``FyreRenderContext/content(of:in:as:)``, and shows them with `ForEach`.
public struct FyreContent<Content>: Identifiable {
    /// It stays the same for as long as the element is on the page. So SwiftUI can animate what changes.
    public let id: AnyHashable
    /// What the app has made for the element, with the style of the element.
    public let content: Content
}

extension FyreRenderContext {
    /// The children of `node`, for a view that takes no views but content of another type, such as a chart.
    ///
    /// ```swift
    /// Chart {
    ///     ForEach(page.content(of: node, as: AnyChartContent.self)) { $0.content }
    /// }
    /// ```
    ///
    /// Call this in the `body` of the view. SwiftUI then updates the view when one of these elements changes.
    ///
    /// Only elements that ``FyreElementRegistry/registerContent(_:_:)`` has registered for this type are there. If something is wrong with
    /// one of them, it is left out, and the author of the page reads why. The others are still there. With `template`, these are the
    /// children with this name in their `template` attribute.
    @MainActor
    public func content<Content>(
        of node: FyreNode, in template: String? = nil, as type: Content.Type = Content.self
    ) -> [FyreContent<Content>] {
        guard let kind = engine?.registry.contentKind(type) else { return [] }
        var elements: [FyreNode] = []
        var stack = (template.map { node.childNodes(in: $0) } ?? node.nonTemplateChildren()).reversed() as [FyreNode]
        while let child = stack.popLast() {
            guard child.isRenderableInContainer, !child.isEmptyView else { continue }
            guard child.isGroup, kind.elements[child.tagName] == nil else {
                elements.append(child)
                continue
            }
            if child.hasEffectiveStyle {
                withNode(child).report(.mod003, "The style of <\(child.tagName)> does nothing here.", hint: "Move it to the elements inside.")
            }
            stack += child.nonTemplateChildren().reversed()
        }
        return FyreNode.disambiguatedChildren(elements).compactMap { child in
            withNode(child.node).make(kind).map { FyreContent(id: child.id, content: $0) }
        }
    }

    /// What the element of this context stands for, with its style.
    @MainActor
    private func make<Content>(_ kind: FyreContentKind<Content>) -> Content? {
        guard let node else { return nil }
        let view = sequence(first: node, next: \.parent).dropFirst().first { kind.elements[$0.tagName] == nil && !$0.isGroup }
        guard let make = kind.elements[node.tagName] else {
            report(
                .view002, "\(node.kind == .text ? "A text" : "<\(node.tagName)>") cannot stand in <\(view?.tagName ?? "")>.",
                hint: "Only \(kind.elementNames.sorted().map { "<\($0)>" }.joined(separator: ", ")) can."
            )
            return nil
        }
        guard !node.depth.isTooDeep(outer: view?.depth) else {
            report(.view002, "<\(node.tagName)> is too deep and is left out.", hint: "Put at most \(FyreDepth.maxLevels) elements inside each other.")
            return nil
        }
        do {
            return styled(try make(node, self), as: kind)
        } catch {
            report(.view001, "<\(node.tagName)> is left out: \(error.localizedDescription)", hint: "Look at the attributes of this element.")
            return nil
        }
    }

    @MainActor
    private func styled<Content>(_ content: Content, as kind: FyreContentKind<Content>) -> Content {
        guard let node, node.hasEffectiveStyle, let parser = modifierParser, let registry = engine?.registry else { return content }
        let style = parser.calls(for: node)
        var issues = style.issues
        let styled = style.calls.reduce(content) { content, call in
            do throws(ModifierResolutionIssue) {
                return try kind.modifier(for: call, on: node, in: registry)(content)
            } catch {
                issues.append(error)
                return content
            }
        }
        FyreDiagnostics.reportModifierIssues(issues, on: node, session: session)
        return styled
    }

    @MainActor
    private func report(_ code: FyreDiagnosticCode, _ message: String, hint: String) {
        FyreDiagnostics.emit(
            code: code, message: message, hint: hint, node: node, session: session,
            dedupeKey: "content:\(node?.id ?? 0):\(code.rawValue)", deferSessionRecord: true
        )
    }
}

/// The elements of one type of content, and their modifiers.
@MainActor
final class FyreContentKind<Content>: AnyFyreContentKind {
    var elements: [String: @MainActor (FyreNode, FyreRenderContext) throws -> Content] = [:]
    /// Of those with the same name, the later one counts first.
    var modifiers: [String: [@MainActor (FyreArguments) throws -> @MainActor (Content) -> Content]] = [:]

    var elementNames: Set<String> { Set(elements.keys) }
    var modifierNames: Set<String> { Set(modifiers.keys) }

    func modifier(
        for call: ModifierCall, on node: FyreNode, in registry: FyreElementRegistry
    ) throws(ModifierResolutionIssue) -> @MainActor (Content) -> Content {
        var error: (any Error)?
        for make in (modifiers[call.name] ?? []).reversed() {
            do {
                let arguments = FyreArguments(call, of: node)
                let modifier = try make(arguments)
                try arguments.checkAllRead()
                return modifier
            } catch let next {
                error = error ?? next
            }
        }
        let syntax = call.boundedDescription()
        if error != nil { throw .wrongArguments(of: call.name, in: syntax, error) }
        guard registry.hasAnyModifier(named: call.name) else { throw .unknownModifier(call.name, in: syntax) }
        throw ModifierResolutionIssue(
            code: "FYRE-MOD-003",
            name: call.name,
            rawSyntax: syntax,
            message: "Modifier '\(syntax)' does not work on <\(node.tagName)> — skipped.",
            hint: "These modifiers do: \(modifierNames.sorted().joined(separator: ", "))."
        )
    }
}

@MainActor
protocol AnyFyreContentKind: AnyObject {
    var elementNames: Set<String> { get }
    var modifierNames: Set<String> { get }
}
