import SwiftUI

/// Above the messages: the newest pinned message. Tapping goes to it, or opens the list when
/// there are more.
struct PinnedMessageBar: View {
    let quote: ReplyQuote
    let count: Int
    let onTap: () -> Void
    /// Only when this is the one pin; the list unpins the others.
    var onUnpin: (() -> Void)? = nil

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: "pin.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ReplyQuoteContent(quote: quote, lineLimit: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if count > 1 {
                    HStack(spacing: 4) {
                        Text("\(count)")
                            .monospacedDigit()
                        Image(systemName: "chevron.down")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onUnpin {
                Button("Unpin", systemImage: "pin.slash", action: onUnpin)
            }
        }
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(label)
        .accessibilityHint(count > 1 ? "Shows all pinned messages" : "Goes to the message")
        .accessibilityAction(.default, onTap)
        .accessibilityActions {
            if let onUnpin { Button("Unpin", action: onUnpin) }
        }
    }

    private var label: String {
        let message = [quote.senderName, quote.text].compactMap { $0 }.joined(separator: ": ")
        return count > 1 ? "\(count) pinned messages. Newest: \(message)" : "Pinned message. \(message)"
    }
}

/// All pinned messages of a chat, newest pin first.
struct PinnedMessagesView: View {
    let items: [PinnedItem]
    let canUnpin: Bool
    let onOpen: (String) -> Void
    let onUnpin: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(items) { item in
                HStack(spacing: 8) {
                    Button { onOpen(item.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ReplyQuoteContent(quote: item.quote, lineLimit: 4)
                            Text(item.pinnedByText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 11)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.accessibilityLabel)
                    .accessibilityHint("Goes to the message")
                    if canUnpin {
                        Button { onUnpin(item.id) } label: {
                            Image(systemName: "pin.slash")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Unpin")
                    }
                }
            }
            .navigationTitle("Pinned Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: items.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }
}
