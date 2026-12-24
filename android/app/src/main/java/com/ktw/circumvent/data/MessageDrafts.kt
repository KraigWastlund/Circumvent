package com.ktw.circumvent.data

import android.content.Context
import androidx.core.content.edit
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.util.FormattedText
import org.json.JSONException
import org.json.JSONObject

/** Where [MessageDrafts] keeps its entries. */
interface DraftStorage {
    fun keys(): Set<String>

    fun get(key: String): String?

    /** Null removes it. */
    fun set(key: String, value: String?)
}

/**
 * The messages that were typed but not sent, one for each chat. They stay on this phone when the app
 * is closed, until they are sent or the user signs out. Used on the main thread.
 */
class MessageDrafts(private val storage: DraftStorage) {
    private var owner: String? = null

    /** Drops what someone else typed: they signed out. Nothing is read or saved for anyone but [uid]. */
    fun keepOnly(uid: String?) {
        owner = uid
        storage.keys().filter { uid == null || !it.startsWith("$uid/") }.forEach { storage.set(it, null) }
    }

    fun open(uid: String, chatId: String) = SavedDraft(load(uid, chatId)) { save(uid, chatId, it) }

    private fun load(uid: String, chatId: String): FormattedText {
        val stored = if (uid == owner) storage.get("$uid/$chatId") else null
        val json = try {
            stored?.let(::JSONObject)
        } catch (_: JSONException) {
            null
        }
        return FormattedText.of(json?.optString(TEXT).orEmpty(), json?.optString(FORMATTING))
    }

    private fun save(uid: String, chatId: String, draft: FormattedText) {
        if (uid != owner) return
        val json = JSONObject().put(TEXT, draft.text).put(FORMATTING, draft.toWire())
        storage.set("$uid/$chatId", json.toString().takeUnless { draft.text.isBlank() })
    }

    companion object {
        private const val TEXT = "text"
        private const val FORMATTING = "formatting"

        val shared by lazy { MessageDrafts(PreferencesDraftStorage(FirebaseApp.getInstance().applicationContext)) }
    }
}

/** The saved draft of one open chat. */
class SavedDraft(start: FormattedText, private val write: (FormattedText) -> Unit) {
    var text = start
        private set

    /**
     * Only writes changes, so a chat screen that goes away late can't replace what was typed in a
     * newer one.
     */
    fun save(draft: FormattedText) {
        if (draft.looksLike(text)) return
        text = draft
        write(draft)
    }
}

/** Left out of backups: see `backup_rules.xml` and `data_extraction_rules.xml`. */
private class PreferencesDraftStorage(context: Context) : DraftStorage {
    private val prefs = context.getSharedPreferences("drafts", Context.MODE_PRIVATE)

    override fun keys(): Set<String> = prefs.all.keys.toSet()

    override fun get(key: String): String? = prefs.getString(key, null)

    override fun set(key: String, value: String?) = prefs.edit { putString(key, value) }
}
