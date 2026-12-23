import SwiftUI
import UIKit
import XCTest
@testable import Circumvent

final class ChatBackgroundTests: XCTestCase {
    private let steps = Array(stride(from: 0.0, through: 1.0, by: 0.25))

    private var colors: [ThreadGlass.RGB] {
        steps.flatMap { r in steps.flatMap { g in steps.map { b in (r, g, b) } } }
    }

    // MARK: Paths and mapping

    func testNewPathsAreValidAndUnique() {
        let first = ChatBackgroundPaths.newPath(chatId: "alice_bob")
        XCTAssertEqual(ChatBackgroundPaths.validated(first, chatId: "alice_bob"), first)
        XCTAssertNotEqual(first, ChatBackgroundPaths.newPath(chatId: "alice_bob"))
    }

    func testRejectsPathsOutsideTheChatsBackgroundFolder() {
        let bad: [Any?] = [
            nil, 1, "", "chats/other/background/a.jpg", "chats/c1/media/alice/a.jpg",
            "chats/c1/background/a.png", "chats/c1/background/a/b.jpg",
            "chats/c1/background/../a.jpg", "chats/c1/background/.jpg",
        ]
        for value in bad {
            XCTAssertNil(ChatBackgroundPaths.validated(value, chatId: "c1"), "\(String(describing: value))")
        }
    }

    func testChatMappingReadsBackground() {
        var data: [String: Any] = [
            "memberIds": ["alice", "bob"], "createdBy": "alice", "createdAt": Date(), "updatedAt": Date(),
        ]
        XCTAssertNil(FirestoreMapper.chat(id: "c1", data: data)?.backgroundPath)
        data["backgroundPath"] = "chats/c1/background/a.jpg"
        XCTAssertEqual(FirestoreMapper.chat(id: "c1", data: data)?.backgroundPath, "chats/c1/background/a.jpg")
        data["backgroundPath"] = "chats/c2/background/a.jpg"
        XCTAssertNotNil(FirestoreMapper.chat(id: "c1", data: data))
        XCTAssertNil(FirestoreMapper.chat(id: "c1", data: data)?.backgroundPath)
    }

    // MARK: Chosen area

    private let screens = BackgroundScreen.samples.map(\.size) + [CGSize(width: 402, height: 874), CGSize(width: 874, height: 402)]
    private let photos = [CGSize(width: 2048, height: 1536), CGSize(width: 1536, height: 2048), CGSize(width: 2048, height: 300)]

    func testAreaIsReadOnlyForItsOwnPhoto() {
        let path = "chats/c1/background/a.jpg"
        let area = BackgroundArea(x: 0.25, y: 0, width: 0.5, height: 1)
        var data: [String: Any] = [
            "memberIds": ["alice", "bob"], "createdBy": "alice", "createdAt": Date(), "updatedAt": Date(),
            "backgroundPath": path,
        ]
        func mapped() -> BackgroundArea? { FirestoreMapper.chat(id: "c1", data: data)?.backgroundArea }
        XCTAssertNil(mapped())
        data["backgroundArea"] = area.wire(path: path)
        XCTAssertEqual(mapped(), area)
        // An older app version replaced the photo.
        data["backgroundPath"] = "chats/c1/background/b.jpg"
        XCTAssertNil(mapped())
        for bad in [["x": -0.1], ["x": 0.6], ["width": 0], ["height": Double.nan], ["y": "0"]] as [[String: Any]] {
            XCTAssertNil(BackgroundArea(wire: area.wire(path: path).merging(bad) { $1 }, path: path), "\(bad)")
        }
    }

    func testWithoutAnAreaThePhotoIsCenteredAndFillsTheScreen() {
        // As `scaledToFill` draws it: full height, sides cut off evenly.
        let shown = BackgroundArea.centered(photo: CGSize(width: 2000, height: 1000), screen: CGSize(width: 400, height: 800))
        XCTAssertEqual(shown.x, 0.375, accuracy: 1e-9)
        XCTAssertEqual(shown.width, 0.25, accuracy: 1e-9)
        XCTAssertEqual(shown.y, 0, accuracy: 1e-9)
        XCTAssertEqual(shown.height, 1, accuracy: 1e-9)
    }

