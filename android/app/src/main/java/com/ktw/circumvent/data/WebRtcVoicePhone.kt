package com.ktw.circumvent.data

import android.content.Context
import android.util.Log
import com.ktw.circumvent.model.VoiceSignal
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.suspendCancellableCoroutine
import org.webrtc.AudioSource
import org.webrtc.AudioTrack
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RTCStatsReport
import org.webrtc.RtpReceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import org.webrtc.audio.AudioDeviceModule
import org.webrtc.audio.JavaAudioDeviceModule
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Voice over WebRTC, which encrypts it between the two phones. */
class WebRtcVoicePhone(private val context: Context) : VoicePhone {
    override fun open(onEvent: (VoiceEvent) -> Unit): VoiceCall {
        val audio = CallAudio(context, onEvent)
        if (!audio.start()) throw VoiceException("Voice chat isn't available during a call.")
        return WebRtcCall(context.applicationContext, audio, onEvent)
    }
}

/**
 * Everything of WebRTC happens on one thread, in the order it was asked for. So nothing is used
 * after it was let go, which would crash the app, and the main thread never waits for it.
 */
private class WebRtcCall(
    private val context: Context,
    private val audio: CallAudio,
    private val onEvent: (VoiceEvent) -> Unit,
) : VoiceCall {
    private val thread: ExecutorService = Executors.newSingleThreadExecutor { Thread(it, "game-voice") }

    // Only on [thread] from here on.
    private var device: AudioDeviceModule? = null
    private var factory: PeerConnectionFactory? = null
    private var source: AudioSource? = null
    private var microphone: AudioTrack? = null
    private var isSpeakerOn = false
    private val links = mutableSetOf<Link>()

    init {
        onThread {
            try {
                setUp()
            } catch (error: Exception) {
                fail(error)
            } catch (error: LinkageError) {
                // No WebRTC for this kind of phone.
                fail(error)
            }
        }
    }

    private fun fail(error: Throwable) {
        Log.w(TAG, "No voice chat", error)
        onEvent(VoiceEvent.Stopped(NOT_WORKING))
    }

    private fun setUp() {
        PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(context).createInitializationOptions())
        val device = JavaAudioDeviceModule.builder(context)
            // WebRTC's own takes over on phones without it.
            .setUseHardwareAcousticEchoCanceler(JavaAudioDeviceModule.isBuiltInAcousticEchoCancelerSupported())
            .setUseHardwareNoiseSuppressor(JavaAudioDeviceModule.isBuiltInNoiseSuppressorSupported())
            .setAudioAttributes(CallAudio.ATTRIBUTES)
            .createAudioDeviceModule()
            .also { this.device = it }
        val factory = PeerConnectionFactory.builder().setAudioDeviceModule(device).createPeerConnectionFactory().also { this.factory = it }
        val source = factory.createAudioSource(MediaConstraints()).also { this.source = it }
        microphone = factory.createAudioTrack("voice", source).apply { setEnabled(false) }
    }

    /** False once it is closed. */
    private fun onThread(work: () -> Unit): Boolean {
        if (thread.isShutdown) return false
        thread.execute {
            try {
                work()
            } catch (error: RuntimeException) {
                Log.w(TAG, "Voice chat", error)
            }
        }
        return true
    }

    override fun setMicrophone(isOn: Boolean) {
        onThread { microphone?.setEnabled(isOn) }
    }

    override fun setSpeaker(isOn: Boolean) {
        onThread {
            isSpeakerOn = isOn
            links.forEach { it.playOther() }
        }
    }

    override fun link(onEvent: (LinkEvent) -> Unit): VoiceLink = Link(onEvent).also { link -> onThread { link.open() } }

    override fun close() {
        onThread {
            links.toList().forEach { it.letGo() }
            microphone?.dispose()
            source?.dispose()
            factory?.dispose()
            device?.release()
        }
        thread.shutdown()
        audio.stop()
    }

    private inner class Link(private val onEvent: (LinkEvent) -> Unit) : VoiceLink {
        private var connection: PeerConnection? = null

        fun open() {
            val factory = factory ?: return
            val configuration = PeerConnection.RTCConfiguration(STUN).apply {
                sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
                tcpCandidatePolicy = PeerConnection.TcpCandidatePolicy.DISABLED
            }
            connection = factory.createPeerConnection(configuration, Observer(onEvent))?.also {
                it.addTrack(microphone, listOf("voice"))
                links += this
            }
        }

        fun letGo() {
            links -= this
            connection?.dispose()
            connection = null
        }

        fun playOther() {
            connection?.receivers?.forEach { it.track()?.setEnabled(isSpeakerOn) }
        }

        override fun close() {
            onThread { letGo() }
        }

        /** [work] has to resume. */
        private suspend fun <T> ask(work: (PeerConnection, CancellableContinuation<T>) -> Unit): T =
            suspendCancellableCoroutine { waiting ->
                val isRunning = onThread {
                    val connection = connection
                    if (connection == null) waiting.resumeWithException(VoiceException(NOT_WORKING)) else work(connection, waiting)
                }
                if (!isRunning) waiting.resumeWithException(VoiceException(NOT_WORKING))
            }

        override suspend fun offer(isRestart: Boolean): VoiceSignal.Description = ask { connection, waiting ->
            val constraints = MediaConstraints()
            if (isRestart) constraints.mandatory += MediaConstraints.KeyValuePair("IceRestart", "true")
            connection.createOffer(Created(waiting), constraints)
        }

        override suspend fun answer(): VoiceSignal.Description = ask { connection, waiting ->
            connection.createAnswer(Created(waiting), MediaConstraints())
        }

        override suspend fun setOwn(description: VoiceSignal.Description) = ask { connection, waiting ->
            connection.setLocalDescription(Done(waiting), description.toWebRtc())
        }

        override suspend fun setOther(description: VoiceSignal.Description) {
            ask { connection, waiting -> connection.setRemoteDescription(Done(waiting), description.toWebRtc()) }
            // Only now is there something to play.
            onThread { playOther() }
        }

        override fun add(candidate: VoiceSignal.Candidate) {
            onThread { connection?.addIceCandidate(IceCandidate(candidate.sdpMid, candidate.sdpMLineIndex, candidate.candidate)) }
        }

        override suspend fun levels(): VoiceLevels = ask { connection, waiting ->
            connection.getStats { waiting.resume(levelsIn(it)) }
        }
    }

    private companion object {
        const val TAG = "GameVoice"
        const val NOT_WORKING = "Voice chat doesn't work right now."

        /** They only tell a phone its own address. Keep the same on iPhone. */
        val STUN = listOf("stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302")
            .map { PeerConnection.IceServer.builder(it).createIceServer() }

        fun levelsIn(report: RTCStatsReport): VoiceLevels {
            fun level(type: String) = report.statsMap.values
                .firstOrNull { it.type == type && it.members["kind"] == "audio" }
                ?.members?.get("audioLevel") as? Double ?: 0.0
            return VoiceLevels(own = level("media-source"), other = level("inbound-rtp"))
        }
    }
}

