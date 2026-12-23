import Foundation
import FyreBridge

/// A call from a page to a native function or a capability of the app: who calls, and what they want.
public struct FyrePageCall: Sendable {
    /// The site that calls, such as `https://app.example`.
    public let origin: String
    /// The address of the page.
    public let url: URL
    /// The element whose method the page has called, or `nil` after `fyre.call(…)`.
    public let element: FyreNode?
    /// The tab that shows the page.
    public let session: FyreTabSession
    /// Whether the user has just tapped or pressed a key.
    public let hasUserActivation: Bool
    /// The method of the capability. Empty for a native function.
    public let method: String
    /// What the page passes, or `null`.
    public let argumentJSON: String

    /// Reads what the page passes. The page gets a `DataError` if it is something else.
    public func argument<Value: Decodable>(as type: Value.Type) throws -> Value {
        try FyrePageJSON.decode(type, from: argumentJSON)
    }
}

/// A capability of your own. A page calls it with `fyre.capability("com.example.printer").print(…)`.
public protocol FyreCustomCapability: FyreCapabilityProvider {
    /// Runs the ``FyrePageCall/method`` that the page has called.
    ///
    /// The page gets the result as JSON, or `Data` as an `ArrayBuffer`. Throw a ``FyreCallError`` to refuse a call,
    /// or if there is no such method. The page gets any other error as an `OperationError`.
    @MainActor
    func respond(to call: FyrePageCall) async throws -> (any Encodable)?
}

/// The values that a page and the app exchange. A `Date` is a text in JSON, as in JavaScript.
enum FyrePageJSON {
    static func decode<Value: Decodable>(_ type: Value.Type, from json: String) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = FyreDateParsing.parseISO8601DateTime(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "'\(text)' is not a date.")
            }
            return date
        }
        do {
            return try decoder.decode(type, from: Data(json.utf8))
        } catch {
            throw FyreCallError(.data, "The argument is not what this call expects: \(error)")
        }
    }

    static func response(_ value: (any Encodable)?) throws -> FyreCallResponse {
        guard let value else { return .value(json: "null") }
        if let data = value as? Data { return .bytes(data) }
        return .value(json: try text(value))
    }

    static func text(_ value: any Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
