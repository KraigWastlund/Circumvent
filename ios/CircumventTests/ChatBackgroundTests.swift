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
