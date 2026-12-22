import SwiftUI

#if !os(tvOS) && !os(watchOS)
public struct AnyTextEditorStyle: TextEditorStyle, SyntaxConvertible, Sendable {
    private enum Kind: Sendable {
        case automatic
        case plain
        #if os(visionOS)
        case roundedBorder
        #endif
    }

    private let kind: Kind

    public nonisolated init?(syntax: ModifierExpr) {
        if let name = syntax.memberName(allowingBase: "TextEditorStyle") {
            switch name {
            case "automatic":
                self.kind = .automatic
            case "plain":
                self.kind = .plain
            #if os(visionOS)
            case "roundedBorder":
                self.kind = .roundedBorder
            #endif
            default:
                return nil
            }
            return
        }

        if syntax.memberName(allowingBase: "AutomaticTextEditorStyle") == "automatic" {
            self.kind = .automatic
            return
        }

        if syntax.memberName(allowingBase: "PlainTextEditorStyle") == "plain" {
            self.kind = .plain
            return
        }

        #if os(visionOS)
        if syntax.memberName(allowingBase: "RoundedBorderTextEditorStyle") == "roundedBorder" {
            self.kind = .roundedBorder
            return
        }
        #endif

        if case .call(let call) = syntax, call.arguments.isEmpty {
            #if os(visionOS)
            if call.isInitializerCall(for: "RoundedBorderTextEditorStyle", allowImplicitInit: false) {
                self.kind = .roundedBorder
                return
            }
            #endif
            if call.isInitializerCall(for: "AutomaticTextEditorStyle", allowImplicitInit: false) {
                self.kind = .automatic
                return
            }
            if call.isInitializerCall(for: "PlainTextEditorStyle", allowImplicitInit: false) {
                self.kind = .plain
                return
            }
        }

        return nil
    }

    public func makeBody(configuration: Configuration) -> some View {
        switch self.kind {
        case .automatic:
            AutomaticTextEditorStyle().makeBody(configuration: configuration)
        case .plain:
            PlainTextEditorStyle().makeBody(configuration: configuration)
        #if os(visionOS)
        case .roundedBorder:
            RoundedBorderTextEditorStyle().makeBody(configuration: configuration)
        #endif
        }
    }
}
#else
public struct AnyTextEditorStyle: SyntaxConvertible, Sendable {
    public init?(syntax: ModifierExpr) {
        return nil
    }
}

extension View {
    @MainActor
    func textEditorStyle(_ style: AnyTextEditorStyle) -> AnyView {
        AnyView(self)
    }
}
#endif
