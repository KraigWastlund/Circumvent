package com.ktw.circumvent

import com.ktw.circumvent.util.ChatSplitLayout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatSplitLayoutTest {
    @Test
    fun tabletsShowBothPanesEitherWayUp() {
        assertTrue(ChatSplitLayout.isSideBySide(1280f, 800f))
        assertTrue(ChatSplitLayout.isSideBySide(800f, 1280f))
        // Rounding of the pixels can come out just below.
        assertTrue(ChatSplitLayout.isSideBySide(960f, 599.8f))
    }

    @Test
    fun phonesKeepOneColumnEitherWayUp() {
        assertFalse(ChatSplitLayout.isSideBySide(360f, 800f))
        assertFalse(ChatSplitLayout.isSideBySide(800f, 360f))
        // A large phone with everything set to its smallest size.
        assertFalse(ChatSplitLayout.isSideBySide(1067f, 480f))
    }

    @Test
    fun narrowWindowsOnATabletKeepOneColumn() {
        assertFalse(ChatSplitLayout.isSideBySide(640f, 800f))
        assertFalse(ChatSplitLayout.isSideBySide(600f, 960f))
    }

    @Test
    fun theChatAlwaysGetsMostOfTheWidth() {
        assertEquals(280f, ChatSplitLayout.listWidth(700f), 0f)
        assertEquals(360f, ChatSplitLayout.listWidth(1280f), 0f)
        for (width in 700..2000 step 50) {
            assertTrue(ChatSplitLayout.listWidth(width.toFloat()) <= width * 0.4f)
        }
    }
}
