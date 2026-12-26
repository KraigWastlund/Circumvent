import SwiftUI
import UIKit

/// Everyone in the lobby of a live game.
struct LobbyPeople: View {
    let title: String
    let people: [LobbyPerson]
    let avatar: (String) -> MessageSenderAvatar

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if people.isEmpty {
                Text("Nobody yet")
                    .foregroundStyle(Color.smallPrint)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                ForEach(people) { person in
                    let picture = avatar(person.id)
                    VStack(spacing: 4) {
                        AvatarView(name: picture.name, colorHex: picture.colorHex, photoURL: picture.photoURL, size: 52)
                        Text(person.name)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(person.name)
                }
            }
        }
    }
}

/// What everyone waits for, above the button.
struct LobbyFooter: View {
    let problem: String?
    let hint: String?
    /// The button; nil for those who wait for the host.
    let action: String?
    let canStart: Bool
    let isStarting: Bool
    let onStart: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let line = problem ?? hint {
                Text(line)
                    .foregroundStyle(problem == nil ? Color.smallPrint : .red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let action {
                GameButton(title: isStarting ? "Starting…" : action, action: onStart)
                    .disabled(!canStart)
            }
        }
        .onChange(of: problem ?? hint) { _, line in
            if let line { AccessibilityNotification.Announcement(line).post() }
        }
    }
}

// MARK: - Keeping the screen on

/// Counts who needs the screen on: when one part of a game follows another, the new one can appear
/// before the old one is gone.
@MainActor
enum ScreenAwake {
    private(set) static var holders = 0 {
        didSet { UIApplication.shared.isIdleTimerDisabled = holders > 0 }
    }

    static func hold() { holders += 1 }
    static func release() { holders -= 1 }
}

/// For when nobody touches the screen, but it has to stay on.
struct StaysAwake: ViewModifier {
    var isOn = true

    @State private var isHolding = false

    func body(content: Content) -> some View {
        content
            .onAppear { hold(isOn) }
            .onChange(of: isOn) { _, isOn in hold(isOn) }
            .onDisappear { hold(false) }
    }

    private func hold(_ hold: Bool) {
        guard hold != isHolding else { return }
        isHolding = hold
        if hold { ScreenAwake.hold() } else { ScreenAwake.release() }
    }
}

/// A device whose screen locks leaves the lobby. It doesn't stay on forever after the last person
/// came or left: nobody may be looking, and the others would wait for a host who isn't there.
struct LobbyStaysAwake: ViewModifier {
    let people: [LobbyPerson]

    @State private var isAwake = true

    func body(content: Content) -> some View {
        content
            .modifier(StaysAwake(isOn: isAwake))
            .task(id: people.map(\.id)) {
                isAwake = true
                try? await Task.sleep(for: .seconds(10 * 60))
                if !Task.isCancelled { isAwake = false }
            }
    }
}
