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

extension BackgroundArea {
    /// How far past "just fills the screen" the photo can be zoomed in.
    static let maxZoom = 4.0

    /// Reads the chat's `backgroundArea` map. nil if it is invalid or belongs to another photo:
    /// app versions from before it existed change `backgroundPath` and leave the old area behind.
    init?(wire: Any?, path: String?) {
        guard let map = wire as? [String: Any], let path, map["path"] as? String == path,
              let x = (map["x"] as? NSNumber)?.doubleValue, let y = (map["y"] as? NSNumber)?.doubleValue,
              let width = (map["width"] as? NSNumber)?.doubleValue,
              let height = (map["height"] as? NSNumber)?.doubleValue,
              x >= 0, y >= 0, width > 0, height > 0, x + width <= 1.001, y + height <= 1.001 else { return nil }
        self.init(x: x, y: y, width: width, height: height)
    }

    func wire(path: String) -> [String: Any] {
        ["path": path, "x": x, "y": y, "width": width, "height": height]
    }

    /// The part of a photo that shows when it fills `screen`, centered.
    static func centered(photo: CGSize, screen: CGSize) -> BackgroundArea {
        BackgroundArea(x: 0, y: 0, width: 1, height: 1).visible(photo: photo, screen: screen)
    }

    /// The part of the photo a screen shows: zoomed in as far as it can be with all of this
    /// area in view, but always enough to fill the screen, and never past the photo's edges.
    /// `covered` is how much of the screen's left and right sides something else hides (the
    /// chat list on iPad); the area goes in the rest.
    func visible(photo: CGSize, screen: CGSize, covered: (left: Double, right: Double) = (0, 0)) -> BackgroundArea {
        guard photo.width > 0, photo.height > 0, screen.width > 0, screen.height > 0 else { return self }
        let clearWidth = max(1, screen.width - covered.left - covered.right)
        let fill = max(screen.width / photo.width, screen.height / photo.height)
        let fit = min(clearWidth / (width * photo.width), screen.height / (height * photo.height))
        let scale = max(fill, fit)
        let shownWidth = min(1, screen.width / (photo.width * scale))
        let shownHeight = min(1, screen.height / (photo.height * scale))
        let clearCenter = (covered.left + clearWidth / 2) / screen.width
        return BackgroundArea(
            x: x + width / 2 - clearCenter * shownWidth,
            y: y + height / 2 - shownHeight / 2,
            width: shownWidth,
            height: shownHeight
        ).insidePhoto()
    }

    /// What `screen` shows after a pinch and drag that started with this area filling it.
    /// The point under the fingers (`anchor`) stays under them. `translation` and `anchor` are
    /// fractions of the screen.
    func moved(
        magnification: Double, anchor: CGPoint, translation: CGSize, photo: CGSize, screen: CGSize
    ) -> BackgroundArea {
        let widest = Self.centered(photo: photo, screen: screen)
        let shown = min(max(width / max(magnification, 0.01), widest.width / Self.maxZoom), widest.width)
        let shownHeight = shown * widest.height / widest.width
        return BackgroundArea(
            x: x + anchor.x * width - (anchor.x + translation.width) * shown,
            y: y + anchor.y * height - (anchor.y + translation.height) * shownHeight,
            width: shown,
            height: shownHeight
        ).insidePhoto()
    }

    private func insidePhoto() -> BackgroundArea {
        var area = self
        area.x = min(max(x, 0), max(0, 1 - width))
        area.y = min(max(y, 0), max(0, 1 - height))
        return area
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

    /// A bubble in the sender's profile color, with the font color they picked. nil if the
    /// profile color is missing or invalid.
    struct Bubble {
        let fill: Color
        /// The same color with nothing showing through, for icons cut out of the text color.
        let solid: Color
        let text: Color
    }

    static func bubble(hex: String?, textHex: String? = nil) -> Bubble? {
        guard let hex, let color = ProfileBubbleColors.rgb(hex) else { return nil }
        let darkText = ProfileBubbleColors.prefersDarkText(color)
        let fill = readableFill(color, darkText: darkText, opacity: bubbleOpacity, textOpacity: 1)
        let solid = Color(red: fill.r, green: fill.g, blue: fill.b)
        let text = textHex.flatMap(Color.init(hex:)) ?? (darkText ? .black : .white)
        return Bubble(fill: solid.opacity(bubbleOpacity), solid: solid, text: text)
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
