import SwiftUI

public protocol RuntimeViewModifier: ViewModifier, SendableMetatype {
    nonisolated static var baseName: String { get }

    nonisolated init(syntax: ModifierCall) throws
}
