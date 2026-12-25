import SwiftUI
import UIKit

/// Exact color palette matching Android AMM Maps v2.7.0 (Light & Night/Dark Mode).
enum AMMTheme {
    static let forestPrimary = Color(hex: 0x0F5132)
    static let forestDark = Color(hex: 0x0A3622)
    static let forestNightHeader = Color(hex: 0x071E14)
    static let forestContainer = Color(hex: 0xD1EFE0)
    static let forestBrightDark = Color(hex: 0x34D399)
    static let amberAccent = Color(hex: 0xD97706)
    static let mapCanvasDark = Color(hex: 0x1A222D)
    static let mapCanvasNight = Color(hex: 0x080D16)
    static let stakeoutOrange = Color(hex: 0xF97316)

    static func headerBackground(isDark: Bool) -> Color {
        isDark ? forestNightHeader : forestDark
    }

    static func fabPrimary(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x15803D) : forestPrimary
    }

    static func accent(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x22C55E) : forestPrimary
    }

    static func background(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x0B111A) : Color(hex: 0xF4F7F5)
    }

    static func surface(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x111827) : Color.white
    }

    static func surfaceVariant(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x1E293B) : Color(hex: 0xE7EFEA)
    }

    static func onSurface(isDark: Bool) -> Color {
        isDark ? Color(hex: 0xF1F5F9) : Color(hex: 0x0F172A)
    }

    static func onSurfaceVariant(isDark: Bool) -> Color {
        isDark ? Color(hex: 0xCBD5E1) : Color(hex: 0x334155)
    }

    static func outline(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x334155) : Color(hex: 0xCBD5E1)
    }

    static func mapCanvas(isDark: Bool) -> Color {
        isDark ? mapCanvasNight : mapCanvasDark
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        if let val = UInt32(cleaned, radix: 16) {
            if cleaned.count == 8 {
                let a = Double((val >> 24) & 0xFF) / 255.0
                self.init(hex: val & 0xFFFFFF, alpha: a)
            } else {
                self.init(hex: val, alpha: 1.0)
            }
        } else {
            self = AMMTheme.forestPrimary
        }
    }

    init(argb: UInt32) {
        let a = Double((argb >> 24) & 0xFF) / 255.0
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

extension UIColor {
    convenience init(argb: UInt32) {
        let a = CGFloat((argb >> 24) & 0xFF) / 255.0
        let r = CGFloat((argb >> 16) & 0xFF) / 255.0
        let g = CGFloat((argb >> 8) & 0xFF) / 255.0
        let b = CGFloat(argb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}
