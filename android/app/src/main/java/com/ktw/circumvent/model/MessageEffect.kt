package com.ktw.circumvent.model

/**
 * An effect that plays with a whole text message, such as confetti. Stored in the message's
 * `celebration` field; the values are the same on the iPhone and in firebase/firestore.rules.
 *
 * @property emoji The same as on the iPhone.
 * @property olderEmoji For phones that don't have [emoji] yet; null when all have it, from Android 8 on.
 */
enum class MessageEffect(
    val wireValue: String,
    val label: String,
    val emoji: String,
    val group: Group,
    val olderEmoji: String? = null,
) {
    CONFETTI("confetti", "Confetti", "🎉", Group.CELEBRATION),
    BALLOONS("balloons", "Balloons", "🎈", Group.CELEBRATION),
    FIREWORKS("fireworks", "Fireworks", "🎆", Group.CELEBRATION),
    BOOM("boom", "Boom", "💥", Group.CELEBRATION),
    HEARTS("hearts", "Hearts", "❤️", Group.LOVE),
    KISS("kiss", "Kiss", "💋", Group.LOVE),
    LASERS("lasers", "Lasers", "⚡️", Group.PARTY),
    DISCO("disco", "Disco", "🪩", Group.PARTY, olderEmoji = "🕺"),
    SHOUT("shout", "Shout", "📣", Group.LOUD),
    SLAM("slam", "Slam", "🔨", Group.LOUD),
    SNOW("snow", "Snow", "❄️", Group.COZY),
    STARS("stars", "Stars", "✨", Group.COZY),
    SPOTLIGHT("spotlight", "Spotlight", "🔦", Group.SURPRISE),
    INVISIBLE_INK("invisibleInk", "Invisible Ink", "🫥", Group.SURPRISE, olderEmoji = "🙈"),
    ;

    enum class Group(val label: String) {
        CELEBRATION("Celebration"),
        LOVE("Love"),
        PARTY("Party"),
        LOUD("Loud"),
        COZY("Cozy"),
        SURPRISE("Surprise"),
        ;

        val effects: List<MessageEffect> get() = MessageEffect.entries.filter { it.group == this }
    }

    companion object {
        /** Null for none, and for effects of a newer app version. */
        fun fromWire(value: Any?): MessageEffect? = entries.firstOrNull { it.wireValue == value }
    }
}
