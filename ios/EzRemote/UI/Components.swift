import SwiftUI

/// A key of a network remote: a normalized function name plus how it is drawn.
struct RemoteKey: Identifiable {
    let id: String
    var symbol: String?
    var text: String?
    var color: Color?

    static func of(_ funcKey: String) -> RemoteKey {
        switch funcKey {
        case "POWER": return RemoteKey(id: funcKey, symbol: "power")
        case "INPUT": return RemoteKey(id: funcKey, symbol: "rectangle.on.rectangle")
        case "MUTE": return RemoteKey(id: funcKey, symbol: "speaker.slash.fill")
        case "VOL_UP": return RemoteKey(id: funcKey, symbol: "plus")
        case "VOL_DOWN": return RemoteKey(id: funcKey, symbol: "minus")
        case "CH_UP": return RemoteKey(id: funcKey, symbol: "chevron.up")
        case "CH_DOWN": return RemoteKey(id: funcKey, symbol: "chevron.down")
        case "UP": return RemoteKey(id: funcKey, symbol: "chevron.up")
        case "DOWN": return RemoteKey(id: funcKey, symbol: "chevron.down")
        case "LEFT": return RemoteKey(id: funcKey, symbol: "chevron.left")
        case "RIGHT": return RemoteKey(id: funcKey, symbol: "chevron.right")
        case "OK": return RemoteKey(id: funcKey, text: "OK")
        case "BACK": return RemoteKey(id: funcKey, symbol: "arrow.uturn.backward")
        case "HOME": return RemoteKey(id: funcKey, symbol: "house.fill")
        case "SETTINGS": return RemoteKey(id: funcKey, symbol: "gearshape.fill")
        case "EXIT": return RemoteKey(id: funcKey, symbol: "xmark")
        case "REWIND": return RemoteKey(id: funcKey, symbol: "backward.fill")
        case "FAST_FORWARD": return RemoteKey(id: funcKey, symbol: "forward.fill")
        case "PLAY_PAUSE": return RemoteKey(id: funcKey, symbol: "playpause.fill")
        case "PLAY": return RemoteKey(id: funcKey, symbol: "play.fill")
        case "PAUSE": return RemoteKey(id: funcKey, symbol: "pause.fill")
        case "STOP": return RemoteKey(id: funcKey, symbol: "stop.fill")
        case "PREV": return RemoteKey(id: funcKey, symbol: "backward.end.fill")
        case "NEXT": return RemoteKey(id: funcKey, symbol: "forward.end.fill")
        case "RED": return RemoteKey(id: funcKey, color: Color(hex: 0xE5484D))
        case "GREEN": return RemoteKey(id: funcKey, color: Color(hex: 0x30A46C))
        case "YELLOW": return RemoteKey(id: funcKey, color: Color(hex: 0xE8C000))
        case "BLUE": return RemoteKey(id: funcKey, color: Color(hex: 0x2F5BEA))
        default: return RemoteKey(id: funcKey, text: funcKey)
        }
    }
}

/// Sends a key by its function name; provided by each remote screen.
struct KeyAction {
    let press: (String) -> Void
}

private struct KeyActionKey: EnvironmentKey {
    static let defaultValue = KeyAction(press: { _ in })
}

extension EnvironmentValues {
    var keyAction: KeyAction {
        get { self[KeyActionKey.self] }
        set { self[KeyActionKey.self] = newValue }
    }
}

/// Raised key: pressed look while touched, haptic tick, auto-repeat while held when [repeats].
struct KeyStyle: ButtonStyle {
    var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    var fill: Color = Palette.key
    var ink: Color = Palette.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(configuration.isPressed ? Palette.keyPressed : fill))
            .shadow(color: Palette.shadow, radius: configuration.isPressed ? 0 : 2, y: configuration.isPressed ? 0 : 1.5)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct KeyButton: View {
    let key: RemoteKey
    var circle = false
    var repeats = false
    @Environment(\.keyAction) private var action

    var body: some View {
        Button {
            Haptics.tap()
            action.press(key.id)
        } label: {
            if let color = key.color {
                Capsule().fill(color).frame(width: 34, height: 8)
            } else if let symbol = key.symbol {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            } else {
                Text(key.text ?? key.id).font(AppFont.label)
            }
        }
        .buttonStyle(KeyStyle(shape: circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous))))
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .accessibilityLabel(key.id)
    }
}

struct PowerKey: View {
    @Environment(\.keyAction) private var action

    var body: some View {
        Button {
            Haptics.tap()
            action.press("POWER")
        } label: {
            Image(systemName: "power").font(.system(size: 22, weight: .bold))
        }
        .buttonStyle(KeyStyle(shape: AnyShape(Circle()), fill: Palette.power, ink: .white))
        .frame(width: 58, height: 58)
        .accessibilityLabel(tr("power"))
    }
}

/// Row of equal keys.
struct KeyRow: View {
    let keys: [String]
    var height: CGFloat = 52

