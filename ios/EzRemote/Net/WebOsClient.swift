import Foundation

/// LG webOS remote over SSAP: JSON requests on a WebSocket (ws://:3000, or wss://:3001 when the
/// firmware enforces TLS), plus a second "pointer input" socket for keys and the mouse cursor.
/// Pairing: the TV shows a prompt; once accepted it returns a client-key that skips it next time.
@MainActor
final class WebOsClient: ObservableObject {
    enum State { case idle, connecting, waitingForApproval, connected, rejected, unreachable }

    struct Volume: Equatable { let level: Int, muted: Bool }
    struct App: Identifiable, Equatable { let id: String, title: String }
    struct Input: Identifiable, Equatable { let id: String, label: String }

    let host: String

    @Published private(set) var state: State = .idle
    @Published private(set) var lastError: String?
    @Published private(set) var volume: Volume?
    @Published private(set) var apps: [App] = []
    @Published private(set) var foregroundApp: String?
    @Published private(set) var modelName: String?

    private let session: URLSession
    private var main: URLSessionWebSocketTask?
    private var pointer: URLSessionWebSocketTask?
    private var ids = 0
    private var pending: [String: CheckedContinuation<[String: Any]?, Never>] = [:]
    private var connectTask: Task<Void, Never>?
    private var holders = 0
    private var idleClose: Task<Void, Never>?
    private var pinger: Task<Void, Never>?

    private static var clients: [String: WebOsClient] = [:]

    static func of(host: String) -> WebOsClient {
        if let c = clients[host] { return c }
        let c = WebOsClient(host: host)
        clients[host] = c
        return c
    }

    private init(host: String) {
        self.host = host
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        session = URLSession(configuration: config, delegate: TrustAnyServer.shared, delegateQueue: nil)
    }

