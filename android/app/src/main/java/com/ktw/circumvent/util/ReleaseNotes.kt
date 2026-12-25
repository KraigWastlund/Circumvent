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
            build = 7,
            version = "1.1",
            date = LocalDate.of(2026, 12, 25),
            notes = """
                • Latest 1.1 updates and bug fixes.
            """.trimIndent(),
        ),
        ReleaseNote(
            build = 6,
            version = "1.1",
            date = LocalDate.of(2026, 12, 25),
            notes = """
                • Play Trivia in a chat: everyone answers the same questions, and the scores are shown at the end. Trivia shows in the + menu once its questions are ready.
                • Play Word Guess in a chat: one word a day for everyone, and you get six tries. Enter is on the right of the keyboard.
                • Play Gem Blitz in a chat: match gems in 20 moves, with the same board for everyone.
                • Mention someone in a group: type their name or @, pick them from the suggestions, and they get a notification.
                • Add a Display Name that others see, for every chat or just one.
                • Pick the font color of your message bubbles in your profile.
                • A message of just one to three emoji is shown big, without a bubble.
                • Photos you pick from the gallery now wait in the message box, so you can add text before sending.
                • Fixed a crash right after sending a photo.
                • Fixed the phone number box on the sign-in screen moving its cursor while you type.
                • Less empty space between the keyboard and the message box.
                • A quick video that reaches 5 seconds now waits for you to tap Send or Cancel.
                • In My Birthday, the birthday row has an orange icon and a chevron to show it can be edited.
            """.trimIndent(),
        ),
        ReleaseNote(
            build = 5,
            version = "1.0",
            date = LocalDate.of(2026, 12, 24),
            notes = """
                • Quick video: hold the video button next to the mic to record a short video of up to 5 seconds with the front camera.
                • Quick videos are smaller now, so they send faster.
                • Sent messages no longer stay on "Sending…" after they have been delivered.
                • A Labs section in Settings lets you try a different layout for the buttons next to the message box.
                • Choose System, Light, or Dark appearance in Settings.
                • Messages sent with an effect show a small icon of that effect in the corner of the bubble.
            """.trimIndent(),
        ),
        ReleaseNote(
            build = 4,
            version = "1.0",
            date = LocalDate.of(2026, 12, 24),
            notes = """
                • Send a message with an effect: hold the Send button, or pick one in Format Text. There are 14: Confetti, Balloons, Fireworks, Boom, Hearts, Kiss, Lasers, Disco, Shout, Slam, Snow, Stars, Spotlight and Invisible Ink.
                • If signing in doesn't work, the message now tells you more clearly what went wrong.
                • Swipe down in a chat to close the keyboard.
            """.trimIndent(),
        ),
        ReleaseNote(
            build = 3,
            version = "1.0",
            date = LocalDate.of(2026, 12, 24),
            notes = """
                • Send Feedback in Settings: tell us about a problem or an idea.
                • Shared lists: make a list in a chat, and everyone can add items and check them off.
                • A Last read button takes you back to where you stopped reading.
                • Swipe a chat to the left to see when messages were sent. The times are hidden until you do.
                • What you typed but didn't send is still there when you come back to a chat.
                • The back arrow shows how many other chats have unread messages.
                • Invite someone to a group from your contacts in Group info.
                • Add your birthday in Settings, and choose which chats can see it.
                • The reactions you use most come first, and reactions and the message menu are animated.
                • Opening a chat clears its notifications.
                • A voice message stops when it ends instead of playing the next one.
                • Long chats load faster, and the messages stay in place while you read older ones or type.
                • On tablets, your chats are shown beside the open chat.
                • You can delete your account in Settings.
            """.trimIndent(),
        ),
        ReleaseNote(
            build = 2,
            version = "1.0",
            date = LocalDate.of(2026, 12, 23),
            notes = "Yak Yak now supports the newest version of Android.",
        ),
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
