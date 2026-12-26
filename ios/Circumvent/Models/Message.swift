import Foundation

struct Message: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var chatId: String
    var senderId: String
    var type: MessageType
    var text: String?
    /// Bold, colors, lists etc. of a text message; nil when it is plain.
    var formatting: MessageFormatting?
    /// What plays when a text message arrives; see `MessageEffect`.
    var effect: MessageEffect?
    var mediaPath: String?
    /// M3: downscaled JPEG (photo thumbnail or video poster frame) in Storage.
    var thumbnailPath: String?
    var contentType: String?
    var width: Int?
    var height: Int?
    var durationSeconds: Double?
    var sizeBytes: Int?
    /// Voice messages: bar heights 0...1 (decoded from the `waveform` hex string).
    var waveform: [Float]?
    /// GIF messages are text messages ("GIF") that carry this; see `GifMessage`.
    var gif: GifAttachment?
    /// Polls are text messages that carry this; see `PollMessage`.
    var poll: Poll?
    /// uid -> index of the poll choice they picked.
    var pollVotes: [String: Int]
    /// Game cards are text messages that carry this.
    var game: GameCard?
    /// ID of the message in this chat that this one replies to; see `MessageReply`.
    var replyToId: String?
    /// Members mentioned by name: uid -> the name as written in `text`; see `MessageMentions`.
    var mentions: [String: String]
    /// The shared list a `.listChange` line is about, to open when it's tapped; nil when the line
    /// says it was deleted.
    var list: SharedListLink?
    var createdAt: Date
    /// When the sender last changed the text; nil when it was never edited.
    var editedAt: Date?
    var tapbacks: [String: Tapback]
    var readReceipts: [ReadReceipt]
    /// When each person first played a voice message; never its sender. Older app versions don't save it.
    var playedAt: [String: Date]
    /// Deleted for everyone by the sender. Only senderId / type / createdAt survive;
    /// the bubble shows a "Message deleted by …" tombstone instead.
    var isDeleted: Bool
    var deletedAt: Date?
    var deletedBy: String?
    /// Written on this device but not confirmed by the server yet (offline or on its way).
    var isSending: Bool

    init(
        id: String,
        chatId: String,
        senderId: String,
        type: MessageType,
        text: String? = nil,
        formatting: MessageFormatting? = nil,
        effect: MessageEffect? = nil,
        mediaPath: String? = nil,
        thumbnailPath: String? = nil,
        contentType: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationSeconds: Double? = nil,
        sizeBytes: Int? = nil,
        waveform: [Float]? = nil,
        gif: GifAttachment? = nil,
        poll: Poll? = nil,
        pollVotes: [String: Int] = [:],
        game: GameCard? = nil,
        replyToId: String? = nil,
        mentions: [String: String] = [:],
        list: SharedListLink? = nil,
        createdAt: Date,
        editedAt: Date? = nil,
        tapbacks: [String: Tapback] = [:],
        readReceipts: [ReadReceipt] = [],
        playedAt: [String: Date] = [:],
        isDeleted: Bool = false,
        deletedAt: Date? = nil,
        deletedBy: String? = nil,
        isSending: Bool = false
    ) {
        self.id = id
        self.chatId = chatId
        self.senderId = senderId
        self.type = type
        self.text = text
        self.formatting = formatting
        self.effect = effect
        self.mediaPath = mediaPath
        self.thumbnailPath = thumbnailPath
        self.contentType = contentType
        self.width = width
        self.height = height
        self.durationSeconds = durationSeconds
        self.sizeBytes = sizeBytes
        self.waveform = waveform
        self.gif = gif
        self.poll = poll
        self.pollVotes = pollVotes
        self.game = game
        self.replyToId = replyToId
        self.mentions = mentions
        self.list = list
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.tapbacks = tapbacks
        self.readReceipts = readReceipts
        self.playedAt = playedAt
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.deletedBy = deletedBy
        self.isSending = isSending
    }

    /// Chat event such as "Kraig added Logan" or "Kraig created the list Groceries": no sender,
    /// reactions, receipts or deletion.
    var isSystem: Bool { type.isSystem }

    var isEdited: Bool { !isDeleted && editedAt != nil }

    /// Live photo/video. A deleted media message is a tombstone, not media.
    var isMedia: Bool { !isDeleted && (type == .image || type == .video) }

    /// Storage path of a live photo message that is an animated GIF, such as one pasted from a
    /// GIF keyboard. (GIFs from the built-in picker are `isGif` instead.)
    var gifMediaPath: String? {
        guard !isDeleted, type == .image, let mediaPath, MediaPaths.isGif(mediaPath) else { return nil }
        return mediaPath
    }

    /// Live photo, video or GIF with no words to read.
    var isMediaOnly: Bool {
        isGif || (isMedia && (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// Live voice message. A deleted one is a tombstone and cannot be played.
    var isVoice: Bool { !isDeleted && type == .audio }

    /// Live GIF. A deleted one is a tombstone.
    var isGif: Bool { !isDeleted && gif != nil }

    /// Live poll. A deleted one is a tombstone.
    var isPoll: Bool { !isDeleted && poll != nil }

    /// The game of a live card this app version can show.
    var liveGame: (gameId: String, mode: GameMode)? {
        guard !isDeleted else { return nil }
        switch game {
        case .trivia(let gameId, let level): return (gameId, .trivia(level))
        case .wordGuess(let gameId): return (gameId, .wordGuess)
        case .gemBlitz(let gameId): return (gameId, .gemBlitz)
        case .wordHunt(let gameId): return (gameId, .wordHunt)
        case .links(let gameId): return (gameId, .links)
        case .sprint2048(let gameId): return (gameId, .sprint2048)
        case .sudokuMini(let gameId): return (gameId, .sudokuMini)
        case .wordBomb(let gameId): return (gameId, .wordBomb)
        case .quickDraw(let gameId): return (gameId, .quickDraw)
        case .unsupported, nil: return nil
        }
    }

    var gameId: String? { liveGame?.gameId }

    /// Storage path of the JPEG to show in the bubble: the thumbnail when present,
    /// else the full photo. Videos without a poster frame return nil (never decode MP4 as an image).
    var previewImagePath: String? {
        if isDeleted { return nil }
        if let thumbnailPath, !thumbnailPath.isEmpty { return thumbnailPath }
        return type == .image ? mediaPath : nil
    }
}
