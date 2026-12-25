import SwiftUI
import UIKit

enum AvatarPalette {
    struct Preset: Equatable, Sendable {
        let hex: String
        /// Read aloud by VoiceOver.
        let name: String
    }

    static let presets: [Preset] = [
        Preset(hex: "#2E6150", name: "Teal"),
        Preset(hex: "#C45C26", name: "Orange"),
        Preset(hex: "#2F5D8C", name: "Blue"),
        Preset(hex: "#8C3A5A", name: "Plum"),
        Preset(hex: "#6B5B2A", name: "Olive"),
        Preset(hex: "#3D6B4F", name: "Green"),
        Preset(hex: "#4A4E8C", name: "Indigo"),
        Preset(hex: "#8C4A32", name: "Brown")
    ]

    static let colors: [String] = presets.map(\.hex)

    /// Font colors for message bubbles: light ones for dark bubbles, and the other way around.
    static let fontPresets: [Preset] = [
        Preset(hex: "#FFFFFF", name: "White"),
        Preset(hex: "#000000", name: "Black"),
        Preset(hex: "#FFF1D0", name: "Cream"),
        Preset(hex: "#FFE066", name: "Yellow"),
        Preset(hex: "#FFC2D4", name: "Pink"),
        Preset(hex: "#BDE3FF", name: "Light blue"),
        Preset(hex: "#C4F2D0", name: "Mint"),
        Preset(hex: "#1B2A4A", name: "Navy"),
        Preset(hex: "#5A1230", name: "Burgundy")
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

    /// `#RRGGBB` for any picked color, the only format the Firestore rules accept.
    /// Wide-gamut (P3) picks are clamped to sRGB and opacity is dropped.
    static func hex(from color: Color) -> String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
        let bytes = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }

    /// Initials stay white, as on every preset, until the color is too light for them.
    static func initialsColor(on hex: String) -> Color {
        guard let rgb = ProfileBubbleColors.rgb(hex) else { return .white }
        return ProfileBubbleColors.contrastWithWhite(rgb) >= 3 ? .white : .black
    }

    /// The profile color as text on the system background, adjusted to stay readable in
    /// light and dark mode.
    static func textColor(from hex: String) -> Color {
        guard let rgb = ProfileBubbleColors.rgb(hex) else { return .smallPrint }
        return Color(uiColor: UIColor { traits in
            let color = ReadableTextColor.adjusted(rgb, onDark: traits.userInterfaceStyle == .dark)
            return UIColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
        })
    }
}

extension Color {
    /// Small gray text. The system's secondary and tertiary grays are below 4.5:1 in light
    /// mode; this stays above it on every background and tinted card the app uses.
    static let smallPrint = Color.primary.opacity(smallPrintOpacity)
    static let smallPrintOpacity = 0.65

    /// The orange of the app icon's yak, for buttons, switches and bubbles. Write on it in
    /// `onAccentFill`: white is unreadable there. `accentColor` is for orange text and icons,
    /// and is darker in light mode, where the icon's orange is too pale to read.
    static let accentFill = Color("AccentFill")
    /// The app icon's near-black, in light and dark mode.
    static let onAccentFill = Color(red: 20 / 255, green: 21 / 255, blue: 24 / 255)

    /// Behind screens: white, or the app icon's near-black in dark mode.
    static let appBackground = Color("AppBackground")
    /// Behind grouped lists and forms: the system's light gray, or the same near-black.
    static let appGroupedBackground = Color(uiColor: UIColor { traits in
        let color: UIColor? = traits.userInterfaceStyle == .dark ? UIColor(named: "AppBackground") : nil
        return (color ?? .systemGroupedBackground).resolvedColor(with: traits)
    })
    /// Text fields and gray bubbles on `appBackground`. The system's dark gray hardly shows on it.
    static let appSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 42 / 255, green: 43 / 255, blue: 47 / 255, alpha: 1)
            : UIColor.secondarySystemBackground.resolvedColor(with: traits)
    })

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

extension View {
    /// Fills the screen behind this view, and behind any list in it, with the app's background.
    func appScreenBackground(grouped: Bool = false) -> some View {
        scrollContentBackground(.hidden)
            .background((grouped ? Color.appGroupedBackground : .appBackground).ignoresSafeArea())
    }
}

/// `.borderedProminent` in the app's orange, with a label that reads on it.
struct AccentProminentButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration)
    }

    private struct StyledButton: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .foregroundStyle(isEnabled ? Color.onAccentFill : .smallPrint)
            }
            .buttonStyle(.borderedProminent)
            .tint(.accentFill)
        }
    }
}

extension PrimitiveButtonStyle where Self == AccentProminentButtonStyle {
    static var accentProminent: AccentProminentButtonStyle { AccentProminentButtonStyle() }
}
