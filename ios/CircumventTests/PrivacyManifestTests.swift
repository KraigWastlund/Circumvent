import XCTest
@testable import Circumvent

final class PrivacyManifestTests: XCTestCase {
    private func manifest() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    func testAppBundleDeclaresUserDefaults() throws {
        let apis = try XCTUnwrap(manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let defaults = try XCTUnwrap(apis.first {
            $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
        })
        XCTAssertEqual(defaults["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
    }

    func testNothingIsUsedForTracking() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let collected = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        XCTAssertFalse(collected.isEmpty)
        for entry in collected {
            XCTAssertEqual(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
        }
    }

    func testGameScoresAreDeclared() throws {
        let collected = try XCTUnwrap(manifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let games = try XCTUnwrap(collected.first {
            $0["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataTypeGameplayContent"
        })
        XCTAssertEqual(games["NSPrivacyCollectedDataTypeLinked"] as? Bool, true)
        XCTAssertEqual(games["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
    }

    /// iOS can label notifications with any of these, so none may keep an old app name.
    func testEveryAppNameIsYakYak() {
        for key in ["CFBundleDisplayName", "CFBundleName", "CFBundleExecutable"] {
            XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: key) as? String, "Yak Yak", key)
        }
        XCTAssertEqual(Bundle.main.bundleURL.lastPathComponent, "Yak Yak.app")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.ktw.circumvent")
    }
}
