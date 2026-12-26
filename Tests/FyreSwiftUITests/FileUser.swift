import Foundation
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI

extension FyreFileUser {
    /// A page that begins now. Without an `engine`, nothing loads.
    @MainActor
    static func page(_ address: String = "https://app.example/", in tabID: FyreTabID = 1, of engine: FyreEngine? = nil) -> FyreFileUser {
        FyreFileUser(
            tabID: tabID, nodeID: 0, page: URL(string: address), pageStart: .now,
            files: engine?.files ?? FyreResourceLoader(ProgrammaticMockHost())
        )
    }
}
