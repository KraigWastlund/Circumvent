package com.ktw.circumvent.ui

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.LinkEvent
import com.ktw.circumvent.data.VoiceCall
import com.ktw.circumvent.data.VoiceEvent
import com.ktw.circumvent.data.VoiceException
import com.ktw.circumvent.data.VoiceLevels
import com.ktw.circumvent.data.VoiceLink
import com.ktw.circumvent.data.VoiceTools
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.VoiceChat
import com.ktw.circumvent.model.VoiceMember
import com.ktw.circumvent.model.VoiceSignal
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID

/** Someone in the voice chat. */
data class VoicePerson(
    val uid: String,
    val isSpeaking: Boolean = false,
    val isMuted: Boolean = false,
    /** This phone hears them. Always so for oneself. */
    val isConnected: Boolean = true,
)

/** The voice chat of a game, as this person has it. */
data class GameVoiceState(
    val isOn: Boolean = false,
    /** The person's own button. */
    val isMuted: Boolean = false,
    /** Nobody is heard now, because someone draws. */
    val isDrawing: Boolean = false,
    /** A phone call has the sound. */
    val isInterrupted: Boolean = false,
    val isFull: Boolean = false,
    /** Oneself too. */
    val people: List<VoicePerson> = emptyList(),
    /** Why it is off. */
    val problem: String? = null,
) {
    val isMicrophoneOpen: Boolean get() = isOn && people.isNotEmpty() && !isMuted && !isDrawing && !isInterrupted && !isFull

    /** Null while it is off. */
    val status: String?
        get() = when {
            !isOn -> null
            isFull -> "Voice is full"
            isInterrupted -> "Voice is paused"
            people.isEmpty() -> "Joining voice…"
            isDrawing -> "Mics muted during drawing"
            isMuted -> "You're muted"
            else -> "Mics open"
        }
}

/**
 * Talks with the others in a game while its screen shows. The connections stay from the first round
 * to the scores; only the microphone goes on and off, so nobody waits when a round ends.
 *
 * @param mayTalk False while someone draws, and while that isn't known.
 */
