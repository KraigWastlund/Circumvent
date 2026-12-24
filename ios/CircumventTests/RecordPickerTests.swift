import XCTest
@testable import Circumvent

final class RecordPickerTests: XCTestCase {
    /// The middle of the two, above the button.
    private let above = RecordPicker.gap + RecordPicker.choiceSize / 2

    func testMicIsLeftAndCameraRight() {
        XCTAssertEqual(RecordPicker.choice(x: -28, above: above), .voice)
        XCTAssertEqual(RecordPicker.choice(x: 28, above: above), .video)
    }

    func testNothingIsChosenOnTheButtonOrFarAway() {
        XCTAssertNil(RecordPicker.choice(x: 10, above: -18))
        XCTAssertNil(RecordPicker.choice(x: -10, above: 0))
        XCTAssertNil(RecordPicker.choice(x: -120, above: above))
        XCTAssertNil(RecordPicker.choice(x: 10, above: 200))
    }

    func testRestingOnOneChoosesIt() {
        var picker = RecordPicker()
        picker.press()
        XCTAssertNil(picker.resting)
        XCTAssertNil(picker.choose())
        // Over the camera to the mic.
        picker.move(x: 20, above: above)
        XCTAssertEqual(picker.resting, .video)
        picker.move(x: -20, above: above)
        XCTAssertEqual(picker.resting, .voice)
        XCTAssertEqual(picker.choose(), .voice)
        XCTAssertEqual(picker.phase, .chosen)
        XCTAssertNil(picker.choose(), "Starts only once")
    }

    func testSlideCountsFromWhereItWasChosen() {
        var picker = RecordPicker()
        picker.press()
        picker.move(x: -30, above: above)
        XCTAssertEqual(picker.slide, 0)
        _ = picker.choose()
        picker.move(x: -80, above: above)
        XCTAssertEqual(picker.slide, -50)
        // Over the other one: still the same recording.
        picker.move(x: 30, above: above)
        XCTAssertEqual(picker.choice, .voice)
    }

    func testLeavingBothChoosesNothing() {
        var picker = RecordPicker()
        picker.press()
        picker.move(x: 20, above: above)
        picker.move(x: 20, above: -10)
        XCTAssertNil(picker.choose())
        XCTAssertEqual(picker.phase, .held)
    }

    func testOpenedByATapWaitsForAnotherOne() {
        var picker = RecordPicker()
        picker.open()
        picker.move(x: 20, above: above)
        XCTAssertEqual(picker.phase, .open)
        XCTAssertNil(picker.choose())
        picker.close()
        XCTAssertEqual(picker, RecordPicker())
    }
}
