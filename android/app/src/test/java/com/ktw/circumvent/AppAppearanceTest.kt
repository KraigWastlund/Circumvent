package com.ktw.circumvent

import android.app.UiModeManager
import android.content.res.Configuration
import com.ktw.circumvent.data.AppAppearance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AppAppearanceTest {
    @Test
    fun offersTheSameChoicesAsIPhone() {
        assertEquals(listOf("System", "Light", "Dark"), AppAppearance.entries.map { it.title })
    }

    @Test
    fun followsThePhoneUntilSomethingIsChosen() {
        assertEquals(AppAppearance.System, AppAppearance.of(null))
        assertEquals(AppAppearance.System, AppAppearance.of("sepia"))
    }

    @Test
    fun savedChoicesAreReadBack() {
        AppAppearance.entries.forEach { assertEquals(it, AppAppearance.of(it.storedValue)) }
    }

    @Test
    fun onlyLightAndDarkOverrideThePhone() {
        assertEquals(UiModeManager.MODE_NIGHT_AUTO, AppAppearance.System.applicationNightMode)
        assertEquals(UiModeManager.MODE_NIGHT_NO, AppAppearance.Light.applicationNightMode)
        assertEquals(UiModeManager.MODE_NIGHT_YES, AppAppearance.Dark.applicationNightMode)

        assertNull(AppAppearance.System.nightConfiguration)
        assertEquals(Configuration.UI_MODE_NIGHT_NO, AppAppearance.Light.nightConfiguration)
        assertEquals(Configuration.UI_MODE_NIGHT_YES, AppAppearance.Dark.nightConfiguration)
    }
}
