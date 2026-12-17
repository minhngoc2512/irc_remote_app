import SwiftUI
import UIKit

// Android KeyEvent codes.
private let ATV_KEYS: [String: Int] = [
    "POWER": 26, "INPUT": 178, "MUTE": 164, "VOL_UP": 24, "VOL_DOWN": 25,
    "CH_UP": 166, "CH_DOWN": 167, "UP": 19, "DOWN": 20, "LEFT": 21, "RIGHT": 22, "OK": 23,
    "BACK": 4, "HOME": 3, "SETTINGS": 176, "REWIND": 89, "PLAY_PAUSE": 85, "FAST_FORWARD": 90,
    "PREV": 88, "NEXT": 87, "ENTER": 66,
]

private struct TvApp {
    let name: String
    let link: String
    let color: Color
}

// Deep links the TV resolves to an installed app; "market://launch" opens a package directly.
private let ATV_APPS = [
    TvApp(name: "YouTube", link: "https://www.youtube.com", color: Color(hex: 0xFF0033)),
    TvApp(name: "Netflix", link: "https://www.netflix.com/title", color: Color(hex: 0xE50914)),
    TvApp(name: "Spotify", link: "https://open.spotify.com", color: Color(hex: 0x1DB954)),
    TvApp(name: "Prime Video", link: "https://app.primevideo.com", color: Color(hex: 0x00A8E1)),
    TvApp(name: "YouTube Music", link: "market://launch?id=com.google.android.youtube.tvmusic", color: Color(hex: 0xFF4E45)),
]

// MARK: - Add: find the TV, then pair with the code it shows

struct AtvAddView: View {
    private enum Step: Equatable {
        case pick
        case connecting(FoundTv)
        case enterCode(FoundTv)
        case failed(FoundTv, String)
    }

    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var router: Router
    @StateObject private var discovery = AtvDiscovery()
    @State private var step: Step = .pick
    @State private var pairing: AtvPairing?
    @State private var code = ""
    @State private var codeError: String?
    @State private var busy = false
    private let style = DeviceStyle.atv

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch step {
                case .pick:
                    TvPicker(found: discovery.found, searching: discovery.found.isEmpty, searchingText: tr("searching_atv"),
                             ipHint: tr("atv_ip_hint"), style: style,
                             status: { tv in store.find(kind: .atv, host: tv.host) != nil ? tr("already_saved_repair", tv.host) : nil },
                             pick: begin)
                case .connecting(let tv):
                    HStack(spacing: 16) {
                        ProgressView()
                        Text(tr("connecting_to", tv.name)).font(AppFont.body)
                    }
                    .padding(.vertical, 24)
                case .failed(let tv, let message):
                    Text(tr("pair_failed_title")).font(AppFont.headline)
                    Text(message).font(AppFont.body).foregroundStyle(Palette.inkSoft)
                    Text(tr("check_same_wifi")).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft)
                    Button(tr("retry")) { begin(tv) }.buttonStyle(.borderedProminent).tint(style.accent)
                    Button(tr("pick_other_tv")) { step = .pick }
                case .enterCode(let tv):
                    enterCode(tv)
                }
            }
            .padding(16)
        }
        .background(Palette.room.ignoresSafeArea())
        .navigationTitle(tr("atv_tile_title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { discovery.start() }
        .onDisappear {
            discovery.stop()
            pairing?.close()
        }
    }

    private func begin(_ tv: FoundTv) {
        step = .connecting(tv)
        code = ""
        codeError = nil
        pairing?.close()
        Task {
            do {
                let identity = try await Task.detached { try AtvIdentity.load() }.value
                let p = AtvPairing(host: tv.host, identity: identity)
                pairing = p
                try await p.start(clientName: "\(UIDevice.current.name)")
                step = .enterCode(tv)
            } catch {
                step = .failed(tv, (error as? PairingError)?.message ?? "\(tr("cannot_reach_host", tv.host))\n\(error.localizedDescription)")
            }
        }
    }

    @ViewBuilder
    private func enterCode(_ tv: FoundTv) -> some View {
        Text(tr("enter_tv_code")).font(AppFont.headline).padding(.top, 8)
        Text(tr("tv_shows_code", tv.name)).font(AppFont.body).foregroundStyle(Palette.inkSoft)
        TextField("", text: $code)
            .font(.system(size: 32, weight: .semibold, design: .monospaced))
            .kerning(8)
            .multilineTextAlignment(.center)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit { if code.count == 6 { submit(tv) } }
            .onChange(of: code) { _, v in
                let clean = String(v.uppercased().filter { "0123456789ABCDEF".contains($0) }.prefix(6))
                if clean != v { code = clean }
                codeError = nil
            }
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(codeError == nil ? Palette.inkSoft.opacity(0.4) : Palette.power, lineWidth: codeError == nil ? 1 : 2))
        if let codeError { Text(codeError).font(AppFont.bodySmall).foregroundStyle(Palette.power) }
        Button { submit(tv) } label: {
            Text(tr(busy ? "pairing_progress" : "pair")).font(AppFont.label).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(style.accent)
        .disabled(code.count != 6 || busy)
    }

    private func submit(_ tv: FoundTv) {
        guard let p = pairing else {
            codeError = tr("connection_lost_retry")
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await p.finish(code: code)
                p.close()
                pairing = nil
                let device = store.addNetwork(name: tv.name, kind: .atv, host: tv.host)
                AtvRemote.of(host: tv.host).disconnect() // drop a session that failed before pairing
                router.reset(to: [.remote(device)])
            } catch {
                codeError = (error as? PairingError)?.message ?? error.localizedDescription
            }
        }
    }
}