    var body: some View {
        HStack(spacing: 10) {
            ForEach(keys, id: \.self) { KeyButton(key: .of($0)) }
        }
        .frame(height: height)
    }
}

/// Round D-pad: four arrows around a central OK, in a recessed ring.
struct DPad: View {
    var accent: Color
    var size: CGFloat = 230
    @Environment(\.keyAction) private var action

    var body: some View {
        ZStack {
            Circle().fill(Palette.groove)
            Circle().fill(Palette.key).padding(size * 0.06).shadow(color: Palette.shadow, radius: 3, y: 2)
            arrow("UP", "chevron.up").offset(y: -size * 0.33)
            arrow("DOWN", "chevron.down").offset(y: size * 0.33)
            arrow("LEFT", "chevron.left").offset(x: -size * 0.33)
            arrow("RIGHT", "chevron.right").offset(x: size * 0.33)
            Button {
                Haptics.tap()
                action.press("OK")
            } label: {
                Text("OK").font(AppFont.semibold(18))
            }
            .buttonStyle(KeyStyle(shape: AnyShape(Circle()), fill: accent, ink: .white))
            .frame(width: size * 0.36, height: size * 0.36)
        }
        .frame(width: size, height: size)
    }

    private func arrow(_ key: String, _ symbol: String) -> some View {
        Button {
            Haptics.tap()
            action.press(key)
        } label: {
            Image(systemName: symbol).font(.system(size: 22, weight: .bold))
                .frame(width: size * 0.26, height: size * 0.26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .buttonRepeatBehavior(.enabled)
    }
}

/// Horizontal rocker: − on the left, caption in the middle, + on the right.
struct HRocker: View {
    let caption: String
    let down: String
    let up: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 0) {
            KeyButton(key: .of(down), circle: true, repeats: true).frame(width: 52, height: 52)
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                } else {
                    Text(caption).font(AppFont.labelSmall).lineLimit(1)
                }
            }
            .foregroundStyle(Palette.inkSoft)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(caption)
            KeyButton(key: .of(up), circle: true, repeats: true).frame(width: 52, height: 52)
        }
        .padding(4)
        .background(Capsule().fill(Palette.groove))
    }
}

enum NavMode: String { case keys, touchpad }

struct NavModeSwitch: View {
    @Binding var mode: NavMode
    let accent: Color

    var body: some View {
        HStack(spacing: 4) {
            item(.keys, tr("nav_keys"), "dpad.fill")
            item(.touchpad, tr("nav_touchpad"), "hand.draw.fill")
        }
        .padding(4)
        .background(Capsule().fill(Palette.groove))
    }

    private func item(_ m: NavMode, _ label: String, _ symbol: String) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { mode = m }
        } label: {
            Label(label, systemImage: symbol)
                .font(AppFont.label)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(m == mode ? Color.white : Palette.inkSoft)
                .background(Capsule().fill(m == mode ? accent : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

/// Status card shown above a remote while it isn't connected.
struct Banner: View {
    let text: String
    var detail: String?
    var color: Color = Palette.inkSoft
    var action: (label: String, run: () -> Void)?

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(AppFont.bodySmall).foregroundStyle(color)
                if let detail { Text(detail).font(AppFont.labelSmall).foregroundStyle(Palette.inkSoft) }
            }
            Spacer(minLength: 8)
            if let action { Button(action.label, action: action.run).font(AppFont.label) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.body))
    }
}

/// Chips that wrap onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct Chip: View {
    let title: String
    var dot: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let dot { Circle().fill(dot).frame(width: 10, height: 10) }
                Text(title).font(AppFont.label).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .foregroundStyle(Palette.ink)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.key))
        }
        .buttonStyle(.plain)
    }
}

/// Header of a remote: name, kind · address, a body card for the keys.
struct RemoteFrame<Above: View, Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var above: Above
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                above
                VStack(spacing: 18) { content }
                    .padding(18)
                    .background(RoundedRectangle(cornerRadius: 32, style: .continuous).fill(Palette.body))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.room.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(title).font(AppFont.titleMedium).foregroundStyle(Palette.ink)
                    Text(subtitle).font(AppFont.labelSmall).foregroundStyle(Palette.inkSoft)
                }
            }
        }
    }
}

/// A field typed on the phone that is mirrored to the TV, with Enter and a hint below.
struct TypeField: View {
    @Binding var text: String
    let enterLabel: String
    let hint: String
    var hintColor: Color = Palette.inkSoft
    let onEnter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard").foregroundStyle(Palette.inkSoft)
                TextField(tr("type_on_tv"), text: $text)
                    .font(AppFont.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(onEnter)
                Button(action: onEnter) { Image(systemName: "paperplane.fill") }
                    .disabled(text.isEmpty)
                    .accessibilityLabel(enterLabel)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.inkSoft.opacity(0.4)))
            Text(hint).font(AppFont.bodySmall).foregroundStyle(hintColor)
        }
    }
}
