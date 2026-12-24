import Foundation
import StoreKit

/// Whether this copy of the app came from TestFlight. Test builds unlock Yak Yak Plus for free;
/// App Store installs never do. The same rule as RideSpeed's.
enum TestBuild {
    enum Check: Equatable, Sendable {
        case verified(AppStore.Environment)
        /// StoreKit answered but couldn't verify it, so it isn't trusted.
        case unverified
        /// StoreKit gave no answer.
        case failed
    }

    /// Anything unclear counts as an App Store install.
    static func isTestFlight(_ check: Check, receiptFileName: String?) -> Bool {
        switch check {
        case .verified(let environment): return environment == .sandbox
        case .unverified: return false
        case .failed: return receiptFileName == "sandboxReceipt"
        }
    }

    static func isTestFlight() async -> Bool {
        isTestFlight(await check(timeout: .seconds(8)), receiptFileName: Bundle.main.appStoreReceiptURL?.lastPathComponent)
    }

    /// StoreKit can take very long to answer without a connection. Its late answer is dropped.
    private static func check(timeout: Duration) async -> Check {
        let (checks, continuation) = AsyncStream.makeStream(of: Check.self)
        let ask = Task { continuation.yield(await askStoreKit()) }
        let timer = Task {
            try await Task.sleep(for: timeout)
            continuation.yield(.failed)
        }
        defer {
            ask.cancel()
            timer.cancel()
        }
        for await check in checks { return check }
        return .failed
    }

    private static func askStoreKit() async -> Check {
        do {
            switch try await AppTransaction.shared {
            case .verified(let transaction): return .verified(transaction.environment)
            case .unverified: return .unverified
            }
        } catch {
            return .failed
        }
    }
}
