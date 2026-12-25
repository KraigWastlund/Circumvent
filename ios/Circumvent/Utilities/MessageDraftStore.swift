import Foundation

/// A message typed in a chat's message box and not sent yet.
struct MessageDraft: Codable, Equatable {
    var text: String
    var formatting: MessageFormatting?
    var effect: MessageEffect?
    /// The message it replies to.
    var replyToId: String?
    /// Notification replies that weren't sent and are part of the text, so they aren't added again.
    var restoredReplyIds: Set<String> = []
    /// Names that aren't mentions, by `MessageMentions.Match.key`; nil when there are none. Drafts
    /// saved by older versions don't have it.
    var plainMentions: Set<String>?

    init(
        _ richText: RichText, effect: MessageEffect? = nil, replyToId: String? = nil,
        restoredReplyIds: Set<String> = [], plainMentions: Set<String> = []
    ) {
        text = richText.text
        formatting = MessageFormatting(richText)
        self.effect = effect
        self.replyToId = replyToId
        self.restoredReplyIds = restoredReplyIds
        self.plainMentions = plainMentions.isEmpty ? nil : plainMentions
    }

    var richText: RichText { RichText(text: text, formatting: formatting) }
    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Keeps each chat's unsent message on this device, per user, until it is sent or deleted.
struct MessageDraftStore {
    private static let prefix = "circumvent.messageDraft."
    var defaults: UserDefaults = .standard

    private func key(chatId: String, uid: String) -> String { "\(Self.prefix)\(uid).\(chatId)" }

    func load(chatId: String, uid: String) -> MessageDraft? {
        defaults.data(forKey: key(chatId: chatId, uid: uid))
            .flatMap { try? JSONDecoder().decode(MessageDraft.self, from: $0) }
    }

    /// A blank draft is removed.
    func save(_ draft: MessageDraft, chatId: String, uid: String) {
        guard !draft.isBlank, let data = try? JSONEncoder().encode(draft) else {
            return remove(chatId: chatId, uid: uid)
        }
        defaults.set(data, forKey: key(chatId: chatId, uid: uid))
    }

    func remove(chatId: String, uid: String) {
        defaults.removeObject(forKey: key(chatId: chatId, uid: uid))
    }

    /// On sign-out.
    func removeAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
