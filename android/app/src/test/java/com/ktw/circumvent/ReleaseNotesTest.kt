package com.ktw.circumvent

import com.ktw.circumvent.util.ReleaseNotes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReleaseNotesTest {
    /** Fails when `versionCode` is raised without adding that build to ReleaseNotes.kt. */
    @Test
    fun currentBuildIsTheNewestEntry() {
        val newest = ReleaseNotes.all.first()
        assertEquals("Add this build to ReleaseNotes.kt", BuildConfig.VERSION_CODE, newest.build)
        assertEquals(BuildConfig.VERSION_NAME, newest.version)
    }

    @Test
    fun everyBuildIsListedNewestFirst() {
        val builds = ReleaseNotes.all.map { it.build }
        assertEquals((builds.size downTo 1).toList(), builds)
        assertEquals(ReleaseNotes.all.sortedByDescending { it.date }, ReleaseNotes.all)
    }

    @Test
    fun notesAreForUsers() {
        val testerWording = Regex("""\b(to test|builds?|testflight|testers?|older versions?|iphone|ios)\b""", RegexOption.IGNORE_CASE)
        for (note in ReleaseNotes.all) {
            assertTrue("build ${note.build}", note.notes.isNotBlank())
            assertFalse("build ${note.build}", testerWording.containsMatchIn(note.notes))
        }
    }
}
