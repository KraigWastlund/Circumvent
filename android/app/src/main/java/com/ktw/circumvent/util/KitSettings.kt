package com.ktw.circumvent.util

import com.ktw.kraigkit.moreapps.MoreApp
import com.ktw.kraigkit.moreapps.MoreAppsCampaign
import com.ktw.kraigkit.moreapps.MoreAppsConfig
import com.ktw.kraigkit.moreapps.playApplicationId
import com.ktw.kraigkit.share.ShareLinkBuilder
import com.ktw.kraigkit.share.ShareLinkConfig
import com.ktw.kraigkit.share.SharePayload
import com.ktw.kraigkit.share.SharePlan
import com.ktw.kraigkit.share.ShareRouting

/** Settings > Share Yak Yak. Only the invitation text, with no link, until the app is in a store. */
object AppInvitation {
    val sharePlan: SharePlan = ShareRouting.plan(
        SharePayload(
            title = "Chat with me on Yak Yak!",
            caption = "Join me on Yak Yak, a simple messaging app from KTW APPS LLC.",
            path = "/",
            altText = "Yak Yak app icon",
            hasWideCard = false,
        ),
        ShareLinkBuilder(ShareLinkConfig(universalLinkHost = "")),
    )
}

/**
 * Settings > More Apps: the iPhone's list, in its order, but only what this phone can open.
 *
 * When an app comes to Google Play, set its [MoreApp.applicationId], add that to [onGooglePlay], and
 * add it to `<queries>` in the manifest, or Android won't say that it's installed.
 */
object OtherApps {
    private val catalog = listOf(
        MoreApp(
            name = "Lost in Spacey",
            slug = "spacey",
            tagline = "Get home before the void takes you.",
            applicationId = null, // Not confirmed by Kraig.
            appStoreId = "1061237934",
            bundleIdentifier = "com.ktw.spacey",
        ),
        MoreApp(
            name = "RideSpeed",
            slug = "ridespeed",
            tagline = "Speedometer, map and altimeter built for motorcyclists.",
            applicationId = null, // Not confirmed by Kraig.
            appStoreId = "1507079238",
            bundleIdentifier = "com.v2kapps.motometer",
        ),
        MoreApp(
            name = "Boing",
            slug = "boing",
            tagline = "Bounce, break bricks and beat your best round.",
            applicationId = "com.ktw.boing",
            appStoreId = "6450435508",
            bundleIdentifier = "com.ktw.boing",
        ),
    )

    /** Apps with a public Google Play page. None had one on December 23, 2026. */
    private val onGooglePlay = emptySet<String>()

    val config = MoreAppsConfig(
        catalog = catalog,
        campaignToken = MoreAppsCampaign.token("chatterific"),
        allowsAppStoreFallback = false,
    )

    /** Apps that are installed or on Google Play. */
    fun listed(
        hostApplicationId: String,
        onPlay: Set<String> = onGooglePlay,
        isInstalled: (String) -> Boolean,
    ): List<MoreApp> = config.visibleEntries(hostApplicationId).filter { app ->
        app.playApplicationId?.let { it in onPlay || isInstalled(it) } == true
    }
}
