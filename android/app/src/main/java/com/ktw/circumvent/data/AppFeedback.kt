package com.ktw.circumvent.data

import android.content.Context
import android.os.Build
import androidx.core.content.edit
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.BuildConfig
import com.ktw.circumvent.diagnostics
import com.ktw.kraigkit.appcheck.AppCheckConfig
import com.ktw.kraigkit.appcheck.KraigAppCheck
import com.ktw.kraigkit.appcheck.LimitedUseTokenProvider
import com.ktw.kraigkit.feedback.CallableFeedbackTransport
import com.ktw.kraigkit.feedback.FeedbackChannel
import com.ktw.kraigkit.feedback.FeedbackDeviceInfo
import com.ktw.kraigkit.feedback.FeedbackError
import com.ktw.kraigkit.feedback.FeedbackFormStatus
import com.ktw.kraigkit.feedback.FeedbackKeyValues
import com.ktw.kraigkit.feedback.FeedbackLogLine
import com.ktw.kraigkit.feedback.FeedbackMessage
import com.ktw.kraigkit.feedback.FeedbackSender
import com.ktw.kraigkit.feedback.FeedbackStateStoring
import com.ktw.kraigkit.feedback.FeedbackTransport
import com.ktw.kraigkit.feedback.KeyValueFeedbackStore

/** Settings > Send Feedback. The `feedbackToGithub` function opens a GitHub issue that waits for review. */
object AppFeedback {
    /** The function refuses a whole report if any log line has no source or is longer than this. */
    private const val LOG_SOURCE = "Android"
    private const val MAXIMUM_LOG_LINE_LENGTH = 2_000

    fun sender(context: Context): FeedbackSender {
        val app = context.applicationContext
        return sender(app.diagnostics, transport(app), store(app), deviceInfo())
    }

    fun sender(
        diagnostics: AppDiagnostics,
        transport: FeedbackTransport,
        store: FeedbackStateStoring,
        device: FeedbackDeviceInfo,
    ) = FeedbackSender(
        log = diagnostics.log,
        transport = transport,
        store = store,
        device = device,
        logLines = { if (diagnostics.crashReportsEnabled) logLines(diagnostics) else emptyList() },
    )

    private fun logLines(diagnostics: AppDiagnostics): List<FeedbackLogLine> =
        FeedbackMessage.lines(diagnostics.log.recentEntries())
            .filter { it.message.isNotBlank() }
            .map { it.copy(message = it.message.take(MAXIMUM_LOG_LINE_LENGTH), source = LOG_SOURCE) }

    private fun transport(app: Context): FeedbackTransport = CallableFeedbackTransport(
        functionUrl = CallableFeedbackTransport.functionUrl(
            projectId = checkNotNull(FirebaseApp.getInstance().options.projectId),
            region = "us-central1",
            functionName = "feedbackToGithub",
        ),
        // Set up only now, because from then on every Firebase request asks for a token first. Nothing
        // but feedback needs one.
        tokens = LimitedUseTokenProvider {
            KraigAppCheck.install(app, AppCheckConfig.forBuild(BuildConfig.DEBUG), debugAppCheckFactory)
            KraigAppCheck.limitedUseTokens.freshLimitedUseToken()
        },
    )

    /** Remembers the unsent message. */
    private fun store(app: Context): FeedbackStateStoring {
        val prefs = app.getSharedPreferences("feedback", Context.MODE_PRIVATE)
        val values = object : FeedbackKeyValues {
            override fun getString(key: String): String? = prefs.getString(key, null)
            override fun putString(key: String, value: String) = prefs.edit { putString(key, value) }
            override fun remove(key: String) = prefs.edit { remove(key) }
        }
        return KeyValueFeedbackStore(values, prefix = "feedback.")
    }

    private fun deviceInfo() = FeedbackDeviceInfo(
        appId = BuildConfig.APPLICATION_ID,
        version = BuildConfig.VERSION_NAME,
        build = BuildConfig.VERSION_CODE.toString(),
        systemVersion = "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
        deviceModel = "${Build.MANUFACTURER} ${Build.MODEL}",
        channel = FeedbackChannel.forBuild(BuildConfig.DEBUG),
    )

    /** What the form says under the message: the iPhone's sentences. The kit shows the error code below it. */
    fun statusText(status: FeedbackFormStatus): String = when (status) {
        FeedbackFormStatus.Idle -> ""
        FeedbackFormStatus.Sending -> "Sending…"
        FeedbackFormStatus.Sent -> "Sent"
        is FeedbackFormStatus.Failed -> when (status.error) {
            FeedbackError.EmptyMessage -> "Write a message first."
            is FeedbackError.RateLimited ->
                "Not sent. Too many reports in a short time. Your message is still here, so please try again later."
            FeedbackError.Unavailable ->
                "Not sent. Yak Yak couldn't reach the feedback service. Your message is still here. " +
                    "Check your connection and try again."
            FeedbackError.AppCheck ->
                "Not sent. Yak Yak couldn't confirm this copy of the app with the server. Your message is still " +
                    "here. Try again in a few minutes."
            // The iPhone also suggests removing the screenshot, which can't be added here.
            FeedbackError.Invalid ->
                "Not sent. The server couldn't read this report. Your message is still here. Try shortening it."
            FeedbackError.NotConfigured, FeedbackError.Rejected ->
                "Not sent. Something is wrong with feedback on our side. Your message is still here, so please " +
                    "try again later."
        }
    }
}
