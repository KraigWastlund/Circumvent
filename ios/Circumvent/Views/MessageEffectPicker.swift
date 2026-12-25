import SwiftUI

/// One effect to pick, or None.
private struct MessageEffectChoice: View {
    let effect: MessageEffect?
    @Binding var selection: MessageEffect?

    var body: some View {
        let isOn = selection == effect
        Button {
            // Picking it again takes it off.
            selection = isOn ? nil : effect
        } label: {
            Text(effect.map { "\($0.emoji) \($0.title)" } ?? "None")
                .font(.subheadline)
                .lineLimit(1)
                .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(isOn ? Color.accentColor.opacity(0.18) : Color.appSurface, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.accentColor, lineWidth: isOn ? 1.5 : 0) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(effect?.title ?? "No effect")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The effects in one scrolling line, under the formatting buttons.
struct MessageEffectBar: View {
    @Binding var selection: MessageEffect?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Effect")
                    .font(.subheadline.weight(.semibold))
                MessageEffectChoice(effect: nil, selection: $selection)
                ForEach(MessageEffect.Group.allCases, id: \.self) { group in
                    Text(group.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.effects, id: \.self) { effect in
                        MessageEffectChoice(effect: effect, selection: $selection)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// Holding Send opens this: pick an effect, see it on the message, and send it from here.
struct MessageEffectPicker: View {
    let text: RichText
    /// The sender's profile color.
    let bubbleColorHex: String?
    let bubbleTextColorHex: String?
    let onSend: (MessageEffect?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: MessageEffect?
    @State private var player = MessageEffectPlayer()

    init(
        text: RichText, effect: MessageEffect?, bubbleColorHex: String?, bubbleTextColorHex: String?,
        onSend: @escaping (MessageEffect?) -> Void
    ) {
        self.text = text
        self.bubbleColorHex = bubbleColorHex
        self.bubbleTextColorHex = bubbleTextColorHex
        self.onSend = onSend
        _selection = State(initialValue: effect)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .trailing)
                Divider()
                ScrollView {
                    choices.padding(16)
                }
                Button {
                    onSend(selection)
                } label: {
                    Text(selection.map { "Send with \($0.title)" } ?? "Send")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.accentProminent)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .modifier(MessageEffectShake(player: player))
            .overlay { MessageEffectOverlay(player: player) }
            .appScreenBackground()
            .navigationTitle("Send with Effect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // After the message has the new effect, so that Shout and Slam have something to move.
        .onChange(of: selection) { _, effect in player.preview(Self.previewId, effect: effect) }
        .onDisappear { player.stop() }
    }

    private static let previewId = "preview"

    private var preview: some View {
        let message = Message(
            id: Self.previewId, chatId: "", senderId: "", type: .text, text: text.text, effect: selection,
            createdAt: .distantPast
        )
        let colors = ProfileBubbleColors(hex: bubbleColorHex, textHex: bubbleTextColorHex)
        let fill = colors?.background ?? .accentFill
        let textColor = colors?.foreground ?? .onAccentFill
        return FormattedMessageText(richText: text, background: fill, textColor: textColor)
            .lineLimit(3)
            .frame(maxHeight: 84, alignment: .top)
            .clipped()
            .invisibleInk(message, player: player)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(textColor)
            .background(fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
            .messageEffectTap(message, player: player)
            .messageEffect(message, player: player, growth: 1.35, anchor: .trailing)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 14) {
            MessageEffectChoice(effect: nil, selection: $selection)
            ForEach(MessageEffect.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 128), spacing: 8, alignment: .leading)],
                        alignment: .leading, spacing: 8
                    ) {
                        ForEach(group.effects, id: \.self) { effect in
                            MessageEffectChoice(effect: effect, selection: $selection)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Above the message box: the effect the unsent message has.
struct MessageEffectDraftBar: View {
    let effect: MessageEffect
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text("\(effect.emoji) \(effect.title)")
                .font(.footnote.weight(.semibold))
                .accessibilityLabel("Effect: \(effect.title)")
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove effect")
        }
        .padding(.leading, 12)
        .background(Color.appSurface, in: Capsule())
        .padding(.top, 6)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
