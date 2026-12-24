package com.ktw.circumvent

import com.ktw.circumvent.data.AppDiagnostics
import com.ktw.circumvent.data.AppFeedback
import com.ktw.circumvent.data.CrashReportsSetting
import com.ktw.kraigkit.crashlytics.CrashlyticsEnvironment
import com.ktw.kraigkit.crashlytics.CrashlyticsRecording
import com.ktw.kraigkit.crashlytics.CrashlyticsValue
import com.ktw.kraigkit.feedback.FeedbackCallFailure
import com.ktw.kraigkit.feedback.FeedbackChannel
import com.ktw.kraigkit.feedback.FeedbackDeviceInfo
import com.ktw.kraigkit.feedback.FeedbackError
import com.ktw.kraigkit.feedback.FeedbackFormStatus
import com.ktw.kraigkit.feedback.FeedbackPayload
import com.ktw.kraigkit.feedback.FeedbackTransport
import com.ktw.kraigkit.feedback.MemoryFeedbackStore
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AppFeedbackTest {
    private class Setting(override var isEnabled: Boolean) : CrashReportsSetting

    private object NoCrashlytics : CrashlyticsRecording {
        override fun log(message: String) = Unit
        override fun recordException(error: Throwable) = Unit
        override fun setCustomKey(key: String, value: CrashlyticsValue) = Unit
        override fun setCollectionEnabled(enabled: Boolean) = Unit
        override fun deleteUnsentReports() = Unit
        override fun clearUserId() = Unit
    }

    private val device = FeedbackDeviceInfo(
        "com.ktw.circumvent", "1.0", "7", "Android 14 (API 34)", "HMD Global Nokia G42 5G", FeedbackChannel.TESTING,
    )

    private fun diagnostics(crashReports: Boolean) = AppDiagnostics(
        Setting(crashReports),
        NoCrashlytics,
        CrashlyticsEnvironment(isDebugBuild = false, isRunningTests = true),
    )

    private suspend fun send(diagnostics: AppDiagnostics): FeedbackPayload {
        val sent = mutableListOf<FeedbackPayload>()
        val sender = AppFeedback.sender(diagnostics, { sent += it }, MemoryFeedbackStore(draft = "Testing"), device)
        assertEquals(null, sender.submit())
        assertEquals("", sender.draft)
        return sent.single()
    }

    @Test
    fun logLinesFollowTheRulesOfTheServer() = runTest {
        val diagnostics = diagnostics(crashReports = true)
        diagnostics.log.info("ui", "opened")
        diagnostics.log.info("ui", " ")
        diagnostics.log.info("ui", "word ".repeat(1_000))

        val logs = send(diagnostics).report.logs
        assertEquals(2, logs.size)
        assertEquals("opened", logs.first().message)
        assertTrue(logs.all { it.source.isNotBlank() && it.message.length <= 2_000 })
    }

    @Test
    fun noLogLinesWhileCrashReportsIsOff() = runTest {
        val diagnostics = diagnostics(crashReports = true)
        diagnostics.log.info("ui", "opened")
        diagnostics.crashReportsEnabled = false

        val report = send(diagnostics).report
        assertTrue(report.logs.isEmpty())
        assertEquals("Testing", report.message)
        assertEquals(device, report.device)
    }

    @Test
    fun aFailedSendKeepsTheMessage() = runTest {
        val store = MemoryFeedbackStore(draft = "Testing")
        val failing = FeedbackTransport { throw FeedbackCallFailure(FeedbackError.AppCheck, null) }
        val sender = AppFeedback.sender(diagnostics(crashReports = true), failing, store, device)
        sender.submit()

        assertEquals(FeedbackFormStatus.Failed(FeedbackError.AppCheck), sender.status)
        assertEquals("Testing", sender.draft)
        assertEquals("Testing", store.draft)
    }

    @Test
    fun everyFailureThatKeepsTheMessageSaysSo() {
        val errors = listOf(
            FeedbackError.RateLimited(0), FeedbackError.NotConfigured, FeedbackError.Unavailable,
            FeedbackError.AppCheck, FeedbackError.Invalid, FeedbackError.Rejected,
        )
        for (error in errors) {
            val text = AppFeedback.statusText(FeedbackFormStatus.Failed(error))
            assertTrue(text, text.startsWith("Not sent. ") && "Your message is still here" in text)
        }
        assertEquals("Write a message first.", AppFeedback.statusText(FeedbackFormStatus.Failed(FeedbackError.EmptyMessage)))
    }
}