class GameVoice(
    private val gameId: String,
    private val games: ChatGames,
    private val tools: VoiceTools,
    private val mayTalk: Flow<Boolean>,
) {
    private val source = tools.source
    private val settings = tools.settings
    private val isMuted = MutableStateFlow(settings.isMuted)

    val hasMicrophone: Boolean get() = tools.hasMicrophone

    /** This person wants it, whether or not it runs now. */
    val isWanted: Boolean get() = settings.isOn

    var state by mutableStateOf(GameVoiceState(isMuted = isMuted.value))
        private set

    private var running: Job? = null

    /** Needs the permission for the microphone. */
    fun turnOn() {
        settings.isOn = true
        start()
    }

    fun turnOff() {
        settings.isOn = false
        leave()
    }

    fun mute(isMuted: Boolean) {
        settings.isMuted = isMuted
        this.isMuted.value = isMuted
        state = state.copy(isMuted = isMuted)
    }

    fun start() {
        if (running?.isActive == true) return
        val before = running
        state = GameVoiceState(isOn = true, isMuted = isMuted.value)
        running = games.scope.launch {
            // It says that this person left, which has to come first.
            before?.join()
            val problem = try {
                Visit().stay()
            } catch (error: VoiceException) {
                error.message
            }
            state = GameVoiceState(isMuted = isMuted.value, problem = problem)
        }
    }

    /** The screen closed. [start] comes back, as someone new. */
    fun leave() {
        val visit = running?.takeIf { it.isActive } ?: return
        visit.cancel()
        state = GameVoiceState(isMuted = isMuted.value)
    }

    /** From coming in to leaving. */
    private inner class Visit {
        private val session = UUID.randomUUID().toString()
        private val isInterrupted = MutableStateFlow(false)
        private val peers = mutableMapOf<String, Peer>()

        /** Each is used once, also when it is still there after deleting it. */
        private val used = mutableSetOf<String>()
        private var signals = emptyList<VoiceSignal>()
        private var members = emptyList<VoiceMember>()
        private var speaking = emptySet<String>()

        /** This account came in on another phone, which now has its place. */
        private var isReplaced = false

        /** Until it is cancelled, or throws. */
        suspend fun stay(): Nothing {
            val events = Channel<VoiceEvent>(Channel.UNLIMITED)
            val call = tools.phone.open { events.trySend(it) }
            try {
                source.join(games.chatId, gameId, games.uid, session, isMuted.value)
                coroutineScope {
                    launch {
                        for (event in events) when (event) {
                            is VoiceEvent.Interrupted -> isInterrupted.value = event.isInterrupted
                            is VoiceEvent.Stopped -> throw VoiceException(event.problem)
                        }
                    }
                    launch { sayHere() }
                    launch { switch(call) }
                    launch { followLevels() }
                    launch {
                        source.observeMembers(games.chatId, gameId).keepListening().collect {
                            meet(it, call, this@coroutineScope)
                            deliver()
                        }
                    }
                    launch {
                        source.observeSignals(games.chatId, gameId, games.uid).keepListening().collect {
                            signals = it
                            deliver()
                        }
                    }
                }
            } finally {
                call.close()
                if (!isReplaced) source.leave(games.chatId, gameId, games.uid)
            }
            awaitCancellation()
        }

        private suspend fun sayHere() {
            var isNews = false
            isMuted.collectLatest { muted ->
                // Coming in has just said the first one.
                val isSaid = !isNews
                isNews = true
                if (isSaid) delay(VoiceChat.HERE_MS)
                while (true) {
                    source.stay(games.chatId, gameId, games.uid, muted)
                    delay(VoiceChat.HERE_MS)
                }
            }
        }

        private suspend fun switch(call: VoiceCall) =
            combine(mayTalk, isMuted, isInterrupted) { mayTalk, muted, interrupted -> Triple(mayTalk, muted, interrupted) }
                .collect { (mayTalk, muted, interrupted) ->
                    call.setMicrophone(mayTalk && !muted && !interrupted)
                    // The others' too, so a phone that is slow to notice a round began gives nothing away.
                    call.setSpeaker(mayTalk && !interrupted)
                    state = state.copy(isDrawing = !mayTalk, isInterrupted = interrupted)
                    if (!mayTalk || interrupted) speaking = emptySet()
                    show()
                }

        /** Connects to who came, and lets go of who left. */
        private fun meet(all: List<VoiceMember>, call: VoiceCall, scope: CoroutineScope) {
            val self = all.firstOrNull { it.uid == games.uid }
            if (self == null || self.session != session) {
                isReplaced = self != null
                throw VoiceException(if (isReplaced) "You're in this voice chat on another device." else "You left the voice chat.")
            }
            val present = VoiceChat.present(all)
            members = present.take(VoiceChat.MAX_PEOPLE)
            // Before the server's time is there, nobody knows yet.
            val isIn = members.any { it.uid == games.uid }
            val others = if (isIn) members.filter { it.uid != games.uid } else emptyList()
            peers.values.filter { peer -> others.none { it.uid == peer.uid && it.session == peer.session } }.forEach {
                peers -= it.uid
                it.close()
            }
            others.filter { it.uid !in peers }.forEach { peers[it.uid] = Peer(it.uid, it.session, call, scope) }
            if (!isIn) members = emptyList()
            state = state.copy(isFull = !isIn && present.any { it.uid == games.uid })
            show()
        }

        private fun show() {
            state = state.copy(
                people = members.map { member ->
                    VoicePerson(
                        uid = member.uid,
                        isSpeaking = member.uid in speaking,
                        // One's own at once, without waiting for the server.
                        isMuted = if (member.uid == games.uid) isMuted.value else member.isMuted,
                        isConnected = member.uid == games.uid || peers[member.uid]?.isConnected == true,
                    )
                },
            )
        }

        private fun deliver() = signals.forEach { signal ->
            if (signal.id in used) return@forEach
            val peer = peers[signal.from]?.takeIf { it.session == signal.fromSession }
            // Someone who has just come in may be heard of a little later.
            if (signal.toSession == session && peer == null) return@forEach
            used += signal.id
            if (signal.toSession == session) peer?.receive(signal.content)
            source.delete(games.chatId, gameId, signal.id)
        }

        private suspend fun followLevels() {
            val quietFor = mutableMapOf<String, Int>()
            while (true) {
                delay(LEVEL_MS)
                if (state.isDrawing || state.isInterrupted) continue
                val connected = peers.values.filter { it.isConnected }
                val levels = connected.associate { it.uid to it.levels() }
                // Every connection has the same microphone.
                val own = levels.values.maxOfOrNull { it.own }?.takeIf { state.isMicrophoneOpen } ?: 0.0
                val now = (levels.mapValues { it.value.other } + (games.uid to own)).filterValues { it >= SPEAKING_LEVEL }.keys
                // Between two words it stays.
                quietFor.keys.retainAll { it in levels || it == games.uid }
                quietFor.replaceAll { _, times -> times + 1 }
                now.forEach { quietFor[it] = 0 }
                // It may have changed while the levels came in.
                val next = if (state.isDrawing || state.isInterrupted) emptySet() else quietFor.filterValues { it <= PAUSE_LEVELS }.keys.toSet()
                if (next != speaking) {
                    speaking = next
                    show()
                }
            }
        }

        /** The connection to one other person. */
        private inner class Peer(val uid: String, val session: String, call: VoiceCall, scope: CoroutineScope) {
            private val events = Channel<LinkEvent>(Channel.UNLIMITED)
            private val inbox = Channel<VoiceSignal.Content>(Channel.UNLIMITED)
            private val link: VoiceLink = call.link { events.trySend(it) }
            private val connected = MutableStateFlow(false)

            /** Candidates that came before the description they belong to. */
            private var early: MutableList<VoiceSignal.Candidate>? = mutableListOf()

            val isConnected: Boolean get() = connected.value

            private val job = scope.launch {
                launch { for (event in events) follow(event) }
                launch { for (content in inbox) attempt { use(content) } }
                if (VoiceChat.offers(games.uid, uid)) keepOffering()
            }

            fun receive(content: VoiceSignal.Content) {
                inbox.trySend(content)
            }

            fun close() {
                job.cancel()
                link.close()
            }

            /** A connection that closes meanwhile may never answer. */
            suspend fun levels(): VoiceLevels = attempt { withTimeoutOrNull(LEVEL_MS) { link.levels() } } ?: VoiceLevels()

            private fun follow(event: LinkEvent) {
                when (event) {
                    is LinkEvent.Found -> send(event.candidate)
                    LinkEvent.Connected -> connected.value = true
                    LinkEvent.Failed -> connected.value = false
                }
                show()
            }

            private fun send(content: VoiceSignal.Content) =
                source.send(games.chatId, gameId, VoiceSignal(games.uid, uid, this@Visit.session, session, content))

            /** Tries until they are connected, and again when that breaks. */
            private suspend fun keepOffering() {
                var isRestart = false
                while (true) {
                    attempt { propose(link.offer(isRestart)) }
                    isRestart = true
                    delay(VoiceChat.RETRY_MS)
                    connected.first { !it }
                }
            }

            /** Sent first, so the candidates come after it. */
            private suspend fun propose(description: VoiceSignal.Description) {
                send(description)
                link.setOwn(description)
            }

            private suspend fun use(content: VoiceSignal.Content) {
                when (content) {
                    is VoiceSignal.Candidate -> early?.add(content) ?: link.add(content)
                    is VoiceSignal.Description -> {
                        link.setOther(content)
                        early?.forEach(link::add)
                        early = null
                        if (content.isOffer) propose(link.answer())
                    }
                }
            }

            /** What goes wrong here is mended by the next offer. */
            private suspend fun <T> attempt(work: suspend () -> T): T? = try {
                work()
            } catch (error: VoiceException) {
                // Not for a call that is closing.
                if (currentCoroutineContext().isActive) Log.w("GameVoice", "A connection didn't work: ${error.message}")
                null
            }
        }
    }

    private companion object {
        const val LEVEL_MS = 250L

        /** Louder than breathing or a quiet room. */
        const val SPEAKING_LEVEL = 0.03

        /** For this many levels someone still counts as speaking. */
        const val PAUSE_LEVELS = 2
    }
}
