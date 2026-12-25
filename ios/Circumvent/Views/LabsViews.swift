import SwiftUI

/// Settings > Labs: things to try out. Only in Debug and TestFlight builds, or once unlocked
/// with `LabsVersionFooter`.
struct LabsSection: View {
    @AppStorage(Labs.unlockedKey) private var isUnlocked = false

    var body: some View {
        if Labs.isVisible(isTestBuild: PlusStore.shared.isTestBuild, isUnlocked: isUnlocked) {
            Section {
                ForEach(Labs.flags.indices, id: \.self) { row(for: Labs.flags[$0]) }
            } header: {
                Text("Labs")
            } footer: {
                Text("Things we're trying out. They may change or go away.")
                    .foregroundStyle(Color.smallPrint)
            }
        }
    }

    private func row<Flag: LabsFlag>(for flag: Flag.Type) -> AnyView {
        AnyView(LabsFlagRow<Flag>())
    }
}

private struct LabsFlagRow<Flag: LabsFlag>: View {
    @AppStorage(Flag.storageKey) private var choice = Flag.defaultChoice

    var body: some View {
        Picker(selection: $choice) {
            ForEach(Array(Flag.allCases), id: \.self) { Text($0.title).tag($0) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(Flag.title)
                Text(choice.detail)
                    .font(.footnote)
                    .foregroundStyle(Color.smallPrint)
            }
        }
        .accessibilityIdentifier("labs.\(Flag.key)")
    }
}

/// The app version at the bottom of Settings. Tapping it 7 times shows Labs in any build.
struct LabsVersionFooter: View {
    @AppStorage(Labs.unlockedKey) private var isUnlocked = false
    @State private var taps = 0

    var body: some View {
        Text(verbatim: "Yak Yak \(AppVersion.display)")
            .foregroundStyle(Color.smallPrint)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture {
                taps += 1
                if taps == Labs.tapsToUnlock { isUnlocked = true }
            }
            .sensoryFeedback(.success, trigger: isUnlocked)
            .accessibilityIdentifier("appVersion")
    }
}
