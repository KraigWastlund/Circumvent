package com.ktw.circumvent.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ktw.circumvent.data.Reading
import com.ktw.circumvent.data.SharedListRepository
import com.ktw.circumvent.data.isPermissionDenied
import com.ktw.circumvent.data.keepListening
import com.ktw.circumvent.model.SharedList
import com.ktw.circumvent.model.SharedListItem
import com.ktw.circumvent.model.SharedListLink
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What a screen of shared lists, or of one list's items, shows. */
data class SharedListContent<T>(
    /** Null until something is known. */
    val elements: List<T>? = null,
    /** Reading fails. It is retried, and [elements] keeps what it had. */
    val problem: String? = null,
)

/** The chat's shared lists while they are open, or only one of them when opened from a thread line. */
class SharedLists(
    private val chatId: String,
    private val uid: String,
    private val scope: CoroutineScope,
    link: SharedListLink?,
    private val repository: SharedListRepository = SharedListRepository(),
) {
    /** Null when only one list was opened: Back then returns to the chat. */
    val all: AllSharedLists? = if (link == null) AllSharedLists() else null

    /** The list that is open. */
    var open by mutableStateOf(link?.let(::OpenSharedList))
        private set

    fun openList(list: SharedList) {
        open?.stop()
        open = OpenSharedList(SharedListLink(list.id, list.title))
    }

    /** Goes back one screen. False when there is none left. */
    fun back(): Boolean {
        if (all == null || open == null) return false
        open?.stop()
        open = null
        return true
    }

    fun stop() {
        open?.stop()
        all?.stop()
    }

    inner class AllSharedLists internal constructor() {
        var content by mutableStateOf(SharedListContent<SharedList>())
            private set
        var error by mutableStateOf<String?>(null)
            private set
        private val job = listen(repository.observeLists(chatId)) { content = it(content) }

        fun create(title: String) {
            val entry = SharedList.entry(title, SharedList.MAX_TITLE_LENGTH) ?: return
            change("create the list", { error = it }) { repository.createList(chatId, entry, uid) }
        }

        fun delete(list: SharedList) =
            change("delete the list", { error = it }) { repository.deleteList(chatId, list.id) }

        internal fun stop() = job.cancel()
    }

    /** One list, with its items. */
    inner class OpenSharedList internal constructor(val link: SharedListLink) {
        var content by mutableStateOf(SharedListContent<SharedListItem>())
            private set
        var isDeleted by mutableStateOf(false)
            private set
        var error by mutableStateOf<String?>(null)
            private set
        private val jobs = listOf(
            listen(repository.observeItems(chatId, link.id)) { content = it(content) },
            scope.launch {
                repository.observeExists(chatId, link.id).keepListening().collect { isDeleted = !it }
            },
        )

        fun add(text: String) {
            val entry = SharedList.entry(text, SharedListItem.MAX_TEXT_LENGTH) ?: return
            change("add that item", { error = it }) { repository.addItem(chatId, link.id, entry, uid) }
        }

        fun toggle(item: SharedListItem) = change("change that item", { error = it }) {
            repository.setDone(!item.isDone, chatId, link.id, item.id, uid)
        }

        fun remove(item: SharedListItem) =
            change("remove that item", { error = it }) { repository.removeItem(chatId, link.id, item.id) }

        internal fun stop() = jobs.forEach { it.cancel() }
    }

    private fun <T> listen(
        readings: Flow<Reading<List<T>>>,
        update: ((SharedListContent<T>) -> SharedListContent<T>) -> Unit,
    ) = scope.launch {
        readings.keepListening { problem -> update { it.copy(problem = problem) } }
            .collect { elements -> update { SharedListContent(elements) } }
    }

    private fun change(what: String, onError: (String?) -> Unit, write: suspend () -> Unit) {
        onError(null)
        scope.launch {
            // Leaving the chat meanwhile must not leave a list half deleted.
            withContext(NonCancellable) {
                runCatching { write() }.onFailure { onError(errorText(what, it.isPermissionDenied)) }
            }
        }
    }

    companion object {
        /** Said the same way whoever blocked whom, so nobody is told they were blocked. */
        fun errorText(what: String, denied: Boolean): String =
            if (denied) {
                "You can't change lists in this chat right now."
            } else {
                "Couldn't $what. Check your connection and try again."
            }
    }
}
