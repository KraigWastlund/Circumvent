import Foundation

/// A profile color adjusted until it is readable as text. The palette is made for white
/// initials on top of it, so most of its colors are too dark to read on a black background.
enum ReadableTextColor {
    typealias RGB = (r: Double, g: Double, b: Double)

    static let minimumContrast = 4.5

    /// Mixes `rgb` toward white (on black) or black (on white) in small steps, stopping as
    /// soon as it reaches `minimumContrast`, so the result stays close to the original.
    static func adjusted(_ rgb: RGB, onDark: Bool) -> RGB {
        let target = onDark ? 1.0 : 0.0
        for step in 0..<20 {
            let amount = Double(step) / 20
            let mixed: RGB = (
                rgb.r + (target - rgb.r) * amount,
                rgb.g + (target - rgb.g) * amount,
                rgb.b + (target - rgb.b) * amount
            )
            if contrast(mixed, onDark: onDark) >= minimumContrast { return mixed }
        }
        return (target, target, target)
    }

    static func contrast(_ rgb: RGB, onDark: Bool) -> Double {
        let luminance = ProfileBubbleColors.luminance(rgb)
        return onDark ? (luminance + 0.05) / 0.05 : 1.05 / (luminance + 0.05)
    }
}
