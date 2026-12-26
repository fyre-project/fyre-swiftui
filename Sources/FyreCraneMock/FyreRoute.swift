import CCraneMock
import Foundation
import FyreBridge

/// What the engine asks a server for.
public struct FyreRouteRequest: Sendable, Equatable {
    /// With it, ``LocalVMLMockHost/sendAnswer(_:to:)`` sends an answer later, and ``LocalVMLMockHost/sendBody(_:ending:to:)`` the rest of
    /// one.
    public let id: UInt64
    /// `GET` or `POST`.
    public let method: String
    /// Has everything that the engine asks for, also a password if a form with `get` sends one.
    public let url: URL
    public let contentType: String?
    public let body: Data
    /// What the window that asks says about itself.
    public let accept: FyreAcceptHeader
    /// All other headers, such as `Range` when the rest of a file is missing.
    public let headers: [String: String]

    public init(
        id: UInt64 = 0,
        method: String = "GET",
        url: URL,
        contentType: String? = nil,
        body: Data = Data(),
        accept: FyreAcceptHeader,
        headers: [String: String] = [:]
    ) {
        self.id = id
        self.method = method
        self.url = url
        self.contentType = contentType
        self.body = body
        self.accept = accept
        self.headers = headers
    }

    /// The data of a form, in the order of the page. A name can come several times.
    ///
    /// It is empty if the form has another `enctype` than the default. Then read the ``body``.
    public var formData: [URLQueryItem] {
        let text = switch contentType {
        case nil: url.query(percentEncoded: true) ?? ""
        case "application/x-www-form-urlencoded": String(decoding: body, as: UTF8.self)
        default: ""
        }
        return text.split(separator: "&").map { entry in
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.replacing("+", with: " ").removingPercentEncoding ?? ""
            }
            return URLQueryItem(name: parts[0], value: parts.count > 1 ? parts[1] : "")
        }
    }
}

/// What a server answers.
public struct FyreRouteResponse: Sendable, Equatable {
    /// How the ``body`` ends.
    public enum Ending: UInt8, Sendable, Equatable {
        case complete
        /// ``LocalVMLMockHost/sendBody(_:ending:to:)`` sends the rest.
        case moreFollows
        /// The connection breaks.
        case broken
        /// The whole answer comes with ``LocalVMLMockHost/sendAnswer(_:to:)``. Nothing else in this one counts.
        case comesLater
    }

    public var status: Int
    /// Without one, the ``body`` is VML. If it is empty, the server names none, and the engine looks at the ``body``.
    public var contentType: String?
    /// Where the engine goes on, if the ``status`` is one such as 303.
    public var location: String?
    /// All other headers, such as `Content-Disposition` or `Content-Length`.
    public var headers: [String: String]
    public var body: Data
    public var ending: Ending

    public init(
        status: Int = 200,
        contentType: String? = nil,
        location: String? = nil,
        headers: [String: String] = [:],
        body: Data = Data(),
        ending: Ending = .complete
    ) {
        self.status = status
        self.contentType = contentType
        self.location = location
        self.headers = headers
        self.body = body
        self.ending = ending
    }

    /// A page. The app shows it whatever its status is, so a server can say with `422` what is wrong with a form.
    public static func vml(_ vml: String, status: Int = 200) -> FyreRouteResponse {
        FyreRouteResponse(status: status, body: Data(vml.utf8))
    }

    /// ``LocalVMLMockHost/sendAnswer(_:to:)`` sends the answer. So a route can ask a real server, and holds nobody up.
    public static let later = FyreRouteResponse(ending: .comesLater)

    /// Sends the user to another address, for example after an order. The user can then reload the page and go back to it
    /// without a question.
    public static func redirect(to location: String) -> FyreRouteResponse {
        FyreRouteResponse(status: 303, location: location)
    }
}

extension CraneWireDecoder {
    /// What the `Accept` header does not say comes from `fallbackProfile`.
    mutating func readRouteRequest(fallbackProfile: FyreClientProfile) throws -> FyreRouteRequest {
        let id = try readU64()
        let method = try readString()
        let url = try readURL()
        let contentType = try readOptString()
        let body = try readRawBytes()
        let acceptHeader = try readString()
        let headers = try readAttributes()
        let profile = try readWireClientProfile()
        let parameters = Dictionary(profile.params.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
        return FyreRouteRequest(
            id: id,
            method: method,
            url: url,
            contentType: contentType,
            body: body,
            accept: FyreAcceptHeader(
                rawHeader: acceptHeader,
                mediaType: profile.mediaType.isEmpty ? FyreMediaType.swiftUIVML : profile.mediaType,
                parameters: parameters,
                profile: FyreAcceptHeader.hydrateProfile(from: parameters, fallback: fallbackProfile)
            ),
            headers: headers
        )
    }
}

extension CraneWireEncoder {
    mutating func writeRouteResponse(_ response: FyreRouteResponse) {
        writeU16(UInt16(clamping: response.status))
        writeOptString(response.contentType)
        writeOptString(response.location)
        writeAttributes(response.headers)
        writeRawBytes(response.body)
        writeU8(response.ending.rawValue)
    }
}
