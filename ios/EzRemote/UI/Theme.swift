import SwiftUI
import UIKit

/// "Molded remote" palette, same values as the Android app: a cool porcelain room, a lighter
/// remote body on top of it, raised keys on the body.
enum Palette {
    static let room = dynamic(0xE8ECF0, 0x16191D)
    static let body = dynamic(0xF9FAFB, 0x22262C)
    static let key = dynamic(0xFFFFFF, 0x2E333A)
    static let keyPressed = dynamic(0xDCE2E8, 0x3B414A)
    static let ink = dynamic(0x1D232B, 0xEDF0F3)
    static let inkSoft = dynamic(0x66707C, 0x9AA4AF)
    static let groove = dynamic(0xEDF0F3, 0x1B1E23)
    static let power = dynamic(0xE5484D, 0xF2555A)
    static let shadow = Color.black.opacity(0.12)
    static let ok = Color(hex: 0x30A46C)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

/// Visual identity of a TV kind.
struct DeviceStyle {
    let accent: Color
    let symbol: String
    let nameKey: String

    static let atv = DeviceStyle(accent: Color(hex: 0x1E9E6A), symbol: "tv.and.mediabox", nameKey: "cat_atv")
    static let webos = DeviceStyle(accent: Color(hex: 0xA50034), symbol: "tv", nameKey: "cat_webos")

    static func of(_ kind: NetDevice.Kind) -> DeviceStyle { kind == .atv ? .atv : .webos }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

/// Be Vietnam Pro, bundled (SIL OFL 1.1), on a ~1.25 modular scale from a 15 pt body.
enum AppFont {
    static func regular(_ size: CGFloat) -> Font { .custom("BeVietnamPro-Regular", size: size) }
    static func medium(_ size: CGFloat) -> Font { .custom("BeVietnamPro-Medium", size: size) }
    static func semibold(_ size: CGFloat) -> Font { .custom("BeVietnamPro-SemiBold", size: size) }

    static let headline = semibold(23)
    static let title = semibold(19)
    static let titleMedium = semibold(16)
    static let titleSmall = medium(14)
    static let body = regular(15)
    static let bodySmall = regular(13)
    static let label = medium(15)
    static let labelSmall = medium(12)
}

enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    static func tap() { light.impactOccurred() }
}
