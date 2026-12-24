package com.ktw.circumvent.data

import android.content.Context
import android.os.Build
import android.util.Log
import androidx.core.content.edit
import com.ktw.circumvent.BuildConfig
import com.ktw.kraigkit.crashlytics.CrashlyticsCollection
import com.ktw.kraigkit.crashlytics.CrashlyticsEnvironment
import com.ktw.kraigkit.crashlytics.CrashlyticsRecording
import com.ktw.kraigkit.crashlytics.KraigCrashlytics
import com.ktw.kraigkit.crashlytics.LiveCrashlytics
import com.ktw.kraigkit.logging.LogEntry
import com.ktw.kraigkit.logging.LogLevel
import com.ktw.kraigkit.logging.LogSinks
import com.ktw.kraigkit.logging.RecentLog

/** The Crash Reports switch in Settings, remembered on this device. */
interface CrashReportsSetting {
    var isEnabled: Boolean
}

class SavedCrashReportsSetting(context: Context) : CrashReportsSetting {
    private val prefs = context.getSharedPreferences("diagnostics", Context.MODE_PRIVATE)

    override var isEnabled: Boolean
        get() = prefs.getBoolean("crashReports", true)
        set(value) = prefs.edit { putBoolean("crashReports", value) }
}

/**
 * Logging and crash reports. Reports are only sent by release builds, while Crash Reports is on, and
 * never have a user ID. The manifest keeps Crashlytics off until [start] has read the setting; after
 * that, Crashlytics remembers what it was last told.
 */
class AppDiagnostics(
    private val setting: CrashReportsSetting,
    client: CrashlyticsRecording,
    environment: CrashlyticsEnvironment,
    logcat: (LogEntry) -> Unit = {},
) {
    private val crashlytics = KraigCrashlytics(client, environment)

    /** Its recent lines are kept without email addresses and secrets. */
    val log = RecentLog(keepDebug = environment.isDebugBuild, sink = LogSinks.all(logcat, crashlytics::breadcrumb))

    var crashReportsEnabled: Boolean
        get() = setting.isEnabled
        set(value) {
            setting.isEnabled = value
            log.info("ui", "settings: crash reports ${if (value) "on" else "off"}")
            crashlytics.applyCollectionPolicy(value)
        }

    /** Applies the saved setting. Off also deletes reports left on the phone. */
    fun start() {
        crashlytics.applyCollectionPolicy(setting.isEnabled)
        log.info(
            "lifecycle",
            "launch: Yak Yak ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE}) Android ${Build.VERSION.RELEASE}",
        )
    }

    companion object {
        fun create(context: Context) = AppDiagnostics(
            setting = SavedCrashReportsSetting(context),
            client = LiveCrashlytics.orNone(context),
            environment = CrashlyticsEnvironment(
                isDebugBuild = BuildConfig.DEBUG,
                isRunningTests = CrashlyticsCollection.isRunningUnderTests(),
            ),
            logcat = ::writeToLogcat,
        )

        private fun writeToLogcat(entry: LogEntry) {
            val priority = when (entry.level) {
                LogLevel.DEBUG -> Log.DEBUG
                LogLevel.INFO -> Log.INFO
                LogLevel.WARNING -> Log.WARN
                LogLevel.ERROR -> Log.ERROR
            }
            Log.println(priority, "YakYak", "[${entry.category}] ${entry.message}")
        }
    }
}
