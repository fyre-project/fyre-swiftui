import Foundation
import FyreBridge

/// Errors raised by ``FyreEngineHost`` bridge invocations (manifest registration and DevTools lifecycle).
enum FyreHostBridgeError: LocalizedError, Equatable, CustomStringConvertible {
    case unsupported
    case hostShutDown
    case invalidArgument(String)
    case noSuchTab(FyreTabID)
    case parseFailed(String)
    case outOfMemory
    case internalError(String)

    var errorDescription: String? { description }

    var description: String {
        switch self {
        case .unsupported:
            return "Operation is not supported by this FyreEngineHost."
        case .hostShutDown:
            return "FyreEngineHost has been shut down."
        case let .invalidArgument(detail):
            return "Invalid host bridge argument: \(detail)"
        case let .noSuchTab(tabID):
            return "No active tab with ID \(tabID)."
        case let .parseFailed(detail):
            return "Host wire payload parse failure: \(detail)"
        case .outOfMemory:
            return "Host engine out of memory."
        case let .internalError(detail):
            return "Internal host engine error: \(detail)"
        }
    }
}
