import Darwin
import Foundation
import Network

struct FoundTv: Identifiable, Hashable {
    let name: String
    let host: String
    var id: String { host }
}

/// Finds Android TV / Google TV devices advertising the remote service over Bonjour.
@MainActor
final class AtvDiscovery: ObservableObject {
    @Published private(set) var found: [FoundTv] = []
    private var browser: NWBrowser?
    private var resolving: [String: NWConnection] = [:]

    func start() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_androidtvremote2._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.update(results) }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolving.values.forEach { $0.cancel() }
        resolving.removeAll()
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var names = Set<String>()
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            names.insert(name)
            if found.contains(where: { $0.name == name }) || resolving[name] != nil { continue }
            resolve(name: name, endpoint: result.endpoint)
        }
        found.removeAll { !names.contains($0.name) }
    }

    /// A plain TCP connection to the service reveals its IPv4 address.
    private func resolve(name: String, endpoint: NWEndpoint) {
        let params = NWParameters.tcp
        (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let conn = NWConnection(to: endpoint, using: params)
        resolving[name] = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                let remote = conn.currentPath?.remoteEndpoint
                conn.cancel()
                Task { @MainActor in
                    guard let self else { return }
                    self.resolving[name] = nil
                    if let remote, case .hostPort(let host, _) = remote, let ip = Self.address(host) {
                        self.found.removeAll { $0.name == name || $0.host == ip }
                        self.found.append(FoundTv(name: name, host: ip))
                    }
                }
            case .failed, .waiting:
                conn.cancel()
                Task { @MainActor in self?.resolving[name] = nil }
            default:
                break
            }
        }
        conn.start(queue: .main)
    }

    nonisolated static func address(_ host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let a): return "\(a)".components(separatedBy: "%").first
        case .ipv6(let a): return "\(a)".components(separatedBy: "%").first
        case .name(let n, _): return n
        @unknown default: return nil
        }
    }
}

/// Finds LG webOS TVs by sweeping the phone's /24 for hosts with both webOS ports (3000 and
/// 3001) open. SSDP would need Apple's multicast entitlement, which sideloaded apps can't get.
@MainActor
final class WebOsDiscovery: ObservableObject {
    @Published private(set) var found: [FoundTv] = []
    @Published private(set) var scanning = false
    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        scanning = true
        task = Task { [weak self] in
            guard let own = ownIPv4() else {
                self?.scanning = false
                return
            }
            let prefix = own.split(separator: ".").dropLast().joined(separator: ".")
            let hosts = (1...254).map { "\(prefix).\($0)" }.filter { $0 != own }
            await withTaskGroup(of: String?.self) { group in
                var queue = hosts.makeIterator()
                for _ in 0..<32 {
                    if let h = queue.next() { group.addTask { await Self.probe(h) } }
                }
                while let result = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if let host = result, let self, !self.found.contains(where: { $0.host == host }) {
                        self.found.append(FoundTv(name: "TV LG (\(host))", host: host))
                    }
                    if let h = queue.next() { group.addTask { await Self.probe(h) } }
                }
            }
            self?.scanning = false
            self?.task = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        scanning = false
    }

    nonisolated private static func probe(_ host: String) async -> String? {
        guard await tcpProbe(host, 3001, timeout: 0.6), await tcpProbe(host, 3000, timeout: 0.6) else { return nil }
        return host
    }
}

/// The phone's Wi-Fi IPv4 address (en0), or any non-loopback IPv4 address.
func ownIPv4() -> String? {
    var addrs: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&addrs) == 0, let first = addrs else { return nil }
    defer { freeifaddrs(addrs) }
    var fallback: String?
    for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let ifa = ptr.pointee
        guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
        let name = String(cString: ifa.ifa_name)
        var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
        let ip = String(cString: buf)
        if name == "en0" { return ip }
        if name != "lo0" && !ip.hasPrefix("169.254.") && fallback == nil && !name.hasPrefix("pdp_ip") { fallback = ip }
    }
    return fallback
}

/// Wake-on-LAN magic packet: 6 x 0xFF followed by the MAC address 16 times, sent over UDP.
enum WakeOnLan {
    static func send(mac: String, lastKnownHost: String?) {
        let bytes = mac.split(whereSeparator: { $0 == ":" || $0 == "-" }).compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return }
        let packet = [UInt8](repeating: 0xFF, count: 6) + Array((0..<16).map { _ in bytes }.joined())
        // Broadcasts may be dropped without Apple's multicast entitlement, so the TV's last
        // address is tried directly as well (works while the TV's Wi-Fi stays associated).
        var targets = ["255.255.255.255"]
        if let host = lastKnownHost {
            let parts = host.split(separator: ".")
            if parts.count == 4 { targets.append(parts.dropLast().joined(separator: ".") + ".255") }
            targets.append(host)
        }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        for _ in 0..<3 {
            for target in targets {
                for port in [9, 7] as [UInt16] {
                    var addr = sockaddr_in()
                    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    addr.sin_family = sa_family_t(AF_INET)
                    addr.sin_port = port.bigEndian
                    inet_pton(AF_INET, target, &addr.sin_addr)
                    _ = packet.withUnsafeBytes { raw in
                        withUnsafePointer(to: &addr) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                sendto(fd, raw.baseAddress, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }
            }
        }
    }
}