    // MARK: Lifetime: same model as the Android TV client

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
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self, self.holders == 0 else { return }
            self.disconnect()
        }
    }

    /// Opens the session (and pairs if needed). Safe to call repeatedly.
    func connect() {
        if connectTask != nil || state == .connected || main != nil { return }
        connectTask = Task { [weak self] in
            guard let self else { return }
            self.state = .connecting
            self.lastError = nil
            for url in ["ws://\(self.host):3000", "wss://\(self.host):3001"] {
                if await self.openMain(url) {
                    self.connectTask = nil
                    return
                }
            }
            self.state = .unreachable
            self.connectTask = nil
        }
    }

    func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        pinger?.cancel()
        pointer?.cancel(with: .normalClosure, reason: nil)
        main?.cancel(with: .normalClosure, reason: nil)
        pointer = nil
        main = nil
        failPending()
        if state != .rejected { state = .idle }
    }

    private func failPending() {
        let waiting = pending
        pending.removeAll()
        waiting.values.forEach { $0.resume(returning: nil) }
    }

    /// Connects one URL; true once the socket opened (pairing then continues in the reader).
    private func openMain(_ urlString: String) async -> Bool {
        guard let url = URL(string: urlString) else { return false }
        let ws = session.webSocketTask(with: url)
        ws.maximumMessageSize = 16 * 1024 * 1024
        ws.resume()
        // Newer webOS wants system info requested before registering. The first send completes
        // only once the socket is open, so it doubles as the open check.
        let sysinfo: [String: Any] = ["id": "sysinfo", "type": "request", "uri": "ssap://system/getSystemInfo", "payload": [String: Any]()]
        let opened: Bool = await withCheckedContinuation { cont in
            let once = Once()
            ws.send(.string(Self.json(sysinfo))) { error in once.run { cont.resume(returning: error == nil) } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { once.run { cont.resume(returning: false) } }
        }
        guard opened, !Task.isCancelled else {
            ws.cancel(with: .goingAway, reason: nil)
            return false
        }
        main = ws
        ws.send(.string(Self.json(registration()))) { _ in }
        startReading(ws)
        pinger?.cancel()
        pinger = Task { [weak ws] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                ws?.sendPing { _ in }
            }
        }
        return true
    }

    private func startReading(_ ws: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                do {
                    let message = try await ws.receive()
                    guard let self else { return }
                    if case .string(let text) = message,
                       let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] {
                        self.handle(ws, obj)
                    }
                } catch {
                    guard let self else { return }
                    if self.main === ws { self.lost(error.localizedDescription) }
                    return
                }
            }
        }
    }

    private func lost(_ why: String) {
        lastError = why
        main = nil
        pointer = nil
        pinger?.cancel()
        failPending()
        if state == .connected || state == .connecting { state = .idle }
        if holders > 0 { // a visible remote reconnects
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.connect()
            }
        }
    }

    private func handle(_ ws: URLSessionWebSocketTask, _ msg: [String: Any]) {
        let type = msg["type"] as? String ?? ""
        let id = msg["id"] as? String ?? ""
        let payload = msg["payload"] as? [String: Any]
        switch (id, type) {
        case ("register_0", "response"):
            if payload?["pairingType"] as? String == "PROMPT" { state = .waitingForApproval }
        case ("register_0", "registered"):
            if let key = payload?["client-key"] as? String, !key.isEmpty { WebOsStore.saveClientKey(host, key) }
            state = .connected
            Task { await afterRegistered() }
        case ("register_0", "error"):
            lastError = msg["error"] as? String
            state = .rejected
            main = nil
            ws.cancel(with: .normalClosure, reason: nil)
        case ("sysinfo", _):
            if let name = payload?["modelName"] as? String, !name.isEmpty { modelName = name }
        case ("volume", _):
            parseVolume(payload)
        case ("foreground", _):
            foregroundApp = (payload?["appId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        default:
            pending.removeValue(forKey: id)?.resume(returning: msg)
        }
    }

    private func afterRegistered() async {
        // Key/mouse events go over a separate socket whose address the TV hands out.
        if let path = await request("com.webos.service.networkinput/getPointerInputSocket")?["socketPath"] as? String,
           let url = URL(string: path) {
            let p = session.webSocketTask(with: url)
            p.resume()
            pointer = p
            Task { [weak self] in // drain and notice when it drops
                while true {
                    do { _ = try await p.receive() } catch {
                        if self?.pointer === p { self?.pointer = nil }
                        return
                    }
                }
            }
        }
        subscribe("volume", "audio/getVolume")
        subscribe("foreground", "com.webos.applicationManager/getForegroundAppInfo")
        if let points = await request("com.webos.applicationManager/listLaunchPoints")?["launchPoints"] as? [[String: Any]] {
            apps = points.compactMap { p in
                guard let id = p["id"] as? String, let title = p["title"] as? String, !id.isEmpty, !title.isEmpty else { return nil }
                return App(id: id, title: title)
            }
        }
        // Remember the MAC so the TV can be switched on later with Wake-on-LAN.
        if let info = await request("com.webos.service.connectionmanager/getinfo") {
            let wired = info["wiredInfo"] as? [String: Any]
            let wifi = info["wifiInfo"] as? [String: Any]
            func mac(_ d: [String: Any]?) -> String? { (d?["macAddress"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            let chosen = (wired?["state"] as? String == "connected" ? mac(wired) : nil) ?? mac(wifi) ?? mac(wired)
            if let chosen { WebOsStore.saveMac(host, chosen) }
        }
    }

    private func parseVolume(_ p: [String: Any]?) {
        guard let p else { return }
        let status = p["volumeStatus"] as? [String: Any] // webOS 5+
        let level = (status?["volume"] as? Int) ?? (p["volume"] as? Int) ?? -1
        let muted = (status?["muteStatus"] as? Bool) ?? (p["muted"] as? Bool) ?? false
        if level >= 0 { volume = Volume(level: level, muted: muted) }
    }

    private func registration() -> [String: Any] {
        var payload: [String: Any] = [
            "forcePairing": false,
            "pairingType": "PROMPT",
            "manifest": ["appVersion": "1.1", "manifestVersion": 1, "permissions": Self.permissions] as [String: Any],
        ]
        if let key = WebOsStore.clientKey(host) { payload["client-key"] = key }
        return ["type": "register", "id": "register_0", "payload": payload]
    }

    // MARK: Requests

    /// Sends an SSAP request and waits for its response payload (nil on failure/timeout).
    func request(_ uri: String, _ payload: [String: Any] = [:]) async -> [String: Any]? {
        guard let ws = main else { return nil }
        ids += 1
        let id = "req_\(ids)"
        let msg: [String: Any]? = await withCheckedContinuation { cont in
            pending[id] = cont
            ws.send(.string(Self.json(["id": id, "type": "request", "uri": "ssap://\(uri)", "payload": payload]))) { _ in }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self?.pending.removeValue(forKey: id)?.resume(returning: nil)
            }
        }
        guard let msg, msg["type"] as? String != "error" else { return nil }
        return msg["payload"] as? [String: Any] ?? [:]
    }

    private func subscribe(_ id: String, _ uri: String) {
        main?.send(.string(Self.json(["id": id, "type": "subscribe", "uri": "ssap://\(uri)", "payload": [String: Any]()]))) { _ in }
    }

    /// Fire-and-forget request, for buttons.
    func call(_ uri: String, _ payload: [String: Any] = [:]) {
        if state != .connected { connect() }
        scheduleIdleClose()
        Task {
            await waitUntil(seconds: 4) { self.state == .connected }
            _ = await request(uri, payload)
        }
    }

    // MARK: Pointer socket: remote keys and the mouse cursor

    /// Presses a remote key by its webOS name (UP, ENTER, BACK, HOME, VOLUMEUP, RED, ...).
    func button(_ name: String) { pointerSend("type:button\nname:\(name)\n\n") }

    func move(dx: Int, dy: Int) { pointerSend("type:move\ndx:\(dx)\ndy:\(dy)\ndown:0\n\n", queueIfOffline: false) }

    func click() { pointerSend("type:click\n\n") }

    func scroll(dx: Int, dy: Int) { pointerSend("type:scroll\ndx:\(dx)\ndy:\(dy)\n\n", queueIfOffline: false) }

    private func pointerSend(_ frame: String, queueIfOffline: Bool = true) {
        if let pointer {
            pointer.send(.string(frame)) { _ in }
            return
        }
        guard queueIfOffline else { return }
        if state != .connected { connect() }
        scheduleIdleClose()
        Task {
            await waitUntil(seconds: 5) { self.pointer != nil }
            self.pointer?.send(.string(frame)) { _ in }
        }
    }

    // MARK: Higher-level commands

    func powerOff() { call("system/turnOff") }

    /// Wake-on-LAN with the MAC learned while paired; the TV must allow "Turn on via Wi-Fi".
    @discardableResult
    func powerOn() -> Bool {
        guard let mac = WebOsStore.mac(host) else { return false }
        let host = self.host
        Task.detached { WakeOnLan.send(mac: mac, lastKnownHost: host) }
        return true
    }

    func launch(_ appId: String) { call("system.launcher/launch", ["id": appId]) }

    func inputs() async -> [Input] {
        if state != .connected { connect() }
        await waitUntil(seconds: 4) { self.state == .connected }
        let devices = await request("tv/getExternalInputList")?["devices"] as? [[String: Any]] ?? []
        return devices.compactMap { d in
            guard let id = d["id"] as? String else { return nil }
            return Input(id: id, label: d["label"] as? String ?? id)
        }
    }

    func switchInput(_ id: String) { call("tv/switchInput", ["inputId": id]) }

    /// Text into the TV's focused field (its on-screen keyboard must be open).
    func insertText(_ text: String) { call("com.webos.service.ime/insertText", ["text": text, "replace": 0]) }

    func deleteCharacters(_ count: Int) { call("com.webos.service.ime/deleteCharacters", ["count": count]) }

    func sendEnter() { call("com.webos.service.ime/sendEnterKey") }

    private func waitUntil(seconds: Double, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private static func json(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    // Same permission set as aiowebostv (home-assistant-libs), which LG TVs accept unsigned.
    private static let permissions = [
        "APP_TO_APP", "CLOSE", "CONTROL_AUDIO", "CONTROL_DISPLAY", "CONTROL_INPUT_JOYSTICK",
        "CONTROL_INPUT_MEDIA_PLAYBACK", "CONTROL_INPUT_MEDIA_RECORDING", "CONTROL_INPUT_TEXT",
        "CONTROL_INPUT_TV", "CONTROL_MOUSE_AND_KEYBOARD", "CONTROL_POWER", "CONTROL_TV_SCREEN", "LAUNCH",
        "LAUNCH_WEBAPP", "READ_APP_STATUS", "READ_COUNTRY_INFO", "READ_CURRENT_CHANNEL", "READ_INPUT_DEVICE_LIST",
        "READ_INSTALLED_APPS", "READ_LGE_SDX", "READ_LGE_TV_INPUT_EVENTS", "READ_NETWORK_STATE",
        "READ_NOTIFICATIONS", "READ_POWER_STATE", "READ_RUNNING_APPS", "READ_SETTINGS", "READ_TV_CHANNEL_LIST",
        "READ_TV_CURRENT_TIME", "READ_UPDATE_INFO", "SEARCH", "TEST_OPEN", "TEST_PROTECTED", "TEST_SECURE",
        "UPDATE_FROM_REMOTE_APP", "WRITE_NOTIFICATION_ALERT", "WRITE_NOTIFICATION_TOAST", "WRITE_SETTINGS",
    ]
}

/// The TV's certificate is self-signed: accept it (local network only).
final class TrustAnyServer: NSObject, URLSessionDelegate {
    static let shared = TrustAnyServer()

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
