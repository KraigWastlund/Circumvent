import FirebaseFirestore
import Foundation
import KraigLogging
import KraigStoreKit
import Observation
import StoreKit

/// What Yak Yak sells. The same ids are in App Store Connect and YakYak.storekit.
enum StoreProduct {
    static let smallTip = "com.ktw.circumvent.tip.small"
    static let bigTip = "com.ktw.circumvent.tip.big"
    /// Yak Yak Plus, paid monthly.
    static let plus = "com.ktw.circumvent.plus.monthly"

    static let tips = [smallTip, bigTip]
    static let all = tips + [plus]
}

/// What Yak Yak Plus adds. Everything about sending and receiving messages is free.
enum PlusFeature: CaseIterable {
    case alertSounds, backgrounds, themes, formatting

    var title: String {
        switch self {
        case .alertSounds: return "Custom alert sounds"
        case .backgrounds: return "Chat background photos"
        case .themes: return "Thread styles"
        case .formatting: return "Text formatting"
        }
    }

    var detail: String {
        switch self {
        case .alertSounds: return "Pick a sound for each chat, or record your own."
        case .backgrounds: return "Put any photo behind a chat."
        case .themes: return "Change how a chat looks."
        case .formatting: return "Write with bold, colors, lists and more."
        }
    }

    var systemImage: String {
        switch self {
        case .alertSounds: return "bell.badge"
        case .backgrounds: return "photo"
        case .themes: return "paintpalette"
        case .formatting: return "textformat"
        }
    }
}

enum PlusStatus: Equatable {
    /// Not everything has answered yet. Paid features stay locked, but nothing is taken away.
    case checking
    case free
    case active

    /// nil means not known yet. `simulatesFree` counts only in a test build, so an App Store
    /// install ignores a value left over from TestFlight.
    static func resolve(subscribed: Bool?, complimentary: Bool?, testBuild: Bool?, simulatesFree: Bool) -> PlusStatus {
        if testBuild == true, simulatesFree { return .free }
        let reasons = [subscribed, complimentary, testBuild]
        if reasons.contains(true) { return .active }
        return reasons.contains(nil) ? .checking : .free
    }
}

/// What to tell the person after a tip, purchase or restore.
enum StoreNotice: Equatable {
    case thankYou
    case pending
    case restored
    case nothingToRestore
    case failed(String)

    var title: String {
        switch self {
        case .thankYou: return "Thank You!"
        case .pending: return "Waiting for Approval"
        case .restored: return "Purchases Restored"
        case .nothingToRestore: return "Nothing to Restore"
        case .failed: return "Something Went Wrong"
        }
    }

    var message: String {
        switch self {
        case .thankYou: return "Your tip helps keep Yak Yak going."
        case .pending: return "Your purchase goes through once it's approved."
        case .restored: return "You have Yak Yak Plus."
        case .nothingToRestore: return "There is no Yak Yak Plus subscription on this Apple Account."
        case .failed(let message): return message
        }
    }
}

/// Tips, the Yak Yak Plus subscription, and everything else that decides who has Plus.
///
/// Plus is on with a current subscription (bought or from an offer code), a complimentary unlock
/// (`complimentaryPlus/{uid}`, which only Kraig can write; see the README), or a test build.
@MainActor
@Observable
final class PlusStore {
    static let shared = PlusStore(
        backend: isRunningUnitTests ? FakeStoreBackend() : StoreKitBackend(log: AppDiagnostics.log),
        isTestBuild: {
            if AppDiagnostics.isDebugBuild { return true }
            return await TestBuild.isTestFlight()
        },
        listenToComplimentary: listenInFirestore
    )

    private(set) var isSubscribed: Bool?
    private(set) var isComplimentary: Bool? = false
    private(set) var isTestBuild: Bool?
    /// By id. A product the App Store doesn't offer is missing.
    private(set) var products: [String: StoreProductInfo] = [:]
    private(set) var isLoadingProducts = false
    /// A purchase, restore or code is in progress.
    private(set) var isWorking = false
    var notice: StoreNotice?

    /// Settings > Debug > Simulate Free tier.
    var simulatesFree: Bool {
        didSet { defaults.set(simulatesFree, forKey: Self.simulatesFreeKey) }
    }

    var status: PlusStatus {
        .resolve(
            subscribed: isSubscribed, complimentary: isComplimentary,
            testBuild: isTestBuild, simulatesFree: simulatesFree
        )
    }

    var hasPlus: Bool { status == .active }

    /// Calls back with whether the person has a complimentary unlock and whether that came from
    /// the server, or with nil when it can't be read. Returns how to stop.
    typealias ComplimentaryListener = @MainActor (
        _ uid: String, _ onChange: @escaping @MainActor (_ isActive: Bool?, _ isServerCopy: Bool) -> Void
    ) -> () -> Void

