import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: DeviceStore
    @EnvironmentObject private var router: Router
    @State private var renaming: NetDevice?
    @State private var newName = ""
    @State private var deleting: NetDevice?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if store.devices.isEmpty {
                    empty
                } else {
                    ForEach(store.devices) { device in
                        DeviceCard(device: device) { router.push(.remote(device)) }
                            .contextMenu {
                                Button {
                                    newName = device.name
                                    renaming = device
                                } label: { Label(tr("rename"), systemImage: "pencil") }
                                Button(role: .destructive) { deleting = device } label: { Label(tr("delete"), systemImage: "trash") }
                            }
                    }
                    Button { router.push(.addChooser) } label: {
                        Label(tr("add_device"), systemImage: "plus")
                            .font(AppFont.label)
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
                Text(tr("ios_wifi_only"))
                    .font(AppFont.bodySmall)
                    .foregroundStyle(Palette.inkSoft)
                    .padding(.top, 12)
            }
            .padding(16)
        }
        .background(Palette.room.ignoresSafeArea())
        .navigationTitle(tr("my_devices"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { router.push(.addChooser) } label: { Image(systemName: "plus") }
                    .accessibilityLabel(tr("add_device"))
            }
        }
        .alert(tr("rename_device"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("name_example"), text: $newName)
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("save")) {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let d = renaming, !name.isEmpty { store.rename(d.id, to: name) }
            }
        }
        .confirmationDialog(tr("delete_title", deleting?.name ?? ""),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(tr("delete"), role: .destructive) { if let d = deleting { store.delete(d.id) } }
            Button(tr("keep"), role: .cancel) {}
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "appletvremote.gen4.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color(hex: 0x2F5BEA))
                .padding(.top, 24)
            Text(tr("ios_empty_title")).font(AppFont.headline).foregroundStyle(Palette.ink)
            Text(tr("ios_empty_body")).font(AppFont.body).foregroundStyle(Palette.inkSoft)
            AddTiles()
                .padding(.top, 8)
        }
    }
}

struct DeviceCard: View {
    let device: NetDevice
    let open: () -> Void

    var body: some View {
        let style = DeviceStyle.of(device.kind)
        Button(action: open) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(style.accent)
                    .frame(width: 48, height: 48)
                    .overlay(Image(systemName: style.symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name).font(AppFont.titleMedium).foregroundStyle(Palette.ink).lineLimit(1)
                    Text("\(tr(style.nameKey)) · \(device.host)").font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.inkSoft)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.body))
        }
        .buttonStyle(.plain)
    }
}

/// The two kinds of TV this app controls over Wi-Fi.
struct AddTiles: View {
    @EnvironmentObject private var router: Router

    var body: some View {
        VStack(spacing: 12) {
            tile(.atv, tr("atv_tile_title"), tr("atv_add_sub")) { router.push(.atvAdd) }
            tile(.webos, tr("webos_tile_title"), tr("webos_tile_sub")) { router.push(.webosAdd) }
        }
    }

    private func tile(_ style: DeviceStyle, _ title: String, _ subtitle: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(style.accent)
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: style.symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(AppFont.titleMedium).foregroundStyle(Palette.ink)
                    Text(subtitle).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Palette.inkSoft)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.body))
        }
        .buttonStyle(.plain)
    }
}

struct AddChooserView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("what_to_control")).font(AppFont.title).foregroundStyle(Palette.ink)
                AddTiles()
            }
            .padding(16)
        }
        .background(Palette.room.ignoresSafeArea())
        .navigationTitle(tr("add_device"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Lists TVs found on the network, plus a manual IP field.
struct TvPicker: View {
    let found: [FoundTv]
    let searching: Bool
    let searchingText: String
    let ipHint: String
    let style: DeviceStyle
    let status: (FoundTv) -> String?
    let pick: (FoundTv) -> Void
    var rescan: (() -> Void)?
    @State private var manual = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("tvs_on_network")).font(AppFont.titleMedium).foregroundStyle(Palette.ink)
                Spacer()
                if let rescan, !searching {
                    Button(action: rescan) { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(tr("retry"))
                }
            }
            if searching || found.isEmpty {
                HStack(spacing: 12) {
                    if searching { ProgressView() }
                    Text(searchingText).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft)
                }
            }
            ForEach(found) { tv in
                Button { pick(tv) } label: {
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(style.accent)
                            .frame(width: 40, height: 40)
                            .overlay(Image(systemName: style.symbol).foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tv.name).font(AppFont.titleSmall).foregroundStyle(Palette.ink)
                            let s = status(tv)
                            Text(s ?? tv.host).font(AppFont.bodySmall).foregroundStyle(s == nil ? Palette.inkSoft : style.accent)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.body))
                }
                .buttonStyle(.plain)
            }
            Text(tr("or_enter_ip")).font(AppFont.titleSmall).foregroundStyle(Palette.ink).padding(.top, 16)
            Text(ipHint).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft)
            HStack(spacing: 10) {
                TextField("192.168.1.20", text: $manual)
                    .keyboardType(.decimalPad)
                    .font(AppFont.body)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.inkSoft.opacity(0.4)))
                    .onChange(of: manual) { _, v in
                        let filtered = v.filter { $0.isNumber || $0 == "." }
                        if filtered != v { manual = filtered }
                    }
                Button(tr("connect")) {
                    let ip = manual.trimmingCharacters(in: .whitespaces)
                    pick(FoundTv(name: style.nameKey == "cat_atv" ? "Android TV" : "TV LG", host: ip))
                }
                .buttonStyle(.borderedProminent)
                .tint(style.accent)
                .disabled(manual.filter { $0 == "." }.count != 3)
            }
            Text(tr("check_same_wifi")).font(AppFont.bodySmall).foregroundStyle(Palette.inkSoft).padding(.top, 8)
        }
    }
}
