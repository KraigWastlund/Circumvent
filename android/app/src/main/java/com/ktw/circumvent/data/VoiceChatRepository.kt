package com.ktw.circumvent.data

import com.google.firebase.firestore.DocumentReference
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Query
import com.ktw.circumvent.model.VoiceMember
import com.ktw.circumvent.model.VoiceSignal
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.tasks.await

/** Why someone can't be in the voice chat, with the text to show. */
class VoiceException(message: String, cause: Throwable? = null) : Exception(message, cause)

/** Who is in the voice chat of a game, and how they connect. */
interface VoiceSource {
    fun observeMembers(chatId: String, gameId: String): Flow<Reading<List<VoiceMember>>>

    /** Everything sent to [uid], oldest first. */
    fun observeSignals(chatId: String, gameId: String, uid: String): Flow<Reading<List<VoiceSignal>>>

    /** Waits for the server. Throws a [VoiceException] when it says no, like the next one. */
    suspend fun join(chatId: String, gameId: String, uid: String, session: String, isMuted: Boolean)

    /** Says that this person is still there. */
    suspend fun stay(chatId: String, gameId: String, uid: String, isMuted: Boolean)

    /** Doesn't wait, like the next two. */
    fun leave(chatId: String, gameId: String, uid: String)

    fun send(chatId: String, gameId: String, signal: VoiceSignal)

    fun delete(chatId: String, gameId: String, signalId: String)
}

class VoiceChatRepository(private val db: FirebaseFirestore = FirebaseFirestore.getInstance()) : VoiceSource {
    private fun game(chatId: String, gameId: String): DocumentReference =
        db.collection("chats").document(chatId).collection("games").document(gameId)

    private fun members(chatId: String, gameId: String) = game(chatId, gameId).collection("voice")

    private fun signals(chatId: String, gameId: String) = game(chatId, gameId).collection("voiceSignals")

    override fun observeMembers(chatId: String, gameId: String): Flow<Reading<List<VoiceMember>>> =
        observe(members(chatId, gameId)) { VoiceMapper.member(it.id, it.data.orEmpty()) }

    override fun observeSignals(chatId: String, gameId: String, uid: String): Flow<Reading<List<VoiceSignal>>> =
        // The rules only allow asking for one's own. Sorted here, so it needs no index.
        observe(signals(chatId, gameId).whereEqualTo("to", uid)) { VoiceMapper.signal(it.id, it.data.orEmpty()) }
            .map { if (it is Reading.Value) Reading.Value(it.value.sortedBy { signal -> signal.at }, it.fromCache) else it }

    private fun <T : Any> observe(query: Query, map: (DocumentSnapshot) -> T?): Flow<Reading<List<T>>> = callbackFlow {
        val registration = query.addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
            if (snapshot == null) {
                close(error ?: IllegalStateException("The voice chat is unavailable."))
                return@addSnapshotListener
            }
            trySend(listReading(snapshot.documents.mapNotNull(map), snapshot.metadata.isFromCache))
        }
        awaitClose { registration.remove() }
    }.distinctUntilChanged()

    override suspend fun join(chatId: String, gameId: String, uid: String, session: String, isMuted: Boolean) = ask {
        members(chatId, gameId).document(uid).set(VoiceMapper.joinFields(session, isMuted, FieldValue.serverTimestamp())).await()
    }

    override suspend fun stay(chatId: String, gameId: String, uid: String, isMuted: Boolean) = ask {
        members(chatId, gameId).document(uid).update(VoiceMapper.stayFields(isMuted, FieldValue.serverTimestamp())).await()
    }

    /** Firestore itself tries again without a connection, so an error is the server's no. */
    private suspend fun ask(write: suspend () -> Unit) = try {
        write()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        throw VoiceException("Voice chat isn't available right now.", error)
    }

    override fun leave(chatId: String, gameId: String, uid: String) {
        members(chatId, gameId).document(uid).delete()
    }

    override fun send(chatId: String, gameId: String, signal: VoiceSignal) {
        signals(chatId, gameId).add(VoiceMapper.signalFields(signal, FieldValue.serverTimestamp()))
    }

    override fun delete(chatId: String, gameId: String, signalId: String) {
        signals(chatId, gameId).document(signalId).delete()
    }
}

/** [now] is the server's time. */
internal object VoiceMapper {
    fun joinFields(session: String, isMuted: Boolean, now: Any): Map<String, Any> =
        mapOf("session" to session, "joinedAt" to now) + stayFields(isMuted, now)

    fun stayFields(isMuted: Boolean, now: Any): Map<String, Any> = mapOf("at" to now, "muted" to isMuted)

    fun member(uid: String, data: Map<*, *>): VoiceMember? = VoiceMember(
        uid = uid,
        session = data["session"] as? String ?: return null,
        joinedAt = GameMapper.millis(data["joinedAt"]),
        at = GameMapper.millis(data["at"]),
        isMuted = data["muted"] == true,
    )

    fun signalFields(signal: VoiceSignal, now: Any): Map<String, Any> = mapOf(
        "from" to signal.from,
        "to" to signal.to,
        "fromSession" to signal.fromSession,
        "toSession" to signal.toSession,
        "createdAt" to now,
    ) + when (val content = signal.content) {
        is VoiceSignal.Description -> mapOf("kind" to if (content.isOffer) "offer" else "answer", "sdp" to content.sdp)
        is VoiceSignal.Candidate -> mapOf(
            "kind" to "candidate",
            "candidate" to content.candidate,
            "sdpMid" to content.sdpMid,
            "sdpMLineIndex" to content.sdpMLineIndex,
        )
    }

    fun signal(id: String, data: Map<*, *>): VoiceSignal? = VoiceSignal(
        from = data["from"] as? String ?: return null,
        to = data["to"] as? String ?: return null,
        fromSession = data["fromSession"] as? String ?: return null,
        toSession = data["toSession"] as? String ?: return null,
        content = when (data["kind"]) {
            "offer", "answer" -> VoiceSignal.Description(data["kind"] == "offer", data["sdp"] as? String ?: return null)
            "candidate" -> VoiceSignal.Candidate(
                candidate = data["candidate"] as? String ?: return null,
                sdpMid = data["sdpMid"] as? String ?: return null,
                sdpMLineIndex = (data["sdpMLineIndex"] as? Number)?.toInt() ?: return null,
            )
            else -> return null
        },
        id = id,
        at = GameMapper.millis(data["createdAt"]),
    )
}
