import XCTest
@testable import Circumvent

final class LabsTests: XCTestCase {
    func testShownInTestBuildsAndOnceUnlocked() {
        XCTAssertTrue(Labs.isVisible(isTestBuild: true, isUnlocked: false))
        XCTAssertFalse(Labs.isVisible(isTestBuild: false, isUnlocked: false))
        XCTAssertFalse(Labs.isVisible(isTestBuild: nil, isUnlocked: false))
        XCTAssertTrue(Labs.isVisible(isTestBuild: false, isUnlocked: true))
    }

    func testAppStoreInstallsIgnoreALeftoverChoice() {
        XCTAssertFalse(Labs.usesSavedChoices(isTestBuild: false, isUnlocked: false))
        XCTAssertTrue(Labs.usesSavedChoices(isTestBuild: false, isUnlocked: true))
        XCTAssertTrue(Labs.usesSavedChoices(isTestBuild: true, isUnlocked: false))
        XCTAssertTrue(Labs.usesSavedChoices(isTestBuild: nil, isUnlocked: false))
    }

    func testFlagsHaveTheirOwnKeys() {
        let keys = Labs.flags.map { $0.key }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    @MainActor
    func testComposerLayoutIsSavedAndStartsWithFiveButtons() throws {
        let name = "LabsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: Labs.unlockedKey)

        XCTAssertEqual(LabsStorage<ComposerRecordLayout>(store: defaults).wrappedValue, .fiveButtons)
        defaults.set("four", forKey: "labs.flag.composerLayout")
        XCTAssertEqual(LabsStorage<ComposerRecordLayout>(store: defaults).wrappedValue, .fourButtons)
        defaults.set("gone", forKey: "labs.flag.composerLayout")
        XCTAssertEqual(LabsStorage<ComposerRecordLayout>(store: defaults).wrappedValue, .fiveButtons)
    }
}
