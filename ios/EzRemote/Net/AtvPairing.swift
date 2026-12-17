import CryptoKit
import Foundation

/// [message] is the user-facing explanation, already in the app language.
struct PairingError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Pairing on port 6467 (polo.proto). [start] makes the TV show a 6-character hex code;
/// [finish] proves we saw it. Every message is OuterMessage { protocol_version=1: 2, status=2: 200, <payload> }.
final class AtvPairing: @unchecked Sendable {
    private let host: String
    private let port: UInt16
    private let identity: AtvIdentity
    private var wire: Wire?
    private var serverKey: RsaPublicKey?

    private static let statusOK: Int64 = 200
    private static let encodingHex: Int64 = 3
    private static let roleInput: Int64 = 1

    init(host: String, identity: AtvIdentity, port: UInt16 = 6467) {
        self.host = host
        self.identity = identity
        self.port = port
    }

    func start(clientName: String) async throws {
        wire = try await connectWithRetry()
        try send { $0.message(10) { $0.string(1, "atvremote"); $0.string(2, clientName) } } // pairing_request
        _ = try await expect(11) // pairing_request_ack
        try send { // options: we type the code (input role), 6 hex symbols
            $0.message(20) {
                $0.message(1) { $0.varint(1, Self.encodingHex); $0.varint(2, 6) }
                $0.varint(3, Self.roleInput)
            }
        }
        _ = try await expect(20) // options
        try send {
            $0.message(30) {
                $0.message(1) { $0.varint(1, Self.encodingHex); $0.varint(2, 6) }
                $0.varint(2, Self.roleInput)
            }
        } // configuration
        _ = try await expect(31) // configuration_ack: the TV now shows the code
    }

    /// The TV's pairing service briefly refuses connections right after one was dropped.
    private func connectWithRetry() async throws -> Wire {
        var last: Error = WireError.closed
        for attempt in 0..<4 {
            if attempt > 0 { try await Task.sleep(nanoseconds: 1_500_000_000) }
            let w = Wire(host: host, port: port, tls: identity.tlsOptions(peerKey: { [weak self] key in self?.serverKey = key }))
            do {
                try await w.open(timeout: 6)
                return w
            } catch let e as WireError {
                w.close()
                last = e
                if e.isTLS { throw e } // not a transient refusal
            }
        }
        throw last
    }

    func finish(code: String) async throws {
        guard wire != nil else { throw PairingError(message: tr("pair_not_started")) }
        let pin = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard pin.count == 6, pin.allSatisfy({ $0.isHexDigit }) else { throw PairingError(message: tr("pair_code_format")) }
        guard let server = serverKey else { throw PairingError(message: tr("pair_protocol")) }
        var hash = SHA256()
        hash.update(data: identity.modulus)
        hash.update(data: identity.exponent)
        hash.update(data: server.modulus)
        hash.update(data: server.exponent)
        let chars = Array(pin)
        let tail = stride(from: 2, to: 6, by: 2).map { UInt8(String(chars[$0...$0 + 1]), radix: 16)! }
        hash.update(data: Data(tail))
        let digest = Data(hash.finalize())
        // The first two characters are a checksum of the rest: catches typos before the TV does.
        guard digest[0] == UInt8(String(chars[0...1]), radix: 16)! else { throw PairingError(message: tr("pair_code_mismatch")) }
        try send { $0.message(40) { $0.bytes(1, digest) } } // secret
        _ = try await expect(41) // secret_ack
    }

    func close() {
        wire?.close()
        wire = nil
    }

    private func send(_ payload: (inout ProtoWriter) -> Void) throws {
        guard let wire else { throw PairingError(message: tr("pair_not_started")) }
        wire.send(proto {
            $0.varint(1, 2)
            $0.varint(2, Self.statusOK)
            payload(&$0)
        })
    }

    private func expect(_ field: Int) async throws -> ProtoMessage {
        guard let wire else { throw PairingError(message: tr("pair_not_started")) }
        let msg = try ProtoMessage(parsing: try await wire.readFrame(timeout: 60))
        let status = msg.long(2)
        if status != Self.statusOK {
            if status == 402 { throw PairingError(message: tr("pair_wrong_code")) }
            throw PairingError(message: tr("pair_refused", Int(status)))
        }
        guard msg.has(field) else { throw PairingError(message: tr("pair_protocol")) }
        return msg
    }
}
