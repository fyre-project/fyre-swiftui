import Foundation
import FyreCraneMock

/// One entry of a form, as a server gets it with `enctype="multipart/form-data"`.
public struct FormPart: Equatable, Sendable {
    public let name: String
    /// `nil` if the entry is a text, and not a file.
    public let fileName: String?
    public let type: String?
    public let content: Data

    public init(name: String, fileName: String?, type: String?, content: Data) {
        self.name = name
        self.fileName = fileName
        self.type = type
        self.content = content
    }

    fileprivate init?(header: String, content: Data) {
        guard let name = header.firstMatch(of: /; name="([^"]*)"/)?.1 else { return nil }
        self.name = String(name)
        fileName = header.firstMatch(of: /; filename="([^"]*)"/).map { String($0.1) }
        type = header.firstMatch(of: /Content-Type: (.*)/).map { String($0.1) }
        self.content = content
    }
}

extension FyreRouteRequest {
    /// The entries of a form with `enctype="multipart/form-data"`, or none if the form has another one.
    public var formParts: [FormPart] {
        guard let boundary = contentType?.wholeMatch(of: /multipart\/form-data; boundary=(.+)/)?.1 else { return [] }
        let start = Data("--\(boundary)\r\n".utf8)
        let end = Data("\r\n--\(boundary)".utf8)
        let endOfHeader = Data("\r\n\r\n".utf8)
        var parts: [FormPart] = []
        var rest = body[...]
        while let begin = rest.range(of: start) {
            rest = rest[begin.upperBound...]
            guard let header = rest.range(of: endOfHeader), let next = rest[header.lowerBound...].range(of: end),
                  let part = FormPart(
                      header: String(decoding: rest[..<header.lowerBound], as: UTF8.self),
                      content: Data(rest[min(header.upperBound, next.lowerBound)..<next.lowerBound])
                  )
            else { return [] }
            parts.append(part)
            rest = rest[(next.lowerBound + 2)...]
        }
        return parts
    }
}
