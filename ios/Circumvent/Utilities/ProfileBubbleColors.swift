import SwiftUI

/// Text bubble fill from a person's profile color, with black or white text
/// picked by contrast. The fill is a fixed color, so this holds in light and dark mode.
struct ProfileBubbleColors: Equatable {
    let background: Color
    let foreground: Color

    init?(hex: String?) {
        guard let hex, let rgb = Self.rgb(hex) else { return nil }
        background = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        foreground = Self.prefersDarkText(rgb) ? .black : .white
    }

    static func rgb(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    static func luminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.r) + 0.7152 * linear(rgb.g) + 0.0722 * linear(rgb.b)
    }

    static func contrastWithWhite(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        1.05 / (luminance(rgb) + 0.05)
    }

    /// Black text when it contrasts better than white.
    static func prefersDarkText(_ rgb: (r: Double, g: Double, b: Double)) -> Bool {
        (luminance(rgb) + 0.05) / 0.05 > contrastWithWhite(rgb)
    }
}
