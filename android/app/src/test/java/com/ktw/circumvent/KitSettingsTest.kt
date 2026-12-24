package com.ktw.circumvent

import com.ktw.circumvent.util.AppInvitation
import com.ktw.circumvent.util.AppLinks
import com.ktw.circumvent.util.OtherApps
import com.ktw.kraigkit.share.ShareImageKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class KitSettingsTest {
    private val host = "com.ktw.circumvent"

    @Test
    fun everyAppGetsTheIphonesInvitationText() {
        val plan = AppInvitation.sharePlan
        assertEquals("Chat with me on Yak Yak!", plan.title)
        val contents = plan.byPackage.values + plan.default
        assertEquals(
            setOf("Join me on Yak Yak, a simple messaging app from KTW APPS LLC."),
            contents.map { it.text }.toSet(),
        )
        assertEquals(setOf(ShareImageKind.none), contents.map { it.image }.toSet())
    }

    @Test
    fun supportMailHasTheVersionAndBuildInItsSubject() {
        assertEquals(
            "mailto:support@ktwappsllc.com?subject=Yak%20Yak%20Support%201.0%20%287%29",
            AppLinks.supportMailUrl("1.0", 7),
        )
        assertEquals("https://ktwappsllc.com/support/", AppLinks.SUPPORT_PAGE_URL)
    }

    @Test
    fun moreAppsIsEmptyWhenNothingCanBeOpened() {
        assertEquals(emptyList<String>(), OtherApps.listed(host, onPlay = emptySet()) { false }.map { it.name })
    }

    @Test
    fun moreAppsListsInstalledAppsAndAppsOnGooglePlay() {
        val boing = "com.ktw.boing"
        assertEquals(listOf("Boing"), OtherApps.listed(host, onPlay = emptySet()) { it == boing }.map { it.name })
        assertEquals(listOf("Boing"), OtherApps.listed(host, onPlay = setOf(boing)) { false }.map { it.name })
    }

    @Test
    fun appsWithoutAConfirmedPlayIdAreNeverListed() {
        assertEquals(listOf("Boing"), OtherApps.listed(host) { true }.map { it.name })
        assertFalse(OtherApps.config.allowsAppStoreFallback)
    }
}
