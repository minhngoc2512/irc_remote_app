import SwiftUI

// webOS button names sent on the pointer socket.
private let WEBOS_KEYS: [String: String] = [
    "MUTE": "MUTE", "VOL_UP": "VOLUMEUP", "VOL_DOWN": "VOLUMEDOWN", "CH_UP": "CHANNELUP", "CH_DOWN": "CHANNELDOWN",
    "UP": "UP", "DOWN": "DOWN", "LEFT": "LEFT", "RIGHT": "RIGHT", "OK": "ENTER", "BACK": "BACK", "HOME": "HOME",
    "SETTINGS": "MENU", "EXIT": "EXIT", "REWIND": "REWIND", "PLAY": "PLAY", "PAUSE": "PAUSE", "STOP": "STOP",
    "FAST_FORWARD": "FASTFORWARD", "RED": "RED", "GREEN": "GREEN", "YELLOW": "YELLOW", "BLUE": "BLUE",
]

// MARK: - Add: find the TV, accept the prompt on it

struct WebOsAddView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var router: Router
    @StateObject private var discovery = WebOsDiscovery()
    @State private var picked: FoundTv?
    private let style = DeviceStyle.webos

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let tv = picked {
                    WebOsPairing(tv: tv) { picked = nil }
                } else {
                    TvPicker(found: discovery.found, searching: discovery.scanning,
                             searchingText: tr(discovery.scanning ? "searching_webos" : "ios_webos_none"),
                             ipHint: tr("webos_ip_hint"), style: style,
                             status: { tv in store.find(kind: .webos, host: tv.host) != nil ? tr("already_saved", tv.host) : nil },
                             pick: { tv in
                                 // Already saved: open its remote instead of adding a second copy.
                                 if let existing = store.find(kind: .webos, host: tv.host) {
                                     router.reset(to: [.remote(existing)])
                                 } else {
                                     discovery.stop()
                                     picked = tv
                                 }
                             },
                             rescan: {
                                 discovery.stop()
                                 discovery.start()
                             })
                }
            }
            .padding(16)
        }
        .background(Palette.room.ignoresSafeArea())
        .navigationTitle(tr("webos_tile_title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if picked == nil { discovery.start() } }
        .onDisappear { discovery.stop() }
    }
}

private struct WebOsPairing: View {
    let tv: FoundTv
    let pickOther: () -> Void
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var router: Router
    @StateObject private var holder: WebOsHolder
    private let style = DeviceStyle.webos

    init(tv: FoundTv, pickOther: @escaping () -> Void) {
        self.tv = tv
        self.pickOther = pickOther
        _holder = StateObject(wrappedValue: WebOsHolder(host: tv.host))
    }

    var body: some View {
        WebOsPairingState(client: holder.client, tv: tv, pickOther: pickOther) { name in
            let device = store.addNetwork(name: name, kind: .webos, host: tv.host)
            router.reset(to: [.remote(device)])
        }
        .onAppear { holder.setActive(true) }
        .onDisappear { holder.setActive(false) }
    }
}

private struct WebOsPairingState: View {
    @ObservedObject var client: WebOsClient
    let tv: FoundTv
    let pickOther: () -> Void
    let paired: (String) -> Void

    var body: some View {
        Group {
            switch client.state {
            case .waitingForApproval:
                Text(tr("accept_on_tv")).font(AppFont.headline).padding(.top, 8)
                Text(tr("webos_prompt_body", tv.name)).font(AppFont.body).foregroundStyle(Palette.inkSoft)
                ProgressView().padding(.top, 8)
            case .rejected, .unreachable:
                Text(tr(client.state == .rejected ? "tv_refused" : "cannot_connect_tv")).font(AppFont.headline)
                if let e = client.lastError { Text(e).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft) }
                Button(tr("retry")) {
                    client.disconnect()
                    Task {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        client.connect()
                    }
                }
                .buttonStyle(.borderedProminent).tint(DeviceStyle.webos.accent)
                Button(tr("pick_other_tv"), action: pickOther)
            default:
                HStack(spacing: 16) {
                    ProgressView()
                    Text(tr("connecting_to", tv.name)).font(AppFont.body)
                }
                .padding(.vertical, 24)
            }
        }
        .onChange(of: client.state) { _, state in
            guard state == .connected else { return }
            Task {
                // The sweep only knows the address; the TV reports its model right after connecting.
                try? await Task.sleep(nanoseconds: 400_000_000)
                let name = tv.name.hasPrefix("TV LG") ? (client.modelName.map { "LG \($0)" } ?? tv.name) : tv.name
                paired(name)
            }
        }
    }
}

