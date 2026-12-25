package com.ktw.circumvent

import com.ktw.circumvent.data.ComposerLayout
import com.ktw.circumvent.data.Labs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LabsTest {
    private val saved = mutableMapOf<String, String>()
    private fun labs(isDebug: Boolean = false) = Labs(isDebug, saved::get, saved::set)

    @Test
    fun debugBuildsShowIt() {
        assertTrue(labs(isDebug = true).isVisible)
        assertFalse(labs().isVisible)
    }

    @Test
    fun staysUnlocked() {
        labs().unlock()
        assertTrue(labs().isVisible)
    }

    @Test
    fun remembersTheComposerLayout() {
        assertEquals(ComposerLayout.FIVE_BUTTONS, labs()[Labs.composerLayout])
        labs()[Labs.composerLayout] = ComposerLayout.FOUR_BUTTONS
        assertEquals(ComposerLayout.FOUR_BUTTONS, labs()[Labs.composerLayout])
        labs()[Labs.composerLayout] = ComposerLayout.FIVE_BUTTONS
        assertEquals(ComposerLayout.FIVE_BUTTONS, labs()[Labs.composerLayout])
    }

    @Test
    fun aChoiceThatNoLongerExistsIsTheDefault() {
        labs()[Labs.composerLayout] = ComposerLayout.FOUR_BUTTONS
        saved.keys.toList().forEach { saved[it] = "six" }
        assertEquals(ComposerLayout.FIVE_BUTTONS, labs()[Labs.composerLayout])
    }

    @Test
    fun flagsHaveTheirOwnKeys() {
        assertEquals(Labs.flags.size, Labs.flags.map { it.key }.toSet().size)
        Labs.flags.forEach { flag -> assertEquals(flag.choices.size, flag.choices.map { it.id }.toSet().size) }
    }
}
