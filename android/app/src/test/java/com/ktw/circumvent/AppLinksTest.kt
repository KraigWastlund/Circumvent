package com.ktw.circumvent

import com.ktw.circumvent.util.AppLinks
import org.junit.Assert.assertEquals
import org.junit.Test

class AppLinksTest {
    @Test
    fun legalLinksMatchIos() {
        assertEquals("https://ktwappsllc.com/terms/", AppLinks.TERMS_OF_USE_URL)
        assertEquals("https://ktwappsllc.com/privacy/", AppLinks.PRIVACY_POLICY_URL)
    }
}
