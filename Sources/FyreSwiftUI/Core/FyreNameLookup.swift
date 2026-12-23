import Foundation
import Synchronization

/// Finds out where the name of a server leads, before a page loads something from there.
///
/// `URLSession` looks up the name again and does not say which address it takes. So two things are not covered: a name
/// that leads somewhere else a moment later, and a proxy of the user that knows other addresses than the system.
final class FyreNameLookup: Sendable {
    static let system = FyreNameLookup { host in
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: systemAddresses(of: host)) }
        }
    }

    /// The system blocks a thread until it knows the answer.
    private static let queue = DispatchQueue(label: "dev.fyre.swiftui.names", qos: .userInitiated, attributes: .concurrent)

    private let resolve: @Sendable (String) async -> [String]
    /// All images of a page ask at once, mostly for the same server. The system remembers the answer for the next ones.
    private let running = Mutex<[String: Task<[String], Never>]>([:])

    init(resolve: @escaping @Sendable (String) async -> [String]) {
        self.resolve = resolve
    }

    /// All IP addresses of a server. None if the system does not know the name.
    nonisolated(nonsending) func addresses(of host: String) async -> [String] {
        let task = running.withLock { running in
            if let task = running[host] { return task }
            let task = Task.detached(priority: .userInitiated) { [self] in
                let addresses = await resolve(host)
                self.running.withLock { $0[host] = nil }
                return addresses
            }
            running[host] = task
            return task
        }
        return await task.value
    }

    private static func systemAddresses(of host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var addresses: [String] = []
        var next = list
        while let entry = next?.pointee {
            next = entry.ai_next
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let error = getnameinfo(entry.ai_addr, entry.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
            guard error == 0 else { continue }
            addresses.append(String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
        }
        return addresses
    }
}
