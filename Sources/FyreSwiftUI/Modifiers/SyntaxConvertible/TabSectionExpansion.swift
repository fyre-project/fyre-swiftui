import SwiftUI

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension TabSectionExpansion: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "TabSectionExpansion") {
        case "automatic": self = .automatic
        #if os(iOS) || os(visionOS)
        case "expanded": self = .expanded
        case "collapsed": self = .collapsed
        #endif
        default: return nil
        }
    }
}
