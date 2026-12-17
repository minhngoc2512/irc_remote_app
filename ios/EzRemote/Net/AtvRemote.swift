import Foundation
import UIKit

/// Control connection on port 6466 (remotemessage.proto). The TV opens with remote_configure,
/// we answer with our features, then it pings every few seconds; keys are RemoteKeyInject
/// with Android KeyEvent codes.
@MainActor
final class AtvRemote: ObservableObject {
    enum State { case idle, connecting, connected, notPaired, unreachable }

    struct Volume: Equatable { let level: Int, max: Int, muted: Bool }

    enum Direction: Int64 { case startLong = 1, endLong = 2, short = 3 }

    let host: String
    private let port: UInt16

    @Published private(set) var state: State = .idle
    @Published private(set) var volume: Volume?
    /// Last connection error, shown under the status so failures can be diagnosed on the phone.
    @Published private(set) var lastError: String?
    @Published private(set) var currentApp: String?
    /// True while the TV reports a focused text field to this connection (IME messages).
    @Published private(set) var textFieldOpen = false

    private var wire: Wire?
    private var loop: Task<Void, Never>?
    private var holders = 0
    private var idleClose: Task<Void, Never>?
    private var voiceBegin: CheckedContinuation<Int64?, Never>?
    private var voiceRequest = 0

    // PING | KEY | IME | VOICE | POWER | VOLUME | APP_LINK
    private static let features: Int64 = 1 | 2 | 4 | 8 | 32 | 64 | 512
    private static let idleCloseSeconds: UInt64 = 15
    static let keycodeSearch = 84
    private static let voiceChunkMin = 8 * 1024
    private static let voiceChunkMax = 20 * 1024

    private static var clients: [String: AtvRemote] = [:]

    /// One shared connection per TV, so the home screen and the remote reuse it.
    static func of(host: String) -> AtvRemote {
        if let c = clients[host] { return c }
        let c = AtvRemote(host: host)
        clients[host] = c
        return c
    }

    private init(host: String, port: UInt16 = 6466) {
        self.host = host
        self.port = port
    }

    // MARK: Lifetime: connected only while a screen holds the client, or briefly after a one-off send.

    func acquire() {
        holders += 1
        idleClose?.cancel()
        connect()
    }

    func release() {
        holders = max(0, holders - 1)
        scheduleIdleClose()
    }

