import SwiftUI

enum AvatarPalette {
    static let colors: [String] = [
        "#2E6150",
        "#C45C26",
        "#2F5D8C",
        "#8C3A5A",
        "#6B5B2A",
        "#3D6B4F",
        "#4A4E8C",
        "#8C4A32"
    ]

    static func initials(from name: String) -> String {
        let parts = name
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap { $0.first.map(String.init) }
        let value = parts.joined().uppercased()
        return value.isEmpty ? "?" : value
    }

    static func color(from hex: String) -> Color {
        Color(hex: hex) ?? Color(red: 0.18, green: 0.38, blue: 0.31)
    }

    /// The profile color as text on the system background, adjusted to stay readable in
    /// light and dark mode.
    static func textColor(from hex: String) -> Color {
        guard let rgb = ProfileBubbleColors.rgb(hex) else { return .secondary }
        return Color(uiColor: UIColor { traits in
            let color = ReadableTextColor.adjusted(rgb, onDark: traits.userInterfaceStyle == .dark)
            return UIColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
        })
    }
}

extension Color {
    init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else {
            return nil
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