@MainActor
final class WebOsHolder: ObservableObject {
    let client: WebOsClient
    private var held = false

    init(host: String) { client = WebOsClient.of(host: host) }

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

// MARK: - Remote

struct WebOsRemoteView: View {
    let device: NetDevice
    @StateObject private var holder: WebOsHolder
    @AppStorage("navMode") private var navMode: NavMode = .keys
    @Environment(\.scenePhase) private var scenePhase
    @State private var showInputs = false
    @State private var notice: String?
    private let style = DeviceStyle.webos

    init(device: NetDevice) {
        self.device = device
        _holder = StateObject(wrappedValue: WebOsHolder(host: device.host))
    }

    var body: some View {
        let client = holder.client
        RemoteFrame(title: device.name, subtitle: "LG webOS · \(device.host)") {
            WebOsBanner(client: client)
        } content: {
            HStack(spacing: 10) {
                PowerKey()
                Spacer()
                Button {
                    Haptics.tap()
                    showInputs = true
                } label: {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 19, weight: .semibold))
                }
                .buttonStyle(KeyStyle(shape: AnyShape(Circle())))
                .frame(width: 52, height: 52)
                .accessibilityLabel(tr("input_source"))
                KeyButton(key: .of("MUTE"), circle: true).frame(width: 52, height: 52)
            }
            NavModeSwitch(mode: $navMode, accent: style.accent)
            if navMode == .keys {
                DPad(accent: style.accent)
            } else {
                MousePad(client: client, accent: style.accent)
            }
            HStack(spacing: 12) {
                HRocker(caption: tr("volume"), down: "VOL_DOWN", up: "VOL_UP", symbol: "speaker.wave.2.fill")
                HRocker(caption: tr("channel_short"), down: "CH_DOWN", up: "CH_UP")
            }
            WebOsVolumeText(client: client)
            KeyRow(keys: ["BACK", "HOME", "SETTINGS", "EXIT"])
            KeyRow(keys: ["REWIND", "PLAY", "PAUSE", "STOP", "FAST_FORWARD"])
            KeyRow(keys: ["RED", "GREEN", "YELLOW", "BLUE"], height: 36)
            WebOsApps(client: client)
            WebOsTypeField(client: client)
        }
        .environment(\.keyAction, KeyAction { key in
            if key == "POWER" {
                // Off over the socket, on with Wake-on-LAN when the TV is unreachable.
                if client.state == .connected {
                    client.powerOff()
                } else if !client.powerOn() {
                    notice = tr("ios_wol_unknown")
                }
            } else if let name = WEBOS_KEYS[key] {
                client.button(name)
            }
        })
        .sheet(isPresented: $showInputs) { InputPicker(client: client) }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onAppear { holder.setActive(true) }
        .onDisappear { holder.setActive(false) }
        .onChange(of: scenePhase) { _, phase in holder.setActive(phase == .active) }
    }
}

private struct WebOsVolumeText: View {
    @ObservedObject var client: WebOsClient

    var body: some View {
        if let v = client.volume {
            Text(v.muted ? tr("muted") : tr("volume_level", v.level)).font(AppFont.labelSmall).foregroundStyle(Palette.inkSoft)
        }
    }
}

private struct WebOsApps: View {
    @ObservedObject var client: WebOsClient