    private func scheduleIdleClose() {
        guard holders == 0 else { return }
        idleClose?.cancel()
        idleClose = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.idleCloseSeconds * 1_000_000_000)
            guard !Task.isCancelled, let self, self.holders == 0 else { return }
            self.disconnect()
        }
    }

    /// Opens the connection if needed; safe to call repeatedly.
    func connect() {
        if loop != nil { return }
        loop = Task { [weak self] in
            var attempt = 0
            var rejected = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.state = .connecting
                let outcome = await self.session()
                if Task.isCancelled { break }
                if let error = outcome.error {
                    self.lastError = error.localizedDescription
                    // A TV that has not paired with our certificate fails the TLS handshake or
                    // hangs up before saying anything; an unreachable one never accepts TCP.
                    if (error as? WireError)?.isTLS == true || (outcome.opened && !outcome.talked) { rejected += 1 }
                    if rejected >= 2 {
                        self.state = .notPaired
                        self.loop = nil
                        return
                    }
                }
                if outcome.talked { attempt = 0 }
                attempt += 1
                self.state = attempt > 2 ? .unreachable : .connecting
                try? await Task.sleep(nanoseconds: attempt < 3 ? 1_000_000_000 : 5_000_000_000)
            }
        }
    }

    func disconnect() {
        textFieldOpen = false
        loop?.cancel()
        loop = nil
        wire?.close()
        wire = nil
        state = .idle
    }

    @discardableResult
    func sendKey(_ keyCode: Int, _ direction: Direction = .short) -> Bool {
        write(proto { $0.message(10) { $0.varint(1, Int64(keyCode)); $0.varint(2, direction.rawValue) } })
    }

    /// Opens an app by deep link, e.g. "https://www.youtube.com" or "market://launch?id=<package>".
    func launchApp(_ link: String) {
        write(proto { $0.message(90) { $0.string(1, link) } })
    }

    /// Sets the whole content of the text field focused on the TV. Mi Box only accepts the zeroed
    /// counters / insert=0 / position 11 form (see the Android client).
    func sendText(_ text: String) {
        write(proto {
            $0.message(21) {
                $0.varint(1, 0)
                $0.varint(2, 0)
                $0.message(3) {
                    $0.varint(1, 0)
                    $0.message(2) { $0.varint(1, 11); $0.varint(2, 11); $0.string(3, text) }
                }
            }
        })
    }

    // MARK: Voice: the TV's assistant listens to audio streamed from the phone

    /// Presses SEARCH, waits for the TV's remote_voice_begin and echoes it back. Returns the
    /// session id, or nil if the TV did not open one.
    func startVoice() async -> Int64? {
        completeVoiceBegin(nil) // a previous request still waiting
        voiceRequest += 1
        let request = voiceRequest
        let id: Int64? = await withCheckedContinuation { cont in
            voiceBegin = cont
            sendKey(Self.keycodeSearch)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if self?.voiceRequest == request { self?.completeVoiceBegin(nil) }
            }
        }
        if let id { write(proto { $0.message(30) { $0.varint(1, id) } }) }
        return id
    }

    private func completeVoiceBegin(_ id: Int64?) {
        voiceBegin?.resume(returning: id)
        voiceBegin = nil
    }

    /// PCM 16-bit mono 8 kHz; pieces are split/padded to the sizes the TV accepts.
    func sendVoice(_ session: Int64, _ pcm: Data) {
        var i = pcm.startIndex
        while i < pcm.endIndex {
            var piece = Data(pcm[i..<min(i + Self.voiceChunkMax, pcm.endIndex)])
            if piece.count < Self.voiceChunkMin { piece.append(Data(count: Self.voiceChunkMin - piece.count)) }
            write(proto { $0.message(31) { $0.varint(1, session); $0.bytes(2, piece) } })
            i += Self.voiceChunkMax
        }
    }

    func endVoice(_ session: Int64) {
        write(proto { $0.message(32) { $0.varint(1, session) } })
    }

    @discardableResult
    private func write(_ body: Data) -> Bool {
        if state != .connected { connect() }
        scheduleIdleClose()
        if state == .connected, let wire {
            wire.send(body)
            return true
        }
        // Give a fresh connection a moment to finish its handshake before dropping the key.
        Task { [weak self] in
            for _ in 0..<60 {
                guard let self else { return }
                if self.state == .connected, let w = self.wire {
                    w.send(body)
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        return true
    }

    private struct Outcome {
        var opened = false
        var talked = false
        var error: Error?
    }

    private func session() async -> Outcome {
        var outcome = Outcome()
        let identity: AtvIdentity
        do {
            identity = try await Task.detached { try AtvIdentity.load() }.value
        } catch {
            outcome.error = error
            return outcome
        }
        let w = Wire(host: host, port: port, tls: identity.tlsOptions())
        wire = w
        defer {
            w.close()
            if wire === w { wire = nil }
        }
        do {
            try await w.open(timeout: 5)
            outcome.opened = true
            while !Task.isCancelled {
                let raw = try await w.readFrame(timeout: 20) // the TV pings about every 5 s
                let msg = try ProtoMessage(parsing: raw)
                outcome.talked = true
                lastError = nil
                handle(msg, on: w)
            }
        } catch {
            outcome.error = error
        }
        return outcome
    }

    private func handle(_ msg: ProtoMessage, on w: Wire) {
        if msg.has(1) { // remote_configure: answer with the features both sides support
            let supported = msg.message(1)?.long(1) ?? Self.features
            w.send(proto {
                $0.message(1) {
                    $0.varint(1, Self.features & supported)
                    $0.message(2) {
                        $0.string(1, UIDevice.current.model)
                        $0.string(2, "Apple")
                        $0.varint(3, 1)
                        $0.string(4, "1")
                        $0.string(5, "atvremote")
                        $0.string(6, "1.0.0")
                    }
                }
            })
        } else if msg.has(2) { // remote_set_active
            w.send(proto { $0.message(2) { $0.varint(1, Self.features) } })
            state = .connected
        } else if msg.has(8) { // ping
            let id = msg.message(8)?.long(1) ?? 0
            w.send(proto { $0.message(9) { $0.varint(1, id) } })
        } else if msg.has(50), let v = msg.message(50) {
            volume = Volume(level: v.int(7), max: v.int(6), muted: v.bool(8))
        } else if msg.has(20), let ime = msg.message(20) {
            currentApp = ime.message(1)?.string(12)
            textFieldOpen = ime.has(2)
        } else if msg.has(40) {
            state = .connected
        } else if msg.has(30) {
            completeVoiceBegin(msg.message(30)?.long(1) ?? 0)
        } else if msg.has(22) || msg.has(21) {
            textFieldOpen = true
        }
    }
}
