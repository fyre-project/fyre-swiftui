import AuthenticationServices
import SwiftUI

extension SignInWithAppleButton.Style: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "SignInWithAppleButton.Style") {
        case "black": self = .black
        case "white": self = .white
        case "whiteOutline": self = .whiteOutline
        default: return nil
        }
    }
}