// MARK: - Remote

struct AtvRemoteView: View {
    let device: NetDevice
    @StateObject private var holder: AtvHolder
    @AppStorage("navMode") private var navMode: NavMode = .keys
    @EnvironmentObject private var router: Router
    @Environment(\.scenePhase) private var scenePhase
    private let style = DeviceStyle.atv

    init(device: NetDevice) {
        self.device = device
        _holder = StateObject(wrappedValue: AtvHolder(host: device.host))
    }

    var body: some View {
        let client = holder.client
        RemoteFrame(title: device.name, subtitle: "Android TV · \(device.host)") {
            AtvBanner(client: client) { router.push(.atvAdd) }
        } content: {
            HStack(spacing: 10) {
                PowerKey()
                Spacer()
                KeyButton(key: .of("INPUT"), circle: true).frame(width: 52, height: 52)
                KeyButton(key: .of("MUTE"), circle: true).frame(width: 52, height: 52)
            }
            NavModeSwitch(mode: $navMode, accent: style.accent)
            if navMode == .keys {
                DPad(accent: style.accent)
            } else {
                SwipePad(accent: style.accent)
            }
            HStack(spacing: 12) {
                HRocker(caption: tr("volume"), down: "VOL_DOWN", up: "VOL_UP", symbol: "speaker.wave.2.fill")
                HRocker(caption: tr("channel_short"), down: "CH_DOWN", up: "CH_UP")
            }
            AtvVolumeText(client: client)
            TalkButton(client: client, accent: style.accent)
            KeyRow(keys: ["BACK", "HOME", "SETTINGS"])
            KeyRow(keys: ["PREV", "REWIND", "PLAY_PAUSE", "FAST_FORWARD", "NEXT"])
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("open_app")).font(AppFont.titleSmall).foregroundStyle(Palette.inkSoft)
                FlowLayout {
                    ForEach(ATV_APPS, id: \.name) { app in
                        Chip(title: app.name, dot: app.color) { client.launchApp(app.link) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AtvTypeField(client: client)
        }
        .environment(\.keyAction, KeyAction { key in
            if let code = ATV_KEYS[key] { client.sendKey(code) }
        })
        // Hold the connection only while this screen is visible and the app is in front: the TV
        // routes keyboard events to the newest session, so a stale one must not linger.
        .onAppear { holder.setActive(true) }
        .onDisappear { holder.setActive(false) }
        .onChange(of: scenePhase) { _, phase in holder.setActive(phase == .active) }
    }
}

/// Holds the shared client and its acquire/release balance for one screen.
@MainActor
final class AtvHolder: ObservableObject {
    let client: AtvRemote
    private var held = false

    init(host: String) { client = AtvRemote.of(host: host) }

    func setActive(_ active: Bool) {
        if active && !held {
            held = true
            client.acquire()
        } else if !active && held {
            held = false
            client.release()
        }
    }
}

private struct AtvVolumeText: View {
    @ObservedObject var client: AtvRemote

    var body: some View {
        // Boxes that pass audio over HDMI report 0/0: nothing useful to show.
        if let v = client.volume, v.max > 0 {
            Text(v.muted ? tr("muted") : tr("volume_level_of", v.level, v.max))
                .font(AppFont.labelSmall).foregroundStyle(Palette.inkSoft)
        }
    }
}

private struct AtvBanner: View {
    @ObservedObject var client: AtvRemote
    let repair: () -> Void

    var body: some View {
        switch client.state {
        case .connected:
            EmptyView()
        case .idle, .connecting:
            Banner(text: tr("connecting_tv"), detail: client.lastError)
        case .unreachable:
            Banner(text: tr("atv_unreachable"), detail: client.lastError, color: Palette.power)
        case .notPaired:
            Banner(text: tr("atv_not_paired"), detail: client.lastError, color: Palette.power, action: (tr("pair_again"), repair))
        }
    }
}

/// The TV field mirrors this one once the user types: every change replaces the TV text.
private struct AtvTypeField: View {
    @ObservedObject var client: AtvRemote
    @State private var text = ""
    @State private var edited = false

    var body: some View {
        TypeField(text: $text, enterLabel: tr("enter_on_tv"),
                  hint: tr(client.textFieldOpen ? "tv_field_open" : "tv_field_closed"),
                  hintColor: client.textFieldOpen ? Palette.ok : Palette.inkSoft) {
            client.sendKey(ATV_KEYS["ENTER"]!)
        }
        .onChange(of: text) { _, _ in edited = true }
        .task(id: text) {
            guard edited else { return } // don't wipe what is already on the TV
            try? await Task.sleep(nanoseconds: 150_000_000)
            if !Task.isCancelled { client.sendText(text) }
        }
    }
}

/// Swipe pad like the Google TV app: the protocol has no pointer events, so a drag is turned
/// into D-pad steps (one per 44 pt of travel along the dominant axis) and a tap presses OK.
private struct SwipePad: View {
    let accent: Color
    @Environment(\.keyAction) private var action
    @State private var last: CGSize = .zero
    @State private var acc: CGSize = .zero
    @State private var lastSymbol: String?
    @State private var flash = false
    private let step: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: 32, style: .continuous)
            .fill(Palette.groove)
            .frame(height: 250)
            .overlay {
                VStack(spacing: 14) {
                    Circle().fill(accent.opacity(flash ? 0.6 : 0.12))
                        .frame(width: 64, height: 64)
                        .overlay {
                            if let lastSymbol {
                                Image(systemName: lastSymbol).font(.system(size: 28, weight: .bold)).foregroundStyle(accent)
                            } else {
                                Text("OK").font(AppFont.titleMedium).foregroundStyle(accent)
                            }
                        }
                    Text(tr("swipe_hint")).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { g in
                        acc.width += g.translation.width - last.width
                        acc.height += g.translation.height - last.height
                        last = g.translation
                        while abs(acc.width) >= step || abs(acc.height) >= step {
                            if abs(acc.width) > abs(acc.height) {
                                press(acc.width > 0 ? "RIGHT" : "LEFT", acc.width > 0 ? "chevron.right" : "chevron.left")
                                acc = CGSize(width: acc.width - step * (acc.width > 0 ? 1 : -1), height: 0)
                            } else {
                                press(acc.height > 0 ? "DOWN" : "UP", acc.height > 0 ? "chevron.down" : "chevron.up")
                                acc = CGSize(width: 0, height: acc.height - step * (acc.height > 0 ? 1 : -1))
                            }
                        }
                    }
                    .onEnded { _ in
                        last = .zero
                        acc = .zero
                    }
            )
            .simultaneousGesture(TapGesture().onEnded { press("OK", nil) })
    }

    private func press(_ key: String, _ symbol: String?) {
        action.press(key)
        Haptics.tap()
        lastSymbol = symbol
        flash = true
        withAnimation(.easeOut(duration: 0.45)) { flash = false }
    }
}
