import FyreBridge

extension FyreNode {
    /// These only hold others, so VoiceOver finds what is inside.
    private static let containers: Set<String> = [
        "vml", "body", "Group", "WebForm", "Section", "NamespaceContext",
        "VStack", "HStack", "ZStack", "LazyVStack", "LazyHStack", "LazyVGrid", "LazyHGrid", "Grid", "GridRow", "ViewThatFits",
        "ArrangementView", "GlassEffectContainer", "GroupBox", "ControlGroup", "DisclosureGroup", "LabeledContent",
        "ScrollView", "List", "Form", "Table", "TableRow", "HSplitView", "VSplitView",
        "NavigationStack", "NavigationSplitView", "TabView", "TabSection", "Tab", "ToolbarItem", "ToolbarItemGroup",
    ]
    /// VoiceOver finds nothing here, unless an ARIA attribute describes it.
    private static let decorations: Set<String> = [
        "head", "link", "meta", "title", "script", "style", "FontFace", "SharePreview", "TableColumn", "ToolbarSpacer",
        "Spacer", "Divider", "Color", "LinearGradient", "RadialGradient", "AngularGradient", "EllipticalGradient", "MeshGradient",
        "Rectangle", "RoundedRectangle", "UnevenRoundedRectangle", "ContainerRelativeShape", "Circle", "Ellipse", "Capsule",
    ]
    /// The parts of an element that are always visible in it. Others only show when something opens.
    private static let visibleParts: Set<String> = [
        "content", "columns", "rows", "primary", "secondary", "sidebar", "detail",
    ]

    /// What VoiceOver reads first here: this element, or else the first thing inside that it can read.
    var firstForVoiceOver: FyreNode? {
        var stack = [self]
        while let node = stack.popLast() {
            if node.isHidden || node.accessibilitySpec.hidden == true { continue }
            switch node.kind {
            case .comment, .template:
                continue
            case .text:
                if !node.textValue.allSatisfy(\.isXMLWhitespace) { return node }
            case .element where !Self.containers.contains(node.tagName) || node.accessibilitySpec.childBehavior == .combine:
                if !Self.decorations.contains(node.tagName) || node.accessibilitySpec.describesElement { return node }
            case .element where node.tagName == "Tab" && !node.isInSelectedTab:
                continue
            case .element, .document, .documentFragment, .documentType:
                stack += node.partsInOrder.reversed()
            }
        }
        return nil
    }

    /// The visible children as the user reads them. A header can come later in the page.
    private var partsInOrder: [FyreNode] {
        let parts = shownChildren
        let top = parts.filter { ["header", "label"].contains($0.templateName) }
        let middle = parts.filter { $0.templateName.map(Self.visibleParts.contains) ?? true }
        return top + middle + parts.filter { $0.templateName == "footer" }
    }
}