    func testEveryScreenFillsUndistortedAndKeepsTheChosenAreaInView() {
        for photo in photos {
            for editor in screens {
                let start = BackgroundArea.centered(photo: photo, screen: editor)
                for zoom in [1, 2, BackgroundArea.maxZoom] {
                    let chosen = start.moved(
                        magnification: zoom, anchor: CGPoint(x: 0.2, y: 0.7),
                        translation: CGSize(width: 0.3, height: -0.1), photo: photo, screen: editor
                    )
                    for screen in screens {
                        let shown = chosen.visible(photo: photo, screen: screen)
                        XCTAssertGreaterThanOrEqual(shown.x, 0)
                        XCTAssertGreaterThanOrEqual(shown.y, 0)
                        XCTAssertLessThanOrEqual(shown.x + shown.width, 1 + 1e-9)
                        XCTAssertLessThanOrEqual(shown.y + shown.height, 1 + 1e-9)
                        XCTAssertEqual(
                            shown.width * photo.width / screen.width, shown.height * photo.height / screen.height,
                            accuracy: 1e-6
                        )
                        // All of the area, unless the photo has to be cut to fill the screen.
                        let widest = BackgroundArea.centered(photo: photo, screen: screen)
                        if shown.width < widest.width - 1e-9 {
                            XCTAssertLessThanOrEqual(shown.x, chosen.x + 1e-9)
                            XCTAssertLessThanOrEqual(shown.y, chosen.y + 1e-9)
                            XCTAssertGreaterThanOrEqual(shown.x + shown.width, chosen.x + chosen.width - 1e-9)
                            XCTAssertGreaterThanOrEqual(shown.y + shown.height, chosen.y + chosen.height - 1e-9)
                        }
                    }
                    // The same screen shows exactly what was set.
                    let same = chosen.visible(photo: photo, screen: editor)
                    XCTAssertEqual(same.x, chosen.x, accuracy: 1e-9)
                    XCTAssertEqual(same.y, chosen.y, accuracy: 1e-9)
                    XCTAssertEqual(same.width, chosen.width, accuracy: 1e-9)
                }
            }
        }
    }

    func testPinchKeepsThePointUnderTheFingersAndStopsAtTheLimits() {
        let photo = CGSize(width: 1000, height: 1000), screen = CGSize(width: 500, height: 500)
        let start = BackgroundArea.centered(photo: photo, screen: screen)
        func moved(_ zoom: Double, dx: Double = 0) -> BackgroundArea {
            start.moved(
                magnification: zoom, anchor: CGPoint(x: 0.25, y: 0.5), translation: CGSize(width: dx, height: 0),
                photo: photo, screen: screen
            )
        }
        XCTAssertEqual(moved(2), BackgroundArea(x: 0.125, y: 0.25, width: 0.5, height: 0.5))
        // Dragging right shows more of the left, up to the photo's edge.
        XCTAssertEqual(moved(2, dx: 0.1).x, 0.075, accuracy: 1e-9)
        XCTAssertEqual(moved(2, dx: 5).x, 0)
        XCTAssertEqual(moved(100).width, 1 / BackgroundArea.maxZoom)
        XCTAssertEqual(moved(0.1), start)
    }

    func testAreaGoesNextToTheChatListOnIPad() {
        let photo = CGSize(width: 2000, height: 1000), screen = CGSize(width: 1000, height: 800)
        let chosen = BackgroundArea(x: 0.5, y: 0.4, width: 0.1, height: 0.2)
        let shown = chosen.visible(photo: photo, screen: screen, covered: (300, 0))
        let left = (chosen.x - shown.x) / shown.width * screen.width
        let right = (chosen.x + chosen.width - shown.x) / shown.width * screen.width
        XCTAssertGreaterThanOrEqual(left, 300 - 1e-6)
        XCTAssertLessThanOrEqual(right, 1000 + 1e-6)
        XCTAssertEqual((left + right) / 2, 650, accuracy: 1e-6)
    }

