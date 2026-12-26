import SwiftUI
import UIKit

enum GameVoiceText {
    static let turnOn = "Turn on voice chat"

    /// Nil when voice chat is off.
    static func status(_ phase: GameVoiceChat.Phase, isOpen: Bool, isMuted: Bool) -> String? {
        switch phase {
        case .off: return nil
        case .joining: return "Joining voice chat…"
        case .full: return "Voice is full"
        case .failed: return "Voice chat isn't working right now"
        case .on:
            if !isOpen { return "Mics muted during drawing" }
            return isMuted ? "You're muted" : "Mics open"
        }
    }
}

extension GameVoiceChat {
    var status: String? { GameVoiceText.status(phase, isOpen: isOpen, isMuted: isMuted) }

    fileprivate var isInCall: Bool { phase != .off && phase != .failed }
}

/// In the title bar of a live game, during the whole game: this person's own microphone.
struct GameVoiceButton: View {
    let voice: GameVoiceChat

    var body: some View {
        Button { Task { await voice.tapMicrophone() } } label: {
            Image(systemName: symbol)
                .foregroundStyle(voice.isInCall && voice.isMuted ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                // As wide in each state, so it doesn't move.
                .frame(minWidth: 28)
        }
        .accessibilityLabel(voice.isInCall ? "Your microphone" : GameVoiceText.turnOn)
        .accessibilityValue(voice.isInCall ? (voice.isMuted ? "Muted" : "On") : "")
    }

    private var symbol: String {
        guard voice.isInCall else { return "mic.badge.plus" }
        return voice.isMuted ? "mic.slash.fill" : "mic.fill"
    }
}

/// Above the game: whether people can talk right now, and who is there.
struct GameVoiceBar: View {
    let voice: GameVoiceChat
    /// Shows how to turn it on, for which there is time before the game.
    let isInvited: Bool
    let name: (String) -> String?
    let avatar: (String) -> MessageSenderAvatar

    var body: some View {
        if let status = voice.status {
            HStack(spacing: 8) {
                Label(status, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isTalking ? AnyShapeStyle(.green) : AnyShapeStyle(Color.smallPrint))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(voice.people) { person in
                    VoicePersonView(person: person, avatar: avatar(person.id), name: TriviaText.shownName(name(person.id)))
                }
                Menu {
                    Button("Turn Off Voice Chat", systemImage: "phone.down", role: .destructive) { voice.turnOff() }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 32, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Voice chat options")
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(maxWidth: 640)
        } else if isInvited, voice.isAvailable {
            Button { Task { await voice.turnOn() } } label: {
                Label(GameVoiceText.turnOn, systemImage: "mic.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: 600)
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }

    private var isTalking: Bool { voice.phase == .on && voice.isOpen && !voice.isMuted }

    private var symbol: String {
        switch voice.phase {
        case .joining, .full, .off: return "person.wave.2"
        case .failed: return "exclamationmark.triangle"
        case .on: return isTalking ? "mic.fill" : "mic.slash.fill"
        }
    }
}

private struct VoicePersonView: View {
    let person: GameVoiceChat.Person
    let avatar: MessageSenderAvatar
    let name: String

    var body: some View {
        AvatarView(name: avatar.name, colorHex: avatar.colorHex, photoURL: avatar.photoURL, size: 24)
            .padding(3)
            .overlay { Circle().strokeBorder(.green, lineWidth: 2).opacity(person.isSpeaking ? 1 : 0) }
            .overlay(alignment: .bottomTrailing) {
                if person.isMuted {
                    Image(systemName: "mic.slash.circle.fill")
                        .font(.system(size: 12))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                }
            }
            .opacity(person.isConnected ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: person.isSpeaking)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(!person.isConnected ? "Connecting" : person.isMuted ? "Muted" : person.isSpeaking ? "Speaking" : "")
    }
}

struct GameVoicePermissionAlert: ViewModifier {
    @Bindable var voice: GameVoiceChat
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert("Microphone Access Needed", isPresented: $voice.needsPermission) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To talk during the game, allow Yak Yak to use the microphone in Settings. You can play without it.")
        }
    }
}
