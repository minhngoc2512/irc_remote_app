import AVFoundation
import SwiftUI

/// Streams the microphone to the TV's assistant as PCM 16-bit mono 8 kHz.
@MainActor
final class VoiceStreamer: ObservableObject {
    enum State { case idle, opening, listening }

    @Published private(set) var state: State = .idle
    @Published var notice: String?

    private let engine = AVAudioEngine()
    private var pending = Data()
    private var session: Int64?
    private weak var client: AtvRemote?
    private var stopTimer: Task<Void, Never>?

    private static let sendBytes = 8 * 1024 // ~0.5 s per voice payload
    private static let maxTalkSeconds: UInt64 = 10
    nonisolated private static let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 8_000, channels: 1, interleaved: true)!

    /// Tap to start, tap again (or wait 10 s) to send.
    func toggle(_ client: AtvRemote) {
        if state != .idle {
            finish()
            return
        }
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined:
            AVAudioApplication.requestRecordPermission { granted in
                Task { @MainActor in if granted { self.notice = tr("mic_granted") } }
            }
            return
        case .denied:
            notice = tr("mic_denied")
            return
        default:
            break
        }
        self.client = client
        state = .opening
        Task {
            guard let id = await client.startVoice() else {
                state = .idle
                notice = tr("tv_no_assistant")
                return
            }
            session = id
            do {
                try startCapture()
                state = .listening
                stopTimer = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: Self.maxTalkSeconds * 1_000_000_000)
                    if !Task.isCancelled { self?.finish() }
                }
            } catch {
                notice = error.localizedDescription
                finish()
            }
        }
    }

    private func startCapture() throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement)
        try audio.setActive(true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: format, to: Self.target) else {
            throw NSError(domain: "EzRemote", code: 1, userInfo: [NSLocalizedDescriptionKey: "audio format \(format)"])
        }
        pending = Data()
        input.installTap(onBus: 0, bufferSize: 2048, format: format, block: Self.tap(converter) { [weak self] pcm in
            Task { @MainActor in self?.append(pcm) }
        })
        engine.prepare()
        try engine.start()
    }

    /// The tap block runs on the audio thread, so it is built outside the main actor.
    nonisolated private static func tap(_ converter: AVAudioConverter, deliver: @escaping @Sendable (Data) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let pcm = convert(buffer, with: converter) { deliver(pcm) }
        }
    }

    /// Runs on the audio thread.
    nonisolated private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> Data? {
        let ratio = Self.target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.target, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.int16ChannelData else { return nil }
        return Data(bytes: ch[0], count: Int(out.frameLength) * 2)
    }

    private func append(_ pcm: Data) {
        guard state == .listening, let session, let client else { return }
        pending.append(pcm)
        if pending.count >= Self.sendBytes {
            client.sendVoice(session, pending)
            pending = Data()
        }
    }

    private func finish() {
        stopTimer?.cancel()
        if engine.isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let session, let client {
            if !pending.isEmpty { client.sendVoice(session, pending) }
            client.endVoice(session)
        }
        pending = Data()
        session = nil
        state = .idle
    }
}

struct TalkButton: View {
    @ObservedObject var client: AtvRemote
    @StateObject private var voice = VoiceStreamer()
    let accent: Color

    var body: some View {
        Button {
            Haptics.tap()
            voice.toggle(client)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "mic.fill").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(voice.state == .idle ? accent : .white)
                Text(label).font(AppFont.label)
                    .foregroundStyle(voice.state == .idle ? Palette.ink : .white)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Capsule().fill(voice.state == .idle ? Palette.key : accent))
            .scaleEffect(voice.state == .listening ? 1.03 : 1)
            .animation(voice.state == .listening ? .easeInOut(duration: 0.6).repeatForever() : .default, value: voice.state)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("talk_to_tv"))
        .alert(voice.notice ?? "", isPresented: Binding(get: { voice.notice != nil }, set: { if !$0 { voice.notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private var label: String {
        switch voice.state {
        case .idle: return tr("tap_to_talk")
        case .opening: return tr("opening_assistant")
        case .listening: return tr("listening_tap_send")
        }
    }
}
