import SwiftUI

/// Takes the place of the chat list while there is text in the search field.
struct MessageSearchResultsView: View {
    @Environment(AppSession.self) private var appSession
    let search: MessageSearch
    let text: String
    let rowBackground: Color?
    let onOpen: (MessageSearchResult) -> Void

    var body: some View {
        let chats = Dictionary(appSession.chatList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let results = search.results.filter { chats[$0.chatId] != nil }
        if !appSession.chatListLoaded {
            ProgressView("Loading chats…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if search.query == nil {
            ContentUnavailableView(
                "Keep typing",
                systemImage: "magnifyingglass",
                description: Text("Search finds words in your chats.")
            )
        } else if results.isEmpty {
            if search.isWorking {
                ProgressView("Searching…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if search.isIncomplete {
                ContentUnavailableView(
                    "No results so far",
                    systemImage: "wifi.slash",
                    description: Text(Self.incompleteMessage)
                )
            } else {
                ContentUnavailableView.search(text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else {
            List {
                Group {
                    if search.isIncomplete {
                        Label(Self.incompleteMessage, systemImage: "wifi.slash")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(results) { result in
                        if let chat = chats[result.chatId] {
                            Button { onOpen(result) } label: {
                                MessageSearchRow(
                                    result: result,
                                    chatTitle: appSession.title(for: chat),
                                    senderName: senderName(of: result),
                                    query: search.resultsQuery
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the chat at this message")
                        }
                    }
                    if search.isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                            .accessibilityLabel("Searching for more")
                    } else if search.hasMoreResults {
                        Text("Showing the newest \(MessageSearchLogic.maxResults) results. Add a word to narrow them down.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .listRowSeparator(.hidden)
                    }
                }
                .listRowBackground(rowBackground)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private static let incompleteMessage =
        "Some messages couldn't be checked. Results may be incomplete until you're back online."

    private func senderName(of result: MessageSearchResult) -> String {
        if result.message.senderId == appSession.auth.userId { return "You" }
        return appSession.name(for: result.message.senderId, inChatId: result.chatId) ?? "Family"
    }
}

private struct MessageSearchRow: View {
    let result: MessageSearchResult
    let chatTitle: String
    let senderName: String
    let query: MessageSearchQuery?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(chatTitle)
                    .font(.headline.weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 4)
                Text(RelativeTimestamp.string(from: result.message.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(senderName)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text(snippet)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var snippet: AttributedString {
        guard let query else { return AttributedString(result.message.text) }
        return MessageSearchLogic.snippet(of: result.message.text, query: query)
            .reduce(into: AttributedString()) { line, piece in
                var part = AttributedString(piece.text)
                if piece.isMatch {
                    part.inlinePresentationIntent = .stronglyEmphasized
                    part.foregroundColor = .primary
                }
                line += part
            }
    }
}
