package com.ktw.circumvent

import com.google.firebase.Timestamp
import com.ktw.circumvent.data.GameVoiceSettings
import com.ktw.circumvent.data.LinkEvent
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.VoiceCall
import com.ktw.circumvent.data.VoiceEvent
import com.ktw.circumvent.data.VoiceException
import com.ktw.circumvent.data.VoiceLevels
import com.ktw.circumvent.data.VoiceLink
import com.ktw.circumvent.data.VoiceMapper
import com.ktw.circumvent.data.VoicePhone
import com.ktw.circumvent.data.VoiceSource
import com.ktw.circumvent.data.VoiceTools
import com.ktw.circumvent.model.VoiceChat
import com.ktw.circumvent.model.VoiceMember
import com.ktw.circumvent.model.VoiceSignal
import com.ktw.circumvent.model.VoiceSignal.Candidate
import com.ktw.circumvent.model.VoiceSignal.Description
import com.ktw.circumvent.ui.ChatGames
import com.ktw.circumvent.ui.GameVoice
import com.ktw.circumvent.ui.GameVoiceState
import com.ktw.circumvent.ui.VoicePerson
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Date

class VoiceChatTest {
    private fun member(uid: String, joinedAt: Long?, at: Long?) = VoiceMember(uid, "s-$uid", joinedAt, at, false)

    @Test
    fun whoIsThere() {
        val members = listOf(
            member("cat", 10, 100_000), member("ben", 20, 40_000), member("ann", 20, 90_000), member("dan", 5, 39_999), member("eve", null, null),
        )
        // Dan's app was closed a while ago, and Eve is only just coming in.
        assertEquals(listOf("cat", "ann", "ben"), VoiceChat.present(members).map { it.uid })
        // Waiting for the server's time isn't being away.
        assertEquals(listOf("ann"), VoiceChat.present(listOf(member("ann", 1, null))).map { it.uid })
        assertTrue(VoiceChat.offers("Zoe", "ann"))
        assertFalse(VoiceChat.offers("ann", "Zoe"))
    }

    @Test
    fun documentsAreAsAgreedWithTheIPhone() {
        val now = Timestamp(Date(1_767_268_800_000))
        fun stored(vararg path: String) =
            GameContract.quickDraw(*path).mapValues { (key, value) -> if (key in listOf("createdAt", "joinedAt", "at")) now else value }
        val voice = stored("voice")
        val session = voice["session"] as String
        assertEquals(voice, VoiceMapper.joinFields(session, false, now))
        assertEquals(voice - "session" - "joinedAt", VoiceMapper.stayFields(false, now))
        assertEquals(VoiceMember("ann", session, now.toDate().time, now.toDate().time, false), VoiceMapper.member("ann", voice))
        assertNull(VoiceMapper.member("ann", voice - "session"))
        for (kind in listOf("offer", "answer", "candidate")) {
            val signal = VoiceMapper.signal("x1", stored("voiceSignals", kind))!!
            assertEquals(now.toDate().time, signal.at)
            assertEquals(stored("voiceSignals", kind), VoiceMapper.signalFields(signal, now))
        }
        assertEquals(Description(true, "v=0"), VoiceMapper.signal("x1", stored("voiceSignals", "offer"))!!.content)
        assertNull(VoiceMapper.signal("x1", stored("voiceSignals", "offer") + ("kind" to "bye")))
        assertNull(VoiceMapper.signal("x1", stored("voiceSignals", "candidate") - "sdpMid"))
    }

