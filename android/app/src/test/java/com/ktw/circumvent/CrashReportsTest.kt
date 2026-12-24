package com.ktw.circumvent

import com.ktw.circumvent.data.AppDiagnostics
import com.ktw.circumvent.data.CrashReportsSetting
import com.ktw.kraigkit.crashlytics.CrashlyticsCollection
import com.ktw.kraigkit.crashlytics.CrashlyticsEnvironment
import com.ktw.kraigkit.crashlytics.CrashlyticsRecording
import com.ktw.kraigkit.crashlytics.CrashlyticsValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class CrashReportsTest {
    private class Setting(override var isEnabled: Boolean = true) : CrashReportsSetting

    private class Spy : CrashlyticsRecording {
        val calls = mutableListOf<String>()
        override fun log(message: String) { calls += "log" }
        override fun recordException(error: Throwable) { calls += "record" }
        override fun setCustomKey(key: String, value: CrashlyticsValue) { calls += "key" }
        override fun setCollectionEnabled(enabled: Boolean) { calls += "collection $enabled" }
        override fun deleteUnsentReports() { calls += "delete" }
        override fun clearUserId() { calls += "clear user" }
    }

    private val spy = Spy()

    private fun diagnostics(setting: Setting, isDebug: Boolean = false) =
        AppDiagnostics(setting, spy, CrashlyticsEnvironment(isDebugBuild = isDebug, isRunningTests = false))

    @Test
    fun nothingReachesCrashlyticsBeforeTheSettingIsRead() {
        val diagnostics = diagnostics(Setting())
        diagnostics.log.info("ui", "early")
        assertEquals(emptyList<String>(), spy.calls)

        diagnostics.start()
        assertEquals(listOf("collection true", "clear user", "log"), spy.calls)
    }

    @Test
    fun turningItOffIsRememberedStopsReportsAndDeletesUnsentOnes() {
        val setting = Setting()
        val diagnostics = diagnostics(setting)
        diagnostics.start()
        diagnostics.crashReportsEnabled = false
        assertFalse(setting.isEnabled)
        assertEquals(listOf("collection false", "clear user", "delete"), spy.calls.takeLast(3))

        spy.calls.clear()
        diagnostics.log.info("ui", "not sent")
        assertEquals(emptyList<String>(), spy.calls)

        // The next launch, which also deletes a crash from after it was turned off.
        diagnostics(setting).start()
        assertEquals(listOf("collection false", "clear user", "delete"), spy.calls)
    }

    @Test
    fun turningItBackOnSendsReportsAgain() {
        val setting = Setting(isEnabled = false)
        val diagnostics = diagnostics(setting)
        diagnostics.start()
        spy.calls.clear()
        diagnostics.crashReportsEnabled = true
        assertTrue(setting.isEnabled)
        assertEquals(listOf("collection true", "clear user"), spy.calls)
    }

    @Test
    fun debugBuildsSendNothingEvenWhenOn() {
        val diagnostics = diagnostics(Setting(), isDebug = true)
        diagnostics.start()
        diagnostics.crashReportsEnabled = true
        assertFalse("collection true" in spy.calls)
        assertFalse("log" in spy.calls)
    }

    @Test
    fun theManifestKeepsCrashlyticsOffUntilTheAppStarts() {
        val manifest = File("src/main/AndroidManifest.xml").readText()
        val key = Regex.escape(CrashlyticsCollection.MANIFEST_KEY)
        assertTrue(Regex("android:name=\"$key\"\\s+android:value=\"false\"").containsMatchIn(manifest))
        assertTrue("android:name=\".CircumventApplication\"" in manifest)
    }
}
