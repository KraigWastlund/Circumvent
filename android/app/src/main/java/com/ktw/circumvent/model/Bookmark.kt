package com.ktw.circumvent.model

/** A message someone wants to come back to. Only they see it. */
data class Bookmark(val messageId: String, val chatId: String, val createdAtEpochMs: Long)
