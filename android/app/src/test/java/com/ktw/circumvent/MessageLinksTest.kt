package com.ktw.circumvent

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.style.TextDecoration
import com.ktw.circumvent.ui.linkedText
import com.ktw.circumvent.ui.messageLinkAction
import com.ktw.circumvent.util.MessageLinks
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MessageLinksTest {
    private fun found(text: String): List<String> =
        MessageLinks.find(text).map { text.substring(it.start, it.end) + " > " + it.url }

    private fun assertNothing(vararg texts: String) =
        texts.forEach { assertEquals(it, emptyList<String>(), found(it)) }

    @Test
    fun findsLinksInOrder() {
        assertEquals(
            listOf(
                "https://www.example.com/park > https://www.example.com/park",
                "al@example.com > mailto:al@example.com",
                "650-555-0103 > tel:6505550103",
            ),
            found("😂 Here: https://www.example.com/park\nal@example.com and call me at 650-555-0103."),
        )
        assertNothing("", "I can come by around 10. Sam can help too.")
    }

    @Test
    fun webAddresses() {
        assertEquals(listOf("www.example.com > http://www.example.com"), found("see www.example.com."))
        assertEquals(listOf("example.com/a?b=c= > http://example.com/a?b=c="), found("(example.com/a?b=c=)"))
        assertEquals(listOf("HTTPS://Example.com/A > https://Example.com/A"), found("HTTPS://Example.com/A!"))
        assertEquals(
            listOf("https://en.wikipedia.org/wiki/Yak_(animal) > https://en.wikipedia.org/wiki/Yak_(animal)"),
            found("(https://en.wikipedia.org/wiki/Yak_(animal))."),
        )
        assertEquals(
            listOf("https://example.com/@al/6505550103 > https://example.com/@al/6505550103"),
            found("https://example.com/@al/6505550103"),
        )
        assertNothing("e.g. this", "photo.jpg", "3.14", "version 1.2.3.4", "wait...what", "I got home.My car is ok", "https://")
    }

    @Test
    fun emailAddresses() {
        assertEquals(
            listOf("al.b+c@mail.example.com > mailto:al.b+c@mail.example.com"),
            found("Write al.b+c@mail.example.com."),
        )
        assertNothing("@example.com", "al@home", "al@photo.jpg")
    }

    @Test
    fun otherSchemesAreNotTappable() {
        assertNothing(
            "facetime://6505550103 shortcuts://run-shortcut?name=x",
            "intent://example.com/a",
            "file:///data/example.com",
            "javascript:alert(1)",
        )
        assertNull(messageLinkAction("intent://example.com"))
        assertNull(messageLinkAction("file:///a"))
        assertEquals("android.intent.action.DIAL", messageLinkAction("tel:6505550103"))
    }

    @Test
    fun phoneNumbers() {
        assertEquals(listOf("(650) 555-0103 > tel:6505550103"), found("Call (650) 555-0103"))
        assertEquals(listOf("+1 (650) 555-0103 > tel:+16505550103"), found("+1 (650) 555-0103 10am"))
        assertEquals(listOf("+16505550103 > tel:+16505550103"), found("+16505550103"))
        assertEquals(listOf("650.555.0103 x12 > tel:6505550103,12"), found("650.555.0103 x12"))
        assertEquals(listOf("+44 20 7946 0958 > tel:+442079460958"), found("(+44 20 7946 0958)"))
        assertEquals(listOf("555-0103 > tel:5550103"), found("it's 555-0103"))
        assertEquals(listOf("1-800-FLOWERS > tel:18003569377"), found("1-800-FLOWERS"))
        assertNothing(
            "2026-12-23", "12/23/2026", "4111 1111 1111 1111", "4111111111111111", "84043-1234", "2020-2024",
            "123-45-6789", "$6505550103", "650\n555\n0103", "1766500000",
        )
    }

    @Test
    fun phoneUrls() {
        assertEquals("tel:6505550103,12", MessageLinks.phoneUrl("(650) 555-0103 ext. 12"))
        assertNull(MessageLinks.phoneUrl("-"))
    }

    @Test
    fun longMessagesAreFast() {
        val started = System.nanoTime()
        listOf("a", "a.", "a-", "1", "+2 ", "(", ")", "https://a)", "a@", "650-").forEach { MessageLinks.find(it.repeat(4_000)) }
        assertEquals(true, System.nanoTime() - started < 5_000_000_000)
    }

    @Test
    fun linksAreUnderlinedInTheTextColor() {
        val text = "go to example.com now"
        val shown = linkedText(text, MessageLinks.find(text), Color.White) {}
        assertEquals(text, shown.text)
        val link = shown.getLinkAnnotations(0, text.length).single()
        assertEquals("example.com", text.substring(link.start, link.end))
        val style = (link.item as LinkAnnotation.Url).styles?.style
        assertEquals(Color.White, style?.color)
        assertEquals(TextDecoration.Underline, style?.textDecoration)
    }
}
