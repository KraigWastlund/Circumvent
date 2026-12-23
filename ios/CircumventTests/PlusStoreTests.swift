import KraigStoreKit
import StoreKit
import XCTest
@testable import Circumvent

@MainActor
final class PlusStoreTests: XCTestCase {
    private let suite = "PlusStoreTests"
    private var backend: FakeStoreBackend!
    private var defaults: UserDefaults!
    /// Set by the store when it starts listening for a complimentary unlock.
    private var sendComplimentary: ((Bool?, Bool) -> Void)?
    private var listenCount = 0

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        backend = FakeStoreBackend()
        for id in StoreProduct.all {
            backend.setProduct(StoreProductInfo(id: id, displayName: id, displayPrice: "$0.99"))
        }
        sendComplimentary = nil
        listenCount = 0
    }

    private func startedStore(isTestBuild: Bool = false) async -> PlusStore {
        let store = PlusStore(
            backend: backend,
            isTestBuild: { isTestBuild },
            listenToComplimentary: { [unowned self] _, onChange in
                listenCount += 1
                sendComplimentary = onChange
                return {}
            },
            defaults: defaults
        )
        await store.start()
        return store
    }

    func testStatus() {
        func status(_ subscribed: Bool?, _ free: Bool?, _ test: Bool?, simulate: Bool = false) -> PlusStatus {
            .resolve(subscribed: subscribed, complimentary: free, testBuild: test, simulatesFree: simulate)
        }
        XCTAssertEqual(status(false, false, false), .free)
        XCTAssertEqual(status(true, nil, nil), .active)
        XCTAssertEqual(status(false, true, nil), .active)
        XCTAssertEqual(status(false, false, true), .active)
        XCTAssertEqual(status(false, nil, false), .checking)
        XCTAssertEqual(status(true, true, true, simulate: true), .free)
        XCTAssertEqual(status(true, false, false, simulate: true), .active, "App Store installs ignore a leftover value")
    }

    func testTestFlightFailsClosed() {
        XCTAssertTrue(TestBuild.isTestFlight(.verified(.sandbox), receiptFileName: nil))
        XCTAssertFalse(TestBuild.isTestFlight(.verified(.production), receiptFileName: "sandboxReceipt"))
        XCTAssertFalse(TestBuild.isTestFlight(.unverified, receiptFileName: "sandboxReceipt"))
        XCTAssertTrue(TestBuild.isTestFlight(.failed, receiptFileName: "sandboxReceipt"))
        XCTAssertFalse(TestBuild.isTestFlight(.failed, receiptFileName: "receipt"))
        XCTAssertFalse(TestBuild.isTestFlight(.failed, receiptFileName: nil))
    }

    func testTipsThankAndUnlockNothing() async {
        let store = await startedStore()
        await store.buy(StoreProduct.bigTip)
        XCTAssertEqual(store.notice, .thankYou)
        XCTAssertEqual(store.status, .free)
    }

    func testCancelledPendingAndFailedPurchases() async {
        let store = await startedStore()
        backend.setPurchaseResult(.success(.cancelled), for: StoreProduct.smallTip)
        await store.buy(StoreProduct.smallTip)
        XCTAssertNil(store.notice)
        backend.setPurchaseResult(.success(.pending), for: StoreProduct.plus)
        await store.buy(StoreProduct.plus)
        XCTAssertEqual(store.notice, .pending)
        XCTAssertFalse(store.hasPlus)
        backend.setOffline(true)
        await store.buy(StoreProduct.plus)
        XCTAssertEqual(store.notice, .failed(PlusStore.message(for: StoreError.unavailable)))
        XCTAssertFalse(store.isWorking)
    }

    func testSubscribingUnlocksUntilItExpires() async {
        let store = await startedStore()
        await store.buy(StoreProduct.plus)
        XCTAssertTrue(store.hasPlus)
        XCTAssertNil(store.notice)
        await backend.deliverExternalEntitlement(productID: StoreProduct.plus, expired: true)
        XCTAssertEqual(store.status, .free)
    }

    func testRedeemedCodeUnlocks() async {
        let store = await startedStore()
        backend.redeemedProductID = StoreProduct.plus
        await store.redeemCode()
        XCTAssertEqual(backend.offerCodePresentationCount, 1)
        XCTAssertTrue(store.hasPlus)
    }

    func testRestore() async {
        let store = await startedStore()
        await store.restore(announcesSuccess: true)
        XCTAssertEqual(store.notice, .nothingToRestore)
        await store.buy(StoreProduct.plus)
        await store.restore(announcesSuccess: false)
        XCTAssertNil(store.notice)
        await store.restore(announcesSuccess: true)
        XCTAssertEqual(store.notice, .restored)
    }

    func testComplimentaryUnlock() async {
        let store = await startedStore()
        store.setUser("a")
        XCTAssertEqual(store.status, .checking)
        sendComplimentary?(false, false)
        XCTAssertEqual(store.status, .checking, "an empty cache isn't an answer")
        sendComplimentary?(true, false)
        XCTAssertTrue(store.hasPlus)
        sendComplimentary?(false, true)
        XCTAssertEqual(store.status, .free)

        sendComplimentary?(true, true)
        let fromA = sendComplimentary
        store.setUser("b")
        XCTAssertFalse(store.hasPlus, "it belongs to the account, not the phone")
        fromA?(true, true)
        XCTAssertFalse(store.hasPlus)
        store.setUser(nil)
        XCTAssertEqual(store.status, .free)
    }

    func testListensAgainOnlyAfterFailure() async {
        let store = await startedStore()
        store.setUser("a")
        store.setUser("a")
        XCTAssertEqual(listenCount, 1)
        sendComplimentary?(nil, false)
        XCTAssertEqual(store.status, .free)
        store.retryComplimentaryIfFailed()
        XCTAssertEqual(listenCount, 2)
    }

    func testTestBuildIsUnlockedUntilFreeIsSimulated() async {
        let store = await startedStore(isTestBuild: true)
        XCTAssertTrue(store.hasPlus)
        store.simulatesFree = true
        XCTAssertEqual(store.status, .free)
        let appStoreInstall = await startedStore()
        XCTAssertTrue(appStoreInstall.simulatesFree)
        await appStoreInstall.buy(StoreProduct.plus)
        XCTAssertTrue(appStoreInstall.hasPlus)
    }

    /// The local StoreKit file sells what the app asks for.
    func testStoreKitFileHasTheProducts() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Circumvent/Store/YakYak.storekit")
        let text = try String(contentsOf: file, encoding: .utf8)
        for id in StoreProduct.all { XCTAssertTrue(text.contains("\"\(id)\""), id) }
    }
}
