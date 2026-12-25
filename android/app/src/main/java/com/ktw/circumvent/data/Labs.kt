package com.ktw.circumvent.data

import android.content.Context
import androidx.core.content.edit
import com.ktw.circumvent.BuildConfig

/** One of the choices of a [LabsFlag]. */
interface LabsChoice {
    /** Saved on the phone, so don't change it. */
    val id: String
    val title: String
    val detail: String
}

/** Something to try out. Settings > Labs shows a row for it, as long as it is in [Labs.flags]. */
class LabsFlag<T : LabsChoice>(
    /** Saved on the phone, so don't change it. */
    val key: String,
    val title: String,
    val choices: List<T>,
    val default: T,
)

/** How voice and video messages are recorded from the message box. */
enum class ComposerLayout(override val id: String, override val title: String, override val detail: String) : LabsChoice {
    FIVE_BUTTONS("five", "5 buttons", "Separate mic and video buttons"),
    FOUR_BUTTONS("four", "4 buttons", "One button that opens into mic and camera"),
}

/**
 * The experiments in Settings > Labs, and what was chosen on this phone. Debug builds show the section;
 * in others, tapping the version in Settings [TAPS_TO_UNLOCK] times shows it for good.
 *
 * To add a flag: declare it below with its choices, add it to [flags], and read it with [get].
 */
class Labs(
    private val isDebug: Boolean,
    private val read: (String) -> String?,
    private val write: (String, String) -> Unit,
) {
    val isVisible: Boolean get() = isDebug || read(UNLOCKED) != null

    fun unlock() = write(UNLOCKED, "yes")

    operator fun <T : LabsChoice> get(flag: LabsFlag<T>): T {
        val id = read(flag.storedKey)
        return flag.choices.firstOrNull { it.id == id } ?: flag.default
    }

    operator fun <T : LabsChoice> set(flag: LabsFlag<T>, choice: T) = write(flag.storedKey, choice.id)

    private val LabsFlag<*>.storedKey get() = "flag.$key"

    companion object {
        val composerLayout = LabsFlag(
            key = "composerLayout",
            title = "Composer Mic & Video Layout",
            choices = ComposerLayout.entries,
            default = ComposerLayout.FIVE_BUTTONS,
        )

        /** The rows of the section, in order. */
        val flags: List<LabsFlag<*>> = listOf(composerLayout)

        const val TAPS_TO_UNLOCK = 7
        private const val UNLOCKED = "unlocked"

        fun of(context: Context): Labs {
            val prefs = context.getSharedPreferences("labs", Context.MODE_PRIVATE)
            return Labs(
                BuildConfig.DEBUG,
                read = { prefs.getString(it, null) },
                write = { key, value -> prefs.edit { putString(key, value) } },
            )
        }
    }
}