    var body: some View {
        if !client.apps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("tv_apps")).font(AppFont.titleSmall).foregroundStyle(Palette.inkSoft)
                FlowLayout {
                    ForEach(client.apps.prefix(16)) { app in
                        Chip(title: app.title) { client.launch(app.id) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct WebOsBanner: View {
    @ObservedObject var client: WebOsClient

    var body: some View {
        switch client.state {
        case .connected:
            EmptyView()
        case .idle, .connecting:
            Banner(text: tr("connecting_tv"), detail: client.lastError)
        case .waitingForApproval:
            Banner(text: tr("webos_waiting"), detail: client.lastError, color: Palette.power)
        case .rejected:
            Banner(text: tr("webos_rejected"), detail: client.lastError, color: Palette.power)
        case .unreachable:
            Banner(text: tr("webos_unreachable"), detail: client.lastError, color: Palette.power)
        }
    }
}

/// Real mouse cursor (webOS pointer socket): drag moves it, tap clicks, the strip on the right scrolls.
private struct MousePad: View {
    let client: WebOsClient
    let accent: Color
    @State private var last: CGSize = .zero
    @State private var scrollAcc: CGFloat = 0
    @State private var scrollLast: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(Palette.groove)
                .overlay {
                    VStack(spacing: 10) {
                        Image(systemName: "cursorarrow").font(.system(size: 32, weight: .semibold)).foregroundStyle(accent)
                        Text(tr("mouse_hint")).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft)
                            .multilineTextAlignment(.center).padding(.horizontal, 12)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { g in
                            let dx = g.translation.width - last.width
                            let dy = g.translation.height - last.height
                            last = g.translation
                            client.move(dx: Int((dx * 1.6).rounded()), dy: Int((dy * 1.6).rounded()))
                        }
                        .onEnded { _ in last = .zero }
                )
                .simultaneousGesture(TapGesture().onEnded {
                    Haptics.tap()
                    client.click()
                })
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Palette.groove)
                .frame(width: 44)
                .overlay(Text(tr("scroll")).font(AppFont.labelSmall).foregroundStyle(Palette.inkSoft).rotationEffect(.degrees(-90)).fixedSize())
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { g in
                            scrollAcc += g.translation.height - scrollLast
                            scrollLast = g.translation.height
                            while abs(scrollAcc) >= 24 {
                                client.scroll(dx: 0, dy: scrollAcc > 0 ? 1 : -1)
                                scrollAcc -= 24 * (scrollAcc > 0 ? 1 : -1)
                            }
                        }
                        .onEnded { _ in
                            scrollAcc = 0
                            scrollLast = 0
                        }
                )
        }
        .frame(height: 250)
    }
}

/// Mirrors the phone field into the TV's focused text field. webOS IME only inserts at the
/// cursor and deletes backwards, so each change is sent as "delete what differs, insert the rest".
private struct WebOsTypeField: View {
    let client: WebOsClient
    @State private var text = ""
    @State private var sent = ""

    var body: some View {
        TypeField(text: $text, enterLabel: tr("lg_enter"), hint: tr("lg_type_hint")) { client.sendEnter() }
            .task(id: text) {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                let common = sent.commonPrefix(with: text).count
                if sent.count > common { client.deleteCharacters(sent.count - common) }
                if text.count > common { client.insertText(String(text.dropFirst(common))) }
                sent = text
            }
    }
}

private struct InputPicker: View {
    let client: WebOsClient
    @Environment(\.dismiss) private var dismiss
    @State private var inputs: [WebOsClient.Input]?

    var body: some View {
        NavigationStack {
            Group {
                if let inputs {
                    if inputs.isEmpty {
                        Text(tr("no_inputs")).font(AppFont.body).foregroundStyle(Palette.inkSoft).padding()
                    } else {
                        List(inputs) { input in
                            Button(input.label) {
                                client.switchInput(input.id)
                                dismiss()
                            }
                            .font(AppFont.body)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(tr("choose_input"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task { inputs = await client.inputs() }
    }
}
