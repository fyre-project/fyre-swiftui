import CCraneMock
import Foundation
import FyreBridge

extension FyreAddress {
    /// Reads an address with the mock engine. It only knows the letters of Latin, Greek, Cyrillic, Chinese, Japanese and Korean in the
    /// name of a server.
    init?(crane address: String, relativeTo page: URL?) {
        var wire = crane_owned_bytes_t()
        let status = withCraneBytes(address) { address in
            withCraneBytes(page?.absoluteString ?? "") { page in crane_resolve_url(address, page, &wire) }
        }
        defer { crane_bytes_free(wire) }
        guard status == CRANE_MOCK_OK else { return nil }
        var decoder = CraneWireDecoder(owned: wire)
        do {
            var address = try decoder.readString()
            // `URL` would write every `%` as `%25` if one of them stands alone.
            if address.utf8.contains(UInt8(ascii: "%")) {
                address = address.replacing(/%(?![0-9A-Fa-f]{2})/, with: "%25")
            }
            guard let url = URL(string: address) else { return nil }
            try self.init(
                url: url,
                scheme: decoder.readString(),
                host: decoder.readString(),
                port: decoder.readOptI32().map(Int.init),
                hasCredentials: decoder.readBool()
            )
        } catch {
            return nil
        }
    }
}
