import StoreKit
import SwiftUI

/// What Yak Yak Plus adds and how to get it. Closes by itself when the person gets it here.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showManage = false
    var store = PlusStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text("Yak Yak Plus")
                            .font(.largeTitle.bold())
                        Text("Messaging is always free. Plus adds:")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(PlusFeature.allCases, id: \.self, content: featureRow)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if store.hasPlus { activeSection } else { offerSection }

                    HStack(spacing: 24) {
                        Link("Terms of Use", destination: AppLinks.termsOfUseURL)
                        Link("Privacy Policy", destination: AppLinks.privacyPolicyURL)
                    }
                    .font(.footnote)
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .modifier(StoreNoticeAlert())
        .manageSubscriptionsSheet(isPresented: $showManage)
        .task { await store.loadProducts() }
        .onChange(of: store.hasPlus) { _, hasPlus in
            if hasPlus { dismiss() }
        }
        // While simulating the free tier, a test purchase doesn't turn Plus on.
        .onChange(of: store.isSubscribed) { old, new in
            if old == false, new == true { dismiss() }
        }
        .onDisappear { store.notice = nil }
    }

    private func featureRow(_ feature: PlusFeature) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: feature.systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.headline)
                Text(feature.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var offerSection: some View {
        VStack(spacing: 16) {
            if let plus = store.products[StoreProduct.plus] {
                Button {
                    Task { await store.buy(plus.id) }
                } label: {
                    Group {
                        if store.isWorking {
                            ProgressView()
                        } else {
                            Text("Subscribe for \(plus.displayPrice) per month")
                        }
                    }
                    .fontWeight(.semibold)
                    // White is hard to read on the accent color of dark mode.
                    .foregroundStyle(Color(.systemBackground))
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("subscribe")
                Text("\(plus.displayPrice) is charged to your Apple Account every month until you cancel. Cancel any time in your App Store account settings, at least a day before it renews.")
                    .font(.footnote)
                    .foregroundStyle(Color.smallPrint)
                    .multilineTextAlignment(.center)
            } else if store.isLoadingProducts {
                ProgressView()
            } else {
                Text("Couldn't load the price from the App Store.")
                    .foregroundStyle(.secondary)
                Button("Try Again") { Task { await store.loadProducts() } }
            }
            HStack(spacing: 24) {
                Button("Restore Purchases") { Task { await store.restore(announcesSuccess: false) } }
                Button("Redeem Code") { Task { await store.redeemCode() } }
            }
            .font(.subheadline)
        }
        .disabled(store.isWorking)
    }

    private var activeSection: some View {
        VStack(spacing: 12) {
            Label("You have Yak Yak Plus", systemImage: "checkmark.circle.fill")
                .font(.headline)
            if store.isSubscribed == true {
                Button("Manage Subscription") { showManage = true }
            } else {
                Text(store.isComplimentary == true
                     ? "It's free for you, with our thanks."
                     : "It's free in test versions of the app.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Shows how a tip, purchase or restore went. Only the frontmost screen may show it.
struct StoreNoticeAlert: ViewModifier {
    var isFrontmost = true
    private let store = PlusStore.shared

    init(isFrontmost: Bool = true) {
        self.isFrontmost = isFrontmost
    }

    func body(content: Content) -> some View {
        content.alert(
            store.notice?.title ?? "",
            isPresented: Binding(
                get: { isFrontmost && store.notice != nil },
                set: { if !$0, isFrontmost { store.notice = nil } }
            ),
            presenting: store.notice
        ) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
    }
}

/// Settings: Yak Yak Plus and tips.
struct StoreSettingsSections: View {
    @Binding var showPaywall: Bool
    var store = PlusStore.shared

    var body: some View {
        Section {
            Button { showPaywall = true } label: {
                LabeledContent {
                    Text(store.hasPlus ? "Active" : "Upgrade")
                } label: {
                    Label("Yak Yak Plus", systemImage: "sparkles")
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("yakYakPlus")
            Button { Task { await store.redeemCode() } } label: {
                Label("Redeem Code", systemImage: "ticket")
            }
            .accessibilityIdentifier("redeemCode")
            Button { Task { await store.restore(announcesSuccess: true) } } label: {
                Label("Restore Purchases", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("restorePurchases")
        } header: {
            Text("Yak Yak Plus")
        }
        .disabled(store.isWorking)

        Section {
            tipRow("Small Tip", id: StoreProduct.smallTip, systemImage: "cup.and.saucer")
            tipRow("Big Tip", id: StoreProduct.bigTip, systemImage: "gift")
        } header: {
            Text("Tip Jar")
        } footer: {
            Text("Tips support Yak Yak. They don't unlock anything.")
                .foregroundStyle(Color.smallPrint)
        }
        .disabled(store.isWorking)
    }

    private func tipRow(_ title: String, id: String, systemImage: String) -> some View {
        Button { Task { await store.buy(id) } } label: {
            LabeledContent {
                if let product = store.products[id] {
                    Text(product.displayPrice)
                } else if store.isLoadingProducts {
                    ProgressView()
                } else {
                    Text("Unavailable")
                }
            } label: {
                Label(title, systemImage: systemImage)
            }
        }
        .foregroundStyle(.primary)
        .disabled(store.products[id] == nil)
    }
}

/// Settings in debug and TestFlight builds only: locks Plus again, to try the free tier.
struct SimulateFreeSection: View {
    @Bindable private var store = PlusStore.shared

    var body: some View {
        if store.isTestBuild == true {
            Section {
                Toggle(isOn: $store.simulatesFree) {
                    Label("Simulate Free tier", systemImage: "person.crop.circle.badge.questionmark")
                }
                .accessibilityIdentifier("simulateFreeTier")
            } header: {
                Text("Debug")
            } footer: {
                Text("Test versions have Yak Yak Plus for free. Turn this on to see the locks, which stay even after a test purchase. The App Store version doesn't have this setting.")
                    .foregroundStyle(Color.smallPrint)
            }
        }
    }
}

/// Marks a row that opens the paywall.
struct PlusLock: View {
    var body: some View {
        Image(systemName: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Needs Yak Yak Plus")
    }
}
