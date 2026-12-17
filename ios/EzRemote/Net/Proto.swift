import Foundation

/// Minimal protobuf wire format, enough for the Android TV Remote v2 messages
/// (polo.proto for pairing, remotemessage.proto for control). Same field numbers
/// as android/.../atv/Proto.kt.
struct ProtoWriter {
    private(set) var data = Data()

    @discardableResult
    mutating func varint(_ field: Int, _ value: Int64) -> ProtoWriter {
        tag(field, 0)
        Self.writeVarint(&data, UInt64(bitPattern: value))
        return self
    }

    @discardableResult
    mutating func bool(_ field: Int, _ value: Bool) -> ProtoWriter { varint(field, value ? 1 : 0) }

    @discardableResult
    mutating func bytes(_ field: Int, _ value: Data) -> ProtoWriter {
        tag(field, 2)
        Self.writeVarint(&data, UInt64(value.count))
        data.append(value)
        return self
    }

    @discardableResult
    mutating func string(_ field: Int, _ value: String) -> ProtoWriter { bytes(field, Data(value.utf8)) }

    @discardableResult
    mutating func message(_ field: Int, _ build: (inout ProtoWriter) -> Void) -> ProtoWriter {
        var inner = ProtoWriter()
        build(&inner)
        return bytes(field, inner.data)
    }

    private mutating func tag(_ field: Int, _ wireType: Int) {
        Self.writeVarint(&data, UInt64((field << 3) | wireType))
    }

    static func writeVarint(_ out: inout Data, _ value: UInt64) {
        var v = value
        while v & ~0x7F != 0 {
            out.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        out.append(UInt8(v))
    }

    /// Messages on both ports are framed as varint length + body.
    static func frame(_ body: Data) -> Data {
        var out = Data()
        writeVarint(&out, UInt64(body.count))
        out.append(body)
        return out
    }
}

/// Builds a message in one expression: `proto { $0.varint(1, 2) }`.
func proto(_ build: (inout ProtoWriter) -> Void) -> Data {
    var w = ProtoWriter()
    build(&w)
    return w.data
}

/// Decoded message: field number -> values (UInt64 for varints, Data for length-delimited).
struct ProtoMessage {
    private var fields: [Int: [Any]] = [:]

    func has(_ field: Int) -> Bool { fields[field] != nil }
    func long(_ field: Int, _ fallback: Int64 = 0) -> Int64 {
        (fields[field]?.first as? UInt64).map { Int64(bitPattern: $0) } ?? fallback
    }
    func int(_ field: Int) -> Int { Int(long(field)) }
    func bool(_ field: Int) -> Bool { long(field) != 0 }
    func bytes(_ field: Int) -> Data? { fields[field]?.first as? Data }
    func string(_ field: Int) -> String? { bytes(field).flatMap { String(data: $0, encoding: .utf8) } }
    func message(_ field: Int) -> ProtoMessage? { bytes(field).flatMap { try? ProtoMessage(parsing: $0) } }
    var fieldNumbers: [Int] { fields.keys.sorted() }

    init(parsing raw: Data) throws {
        let data = [UInt8](raw)
        var pos = 0
        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard pos < data.count, shift < 64 else { throw WireError.protocolError("truncated varint") }
                let b = data[pos]
                pos += 1
                result |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { return result }
                shift += 7
            }
        }
        func take(_ n: Int) throws -> Data {
            guard n >= 0, pos + n <= data.count else { throw WireError.protocolError("truncated field") }
            defer { pos += n }
            return Data(data[pos..<pos + n])
        }
        while pos < data.count {
            let key = try varint()
            let field = Int(key >> 3)
            let value: Any
            switch key & 7 {
            case 0: value = try varint()
            case 1: value = try take(8)
            case 2: value = try take(Int(try varint()))
            case 5: value = try take(4)
            default: throw WireError.protocolError("unsupported wire type in field \(field)")
            }
            fields[field, default: []].append(value)
        }
    }
}
