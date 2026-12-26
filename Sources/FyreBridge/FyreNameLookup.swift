import Foundation
import Network
import Synchronization

/// Where a server is, from far away to very near. A page may not load from a place that is nearer than its own (client-spec 5.3).
package enum FyreServerPlace: Comparable, Sendable {
    case internet
    /// The network of the user.
    case network
    /// The computer of the user.
    case computer

    /// Only an IP address and `localhost` say where they are. For any other name, ``FyreNameLookup`` finds out where it leads.
    package init(host: String) {
        // The system wants an IPv6 address without its brackets.
        let host = host.trimmingCharacters(in: ["[", "]"])
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        let ipv6 = IPv6Address(host)
        if name == "localhost" || name.hasSuffix(".localhost") {
            self = .computer
        } else if let address = IPv4Address(host) ?? ipv6?.asIPv4 {
            self = switch (address.rawValue[0], address.rawValue[1]) {
            case (0, _), (127, _): .computer
            case (10, _), (169, 254), (172, 16...31), (192, 168): .network
            default: .internet
            }
        } else if let ipv6, ipv6.isAny || ipv6.isLoopback {
            self = .computer
        } else if let ipv6, ipv6.isLinkLocal || ipv6.isUniqueLocal {
            self = .network
        } else {
            self = .internet
        }
    }
}

/// Finds out where the name of a server leads, before a page loads something from there.
///
/// Whoever loads it looks up the name again. So two things are not covered: a name that leads somewhere else a moment later, and a proxy of the
/// user that knows other addresses than the system.
package final class FyreNameLookup: Sendable {
    package static let system = FyreNameLookup { host in
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: systemAddresses(of: host)) }
        }
    }

    /// The system blocks a thread until it knows the answer.
    private static let queue = DispatchQueue(label: "dev.fyre.names", qos: .userInitiated, attributes: .concurrent)

    private let resolve: @Sendable (String) async -> [String]
    /// All images of a page ask at once, mostly for the same server. The system remembers the answer for the next ones.
    private let running = Mutex<[String: Task<[String], Never>]>([:])

    package init(resolve: @escaping @Sendable (String) async -> [String]) {
        self.resolve = resolve
    }

    /// Whether a page may load from a server. `own` are the servers that the page can come from. If one of them is in the network of the user,
    /// the page loads from there, too: a company can have its pages on one server and its images on another.
    package func mayLoad(from host: String, on own: [String]) async -> Bool {
        if own.contains(host) { return true }
        guard let place = await places(of: host).max(), place > .internet else { return true }
        for own in own {
            if let ownPlace = await places(of: own).min(), place <= ownPlace { return true }
        }
        return false
    }

    private func places(of host: String) async -> [FyreServerPlace] {
        await addresses(of: host.trimmingCharacters(in: ["[", "]"])).map(FyreServerPlace.init)
    }

    /// All IP addresses of a server. None if the system does not know the name.
    nonisolated(nonsending) package func addresses(of host: String) async -> [String] {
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
