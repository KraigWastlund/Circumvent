import SwiftUI

/// Storage location of a chat's shared background image:
/// `chats/{chatId}/background/{objectId}.jpg`. Every image gets a new object name.
enum ChatBackgroundPaths {
    static func newPath(chatId: String) -> String {
        "\(folder(chatId: chatId))\(UUID().uuidString.lowercased()).jpg"
    }

    /// `value` if it is an image in this chat's own background folder, as the rules require.
    static func validated(_ value: Any?, chatId: String) -> String? {
        let prefix = folder(chatId: chatId)
        guard let path = value as? String, path.hasPrefix(prefix), path.hasSuffix(".jpg"),
              MediaPaths.isValidObjectId(String(path.dropFirst(prefix.count).dropLast(4))) else { return nil }
        return path
    }

    private static func folder(chatId: String) -> String {
        "chats/\(chatId)/background/"
    }
}

/// What a piece of the thread is drawn on.
enum ThreadSurface {
    /// The normal thread, with no background image.
    case plain
    /// Directly on the chat's background image.
    case photo
    /// Inside a see-through message container that sits on the background image.
    case panel

    var isOverPhoto: Bool { self != .plain }

    /// The surface for the contents of a message container placed on this one.
    var inside: ThreadSurface { isOverPhoto ? .panel : .plain }

    /// Color for times, statuses and other small print, stronger once a photo shows through.
    var captionStyle: Color {
        isOverPhoto ? .primary.opacity(ThreadGlass.captionOpacity) : .smallPrint
    }
}

private struct ThreadSurfaceKey: EnvironmentKey {
    static let defaultValue = ThreadSurface.plain
}

extension EnvironmentValues {
    var threadSurface: ThreadSurface {
        get { self[ThreadSurfaceKey.self] }
        set { self[ThreadSurfaceKey.self] = newValue }
    }
}

/// See-through fills for messages over a chat background image. Every fill is moved toward
/// white (under dark text) or black (under light text) just far enough that the text keeps
/// `ProfileAccent.minContrast` over any photo, whatever pixel is behind it.
enum ThreadGlass {
    typealias RGB = ProfileAccent.RGB

    /// High enough that a bubble is recognizably its sender's profile color: the more photo
    /// shows through, the further `readableFill` has to move the color to keep text readable.
    static let bubbleOpacity = 0.9
    static let paperOpacity = 0.75
    static let panelOpacity = 0.62
    /// The bar behind the message box: just enough to set it apart from the messages.
    static let barOpacity = 0.25
    /// The message box and the buttons next to it: more solid than the see-through bar they are on.
    static let composerOpacity = 0.8
    /// How much `ChatBackgroundView` darkens the photo in dark mode.
    static let darkModeDimming = 0.2
    /// Small print, as an opacity of the main text color.
    static let captionOpacity = 0.8

    /// The fill color to draw at `opacity` under black (`darkText`) or white text. The worst
    /// photo is a black one under dark text and a white one, dimmed by `dimming`, under light text.
    static func readableFill(
        _ color: RGB,
        darkText: Bool,
        opacity: Double,
        textOpacity: Double = captionOpacity,
        dimming: Double = 0
    ) -> RGB {
        let brightest = 1 - dimming
        let photo: RGB = darkText ? (0, 0, 0) : (brightest, brightest, brightest)
        let target: RGB = darkText ? (1, 1, 1) : (0, 0, 0)
        for step in 0..<20 {
            let candidate = ProfileAccent.mix(color, target, Double(step) / 20)
            if textContrast(
                fill: candidate, opacity: opacity, photo: photo,
                darkText: darkText, textOpacity: textOpacity
            ) >= ProfileAccent.minContrast {
                return candidate
            }
        }
        return target
    }

    /// Contrast of black or white text at `textOpacity` on a see-through fill over `photo`.
    static func textContrast(
        fill: RGB,
        opacity: Double,
        photo: RGB,
        darkText: Bool,
        textOpacity: Double
    ) -> Double {
        let seen = ProfileAccent.mix(photo, fill, opacity)
        let text = ProfileAccent.mix(seen, darkText ? (0, 0, 0) : (1, 1, 1), textOpacity)
        return ProfileAccent.contrast(text, seen)
    }

    /// A bubble in the sender's profile color. nil if the color is missing or invalid.
    struct Bubble {
        let fill: Color
        /// The same color with nothing showing through, for icons cut out of the text color.
        let solid: Color
        let text: Color
    }

    static func bubble(hex: String?) -> Bubble? {
        guard let hex, let color = ProfileBubbleColors.rgb(hex) else { return nil }
        let darkText = ProfileBubbleColors.prefersDarkText(color)
        let fill = readableFill(color, darkText: darkText, opacity: bubbleOpacity, textOpacity: 1)
        let solid = Color(red: fill.r, green: fill.g, blue: fill.b)
        return Bubble(fill: solid.opacity(bubbleOpacity), solid: solid, text: darkText ? .black : .white)
    }

    /// Panel color for `.primary` text, lightly tinted with a profile color if there is one.
    static func panelRGB(tint: RGB?, dark: Bool) -> RGB {
        let base = tint.map { ProfileAccent.noteBackground(tint: $0, dark: dark) }
            ?? ProfileAccent.threadBackground(dark: dark)
        return readableFill(base, darkText: !dark, opacity: panelOpacity, dimming: dark ? darkModeDimming : 0)
    }

    static func panel(tintHex: String? = nil) -> Color {
        let tint = tintHex.flatMap(ProfileBubbleColors.rgb)
        return Color(uiColor: UIColor { traits in
            let color = panelRGB(tint: tint, dark: traits.userInterfaceStyle == .dark)
            return UIColor(red: color.r, green: color.g, blue: color.b, alpha: panelOpacity)
        })
    }

    /// Fill of the message box and its buttons. A background image shows through it a little.
    static func composerFill(on surface: ThreadSurface) -> Color {
        Color.appSurface.opacity(surface.isOverPhoto ? composerOpacity : 1)
    }

    /// Sticky note paper, which always has black writing.
    static func paper(_ color: RGB) -> Color {
        let fill = readableFill(color, darkText: true, opacity: paperOpacity)
        return Color(red: fill.r, green: fill.g, blue: fill.b).opacity(paperOpacity)
    }
}
