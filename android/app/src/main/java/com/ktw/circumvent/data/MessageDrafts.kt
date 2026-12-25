package com.ktw.circumvent.data

import android.content.Context
import androidx.core.content.edit
import com.google.firebase.FirebaseApp
import com.ktw.circumvent.model.MessageEffect
import com.ktw.circumvent.util.FormattedText
import org.json.JSONException
import org.json.JSONObject

/** Where [MessageDrafts] and [GemMoves] and the like keep their entries. */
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

    fun open(uid: String, chatId: String): SavedDraft {
        val stored = load(uid, chatId)
        val text = FormattedText.of(stored?.optString(TEXT).orEmpty(), stored?.optString(FORMATTING))
        return SavedDraft(text, MessageEffect.fromWire(stored?.opt(EFFECT))) { draft, effect ->
            save(uid, chatId, draft, effect)
        }
    }

    private fun load(uid: String, chatId: String): JSONObject? {
        val stored = if (uid == owner) storage.get("$uid/$chatId") else null
        return try {
            stored?.let(::JSONObject)
        } catch (_: JSONException) {
            null
        }
    }

    private fun save(uid: String, chatId: String, draft: FormattedText, effect: MessageEffect?) {
        if (uid != owner) return
        val json = JSONObject().put(TEXT, draft.text).put(FORMATTING, draft.toWire()).put(EFFECT, effect?.wireValue)
        storage.set("$uid/$chatId", json.toString().takeUnless { draft.text.isBlank() })
    }

    companion object {
        private const val TEXT = "text"
        private const val FORMATTING = "formatting"
        private const val EFFECT = "celebration"

        val shared by lazy { MessageDrafts(PreferencesDraftStorage(FirebaseApp.getInstance().applicationContext)) }
    }
}

/** The saved draft of one open chat. */
class SavedDraft(
    start: FormattedText,
    startEffect: MessageEffect?,
    private val write: (FormattedText, MessageEffect?) -> Unit,
) {
    var text = start
        private set
    var effect = startEffect
        private set

    /**
     * Only writes changes, so a chat screen that goes away late can't replace what was typed in a
     * newer one.
     */
    fun save(draft: FormattedText, effect: MessageEffect? = null) {
        if (draft.looksLike(text) && effect == this.effect) return
        text = draft
        this.effect = effect
        write(draft, effect)
    }
}

/** Left out of backups: see `backup_rules.xml` and `data_extraction_rules.xml`. */
internal class PreferencesDraftStorage(context: Context, name: String = "drafts") : DraftStorage {
    private val prefs = context.getSharedPreferences(name, Context.MODE_PRIVATE)

    override fun keys(): Set<String> = prefs.all.keys.toSet()

    override fun get(key: String): String? = prefs.getString(key, null)

    override fun set(key: String, value: String?) = prefs.edit { putString(key, value) }
}
