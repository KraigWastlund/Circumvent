package com.ktw.circumvent.util

import java.net.URLEncoder

/** Yak Yak's support and legal pages (KTW APPS LLC). Keep the same as AppLinks.swift on iOS. */
object AppLinks {
    const val SUPPORT_EMAIL = "support@ktwappsllc.com"
    const val SUPPORT_PAGE_URL = "https://ktwappsllc.com/support/"
    const val PRIVACY_POLICY_URL = "https://ktwappsllc.com/privacy/"
    const val TERMS_OF_USE_URL = "https://ktwappsllc.com/terms/"

    /** A mail to support with the app name, version and build in the subject. */
    fun supportMailUrl(version: String, build: Int): String {
        val subject = URLEncoder.encode("Yak Yak Support $version ($build)", "UTF-8")
        // Mail apps show a "+" as it is, not as a space.
        return "mailto:$SUPPORT_EMAIL?subject=${subject.replace("+", "%20")}"
    }
}
