import Foundation
import Network
import Security

/// The app's client certificate for Android TV Remote v2. The TV remembers this
/// certificate after pairing, so it is created once (RSA 2048, self-signed, 10 years)
/// and kept in the keychain.
final class AtvIdentity: @unchecked Sendable {
    let identity: SecIdentity
    /// Big-endian modulus and exponent of our public key, for the pairing secret.
    let modulus: Data
    let exponent: Data

    private init(identity: SecIdentity) throws {
        self.identity = identity
        var key: SecKey?
        SecIdentityCopyPrivateKey(identity, &key)
        guard let key, let pub = SecKeyCopyPublicKey(key),
              let pkcs1 = SecKeyCopyExternalRepresentation(pub, nil) as Data?,
              let parts = RsaPublicKey(pkcs1: pkcs1) else {
            throw WireError.protocolError("unreadable client key")
        }
        modulus = parts.modulus
        exponent = parts.exponent
    }

    private static let label = "EzRemote ATV identity"
    private static let tag = Data("com.minhngoc.ezremote.atv.key".utf8)
    private static var cached: AtvIdentity?
    private static let lock = NSLock()

    /// Loads the stored identity or creates one. Slow the first time (key generation): call off the main thread.
    static func load() throws -> AtvIdentity {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        if let found = findIdentity() {
            cached = try AtvIdentity(identity: found)
            return cached!
        }
        // Start clean: a half-written pair from an earlier attempt would shadow the new one.
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: tag] as CFDictionary)
        SecItemDelete([kSecClass: kSecClassCertificate, kSecAttrLabel: label] as CFDictionary)

        var error: Unmanaged<CFError>?
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: tag,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ] as [CFString: Any],
        ]
        guard let privateKey = SecKeyCreateRandomKey(attrs as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              let pkcs1 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw WireError.protocolError("key generation failed: \(error?.takeRetainedValue().localizedDescription ?? "?")")
        }
        let der = try selfSignedCertificate(pkcs1PublicKey: pkcs1, key: privateKey, commonName: "atvremote")
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else {
            throw WireError.protocolError("certificate encoding failed")
        }
        let status = SecItemAdd([
            kSecClass: kSecClassCertificate,
            kSecValueRef: cert,
            kSecAttrLabel: label,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ] as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem, let found = findIdentity() else {
            throw WireError.protocolError("keychain error \(status)")
        }
        cached = try AtvIdentity(identity: found)
        return cached!
    }

    /// The keychain pairs our certificate with its private key into an identity.
    private static func findIdentity() -> SecIdentity? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassIdentity,
            kSecAttrLabel: label,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ] as CFDictionary, &result)
        guard status == errSecSuccess, let result else { return nil }
        return (result as! SecIdentity)
    }

    /// TLS options presenting our certificate. TVs use self-signed server certificates, so any is
    /// accepted; [peerKey] receives the server's RSA public key (needed by pairing).
    func tlsOptions(peerKey: ((RsaPublicKey) -> Void)? = nil) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        let sec = options.securityProtocolOptions
        if let id = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(sec, id)
        }
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_verify_block(sec, { _, trust, complete in
            if let peerKey {
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                if let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                   let first = chain.first,
                   let key = SecCertificateCopyKey(first),
                   let raw = SecKeyCopyExternalRepresentation(key, nil) as Data?,
                   let parsed = RsaPublicKey(pkcs1: raw) {
                    peerKey(parsed)
                }
            }
            complete(true)
        }, DispatchQueue.global())
        return options
    }

    // MARK: - Minimal DER encoding of an X.509 v3 certificate (RFC 5280)

    private static func selfSignedCertificate(pkcs1PublicKey: Data, key: SecKey, commonName: String) throws -> Data {
        let sha256WithRsa = DER.seq(DER.oid([1, 2, 840, 113549, 1, 1, 11]), Data([0x05, 0x00]))
        let rsaEncryption = DER.seq(DER.oid([1, 2, 840, 113549, 1, 1, 1]), Data([0x05, 0x00]))
        let spki = DER.seq(rsaEncryption, DER.tlv(0x03, Data([0]) + pkcs1PublicKey))
        let name = DER.seq(DER.set(DER.seq(DER.oid([2, 5, 4, 3]), DER.tlv(0x0C, Data(commonName.utf8)))))
        let now = Date()
        let validity = DER.seq(DER.utcTime(now.addingTimeInterval(-86_400)), DER.utcTime(now.addingTimeInterval(3650 * 86_400)))
        let tbs = DER.seq(
            DER.tlv(0xA0, DER.integer(2)), // version: v3
            DER.integer(Int64(now.timeIntervalSince1970 * 1000)),
            sha256WithRsa,
            name,
            validity,
            name,
            spki
        )
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, tbs as CFData, &error) as Data? else {
            throw WireError.protocolError("signing failed: \(error?.takeRetainedValue().localizedDescription ?? "?")")
        }
        return DER.seq(tbs, sha256WithRsa, DER.tlv(0x03, Data([0]) + signature))
    }
}

