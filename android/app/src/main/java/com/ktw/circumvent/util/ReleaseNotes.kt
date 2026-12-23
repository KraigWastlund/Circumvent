package com.ktw.circumvent.util

import java.time.LocalDate

/** One Android build's entry in Settings > What's New. */
data class ReleaseNote(
    /** The build's `versionCode`. */
    val build: Int,
    val version: String,
    val date: LocalDate,
    /** Short, plain notes for users, without tester steps. */
    val notes: String,
)

/**
 * The log behind Settings > What's New. Only Android builds: the iPhone app has its own in ReleaseNotes.json.
 * Add each new build at the top in the same commit that raises `versionCode` (see README).
 */
object ReleaseNotes {
    /** Every build's notes, newest first. */
    val all: List<ReleaseNote> = listOf(
        ReleaseNote(
            build = 1,
            version = "1.0",
            date = LocalDate.of(2026, 12, 23),
            notes = """
                Welcome to Yak Yak on Android! Here is what you can do:
                • Chat one to one or in a group, and invite people from your contacts.
                • Send photos, videos, GIFs and voice messages.
                • React to messages, format your text, and edit or delete what you sent.
                • Give a chat its own background photo, and pick your profile photo and color.
            """.trimIndent(),
        ),
    )
}
