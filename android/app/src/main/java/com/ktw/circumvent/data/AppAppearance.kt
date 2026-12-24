package com.ktw.circumvent.data

import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.view.ContextThemeWrapper
import androidx.core.content.edit

/** Light, dark, or whatever the phone uses. The same choices as on iPhone. */
enum class AppAppearance(val title: String, internal val storedValue: String) {
    System("System", "system"),
    Light("Light", "light"),
    Dark("Dark", "dark"),
    ;

    /** For [UiModeManager.setApplicationNightMode], where "auto" means the app has no mode of its own. */
    internal val applicationNightMode: Int
        get() = when (this) {
            System -> UiModeManager.MODE_NIGHT_AUTO
            Light -> UiModeManager.MODE_NIGHT_NO
            Dark -> UiModeManager.MODE_NIGHT_YES
        }

    /** The night bits of [Configuration.uiMode], or null to leave the phone's. */
    internal val nightConfiguration: Int?
        get() = when (this) {
            System -> null
            Light -> Configuration.UI_MODE_NIGHT_NO
            Dark -> Configuration.UI_MODE_NIGHT_YES
        }

    companion object {
        internal fun of(storedValue: String?): AppAppearance =
            entries.firstOrNull { it.storedValue == storedValue } ?: System
    }
}

/**
 * The appearance saved on this device.
 *
 * It changes the configuration rather than only the Compose colors, so dialogs, the emoji picker and the
 * status bar icons follow too. Open screens are recreated, as when the phone itself switches.
 * Android 12 and newer do this for the whole app, launch screen included. On older versions the activity
 * does it with [applyTo], and the launch screen keeps following the phone.
 */
class AppearanceSetting(private val context: Context) {
    private val prefs = context.getSharedPreferences("appearance", Context.MODE_PRIVATE)

    val current: AppAppearance get() = AppAppearance.of(prefs.getString(KEY, null))

    fun change(to: AppAppearance, activity: Activity?) {
        if (to == current) return
        prefs.edit { putString(KEY, to.storedValue) }
        if (isAppliedBySystem) applyToApp() else activity?.recreate()
    }

    /** Android remembers this itself, but not after a restore to a new phone, so it is repeated at each start. */
    fun applyToApp() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(UiModeManager::class.java)?.setApplicationNightMode(current.applicationNightMode)
        }
    }

    /** Call from `attachBaseContext`: it is too late once the activity has read its resources. */
    fun applyTo(activity: ContextThemeWrapper) {
        if (isAppliedBySystem) return
        val night = current.nightConfiguration ?: return
        activity.applyOverrideConfiguration(
            Configuration().apply {
                // Zero leaves the phone's text size alone.
                fontScale = 0f
                uiMode = night
            },
        )
    }

    private val isAppliedBySystem get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    private companion object {
        const val KEY = "appearance"
    }
}