/// RSA public key parts from PKCS#1 `RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }`.
/// Both without leading zero bytes, as the reference client hashes them.
struct RsaPublicKey {
    let modulus: Data
    let exponent: Data

    init?(pkcs1: Data) {
        var reader = DER.Reader(Array(pkcs1))
        guard let seq = reader.next(), seq.tag == 0x30 else { return nil }
        var inner = DER.Reader(seq.value)
        guard let n = inner.next(), n.tag == 0x02, let e = inner.next(), e.tag == 0x02 else { return nil }
        modulus = Data(n.value.drop(while: { $0 == 0 }))
        exponent = Data(e.value.drop(while: { $0 == 0 }))
    }
}

enum DER {
    static func tlv(_ tag: UInt8, _ value: Data) -> Data {
        var out = Data([tag])
        let n = value.count
        if n < 0x80 {
            out.append(UInt8(n))
        } else if n < 0x100 {
            out.append(contentsOf: [0x81, UInt8(n)])
        } else {
            out.append(contentsOf: [0x82, UInt8(n >> 8), UInt8(n & 0xFF)])
        }
        out.append(value)
        return out
    }

    static func seq(_ parts: Data...) -> Data { tlv(0x30, parts.reduce(Data(), +)) }
    static func set(_ parts: Data...) -> Data { tlv(0x31, parts.reduce(Data(), +)) }

    /// Two's-complement big-endian, minimal length, as BigInteger.toByteArray().
    static func integer(_ v: Int64) -> Data {
        var bytes = withUnsafeBytes(of: v.bigEndian) { Array($0) }
        while bytes.count > 1 && ((bytes[0] == 0 && bytes[1] & 0x80 == 0) || (bytes[0] == 0xFF && bytes[1] & 0x80 != 0)) {
            bytes.removeFirst()
        }
        return tlv(0x02, Data(bytes))
    }

    static func oid(_ arcs: [UInt64]) -> Data {
        var out = Data([UInt8(arcs[0] * 40 + arcs[1])])
        for arc in arcs.dropFirst(2) {
            var chunks: [UInt8] = []
            var v = arc
            repeat {
                chunks.append(UInt8(v & 0x7F))
                v >>= 7
            } while v > 0
            for (i, c) in chunks.reversed().enumerated() {
                out.append(i < chunks.count - 1 ? c | 0x80 : c)
            }
        }
        return tlv(0x06, out)
    }

    static func utcTime(_ date: Date) -> Data {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(0x17, Data(fmt.string(from: date).utf8))
    }

    struct Reader {
        private let bytes: [UInt8]
        private var pos = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }

        mutating func next() -> (tag: UInt8, value: [UInt8])? {
            guard pos + 2 <= bytes.count else { return nil }
            let tag = bytes[pos]
            var len = Int(bytes[pos + 1])
            pos += 2
            if len & 0x80 != 0 {
                let count = len & 0x7F
                guard count <= 4, pos + count <= bytes.count else { return nil }
                len = 0
                for _ in 0..<count {
                    len = (len << 8) | Int(bytes[pos])
                    pos += 1
                }
            }
            guard pos + len <= bytes.count else { return nil }
            defer { pos += len }
            return (tag, Array(bytes[pos..<pos + len]))
        }
    }
}