    static let simulatesFreeKey = "simulateFreeTier"

    @ObservationIgnored private let backend: any StoreBackend
    @ObservationIgnored private let checkTestBuild: @MainActor () async -> Bool
    @ObservationIgnored private let listenToComplimentary: ComplimentaryListener
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var uid: String?
    @ObservationIgnored private var stopComplimentary: (() -> Void)?

    init(
        backend: any StoreBackend,
        isTestBuild: @escaping @MainActor () async -> Bool,
        listenToComplimentary: @escaping ComplimentaryListener,
        defaults: UserDefaults = .standard
    ) {
        self.backend = backend
        checkTestBuild = isTestBuild
        self.listenToComplimentary = listenToComplimentary
        self.defaults = defaults
        simulatesFree = defaults.bool(forKey: Self.simulatesFreeKey)
    }

    // MARK: Who has Plus

    /// Call at launch, so purchases approved or codes redeemed elsewhere aren't missed.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        updates = backend.observeTransactions { [weak self] update in
            // A tip that waited for approval.
            if update.isActive, StoreProduct.tips.contains(update.productID) { self?.notice = .thankYou }
            await self?.refresh()
        }
        await refresh()
        isTestBuild = await checkTestBuild()
    }

    /// Also call when the app comes to the foreground: a subscription that runs out isn't announced.
    func refresh() async {
        let subscribed = await backend.currentEntitlements().contains(StoreProduct.plus)
        if subscribed != isSubscribed { isSubscribed = subscribed }
    }

    /// Call when the signed-in person changes; nil when nobody is signed in.
    func setUser(_ newUid: String?) {
        guard newUid != uid else { return retryComplimentaryIfFailed() }
        stopComplimentary?()
        stopComplimentary = nil
        uid = newUid
        isComplimentary = newUid == nil ? false : nil
        listen()
    }

    func retryComplimentaryIfFailed() {
        if uid != nil, stopComplimentary == nil { listen() }
    }

    private func listen() {
        guard let uid else { return }
        stopComplimentary = listenToComplimentary(uid) { [weak self] isActive, isServerCopy in
            guard let self, self.uid == uid else { return }
            guard let isActive else {
                // Firestore has stopped listening.
                self.stopComplimentary = nil
                self.isComplimentary = false
                return
            }
            // An empty cache doesn't mean there is no unlock.
            guard isActive || isServerCopy else { return }
            if self.isComplimentary != isActive { self.isComplimentary = isActive }
        }
    }

    private static let listenInFirestore: ComplimentaryListener = { uid, onChange in
        let listener = Firestore.firestore().collection("complimentaryPlus").document(uid)
            .addSnapshotListener(includeMetadataChanges: true) { snapshot, _ in
                MainActor.assumeIsolated {
                    onChange(
                        snapshot.map { $0.data()?["active"] as? Bool == true },
                        snapshot?.metadata.isFromCache == false
                    )
                }
            }
        return { listener.remove() }
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // MARK: Buying

    func loadProducts() async {
        guard products.count < StoreProduct.all.count, !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            let loaded = try await backend.products(for: StoreProduct.all)
            products = Dictionary(loaded.map { ($0.id, $0) }) { first, _ in first }
        } catch {
            AppDiagnostics.log.info("store: products didn't load", category: .store)
        }
    }

    func buy(_ productID: String) async {
        await work {
            switch try await self.backend.purchase(productID) {
            case .purchased:
                if StoreProduct.tips.contains(productID) { self.notice = .thankYou }
            case .pending:
                self.notice = .pending
            case .cancelled:
                break
            }
        }
    }

    /// `announcesSuccess` is false for the paywall, which closes instead.
    func restore(announcesSuccess: Bool) async {
        await work {
            try await self.backend.sync()
            await self.refresh()
            if self.isSubscribed != true {
                self.notice = .nothingToRestore
            } else if announcesSuccess {
                self.notice = .restored
            }
        }
    }

    /// Opens Apple's sheet for codes. A redeemed code arrives like any other purchase.
    func redeemCode() async {
        await work { try await self.backend.presentOfferCodeRedemption() }
    }

    private func work(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        notice = nil
        do {
            try await operation()
        } catch StoreKitError.userCancelled {
            // Backed out of signing in to the App Store.
        } catch {
            AppDiagnostics.log.error("store: \(String(describing: type(of: error)), privacy: .public)", category: .store)
            notice = .failed(Self.message(for: error))
        }
        await refresh()
    }

    static func message(for error: Error) -> String {
        switch error {
        case StoreError.unavailable:
            return "Yak Yak can't reach the App Store. Check your connection and try again."
        case StoreError.unknownProduct:
            return "The App Store doesn't offer this right now. Please try again later."
        default:
            return "The App Store couldn't finish this. Please try again."
        }
    }
}

extension LogCategory {
    static let store: LogCategory = "store"
}
