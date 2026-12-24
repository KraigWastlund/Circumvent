package com.ktw.circumvent.model

/**
 * An effect that plays with a whole text message, such as confetti. Stored in the message's
 * `celebration` field; the values are the same on the iPhone and in firebase/firestore.rules.
 *
 * @property emoji Only ones that Android 8 already has.
 */
enum class MessageEffect(val wireValue: String, val label: String, val emoji: String, val group: Group) {
    CONFETTI("confetti", "Confetti", "🎉", Group.CELEBRATION),
    BALLOONS("balloons", "Balloons", "🎈", Group.CELEBRATION),
    FIREWORKS("fireworks", "Fireworks", "🎆", Group.CELEBRATION),
    BOOM("boom", "Boom", "💥", Group.CELEBRATION),
    HEARTS("hearts", "Hearts", "❤️", Group.LOVE),
    KISS("kiss", "Kiss", "💋", Group.LOVE),
    LASERS("lasers", "Lasers", "🚨", Group.PARTY),
    DISCO("disco", "Disco", "🕺", Group.PARTY),
    SHOUT("shout", "Shout", "📣", Group.LOUD),
    SLAM("slam", "Slam", "🔨", Group.LOUD),
    SNOW("snow", "Snow", "❄️", Group.COZY),
    STARS("stars", "Stars", "⭐", Group.COZY),
    SPOTLIGHT("spotlight", "Spotlight", "🔦", Group.SURPRISE),
    INVISIBLE_INK("invisibleInk", "Invisible Ink", "🙈", Group.SURPRISE),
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

    /** Small print under the message. Also all that shows of most effects when animations are off. */
    val caption: String get() = "Sent with $label"

    companion object {
        /** Null for none, and for effects of a newer app version. */
        fun fromWire(value: Any?): MessageEffect? = entries.firstOrNull { it.wireValue == value }
    }
}