    /// The view draws the part of the photo that the math says.
    @MainActor
    func testViewDrawsTheChosenArea() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Red, green and blue thirds.
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 100), format: format).image { context in
            for (index, color) in [UIColor.red, .green, .blue].enumerated() {
                color.setFill()
                context.fill(CGRect(x: index * 100, y: 0, width: 100, height: 100))
            }
        }
        func center(_ area: BackgroundArea?) throws -> [Int] {
            let view = ChatBackgroundView(image: photo, area: area)
                .frame(width: 50, height: 50)
                .environment(\.colorScheme, .light)
            let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            var pixels = [UInt8](repeating: 0, count: 50 * 50 * 4)
            let context = try XCTUnwrap(CGContext(
                data: &pixels, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 200,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 50, height: 50))
            return (0..<3).map { Int(pixels[(25 * 50 + 25) * 4 + $0]) }
        }
        for (area, channel) in [
            (nil, 1), (BackgroundArea(x: 0, y: 0, width: 1 / 3, height: 1), 0),
            (BackgroundArea(x: 0.75, y: 0.25, width: 0.1, height: 0.3), 2),
        ] as [(BackgroundArea?, Int)] {
            let color = try center(area)
            XCTAssertEqual(color.firstIndex(of: try XCTUnwrap(color.max())), channel, "\(color)")
        }
    }

    // MARK: Readability

    /// Smallest contrast over the whole range of photo colors.
    private func worstContrast(
        _ fill: ThreadGlass.RGB, opacity: Double, darkText: Bool, textOpacity: Double, dimming: Double = 0
    ) -> Double {
        colors.map { ProfileAccent.mix($0, (0, 0, 0), dimming) }.map {
            ThreadGlass.textContrast(fill: fill, opacity: opacity, photo: $0, darkText: darkText, textOpacity: textOpacity)
        }.min()!
    }

    func testBubbleTextReadsOverAnyPhotoForAnyProfileColor() {
        for color in colors {
            let darkText = ProfileBubbleColors.prefersDarkText(color)
            for opacity in [ThreadGlass.bubbleOpacity, ThreadGlass.paperOpacity] {
                for textOpacity in [1, ThreadGlass.captionOpacity] {
                    let fill = ThreadGlass.readableFill(
                        color, darkText: darkText, opacity: opacity, textOpacity: textOpacity
                    )
                    XCTAssertGreaterThanOrEqual(
                        worstContrast(fill, opacity: opacity, darkText: darkText, textOpacity: textOpacity),
                        ProfileAccent.minContrast, "\(color)"
                    )
                }
            }
        }
    }

    func testPanelTextReadsOverAnyPhotoInLightAndDark() {
        for dark in [false, true] {
            for tint in [nil] + colors.map(Optional.some) {
                let fill = ThreadGlass.panelRGB(tint: tint, dark: dark)
                for textOpacity in [1, ThreadGlass.captionOpacity] {
                    XCTAssertGreaterThanOrEqual(
                        worstContrast(
                            fill, opacity: ThreadGlass.panelOpacity, darkText: !dark, textOpacity: textOpacity,
                            dimming: dark ? ThreadGlass.darkModeDimming : 0
                        ),
                        ProfileAccent.minContrast, "\(String(describing: tint)) dark: \(dark)"
                    )
                }
            }
        }
    }

    func testMessageBoxAndItsButtonsReadOverAnyPhotoInLightAndDark() throws {
        for dark in [false, true] {
            let fill = try rgb(UIColor(Color.appSurface), dark: dark)
            let dimming = dark ? ThreadGlass.darkModeDimming : 0
            // Typed text and the placeholder.
            for textOpacity in [1, Color.smallPrintOpacity] {
                XCTAssertGreaterThanOrEqual(
                    worstContrast(
                        fill, opacity: ThreadGlass.composerOpacity, darkText: !dark,
                        textOpacity: textOpacity, dimming: dimming
                    ),
                    ProfileAccent.minContrast, "dark: \(dark)"
                )
            }
            // The +, microphone and send icons: WCAG AA for icons is 3.
            let accent = try rgb(UIColor(named: "AccentColor"), dark: dark)
            for color in colors {
                let photo = ProfileAccent.mix(color, (0, 0, 0), dimming)
                let seen = ProfileAccent.mix(photo, fill, ThreadGlass.composerOpacity)
                XCTAssertGreaterThanOrEqual(ProfileAccent.contrast(accent, seen), 3, "\(color) dark: \(dark)")
            }
        }
    }

    /// A bar that blurs the photo or covers most of it looks solid (#143).
    @MainActor
    func testPhotoDetailShowsThroughTheBarBehindTheMessageBox() throws {
        XCTAssertLessThan(ThreadGlass.barOpacity, ThreadGlass.composerOpacity)
        let size = CGSize(width: 100, height: 60)
        // White on the left, black on the right.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 50, y: 0, width: 50, height: 60))
        }
        for scheme in [ColorScheme.light, .dark] {
            let bar = Color.clear
                .background { ComposerBarBackground() }
                .modifier(ChatBackgroundLayer(isSet: true, image: photo))
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, scheme)
            let image = try XCTUnwrap(ImageRenderer(content: bar).cgImage)
            var pixels = [UInt8](repeating: 0, count: 100 * 60 * 4)
            let context = try XCTUnwrap(CGContext(
                data: &pixels, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 400,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(origin: .zero, size: size))
            // Close to the edge between the two, where a blur would mix them.
            let row = 30 * 400
            let difference = Int(pixels[row + 45 * 4]) - Int(pixels[row + 55 * 4])
            XCTAssertGreaterThan(difference, 128, "\(scheme)")
        }
    }

    func testPresetBubblesStayDistinctAndInvalidColorsHaveNone() throws {
        let fills = try AvatarPalette.colors.map { hex in
            let color = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
            return "\(ThreadGlass.readableFill(color, darkText: false, opacity: ThreadGlass.bubbleOpacity, textOpacity: 1))"
        }
        XCTAssertEqual(Set(fills).count, AvatarPalette.colors.count)
        XCTAssertNil(ThreadGlass.bubble(hex: nil))
        XCTAssertNil(ThreadGlass.bubble(hex: "blue"))
    }

    func testBubblesOverAPhotoKeepTheSendersColor() throws {
        for hex in AvatarPalette.colors + ["#FF0000", "#0000FF", "#FF00FF", "#007AFF", "#34C759", "#FF9500", "#8E44FF"] {
            let color = try XCTUnwrap(ProfileBubbleColors.rgb(hex))
            let fill = ThreadGlass.readableFill(
                color, darkText: ProfileBubbleColors.prefersDarkText(color),
                opacity: ThreadGlass.bubbleOpacity, textOpacity: 1
            )
            for (picked, drawn) in [(color.r, fill.r), (color.g, fill.g), (color.b, fill.b)] {
                XCTAssertEqual(picked, drawn, accuracy: 0.16, hex)
            }
        }
    }

    // MARK: Small print and orange without a photo

    private func rgb(_ color: UIColor?, dark: Bool, elevated: Bool = false) throws -> ThreadGlass.RGB {
        let traits = UITraitCollection {
            $0.userInterfaceStyle = dark ? .dark : .light
            $0.userInterfaceLevel = elevated ? .elevated : .base
        }
        var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        XCTAssertTrue(try XCTUnwrap(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: nil))
        return (r, g, b)
    }

    /// What screens, sheets and list rows put behind text.
    private func systemBackgrounds(dark: Bool) throws -> [ThreadGlass.RGB] {
        let all: [UIColor] = [
            .systemBackground, .secondarySystemBackground, .tertiarySystemBackground,
            .systemGroupedBackground, .secondarySystemGroupedBackground,
            UIColor(Color.appBackground), UIColor(Color.appGroupedBackground), UIColor(Color.appSurface),
        ]
        return try [false, true].flatMap { elevated in try all.map { try rgb($0, dark: dark, elevated: elevated) } }
    }

    func testSmallPrintReadsOnEveryPlainBackground() throws {
        for dark in [false, true] {
            var backgrounds = try systemBackgrounds(dark: dark)
            backgrounds += colors.map { ProfileAccent.noteBackground(tint: $0, dark: dark) }
            if !dark {
                // Sticky notes are light in dark mode too, and shaded toward the bottom.
                let papers = StickyNote.Paper.allCases.map(\.rgb) + [(0.92, 0.92, 0.92)]
                backgrounds += papers.map { ProfileAccent.mix($0, (0, 0, 0), 0.06) }
            }
            let ink: ThreadGlass.RGB = dark ? (1, 1, 1) : (0, 0, 0)
            for background in backgrounds {
                let text = ProfileAccent.mix(background, ink, Color.smallPrintOpacity)
                XCTAssertGreaterThanOrEqual(
                    ProfileAccent.contrast(text, background), ProfileAccent.minContrast, "\(background) dark: \(dark)"
                )
            }
        }
    }

    func testOrangeTextReadsInLightAndDark() throws {
        for dark in [false, true] {
            let accent = try rgb(UIColor(named: "AccentColor"), dark: dark)
            for background in try systemBackgrounds(dark: dark) {
                XCTAssertGreaterThanOrEqual(
                    ProfileAccent.contrast(accent, background), ProfileAccent.minContrast, "\(background) dark: \(dark)"
                )
            }
            // A selected button in the formatting bar.
            let bar = try rgb(UIColor(Color.appSurface), dark: dark, elevated: true)
            XCTAssertGreaterThanOrEqual(
                ProfileAccent.contrast(accent, ProfileAccent.mix(bar, accent, 0.18)), ProfileAccent.minContrast
            )
        }
    }

    func testFillsAndDarkBackgroundsUseTheAppIconColors() throws {
        let orange = "#EFA33E", nearBlack = "#141518"
        func hex(_ color: Color, dark: Bool) throws -> String? {
            let value = try rgb(UIColor(color), dark: dark)
            return AvatarPalette.hex(from: Color(red: value.r, green: value.g, blue: value.b))
        }
        for dark in [false, true] {
            XCTAssertEqual(try hex(.accentFill, dark: dark), orange)
            XCTAssertEqual(try hex(.onAccentFill, dark: dark), nearBlack)
            XCTAssertGreaterThanOrEqual(
                ProfileAccent.contrast(try rgb(UIColor(Color.onAccentFill), dark: dark), try rgb(UIColor(Color.accentFill), dark: dark)),
                ProfileAccent.minContrast
            )
            // What names and edges in the thread are made readable against.
            let thread = ProfileAccent.threadBackground(dark: dark)
            XCTAssertEqual(
                try hex(.appBackground, dark: dark),
                AvatarPalette.hex(from: Color(red: thread.r, green: thread.g, blue: thread.b))
            )
        }
        // `UIColor(Color.accentColor)` is the system's blue outside a view.
        XCTAssertEqual(try hex(Color("AccentColor"), dark: true), orange)
        XCTAssertEqual(try hex(.appBackground, dark: true), nearBlack)
        XCTAssertEqual(try hex(.appGroupedBackground, dark: true), nearBlack)
        XCTAssertEqual(try hex(.appBackground, dark: false), "#FFFFFF")
        XCTAssertEqual(try hex(.appGroupedBackground, dark: false), "#F2F2F7")
    }

    // MARK: Store

    @MainActor
    func testStoreKeepsOnlyTheLatestImagePerChatAndReadsItOffline() async throws {
        struct Offline: Error {}
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).jpegData(withCompressionQuality: 0.8) { _ in }
        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        }

        let online = ChatBackgroundStore(directory: directory) { _ in jpeg }
        for path in ["chats/c1/background/a.jpg", "chats/c2/background/b.jpg", "chats/c1/background/c.jpg"] {
            let chatId = path.contains("c1") ? "c1" : "c2"
            let image = await online.image(for: path, chatId: chatId)
            XCTAssertNotNil(image)
        }
        XCTAssertEqual(try files(), ["chats_c1_background_c.jpg", "chats_c2_background_b.jpg"])

        let offline = ChatBackgroundStore(directory: directory) { _ in throw Offline() }
        let saved = await offline.image(for: "chats/c1/background/c.jpg", chatId: "c1")
        XCTAssertNotNil(saved)
        let missing = await offline.image(for: "chats/c1/background/a.jpg", chatId: "c1")
        XCTAssertNil(missing)

        offline.removeFiles(chatId: "c1")
        XCTAssertEqual(try files(), ["chats_c2_background_b.jpg"])
    }
}
