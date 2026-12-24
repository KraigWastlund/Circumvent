import Foundation

/// The question and choices of a poll. Neither changes once it is sent.
struct Poll: Codable, Equatable, Hashable, Sendable {
    var question: String
    var options: [String]
}

/// Poll messages: what they look like in Firestore. Pure logic so it can be unit tested.
///
/// Like a GIF, a poll goes out as a text message plus a map, so app versions from before polls
/// show the text, which spells out the question and choices. Votes are a separate map of
/// uid -> index of the choice; the server lets people change only their own entry.
/// Mirrors `isValidOptionalPoll` and `isPollVoteUpdate` in `firebase/firestore.rules`.
enum PollMessage {
    static let field = "poll"
    static let votesField = "votes"
    static let optionCount = 2...10
    static let maxQuestionLength = 300
    static let maxOptionLength = 100

    /// The `poll` map for the message document.
    static func fields(for poll: Poll) -> [String: Any] {
        ["question": poll.question, "options": poll.options]
    }

    /// - Parameter open: Decrypts stored text; nil when it can't.
    static func decode(_ value: Any?, open: (String) -> String? = { $0 }) -> Poll? {
        guard let map = value as? [String: Any],
              let question = (map["question"] as? String).flatMap(open), !question.isEmpty,
              let stored = map["options"] as? [String], optionCount.contains(stored.count)
        else { return nil }
        let options = stored.compactMap(open)
        guard options.count == stored.count else { return nil }
        return Poll(question: question, options: options)
    }

    /// Votes for choices the poll doesn't have are dropped.
    static func decodeVotes(_ value: Any?, for poll: Poll?) -> [String: Int] {
        guard let poll, let map = value as? [String: Any] else { return [:] }
        return map.compactMapValues { FirestoreMapper.int(from: $0) }
            .filter { poll.options.indices.contains($0.value) }
    }

    /// Chat list, reply quotes and (from the server) notifications.
    static func previewText(for poll: Poll) -> String {
        "Poll: \(poll.question)"
    }

    /// What app versions from before polls show.
    static func fallbackText(for poll: Poll) -> String {
        ([previewText(for: poll)] + poll.options.map { "• \($0)" }).joined(separator: "\n")
    }

    /// Tapping a choice votes for it; tapping your current one takes the vote back.
    static func vote(afterTapping index: Int, current: Int?) -> Int? {
        index == current ? nil : index
    }

    static func results(for message: Message, currentUid: String) -> PollResults? {
        guard let poll = message.poll else { return nil }
        let voters = Dictionary(grouping: message.pollVotes.keys, by: { message.pollVotes[$0] ?? 0 })
        let total = message.pollVotes.count
        return PollResults(
            question: poll.question,
            options: poll.options.enumerated().map { index, text in
                let uids = (voters[index] ?? []).sorted()
                return PollResults.Option(
                    index: index,
                    text: text,
                    voterIds: uids,
                    share: total == 0 ? 0 : Double(uids.count) / Double(total),
                    isMine: uids.contains(currentUid)
                )
            },
            total: total
        )
    }
}

struct PollResults: Equatable {
    struct Option: Equatable, Identifiable {
        var index: Int
        var text: String
        var voterIds: [String]
        /// Part of all votes, 0...1.
        var share: Double
        /// The current user picked this one.
        var isMine: Bool

        var id: Int { index }
        var countText: String { PollResults.countText(voterIds.count) }
    }

    var question: String
    var options: [Option]
    var total: Int

    var totalText: String { total == 0 ? "No votes yet" : Self.countText(total) }

    static func countText(_ count: Int) -> String {
        count == 1 ? "1 vote" : "\(count) votes"
    }
}

/// A poll being written.
struct PollDraft: Equatable {
    struct Option: Equatable, Identifiable {
        var id = UUID()
        var text = ""
    }

    var question = ""
    var options = [Option(), Option()]

    init() {}

    init(_ poll: Poll) {
        question = poll.question
        options = poll.options.map { Option(text: $0) }
    }

    /// Pasted line breaks and extra spaces become single spaces.
    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private var filledOptions: [String] {
        options.map { Self.oneLine($0.text) }.filter { !$0.isEmpty }
    }

    var isBlank: Bool { Self.oneLine(question).isEmpty && filledOptions.isEmpty }

    var canAddOption: Bool { options.count < PollMessage.optionCount.upperBound }
    var canRemoveOption: Bool { options.count > PollMessage.optionCount.lowerBound }

    /// What is wrong with what was entered, or nil. Something still missing is not a problem yet.
    var problem: String? {
        if Self.oneLine(question).utf16.count > PollMessage.maxQuestionLength {
            return "The question can be up to \(PollMessage.maxQuestionLength) characters."
        }
        let filled = filledOptions
        if filled.contains(where: { $0.utf16.count > PollMessage.maxOptionLength }) {
            return "Each choice can be up to \(PollMessage.maxOptionLength) characters."
        }
        if Set(filled.map { $0.lowercased() }).count < filled.count {
            return "Two choices are the same."
        }
        return nil
    }

    /// The poll to send, without empty choices; nil while it isn't ready.
    var poll: Poll? {
        let question = Self.oneLine(question)
        let filled = filledOptions
        guard !question.isEmpty, PollMessage.optionCount.contains(filled.count), problem == nil else { return nil }
        return Poll(question: question, options: filled)
    }
}
