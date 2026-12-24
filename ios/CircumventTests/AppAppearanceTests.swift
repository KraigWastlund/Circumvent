import SwiftUI
import XCTest
@testable import Circumvent

@MainActor
final class AppAppearanceTests: XCTestCase {
    private let suite = "AppAppearanceTests"
    private var defaults: UserDefaults!
    private var window: UIWindow?

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testChoicesAndStyles() {
        XCTAssertEqual(AppAppearance.allCases, [.system, .light, .dark])
        XCTAssertEqual(AppAppearance.allCases.map(\.interfaceStyle), [.unspecified, .light, .dark])
    }

    func testFollowsSystemUntilAChoiceIsMade() throws {
        XCTAssertEqual(try show().overrideUserInterfaceStyle, .unspecified)
    }

    func testUnknownSavedValueFollowsSystem() throws {
        defaults.set("sepia", forKey: AppAppearance.storageKey)
        XCTAssertEqual(try show().overrideUserInterfaceStyle, .unspecified)
    }

    func testSavedChoiceAppliesAtLaunch() throws {
        save(.dark)
        XCTAssertEqual(try show().overrideUserInterfaceStyle, .dark)
    }

    func testChangingTheChoiceUpdatesTheOpenWindow() async throws {
        let window = try show()
        for choice in [AppAppearance.dark, .light, .system, .dark, .system] {
            save(choice)
            await wait { window.overrideUserInterfaceStyle == choice.interfaceStyle }
            XCTAssertEqual(window.overrideUserInterfaceStyle, choice.interfaceStyle)
        }
    }

    func testOpenSheetChangesToo() async throws {
        save(.light)
        let model = CoverModel()
        let window = try show(model: model)
        model.showsSheet = true
        await wait { window.rootViewController?.presentedViewController?.view.window != nil }
        let sheet = try XCTUnwrap(window.rootViewController?.presentedViewController)
        XCTAssertEqual(sheet.traitCollection.userInterfaceStyle, .light)

        save(.dark)
        await wait { sheet.traitCollection.userInterfaceStyle == .dark }
        XCTAssertEqual(sheet.traitCollection.userInterfaceStyle, .dark)
    }

    /// The photo crop screen is always dark; closing it must leave the chosen appearance in place.
    func testForcedDarkScreenKeepsTheChoice() async throws {
        save(.light)
        let model = CoverModel()
        let window = try show(model: model)
        model.showsCover = true
        await wait { window.rootViewController?.presentedViewController?.traitCollection.userInterfaceStyle == .dark }
        let cover = try XCTUnwrap(window.rootViewController?.presentedViewController)
        XCTAssertEqual(cover.traitCollection.userInterfaceStyle, .dark)

        model.showsCover = false
        await wait { window.rootViewController?.presentedViewController == nil }
        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(window.rootViewController?.traitCollection.userInterfaceStyle, .light)
    }

    // MARK: - Helpers

    @Observable
    final class CoverModel {
        var showsSheet = false
        var showsCover = false
    }

    private struct Screen: View {
        @Bindable var model: CoverModel

        var body: some View {
            Text("Chats")
                .sheet(isPresented: $model.showsSheet) { Text("Settings") }
                .fullScreenCover(isPresented: $model.showsCover) {
                    Text("Crop").preferredColorScheme(.dark)
                }
        }
    }

    private func save(_ appearance: AppAppearance) {
        defaults.set(appearance.rawValue, forKey: AppAppearance.storageKey)
    }

    private func show(model: CoverModel = CoverModel()) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: Screen(model: model).appliesAppAppearance(store: defaults)
        )
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        self.window = window
        return window
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