    @Test
    fun status() {
        val on = GameVoiceState(isOn = true, people = listOf(VoicePerson("ann")))
        assertNull(GameVoiceState().status)
        assertEquals("Joining voice…", GameVoiceState(isOn = true).status)
        assertEquals("Mics open", on.status)
        assertEquals("You're muted", on.copy(isMuted = true).status)
        assertEquals("Mics muted during drawing", on.copy(isMuted = true, isDrawing = true).status)
        assertEquals("Voice is full", on.copy(isFull = true).status)
        assertEquals("Voice is paused", on.copy(isInterrupted = true).status)
        assertTrue(on.isMicrophoneOpen)
        assertFalse(on.copy(isDrawing = true).isMicrophoneOpen)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class GameVoiceTest {
    private val phone = FakePhone()
    private val settings = FakeSettings()
    private val mayTalk = MutableStateFlow(true)
    private lateinit var source: FakeVoices

    private fun TestScope.voice(uid: String = "ben"): GameVoice {
        source = FakeVoices { testScheduler.currentTime }
        val tools = VoiceTools(source, phone, settings)
        return GameVoice("game1", ChatGames("chat1", uid, backgroundScope, FakeGameSource()), tools, mayTalk)
    }

    private val call get() = phone.calls.last()

    @Test
    fun offersToTheOneWithTheLargerUid() = runTest {
        val voice = voice("ann")
        voice.turnOn()
        runCurrent()
        assertTrue(settings.isOn)
        assertEquals(listOf(VoicePerson("ann")), voice.state.people)
        source.comeIn("ben")
        runCurrent()
        val link = call.links.single()
        val own = source.members.value.first { it.uid == "ann" }.session
        assertEquals(listOf(VoiceSignal("ann", "ben", own, "s-ben", Description(true, "offer 1"))), source.sent)
        assertEquals(listOf("offer false", "own offer 1"), link.log)
        link.onEvent(LinkEvent.Found(candidate(1)))
        // Before the answer: it has to wait.
        source.receive("ben", "ann", candidate(7))
        runCurrent()
        assertEquals(candidate(1), source.sent.last().content)
        assertEquals(2, link.log.size)
        source.receive("ben", "ann", Description(false, "yes"))
        source.receive("ben", "ann", candidate(8))
        link.onEvent(LinkEvent.Connected)
        runCurrent()
        assertEquals(listOf("other yes", "add 7", "add 8"), link.log.drop(2))
        assertTrue(source.signals.value.isEmpty())
        assertTrue(voice.state.people.all { it.isConnected })
        // Once they are connected, it leaves them alone until that breaks.
        advanceTimeBy(60_000)
        assertEquals(5, link.log.size)
        link.onEvent(LinkEvent.Failed)
        runCurrent()
        assertEquals(listOf("offer true", "own offer 2"), link.log.drop(5))
        assertFalse(voice.state.people.last().isConnected)
        advanceTimeBy(15_001)
        assertEquals(listOf("offer true", "own offer 3"), link.log.drop(7))
        voice.leave()
    }

    @Test
    fun answersTheOneWithTheSmallerUid() = runTest {
        val voice = voice()
        voice.turnOn()
        runCurrent()
        // Heard of before that person is.
        source.receive("ann", "ben", Description(true, "hello"))
        runCurrent()
        assertTrue(call.links.isEmpty())
        assertEquals(1, source.signals.value.size)
        source.comeIn("ann")
        runCurrent()
        val link = call.links.single()
        assertEquals(listOf("other hello", "answer", "own answer"), link.log)
        assertEquals(Description(false, "answer"), source.sent.single().content)
        // A new way, over the same connection.
        source.receive("ann", "ben", Description(true, "again"))
        runCurrent()
        assertEquals(listOf("other again", "answer", "own answer"), link.log.drop(3))
        // For an earlier visit of this person.
        source.receive("ann", "ben", Description(true, "old"), toSession = "before")
        runCurrent()
        assertEquals(6, link.log.size)
        assertTrue(source.signals.value.isEmpty())
        // Ann's app was opened again.
        source.comeIn("ann", session = "s2")
        runCurrent()
        assertTrue(link.isClosed)
        assertEquals(2, call.links.size)
        source.goAway("ann")
        runCurrent()
        assertTrue(call.links.last().isClosed)
        assertEquals(listOf("ben"), voice.state.people.map { it.uid })
        voice.leave()
    }

    @Test
    fun nobodyIsHeardWhileSomeoneDraws() = runTest {
        val voice = voice()
        voice.turnOn()
        source.comeIn("ann")
        runCurrent()
        assertEquals(true to true, call.switches)
        mayTalk.value = false
        runCurrent()
        assertEquals(false to false, call.switches)
        assertEquals("Mics muted during drawing", voice.state.status)
        // Unmuting changes nothing about that.
        voice.mute(true)
        voice.mute(false)
        runCurrent()
        assertEquals(false to false, call.switches)
        mayTalk.value = true
        runCurrent()
        assertEquals(true to true, call.switches)
        voice.mute(true)
        runCurrent()
        assertEquals(false to true, call.switches)
        assertTrue(settings.isMuted)
        assertTrue(source.members.value.first { it.uid == "ben" }.isMuted)
        voice.mute(false)
        call.onEvent(VoiceEvent.Interrupted(true))
        runCurrent()
        assertEquals(false to false, call.switches)
        call.onEvent(VoiceEvent.Interrupted(false))
        runCurrent()
        assertEquals(true to true, call.switches)
        // The connection stayed the whole time.
        assertEquals(1, phone.calls.size)
        assertFalse(call.links.single().isClosed)
        voice.leave()
    }

    @Test
    fun showsWhoSpeaks() = runTest {
        val voice = voice()
        voice.turnOn()
        source.comeIn("ann")
        runCurrent()
        val link = call.links.single()
        link.onEvent(LinkEvent.Connected)
        link.levels = VoiceLevels(own = 0.0, other = 0.2)
        advanceTimeBy(300)
        fun speaking() = voice.state.people.filter { it.isSpeaking }.map { it.uid }
        assertEquals(listOf("ann"), speaking())
        link.levels = VoiceLevels(own = 0.2, other = 0.0)
        advanceTimeBy(250)
        assertEquals(setOf("ann", "ben"), speaking().toSet())
        advanceTimeBy(750)
        assertEquals(listOf("ben"), speaking())
        voice.mute(true)
        advanceTimeBy(1_000)
        assertTrue(speaking().isEmpty())
        link.levels = VoiceLevels(other = 0.2)
        advanceTimeBy(250)
        mayTalk.value = false
        advanceTimeBy(1_000)
        assertTrue(speaking().isEmpty())
        voice.leave()
    }

    @Test
    fun saysItIsThereAndLeaves() = runTest {
        val voice = voice()
        voice.turnOn()
        runCurrent()
        advanceTimeBy(14_000)
        assertEquals(0, source.stays)
        advanceTimeBy(17_000)
        assertEquals(2, source.stays)
        voice.leave()
        assertFalse(voice.state.isOn)
        // Back before the first visit has ended.
        voice.start()
        runCurrent()
        assertEquals(listOf("join", "leave", "join"), source.log)
        assertTrue(phone.calls.first().isClosed)
        assertTrue(voice.state.isOn)
        voice.turnOff()
        runCurrent()
        assertFalse(settings.isOn)
        assertTrue(source.members.value.isEmpty())
        assertTrue(phone.calls.last().isClosed)
    }

    @Test
    fun onlySixTalk() = runTest {
        val voice = voice("zoe")
        listOf("a", "b", "c", "d", "e", "f").forEach { source.comeIn(it) }
        advanceTimeBy(1)
        voice.turnOn()
        runCurrent()
        assertEquals("Voice is full", voice.state.status)
        assertTrue(call.links.isEmpty())
        source.goAway("c")
        runCurrent()
        assertEquals("Mics open", voice.state.status)
        assertEquals(5, call.links.size)
        voice.leave()
    }

    @Test
    fun saysWhyItEnded() = runTest {
        val voice = voice()
        voice.turnOn()
        runCurrent()
        source.comeIn("ben", session = "other phone")
        runCurrent()
        assertEquals("You're in this voice chat on another device.", voice.state.problem)
        assertFalse(voice.state.isOn)
        assertTrue(call.isClosed)
        // The other phone is still there.
        assertEquals(listOf("other phone"), source.members.value.map { it.session })

        source.failure = VoiceException("Voice chat isn't available right now.")
        voice.start()
        runCurrent()
        assertEquals("Voice chat isn't available right now.", voice.state.problem)
        source.failure = null
        voice.start()
        runCurrent()
        assertNull(voice.state.problem)
        call.onEvent(VoiceEvent.Stopped("Gone."))
        runCurrent()
        assertEquals("Gone.", voice.state.problem)
        assertTrue(source.members.value.isEmpty())
        phone.failure = VoiceException("Voice chat isn't available during a call.")
        voice.start()
        runCurrent()
        assertEquals("Voice chat isn't available during a call.", voice.state.problem)
    }

    private fun candidate(number: Int) = Candidate("$number", "0", 0)
}

private class FakeSettings : GameVoiceSettings {
    override var isOn = false
    override var isMuted = false
}

private class FakePhone : VoicePhone {
    val calls = mutableListOf<FakeCall>()
    var failure: VoiceException? = null

    override fun open(onEvent: (VoiceEvent) -> Unit): VoiceCall {
        failure?.let { throw it }
        return FakeCall(onEvent).also { calls += it }
    }
}

private class FakeCall(val onEvent: (VoiceEvent) -> Unit) : VoiceCall {
    val links = mutableListOf<FakeLink>()
    var switches = false to false
    var isClosed = false

    override fun setMicrophone(isOn: Boolean) {
        switches = switches.copy(first = isOn)
    }

    override fun setSpeaker(isOn: Boolean) {
        switches = switches.copy(second = isOn)
    }

    override fun link(onEvent: (LinkEvent) -> Unit): VoiceLink = FakeLink(onEvent).also { links += it }

    override fun close() {
        isClosed = true
    }
}

private class FakeLink(val onEvent: (LinkEvent) -> Unit) : VoiceLink {
    val log = mutableListOf<String>()
    var levels = VoiceLevels()
    var isClosed = false
    private var offers = 0

    override suspend fun offer(isRestart: Boolean) = Description(true, "offer ${++offers}").also { log += "offer $isRestart" }
    override suspend fun answer() = Description(false, "answer").also { log += "answer" }

    override suspend fun setOwn(description: Description) {
        log += "own ${description.sdp}"
    }

    override suspend fun setOther(description: Description) {
        log += "other ${description.sdp}"
    }

    override fun add(candidate: Candidate) {
        log += "add ${candidate.candidate}"
    }

    override suspend fun levels() = levels

    override fun close() {
        isClosed = true
    }
}

/** The two collections, on a server whose clock is [now]. */
private class FakeVoices(private val now: () -> Long) : VoiceSource {
    val members = MutableStateFlow(emptyList<VoiceMember>())
    val signals = MutableStateFlow(emptyList<VoiceSignal>())
    val sent = mutableListOf<VoiceSignal>()
    val log = mutableListOf<String>()
    var stays = 0
    var failure: VoiceException? = null
    private var count = 0

    fun comeIn(uid: String, session: String = "s-$uid") = put(VoiceMember(uid, session, now(), now(), false))

    fun goAway(uid: String) = members.update { all -> all.filter { it.uid != uid } }

    fun receive(from: String, to: String, content: VoiceSignal.Content, toSession: String = members.value.first { it.uid == to }.session) =
        signals.update { it + VoiceSignal(from, to, "s-$from", toSession, content, "x${++count}", now()) }

    private fun put(member: VoiceMember) = members.update { all -> all.filter { it.uid != member.uid } + member }

    override fun observeMembers(chatId: String, gameId: String): Flow<Reading<List<VoiceMember>>> =
        members.map { Reading.Value(it, false) }

    override fun observeSignals(chatId: String, gameId: String, uid: String): Flow<Reading<List<VoiceSignal>>> =
        signals.map { Reading.Value(it, false) }

    override suspend fun join(chatId: String, gameId: String, uid: String, session: String, isMuted: Boolean) {
        failure?.let { throw it }
        log += "join"
        put(VoiceMember(uid, session, now(), now(), isMuted))
    }

    override suspend fun stay(chatId: String, gameId: String, uid: String, isMuted: Boolean) {
        stays++
        put(members.value.first { it.uid == uid }.copy(at = now(), isMuted = isMuted))
    }

    override fun leave(chatId: String, gameId: String, uid: String) {
        log += "leave"
        goAway(uid)
    }

    override fun send(chatId: String, gameId: String, signal: VoiceSignal) {
        sent += signal
    }

    override fun delete(chatId: String, gameId: String, signalId: String) = signals.update { all -> all.filter { it.id != signalId } }
}
