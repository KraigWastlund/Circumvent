package com.ktw.circumvent.model

/**
 * The voice chat of a game of Quick Draw. Sound goes straight from phone to phone, with one
 * connection for each pair; Firestore only has who is in it, and what two phones tell each other to
 * connect. `firestore.rules` describes both. The iPhone app does the same, so people can talk
 * whichever they have.
 */
object VoiceChat {
    /** Every phone sends its sound to each of the others, so more would be too much for some. */
    const val MAX_PEOPLE = 6

    /** How often the app says someone is still there. */
    const val HERE_MS = 15_000L

    /** Someone who said so this long before the latest one closed the app without leaving. */
    const val STALE_MS = 60_000L

    /** How long two phones get to connect before trying again. */
    const val RETRY_MS = 15_000L

    /** Everyone who is there, first come first. No clock of a phone is involved: every time is the server's. */
    fun present(members: List<VoiceMember>): List<VoiceMember> {
        val latest = members.mapNotNull { it.at }.maxOrNull() ?: 0
        return members.filter { it.joinedAt != null && (it.at ?: latest) >= latest - STALE_MS }
            .sortedWith(compareBy({ it.joinedAt }, { it.uid }))
    }

    /** One of the two makes the offer, or both would at once. */
    fun offers(uid: String, other: String): Boolean = uid < other
}

/** Someone in the voice chat, as in `voice/{uid}`. Times are null until the server has set them. */
data class VoiceMember(
    val uid: String,
    /** A new one each time they come in. */
    val session: String,
    val joinedAt: Long?,
    val at: Long?,
    val isMuted: Boolean,
)

/** One of `voiceSignals`: what one phone tells another to connect. */
data class VoiceSignal(
    val from: String,
    val to: String,
    val fromSession: String,
    val toSession: String,
    val content: Content,
    /** Of its document. Empty for one that isn't sent yet, and then there is no time either. */
    val id: String = "",
    val at: Long? = null,
) {
    sealed interface Content

    /** What sound someone can send and get, and how it is encrypted. */
    data class Description(val isOffer: Boolean, val sdp: String) : Content

    /** An address where someone may be reached. */
    data class Candidate(val candidate: String, val sdpMid: String, val sdpMLineIndex: Int) : Content
}
