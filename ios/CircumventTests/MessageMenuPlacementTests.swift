import SwiftUI
import XCTest
@testable import Circumvent

final class MessageMenuPlacementTests: XCTestCase {
    private let screen = CGSize(width: 390, height: 700)
    private let menu = CGSize(width: 220, height: 250)

    private func frame(
        _ message: CGRect?, menu: CGSize? = nil, container: CGSize? = nil, trailing: Bool = false
    ) -> CGRect {
        let size = menu ?? self.menu
        return CGRect(origin: MessageMenuPlacement.origin(
            menu: size, message: message, container: container ?? screen, alignsTrailing: trailing
        ), size: size)
    }

    private static func message(_ id: String) -> Message {
        Message(id: id, chatId: "c", senderId: "u", type: .text, text: "Hi there", createdAt: Date(timeIntervalSince1970: 0))
    }

    private func assertOnScreen(_ frame: CGRect, in container: CGSize? = nil, line: UInt = #line) {
        let inside = CGRect(origin: .zero, size: container ?? screen)
            .insetBy(dx: MessageMenuPlacement.margin, dy: MessageMenuPlacement.margin)
        XCTAssertTrue(inside.contains(frame), "\(frame) is outside \(inside)", line: line)
    }

    func testOpensBelowAMessageNearTheTop() {
        let message = CGRect(x: 46, y: 0, width: 280, height: 60)
        let result = frame(message)
        XCTAssertEqual(result.minY, message.maxY + MessageMenuPlacement.gap)
        XCTAssertEqual(result.minX, message.minX)
        assertOnScreen(result)
    }

    func testOpensAboveAMessageNearTheBottom() {
        let message = CGRect(x: 46, y: 580, width: 280, height: 60)
        let result = frame(message)
        XCTAssertEqual(result.maxY, message.minY - MessageMenuPlacement.gap)
        assertOnScreen(result)
    }

    func testOwnMessageLinesUpOnTheRight() {
        let message = CGRect(x: 240, y: 200, width: 138, height: 40)
        let result = frame(message, trailing: true)
        XCTAssertEqual(result.maxX, message.maxX)
        assertOnScreen(result)
    }

    func testStaysInsideTheSides() {
        assertOnScreen(frame(CGRect(x: 0, y: 200, width: 40, height: 40), trailing: true))
        assertOnScreen(frame(CGRect(x: 340, y: 200, width: 50, height: 40)))
    }

    func testVeryLongMessageKeepsTheMenuOnScreenAtTheRoomierEnd() {
        assertOnScreen(frame(CGRect(x: 46, y: 0, width: 280, height: 700)))
        let roomBelow = frame(CGRect(x: 46, y: 0, width: 280, height: 600))
        XCTAssertEqual(roomBelow.maxY, screen.height - MessageMenuPlacement.margin)
        let roomAbove = frame(CGRect(x: 46, y: 100, width: 280, height: 600))
        XCTAssertEqual(roomAbove.minY, MessageMenuPlacement.margin)
    }

    func testLargestMenuFitsForAnyMessage() {
        let short = CGSize(width: 390, height: 300)
        let largest = MessageMenuPlacement.maxMenuSize(in: short)
        for y in stride(from: CGFloat(0), through: 260, by: 20) {
            assertOnScreen(
                frame(CGRect(x: 46, y: y, width: 200, height: 40), menu: largest, container: short),
                in: short
            )
        }
    }

    func testCenteredWithoutAMessage() {
        let result = frame(nil)
        XCTAssertEqual(result.midX, screen.width / 2)
        XCTAssertEqual(result.midY, screen.height / 2)
    }

    func testVisiblePart() {
        let viewport = CGRect(x: 0, y: 0, width: 390, height: 600)
        XCTAssertEqual(
            MessageMenuPlacement.visiblePart(of: CGRect(x: 10, y: -50, width: 100, height: 900), in: viewport),
            CGRect(x: 10, y: 0, width: 100, height: 600)
        )
        XCTAssertNil(MessageMenuPlacement.visiblePart(of: CGRect(x: 10, y: 700, width: 100, height: 40), in: viewport))
        XCTAssertNil(MessageMenuPlacement.visiblePart(of: nil, in: viewport))
    }

    func testMenuGrowsOutOfTheMessage() {
        let message = CGRect(x: 100, y: 300, width: 200, height: 40)
        let container = CGSize(width: 400, height: 800)
        func anchor(_ message: CGRect?, _ container: CGSize, trailing: Bool) -> UnitPoint {
            MessageMenuPlacement.growthAnchor(message: message, container: container, alignsTrailing: trailing)
        }
        XCTAssertEqual(anchor(message, container, trailing: true), UnitPoint(x: 0.75, y: 0.4))
        XCTAssertEqual(anchor(message, container, trailing: false), UnitPoint(x: 0.25, y: 0.4))
        XCTAssertEqual(anchor(nil, container, trailing: true), .center)
        XCTAssertEqual(anchor(message, .zero, trailing: true), .center)
    }