private fun VoiceSignal.Description.toWebRtc() =
    SessionDescription(if (isOffer) SessionDescription.Type.OFFER else SessionDescription.Type.ANSWER, sdp)

private class Created(private val waiting: CancellableContinuation<VoiceSignal.Description>) : SdpObserver {
    override fun onCreateSuccess(description: SessionDescription) =
        waiting.resume(VoiceSignal.Description(description.type == SessionDescription.Type.OFFER, description.description))

    override fun onCreateFailure(error: String?) = waiting.resumeWithException(VoiceException(error.orEmpty()))
    override fun onSetSuccess() = Unit
    override fun onSetFailure(error: String?) = Unit
}

private class Done(private val waiting: CancellableContinuation<Unit>) : SdpObserver {
    override fun onSetSuccess() = waiting.resume(Unit)
    override fun onSetFailure(error: String?) = waiting.resumeWithException(VoiceException(error.orEmpty()))
    override fun onCreateSuccess(description: SessionDescription) = Unit
    override fun onCreateFailure(error: String?) = Unit
}

private class Observer(private val onEvent: (LinkEvent) -> Unit) : PeerConnection.Observer {
    override fun onIceCandidate(candidate: IceCandidate) =
        onEvent(LinkEvent.Found(VoiceSignal.Candidate(candidate.sdp, candidate.sdpMid.orEmpty(), candidate.sdpMLineIndex)))

    override fun onConnectionChange(state: PeerConnection.PeerConnectionState) {
        when (state) {
            PeerConnection.PeerConnectionState.CONNECTED -> onEvent(LinkEvent.Connected)
            PeerConnection.PeerConnectionState.FAILED -> onEvent(LinkEvent.Failed)
            // Disconnected often mends itself, and fails if it doesn't.
            else -> Unit
        }
    }

    override fun onSignalingChange(state: PeerConnection.SignalingState?) = Unit
    override fun onIceConnectionChange(state: PeerConnection.IceConnectionState?) = Unit
    override fun onIceConnectionReceivingChange(isReceiving: Boolean) = Unit
    override fun onIceGatheringChange(state: PeerConnection.IceGatheringState?) = Unit
    override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>?) = Unit
    override fun onAddStream(stream: MediaStream?) = Unit
    override fun onRemoveStream(stream: MediaStream?) = Unit
    override fun onDataChannel(channel: DataChannel?) = Unit
    override fun onRenegotiationNeeded() = Unit
    override fun onAddTrack(receiver: RtpReceiver?, streams: Array<out MediaStream>?) = Unit
}
