import Foundation
import Network

enum WireError: Error, LocalizedError {
    case closed
    case timeout
    case refused(String)
    case tls(String)
    case protocolError(String)

    var errorDescription: String? {
        switch self {
        case .closed: return "connection closed"
        case .timeout: return "timed out"
        case .refused(let why): return why
        case .tls(let why): return "TLS: \(why)"
        case .protocolError(let why): return why
        }
    }

    var isTLS: Bool { if case .tls = self { return true } else { return false } }
}

/// A TCP (optionally TLS) connection with varint-length framing, over Network.framework.
/// One task reads; any task may send.
final class Wire: @unchecked Sendable {
    let connection: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()

    init(host: String, port: UInt16, tls: NWProtocolTLS.Options?) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let params = tls.map { NWParameters(tls: $0, tcp: tcp) } ?? NWParameters(tls: nil, tcp: tcp)
        queue = DispatchQueue(label: "wire.\(host).\(port)")
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: params)
    }

    /// Waits until the connection (and TLS handshake) is ready.
    func open(timeout: TimeInterval = 6) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    once.run { cont.resume() }
                case .failed(let error), .waiting(let error):
                    once.run {
                        self?.connection.cancel()
                        cont.resume(throwing: Self.map(error))
                    }
                case .cancelled:
                    once.run { cont.resume(throwing: WireError.closed) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                once.run {
                    self?.connection.cancel()
                    cont.resume(throwing: WireError.timeout)
                }
            }
        }
    }

    func close() { connection.cancel() }

    func send(_ body: Data) {
        connection.send(content: ProtoWriter.frame(body), completion: .contentProcessed { _ in })
    }

    func sendRaw(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Reads one varint-framed message. The connection is cancelled if nothing arrives within [timeout].
    func readFrame(timeout: TimeInterval) async throws -> Data {
        let watchdog = DispatchWorkItem { [weak self] in self?.connection.cancel() }
        queue.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }
        var length = 0
        var shift = 0
        while true {
            try await fill(1)
            let b = buffer.removeFirst()
            length |= Int(b & 0x7F) << shift
            if b & 0x80 == 0 { break }
            shift += 7
            if shift > 28 { throw WireError.protocolError("bad frame length") }
        }
        try await fill(length)
        let body = buffer.prefix(length)
        buffer.removeFirst(length)
        return Data(body)
    }

    private func fill(_ n: Int) async throws {
        while buffer.count < n {
            buffer.append(try await receiveChunk())
        }
    }

    private func receiveChunk() async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error {
                    cont.resume(throwing: Self.map(error))
                } else if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if isComplete {
                    cont.resume(throwing: WireError.closed)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }

    static func map(_ error: NWError) -> WireError {
        switch error {
        case .tls(let status): return .tls("\(status) \(SecCopyErrorMessageString(status, nil) as String? ?? "")")
        case .posix(let code) where code == .ECANCELED: return .closed
        default: return .refused(error.localizedDescription)
        }
    }
}

/// Runs a block at most once, from any thread.
final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ block: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { block() }
    }
}

/// True when [host] accepts a TCP connection on [port] within [timeout].
func tcpProbe(_ host: String, _ port: UInt16, timeout: TimeInterval = 0.5) async -> Bool {
    let wire = Wire(host: host, port: port, tls: nil)
    defer { wire.close() }
    do {
        try await wire.open(timeout: timeout)
        return true
    } catch {
        return false
    }
}