    // MARK: Real views

    @MainActor
    func testMenuFitsAtEveryTextSizeAndHeight() {
        let overlay = TapbackPickerOverlay(
            containerSize: .zero, current: .heart, onPick: { _ in }, onMore: {}, onReply: {}, onCopy: {}, onSelectText: {}, onTogglePin: {}, onEdit: {}, onDelete: {}, onDismiss: {}
        )
        for container in [CGSize(width: 320, height: 200), CGSize(width: 375, height: 300), CGSize(width: 402, height: 700)] {
            let limit = MessageMenuPlacement.maxMenuSize(in: container)
            for textSize in [DynamicTypeSize.large, .accessibility1, .accessibility5] {
                let host = UIHostingController(rootView: overlay.fittedMenu.dynamicTypeSize(textSize))
                host.safeAreaRegions = []
                let size = host.sizeThatFits(in: limit)
                XCTAssertGreaterThan(size.height, 100)
                XCTAssertLessThanOrEqual(size.width, limit.width + 0.5, "\(textSize) in \(container)")
                XCTAssertLessThanOrEqual(size.height, limit.height + 0.5, "\(textSize) in \(container)")
            }
        }
    }

    /// The pressed message is found inside the lazy list, in every thread style.
    @MainActor
    func testPressedMessageReportsItsFrame() throws {
        let avatar = MessageSenderAvatar(name: "Dad", colorHex: AvatarPalette.colors[0], photoURL: nil)
        for style in ThreadStyle.allCases {
            var found: CGRect?
            var viewport: CGRect?
            let list = ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(["a", "b", "c"], id: \.self) { id in
                        if style == .bubbles {
                            MessageBubbleView(
                                message: Self.message(id), isOutgoing: true, senderName: "Dad", showSenderName: false
                            )
                        } else {
                            StyledMessageRow(style: style, message: Self.message(id), senderName: "Dad", senderAvatar: avatar)
                        }
                    }
                }
            }
            .environment(\.messageMenuTargetId, "b")
            .messageMenuViewport()
            .overlayPreferenceValue(MessageMenuAnchorKey.self) { anchors in
                GeometryReader { geometry in
                    let message = anchors.message.map { geometry[$0] }
                    let list = anchors.viewport.map { geometry[$0] }
                    Color.clear
                        .onAppear { found = message; viewport = list }
                        .onChange(of: message) { _, value in found = value }
                        .onChange(of: list) { _, value in viewport = value }
                }
            }
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
            window.rootViewController = UIHostingController(rootView: list)
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let frame = try XCTUnwrap(found, "\(style)")
            let area = try XCTUnwrap(viewport, "\(style)")
            XCTAssertTrue(area.contains(CGPoint(x: frame.midX, y: frame.midY)), "\(style): \(frame)")
            XCTAssertGreaterThan(frame.minY, 15, "\(style): the second row, not the first")
            XCTAssertGreaterThan(frame.height, 10, "\(style)")
            if style == .bubbles {
                XCTAssertEqual(frame.maxX, area.maxX, accuracy: 1)
                XCTAssertLessThan(frame.width, 200, "the bubble, not the whole row")
            }
            window.isHidden = true
        }
    }

    // MARK: The list stays still while the menu is open

    func testNewMessageWaitsForTheMenuToClose() {
        var state = ChatAutoScroll()
        let now = Date()
        XCTAssertEqual(state.setMenuOpen(true, now: now), .none)
        XCTAssertEqual(state.newInformationBelowFold(now: now), .none)
        // Lifting the finger after the long press must not release it.
        XCTAssertEqual(state.setUserManipulating(true, now: now), .none)
        XCTAssertEqual(state.setUserManipulating(false, now: now), .none)
        XCTAssertFalse(state.beginScrollToBottom(now: Date()))
        XCTAssertEqual(state.setMenuOpen(false, now: now), .scrollNow)
        XCTAssertTrue(state.beginScrollToBottom(now: Date()))
    }

    func testClosingTheMenuWithNothingNewDoesNotScroll() {
        var state = ChatAutoScroll()
        XCTAssertEqual(state.setMenuOpen(true, now: Date()), .none)
        XCTAssertEqual(state.setMenuOpen(false, now: Date()), .none)
    }
}
